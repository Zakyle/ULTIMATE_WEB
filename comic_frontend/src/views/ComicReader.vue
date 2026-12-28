<template>
  <ReaderView :reader="reader" :meta="readerMeta" />
</template>

<script setup>
import { computed, nextTick, onMounted, onBeforeUnmount, reactive } from 'vue'
import { useComicStore } from '@/stores'
import { comicApi } from '@/api'
import { buildImageUrl } from '@/api/image'
import { comicReadingStatus } from '@/utils'
import {
  clampPage,
  nextAnimationFrame,
  normalizePageDims,
  withTimeout
} from '@/composables/readerShared'
import { getVisibilityState, getWindow } from '@/runtime/browser'
import { useReaderPage } from '@/composables/useReaderPage'
import ReaderView from '@/components/reader/ReaderView.vue'

// 动图页的原图地址；images 里放的是第一帧静态图
const animatedUrls = new Map()

// 阅读引擎（翻页 / 缩放 / 手势 / 预加载 / 进度恢复），与预览库阅读器共用
const reader = useReaderPage({
  saveProgress: async (page) => {
    if (comicId.value) await comicStore.saveProgress(comicId.value, page)
  },
  pageUrl: (page) => images.value[page - 1] || '',
  animatedUrl: (page) => animatedUrls.get(page) || '',
  isDirect: () => isThirdPartyMode.value,
  loadImages: (...args) => loadImages(...args),
  markRead: async () => Boolean(comicId.value && await comicStore.setReadingStatus(comicId.value, 'read')),
  bookmarkId: () => comicId.value,
  onHidden: () => flushReadTime(),
  fetchLatest: async () => (await comicApi.getDetail(comicId.value))?.data
})
const {
  route,
  readingStatus,
  images,
  currentPage,
  totalPage,
  loading,
  error,
  sliderPage,
  loadedPages,
  loadingPages,
  loadQueue,
  pageDims,
  PAGE_DIMS_WAIT_MS,
  visiblePageTracker,
  renderedPages,
  touchTapLastTime,
  touchTapSuppressImageClickUntil,
  lastCommittedPage,
  lastSavedPage,
  pendingRestorePage,
  isRestoreBootstrap,
  singlePageSwipeActive,
  singlePageSwipeStartAt,
  resetZoomState,
  clearProgrammaticScrollAnimation,
  invalidateScrollObservation,
  nextRestoreSessionToken,
  preloadImages,
  clearRestoreRetry,
  clearRestoreBootstrap,
  startRestoreBootstrap,
  tryRestorePendingPage,
  clearMobileSingleTapTimer,
  resetRestoreRetryCount,
  resetScrollDirectionTracking,
  getRestoreSessionToken
} = reader

const comicStore = useComicStore()
// 桌面版阅读器顶栏显示的标题和目录
const readerMeta = reactive({ title: '', chapters: [] })

const isThirdPartyMode = computed(() => route.query.mode === 'third_party')

const platform = computed(() => route.query.platform)

// 离开阅读器时网址先变，收尾（存最后一页、阅读时长）还要用这一本的 ID
const comicId = computed((last) => (route.name === 'ComicReader' ? route.params.id : last))

const fetchPageDims = async (id) => {
  try {
    const response = await comicApi.getPageDims(id)
    return Array.isArray(response?.data?.dims) ? response.data.dims : []
  } catch (_error) {
    return []
  }
}

const applyPageDims = (rawDims) => {
  pageDims.value = normalizePageDims(rawDims, totalPage.value)
  return pageDims.value.length > 0
}

const fetchImagesWithSoftRefPasswordFallback = async () => {
  const maxRetries = 3
  let retry = 0
  while (retry < maxRetries) {
    const imagePayload = await comicStore.fetchImages(comicId.value, retry > 0)
    if (Array.isArray(imagePayload)) {
      return imagePayload
    }

    const challenge = imagePayload?.passwordRequired
    if (!challenge) {
      return null
    }

    const archiveLabel = String(challenge.archive_label || '').trim()
    const promptMessage = archiveLabel
      ? `该漫画包含加密压缩包，请输入密码：\n${archiveLabel}`
      : '该漫画包含加密压缩包，请输入密码：'
    const win = getWindow()
    const input = win && typeof win.prompt === 'function' ? win.prompt(promptMessage) : null
    if (!input || !String(input).trim()) {
      throw new Error('已取消输入压缩包密码')
    }

    await comicApi.setSoftRefPassword(
      comicId.value,
      String(challenge.archive_fingerprint || ''),
      String(input).trim()
    )
    retry += 1
  }
  throw new Error('压缩包密码验证失败')
}

const loadImages = async () => {
  loading.value = true
  error.value = false
  clearMobileSingleTapTimer()
  touchTapLastTime.value = 0
  touchTapSuppressImageClickUntil.value = 0
  resetZoomState()
  clearProgrammaticScrollAnimation()
  singlePageSwipeActive.value = false
  singlePageSwipeStartAt.value = 0
  invalidateScrollObservation()
  resetScrollDirectionTracking()
  pendingRestorePage.value = null
  isRestoreBootstrap.value = false
  resetRestoreRetryCount()
  clearRestoreRetry()
  clearRestoreBootstrap()
  const restoreSession = nextRestoreSessionToken()
  loadedPages.value = new Set()
  loadingPages.value = new Set()
  loadQueue.value = []
  renderedPages.value = new Set()
  pageDims.value = []
  visiblePageTracker.disconnect()

  try {
    if (isThirdPartyMode.value) {
      // 第三方模式：从插件 API 获取图片 URL
      const response = await comicApi.thirdPartyDetail(comicId.value, platform.value)
      if (response.code === 200 && response.data) {
        const urls = response.data.image_urls || []
        readerMeta.title = response.data.title || response.data.name || ''
        readerMeta.chapters = Array.isArray(response.data.chapters) ? response.data.chapters : []
        if (urls.length === 0) {
          throw new Error('empty images')
        }
        images.value = urls
        totalPage.value = urls.length
        const routePage = Number(route.query.page)
        const hasExplicitPage = Number.isFinite(routePage) && routePage > 0
        const initialPage = clampPage(
          hasExplicitPage ? routePage : 1,
          totalPage.value
        )
        currentPage.value = initialPage
        sliderPage.value = initialPage
        lastCommittedPage.value = initialPage
        if (hasExplicitPage) {
          pendingRestorePage.value = initialPage
          startRestoreBootstrap()
          preloadImages(initialPage)
        }
      } else {
        throw new Error(response?.msg || '获取漫画详情失败')
      }
    } else {
      // 本地模式：从 store 加载；页面宽高与详情、图片列表并行请求
      const dimsComicId = comicId.value
      const dimsPromise = fetchPageDims(dimsComicId)
      // 别的设备可能读过，进度要问电脑；连不上才用缓存
      const comic = await comicStore.fetchComicDetail(comicId.value, true) || await comicStore.fetchComicDetail(comicId.value)
      readerMeta.title = comic?.title || ''
      readingStatus.value = comic ? comicReadingStatus(comic) : ''
      readerMeta.chapters = Array.isArray(comic?.chapters) ? comic.chapters : []
      const imageData = await fetchImagesWithSoftRefPasswordFallback()

      if (!imageData || imageData.length === 0) {
        throw new Error('empty images')
      }

      animatedUrls.clear()
      images.value = imageData.map((path, index) => {
        // v 用来区分图片：中间加减图片后页码会移位，没有它浏览器会拿出缓存里旧的那张
        const version = /[?&]v=(\w+)/.exec(String(path || ''))?.[1]
        const url = buildImageUrl(comicId.value, index + 1) + (version ? `&v=${version}` : '')
        if (/[?&]anim=1/.test(String(path || ''))) animatedUrls.set(index + 1, `${url}&anim=1`)
        return url
      })
      totalPage.value = images.value.length

      // 有宽高时所有页面立即拥有正确尺寸，恢复进度一次即可定位，无需长时间的启动锁
      const dimsReady = applyPageDims(await withTimeout(dimsPromise, PAGE_DIMS_WAIT_MS, null))
      if (!dimsReady) {
        void dimsPromise.then((lateDims) => {
          if (restoreSession !== getRestoreSessionToken() || comicId.value !== dimsComicId) return
          if (applyPageDims(lateDims) && pendingRestorePage.value != null) {
            void tryRestorePendingPage(restoreSession)
          }
        })
      }
      const bootstrapDuration = dimsReady ? 600 : 2200

      const routePage = Number(route.query.page)
      const hasExplicitPage = Number.isFinite(routePage) && routePage > 0
      const initialPage = clampPage(
        hasExplicitPage ? routePage : comic?.current_page || 1,
        totalPage.value
      )

      currentPage.value = initialPage
      sliderPage.value = initialPage
      lastCommittedPage.value = initialPage
      lastSavedPage.value = initialPage

      if (hasExplicitPage) {
        // 有明确 ?page=N 参数：等待目标页图片加载后再跳转
        // 保留 pendingRestorePage，由 handlePageImageLoad 在图片加载完成后
        // 触发 tryRestorePendingPage，避免图片未加载时页宽为 0 导致 scroll 被钳位
        pendingRestorePage.value = initialPage
        resetRestoreRetryCount()
        clearRestoreRetry()
        startRestoreBootstrap(bootstrapDuration)
        preloadImages(initialPage)
      } else {
        // 无明确参数：使用恢复机制回到上次阅读位置
        pendingRestorePage.value = initialPage
        resetRestoreRetryCount()
        clearRestoreRetry()
        startRestoreBootstrap(bootstrapDuration)
        preloadImages(initialPage)
        await nextTick()
        await nextAnimationFrame()
        void tryRestorePendingPage(restoreSession)
      }
    }
  } catch (err) {
    error.value = true
    console.error('加载图片失败:', err)
  } finally {
    loading.value = false
  }
}

// 阅读时长（首页综合评分用）：页面可见时每 TICK 秒记一次，攒够 1 分钟或离开阅读器时上报。
// 超过 IDLE_LIMIT 秒没翻页 / 没操作就不再计时，免得开着不看也算时长
const READ_TICK_SECONDS = 10
const READ_FLUSH_SECONDS = 60
const READ_IDLE_LIMIT_SECONDS = 300
let readSecondsBuffer = 0
let readTimer = null
let lastReadActivityAt = Date.now()

function markReadActivity() {
  lastReadActivityAt = Date.now()
}

function flushReadTime() {
  const seconds = readSecondsBuffer
  readSecondsBuffer = 0
  if (seconds <= 0 || isThirdPartyMode.value || !comicId.value) return
  comicApi.recordActivity({ comicId: comicId.value, readSeconds: seconds }).catch((err) => {
    console.warn('记录阅读时长失败:', err)
  })
}

function tickReadTime() {
  if (isThirdPartyMode.value || loading.value || error.value) return
  if (getVisibilityState() === 'hidden') return
  if (Date.now() - lastReadActivityAt > READ_IDLE_LIMIT_SECONDS * 1000) return
  readSecondsBuffer += READ_TICK_SECONDS
  if (readSecondsBuffer >= READ_FLUSH_SECONDS) flushReadTime()
}

const READ_ACTIVITY_EVENTS = ['pointerdown', 'wheel', 'keydown', 'touchstart', 'scroll']

onMounted(() => {
  const win = getWindow()
  READ_ACTIVITY_EVENTS.forEach((name) => win?.addEventListener(name, markReadActivity, { passive: true, capture: true }))
  readTimer = setInterval(tickReadTime, READ_TICK_SECONDS * 1000)
})

onBeforeUnmount(() => {
  const win = getWindow()
  READ_ACTIVITY_EVENTS.forEach((name) => win?.removeEventListener(name, markReadActivity, { capture: true }))
  if (readTimer) clearInterval(readTimer)
  readTimer = null
  flushReadTime()
})
</script>


