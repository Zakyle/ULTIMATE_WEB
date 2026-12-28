<template>
  <ReaderView :reader="reader" :status-text="downloadProgress" :meta="readerMeta" />
</template>

<script setup>
import { ref, computed, nextTick, reactive } from 'vue'
import { useRecommendationStore } from '@/stores'
import { recommendationApi } from '@/api/recommendation'
import { comicReadingStatus } from '@/utils'
import {
  clampPage,
  nextAnimationFrame,
  normalizePageDims,
  withTimeout
} from '@/composables/readerShared'
import { useReaderPage } from '@/composables/useReaderPage'
import ReaderView from '@/components/reader/ReaderView.vue'

// 阅读引擎（翻页 / 缩放 / 手势 / 预加载 / 进度恢复），与本地漫画阅读器共用
const reader = useReaderPage({
  saveProgress: async (page) => {
    if (recommendationId.value) await recommendationStore.saveProgress(recommendationId.value, page)
  },
  pageUrl: (page) => images.value[page - 1] || '',
  canLoadPage: (page) => cachedPageSet.value.size === 0 || cachedPageSet.value.has(page),
  loadImages: (...args) => loadImages(...args),
  markRead: async () => Boolean(recommendationId.value && await recommendationStore.setReadingStatus(recommendationId.value, 'read')),
  canFinish: () => !activeDownloadInProgress.value && totalPage.value >= declaredTotalPage.value,
  bookmarkId: () => recommendationId.value,
  onDispose: () => clearCacheStatusPolling(),
  fetchLatest: async () => (await recommendationApi.getDetail(recommendationId.value))?.data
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
  jumpToPage,
  clearMobileSingleTapTimer,
  resetRestoreRetryCount,
  resetScrollDirectionTracking,
  getRestoreSessionToken
} = reader

const recommendationStore = useRecommendationStore()
// 桌面版阅读器顶栏显示的标题和目录（拿不到不影响阅读）
const readerMeta = reactive({ title: '', chapters: [] })
async function loadReaderMeta() {
  try {
    const response = await recommendationApi.getDetail(recommendationId.value)
    const data = response?.data || {}
    readerMeta.title = data.title || data.name || ''
    readerMeta.chapters = Array.isArray(data.chapters) ? data.chapters : []
  } catch (_) {}
}

const downloadProgress = ref('')

const isCached = ref(false)

const declaredTotalPage = ref(0)

const cachedPageSet = ref(new Set())

const activeDownloadInProgress = ref(false)

const deferredRestorePage = ref(null)

// 后端按缓存页码返回的宽高（下标 = 缓存页码 - 1）与当前显示的缓存页码列表
let rawCachedPageDims = []

let cachedPageNumbers = []

let cacheStatusPollTimer = null

// 离开阅读器时网址先变，收尾（存最后一页、阅读时长）还要用这一本的 ID
const recommendationId = computed((last) => (route.name === 'RecommendationReader' ? route.params.id : last))

const normalizePageCount = (value) => {
  const numeric = Number(value)
  if (!Number.isFinite(numeric)) return 0
  return Math.abs(Math.trunc(numeric))
}

const normalizePageList = (value, fallbackTotal = 0) => {
  if (Array.isArray(value)) {
    const normalized = value
      .map((page) => normalizePageCount(page))
      .filter((page) => page > 0)
    return [...new Set(normalized)].sort((a, b) => a - b)
  }

  const total = normalizePageCount(value) || normalizePageCount(fallbackTotal)
  if (total <= 0) return []
  return Array.from({ length: total }, (_, index) => index + 1)
}

const clearCacheStatusPolling = () => {
  if (cacheStatusPollTimer) {
    clearInterval(cacheStatusPollTimer)
    cacheStatusPollTimer = null
  }
}

const updateDownloadProgressText = (cachedCount, totalCount, running = false) => {
  if (!running) {
    downloadProgress.value = ''
    return
  }

  const safeCached = Math.max(0, Number(cachedCount) || 0)
  const safeTotal = Math.max(safeCached, Number(totalCount) || 0)
  if (safeTotal > 0) {
    downloadProgress.value = `正在下载漫画到缓存… 已缓存 ${safeCached}/${safeTotal} 页`
  } else {
    downloadProgress.value = '正在下载漫画到缓存…'
  }
}

const applyCachedPages = (cachedPages) => {
  const normalized = normalizePageList(cachedPages, declaredTotalPage.value)
  cachedPageSet.value = new Set(normalized)
  cachedPageNumbers = normalized
  rebuildPageDims()

  if (!recommendationId.value) {
    images.value = []
    totalPage.value = 0
    return
  }

  images.value = normalized.map((pageNum) =>
    recommendationApi.getCachedImageUrl(recommendationId.value, pageNum)
  )
  totalPage.value = images.value.length

  if (totalPage.value > 0) {
    const current = clampPage(currentPage.value, totalPage.value)
    currentPage.value = current
    sliderPage.value = current
  }

  if (!activeDownloadInProgress.value && !loading.value) {
    downloadProgress.value = ''
  }
}

const tryApplyDeferredRestorePage = async () => {
  if (deferredRestorePage.value == null || totalPage.value <= 0) return
  if (totalPage.value < deferredRestorePage.value) return

  const target = clampPage(deferredRestorePage.value, totalPage.value)
  deferredRestorePage.value = null
  await jumpToPage(target, false)
}

const refreshCacheStatus = async () => {
  if (!recommendationId.value) {
    return { isCached: false, cachedPages: [] }
  }

  try {
    const cacheStatus = await recommendationApi.getCacheStatus(recommendationId.value)
    if (cacheStatus.code !== 200) {
      return { isCached: false, cachedPages: [] }
    }

    const rawPages = cacheStatus.data?.cached_pages || []
    const cachedPages = normalizePageList(rawPages, declaredTotalPage.value)
    applyCachedPages(cachedPages)

    return {
      isCached: Boolean(cacheStatus.data?.is_cached) || cachedPages.length > 0,
      cachedPages
    }
  } catch (error) {
    return { isCached: false, cachedPages: [] }
  }
}

const waitForFirstCachedPage = async (timeoutMs = 30000) => {
  const startedAt = Date.now()

  while (Date.now() - startedAt < timeoutMs) {
    const status = await refreshCacheStatus()
    if (status.cachedPages.length > 0) {
      return status.cachedPages
    }
    if (!activeDownloadInProgress.value) {
      break
    }
    await new Promise((resolve) => setTimeout(resolve, 220))
  }

  return []
}

const startCacheDownloadToCompletion = () => {
  activeDownloadInProgress.value = true
  updateDownloadProgressText(
    cachedPageSet.value.size,
    declaredTotalPage.value || cachedPageSet.value.size,
    true
  )
  clearCacheStatusPolling()
  cacheStatusPollTimer = setInterval(() => {
    void refreshCacheStatus().then((status) => {
      isCached.value = status.isCached
      updateDownloadProgressText(
        status.cachedPages.length,
        declaredTotalPage.value || status.cachedPages.length,
        activeDownloadInProgress.value
      )
      if (!loading.value && totalPage.value > 0) {
        preloadImages(clampPage(currentPage.value, totalPage.value))
        void tryApplyDeferredRestorePage()
      }
    })
  }, 650)

  const downloadPromise = recommendationApi.downloadToCache(recommendationId.value)
  void downloadPromise
    .then(async (result) => {
      if (result.code !== 200) {
        throw new Error(result.msg || '下载到缓存失败')
      }
      const fallbackTotal = normalizePageCount(result.data?.total_pages || declaredTotalPage.value)
      declaredTotalPage.value = Math.max(declaredTotalPage.value, fallbackTotal)
      activeDownloadInProgress.value = false
      const latestStatus = await refreshCacheStatus()
      isCached.value = latestStatus.isCached
      updateDownloadProgressText(
        latestStatus.cachedPages.length,
        declaredTotalPage.value || latestStatus.cachedPages.length,
        false
      )
      clearCacheStatusPolling()
      if (!loading.value && totalPage.value > 0) {
        preloadImages(clampPage(currentPage.value, totalPage.value))
        await tryApplyDeferredRestorePage()
      }
    })
    .catch(async (downloadError) => {
      activeDownloadInProgress.value = false
      clearCacheStatusPolling()
      const latestStatus = await refreshCacheStatus()
      isCached.value = latestStatus.isCached

      if (latestStatus.cachedPages.length === 0 && loading.value) {
        error.value = true
        loading.value = false
        downloadProgress.value = ''
      } else if (!loading.value && latestStatus.cachedPages.length > 0) {
        downloadProgress.value = '下载失败，已显示已缓存页面'
        setTimeout(() => {
          if (!activeDownloadInProgress.value) {
            downloadProgress.value = ''
          }
        }, 2400)
      }
      console.error('下载漫画到缓存失败:', downloadError)
    })

  return downloadPromise
}

const rebuildPageDims = () => {
  pageDims.value = rawCachedPageDims.length
    ? cachedPageNumbers.map((pageNum) => rawCachedPageDims[pageNum - 1] || null)
    : []
}

const fetchCachedPageDims = async (id) => {
  try {
    const response = await recommendationApi.getCachedPageDims(id)
    return Array.isArray(response?.data?.dims) ? response.data.dims : []
  } catch (_error) {
    return []
  }
}

const applyRawCachedPageDims = (rawDims) => {
  rawCachedPageDims = normalizePageDims(rawDims)
  rebuildPageDims()
  return pageDims.value.some(Boolean)
}

// 拉取宽高（带超时）；超时后到达的结果仍会应用并重新尝试恢复进度
const loadCachedPageDims = async (restoreSession) => {
  const dimsId = recommendationId.value
  if (!dimsId) return false
  const dimsPromise = fetchCachedPageDims(dimsId)
  const ready = applyRawCachedPageDims(await withTimeout(dimsPromise, PAGE_DIMS_WAIT_MS, null))
  if (!ready) {
    void dimsPromise.then((lateDims) => {
      if (restoreSession !== getRestoreSessionToken() || recommendationId.value !== dimsId) return
      if (applyRawCachedPageDims(lateDims) && pendingRestorePage.value != null) {
        void tryRestorePendingPage(restoreSession)
      }
    })
  }
  return ready
}

const bootstrapReaderAtPage = async (initialPage, restoreSession = getRestoreSessionToken()) => {
  const safeInitial = clampPage(initialPage, totalPage.value)
  currentPage.value = safeInitial
  sliderPage.value = safeInitial
  lastCommittedPage.value = safeInitial
  lastSavedPage.value = safeInitial
  pendingRestorePage.value = safeInitial
  resetRestoreRetryCount()
  clearRestoreRetry()
  // 有宽高时所有页面立即拥有正确尺寸，恢复进度一次即可定位，无需长时间的启动锁
  const dimsReady = await loadCachedPageDims(restoreSession)
  if (restoreSession !== getRestoreSessionToken()) return
  startRestoreBootstrap(dimsReady ? 600 : 2200)
  preloadImages(safeInitial)
  await nextTick()
  await nextAnimationFrame()
  void tryRestorePendingPage(restoreSession)
}

const loadImages = async () => {
  void loadReaderMeta()
  loading.value = true
  error.value = false
  clearMobileSingleTapTimer()
  touchTapLastTime.value = 0
  touchTapSuppressImageClickUntil.value = 0
  downloadProgress.value = ''
  resetZoomState()
  clearProgrammaticScrollAnimation()
  singlePageSwipeActive.value = false
  singlePageSwipeStartAt.value = 0
  invalidateScrollObservation()
  resetScrollDirectionTracking()
  pendingRestorePage.value = null
  deferredRestorePage.value = null
  isRestoreBootstrap.value = false
  resetRestoreRetryCount()
  clearRestoreRetry()
  clearRestoreBootstrap()
  const restoreSession = nextRestoreSessionToken()
  clearCacheStatusPolling()
  activeDownloadInProgress.value = false
  isCached.value = false
  declaredTotalPage.value = 0
  cachedPageSet.value = new Set()
  images.value = []
  totalPage.value = 0
  loadedPages.value = new Set()
  loadingPages.value = new Set()
  loadQueue.value = []
  renderedPages.value = new Set()
  rawCachedPageDims = []
  cachedPageNumbers = []
  pageDims.value = []
  visiblePageTracker.disconnect()

  try {
    const recommendation = await recommendationStore.fetchRecommendationDetail(recommendationId.value, true)
      || await recommendationStore.fetchRecommendationDetail(recommendationId.value)
    readingStatus.value = recommendation ? comicReadingStatus(recommendation) : ''
    const routePage = Number(route.query.page)
    const desiredPage =
      Number.isFinite(routePage) && routePage > 0
        ? routePage
        : recommendation?.current_page || 1
    declaredTotalPage.value = normalizePageCount(recommendation?.total_page || 0)

    const initialStatus = await refreshCacheStatus()
    isCached.value = initialStatus.isCached

    if (initialStatus.cachedPages.length > 0) {
      const hasPartialCache =
        declaredTotalPage.value > 0 && initialStatus.cachedPages.length < declaredTotalPage.value
      let initialPage = clampPage(desiredPage, totalPage.value)
      if (desiredPage > totalPage.value) {
        deferredRestorePage.value = desiredPage
        initialPage = totalPage.value
      }
      await bootstrapReaderAtPage(initialPage, restoreSession)
      loading.value = false
      downloadProgress.value = hasPartialCache
        ? `缓存不完整：已缓存 ${initialStatus.cachedPages.length}/${declaredTotalPage.value} 页，可在详情页点击检查更新补齐`
        : ''
      void tryApplyDeferredRestorePage()
      return
    }

    startCacheDownloadToCompletion()

    const firstCachedPages = await waitForFirstCachedPage(45000)
    if (firstCachedPages.length === 0) {
      throw new Error('empty cache pages')
    }

    let initialPage = clampPage(desiredPage, totalPage.value)
    if (desiredPage > totalPage.value) {
      deferredRestorePage.value = desiredPage
      initialPage = totalPage.value
    }

    await bootstrapReaderAtPage(initialPage, restoreSession)
    loading.value = false
    updateDownloadProgressText(totalPage.value, declaredTotalPage.value || totalPage.value, true)
    void tryApplyDeferredRestorePage()
  } catch (err) {
    error.value = true
    clearCacheStatusPolling()
    activeDownloadInProgress.value = false
    downloadProgress.value = ''
    console.error('加载图片失败:', err)
    loading.value = false
  }
}

</script>

