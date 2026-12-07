<template>
  <div class="comic-reader" :class="[readerClass, { 'reader-fullscreen': !isMobile }]" :style="readerStyle" ref="readerRoot">
    <van-nav-bar 
      class="reader-nav"
      v-show="showMenu"
      title="" 
      left-text="返回" 
      left-arrow 
      @click-left="$router.back()"
      :style="{ background: 'transparent' }"
    >
      <template #right>
        <span class="mode-switch" :title="isSinglePageBrowsing ? '当前单页浏览，点击切换为多页' : '当前多页浏览，点击切换为单页'" @click="toggleSinglePageBrowsing">
          {{ isSinglePageBrowsing ? '单页' : '多页' }}
        </span>
      </template>
    </van-nav-bar>
    
    <div v-if="loading" class="loading">
      <van-loading type="spinner" color="#fff" />
    </div>
    
    <div v-else-if="error" class="error">
      <van-empty description="加载失败" />
      <van-button type="primary" @click="loadImages">重试</van-button>
    </div>
    
    <div v-else class="reader-content" ref="readerContent" @click.self="toggleMenuVisibility">
      <!-- 左右翻页模式 -->
      <div 
        v-if="pageMode === 'left_right'" 
        class="left-right-mode" 
        :class="{ 'single-page-mode': isSinglePageBrowsing }"
        ref="leftRightContainer"
        :style="getContainerStyle"
        @scroll="handleScroll"
        @wheel="handleWheel"
        @touchstart="handleReaderTouchStart"
        @touchmove="handleReaderTouchMove"
        @touchend="handleReaderTouchEnd"
        @touchcancel="handleReaderTouchEnd"
        @click="handleImageClick"
      >
        <div class="page-track page-track-horizontal" :style="getContentStyle">
          <div 
            v-for="(pageNum, index) in displayedPageNumbers" 
            :key="`lr-${pageNum}-${index}`"
            class="page"
            :data-display-index="index"
          >
            <img 
              :src="getImageSrc(pageNum) || undefined" 
              class="comic-image"
              :class="{ 'is-placeholder': isPagePlaceholder(pageNum) }"
              :style="getPagePlaceholderStyle(pageNum)"
              decoding="async"
              :loading="getImageLoading(pageNum)"
              draggable="false"
              @load="handlePageImageLoad(pageNum)"
              @mousedown="startDrag($event, index)"
            />
          </div>
        </div>
      </div>
      
      <!-- 上下翻页模式 -->
      <div 
        v-else 
        class="up-down-mode" 
        :class="{ 'single-page-mode': isSinglePageBrowsing }"
        ref="upDownContainer" 
        :style="getContainerStyle"
        @scroll="handleScroll"
        @wheel="handleWheel"
        @touchstart="handleReaderTouchStart"
        @touchmove="handleReaderTouchMove"
        @touchend="handleReaderTouchEnd"
        @touchcancel="handleReaderTouchEnd"
        @click="handleImageClick"
      >
        <div class="page-track page-track-vertical" :style="getContentStyle">
          <div 
            v-for="(pageNum, index) in displayedPageNumbers" 
            :key="`ud-${pageNum}-${index}`" 
            class="up-down-page"
            :data-display-index="index"
          >
            <img 
              :src="getImageSrc(pageNum) || undefined" 
              class="comic-image"
              :class="{ 'is-placeholder': isPagePlaceholder(pageNum) }"
              :style="getPagePlaceholderStyle(pageNum)"
              decoding="async"
              :loading="getImageLoading(pageNum)"
              draggable="false"
              @load="handlePageImageLoad(pageNum)"
              @mousedown="startDrag($event, index)"
            />
          </div>
        </div>
      </div>
      
      <!-- 缩放覆盖层 -->
      <div 
        v-if="supportsTouch && isZoomMode" 
        class="zoom-overlay"
        @wheel="handleZoomWheel"
        @mousedown="startZoomDrag"
        @touchstart="startZoomTouch"
        @touchmove="handleZoomTouchMove"
        @touchend="endZoomTouch"
      >
        <img 
          :src="currentZoomImage" 
          class="zoom-image"
          :style="{ 
            transform: `translate(${panX}px, ${panY}px) scale(${zoomLevel})`,
            cursor: zoomLevel > 1 ? 'grab' : 'default'
          }"
          draggable="false"
        />
        <div class="zoom-close" @click="exitZoomMode">
          <van-icon name="cross" size="24" />
        </div>
        <div class="zoom-info">
          {{ Math.round(zoomLevel * 100) }}%
        </div>
      </div>
      
      <!-- 电脑端缩放提示 -->
      <div v-if="!isMobile && zoomLevel > 1" class="desktop-zoom-info">
        {{ Math.round(zoomLevel * 100) }}% | Ctrl+滚轮缩放 | 双击重置
      </div>
    </div>
    
    <!-- 底部控制栏 -->
    <div v-if="showMenu" class="control-bar">
      <div class="progress-section">
        <span class="page-indicator">{{ Math.round(currentPage) }} / {{ totalPage }}</span>
        <div class="progress-slider-container">
          <input 
            type="range" 
            min="1" 
            :max="totalPage" 
            v-model="sliderPage"
            @input="handleSliderChange"
            class="progress-slider"
          />
        </div>
        <div class="progress-bar">
          <div class="progress-fill" :style="{ width: (currentPage / totalPage) * 100 + '%' }"></div>
        </div>
      </div>
      <div class="actions">
        <van-button size="small" @click="togglePageMode" class="mode-btn">
          {{ pageMode === 'left_right' ? '左右' : '上下' }}
        </van-button>
        <van-button size="small" @click="prevPage">上一页</van-button>
        <van-button size="small" @click="nextPage">下一页</van-button>
        <van-button v-if="canFullscreen" size="small" @click="toggleFullscreen">全屏</van-button>
        <van-button size="small" @click="openPanel('thumbs')">缩略图</van-button>
        <van-button size="small" @click="toggleAuto">{{ autoPlaying ? '停止自动' : '自动' }}</van-button>
        <van-button size="small" @click="openPanel('settings')">设置</van-button>
      </div>
    </div>

    <ReaderExtras
      v-model:panel="panel"
      :menu-visible="showMenu"
      :auto-playing="autoPlaying"
      :page="Math.round(currentPage)"
      :total="totalPage"
      :images="images"
      @jump="(page) => jumpToPage(page, false, { reason: 'thumbs' })"
    />
  </div>
</template>

<script setup>
import { ref, computed, nextTick, onMounted, onBeforeUnmount } from 'vue'
import { useComicStore } from '@/stores'
import { comicApi } from '@/api'
import { buildImageUrl } from '@/api/image'
import {
  calculateLoadSequence,
  clampPage,
  getAdaptiveMaxConcurrent,
  isLikelyLanHost,
  nextAnimationFrame,
  normalizePageDims,
  withTimeout
} from '@/composables/readerShared'
import { getVisibilityState, getWindow } from '@/runtime/browser'
import { supportsFullscreen } from '@/runtime/browser'
import ReaderExtras from '@/components/reader/ReaderExtras.vue'
import { useReaderEngine } from '@/composables/useReaderEngine'

const canFullscreen = supportsFullscreen()

// 阅读引擎（翻页 / 缩放 / 手势 / 预加载 / 进度恢复），与预览库阅读器共用
const {
  route,
  images,
  currentPage,
  totalPage,
  loading,
  error,
  showMenu,
  pageMode,
  readerStyle,
  readerClass,
  panel,
  openPanel,
  autoPlaying,
  toggleAuto,
  readerRoot,
  leftRightContainer,
  upDownContainer,
  readerContent,
  sliderPage,
  loadedPages,
  loadingPages,
  loadQueue,
  pageDims,
  PAGE_DIMS_WAIT_MS,
  visiblePageTracker,
  renderedPages,
  zoomLevel,
  panX,
  panY,
  isZoomMode,
  touchTapLastTime,
  touchTapSuppressImageClickUntil,
  isMobile,
  supportsTouch,
  isSinglePageBrowsing,
  lastCommittedPage,
  lastSavedPage,
  pendingRestorePage,
  isRestoreBootstrap,
  singlePageSwipeActive,
  singlePageSwipeStartAt,
  currentZoomImage,
  displayedPageNumbers,
  getContainerStyle,
  getContentStyle,
  resetZoomState,
  clearProgrammaticScrollAnimation,
  invalidateScrollObservation,
  nextRestoreSessionToken,
  scheduleProgressSave,
  writeDisplayedPage,
  queueProcessNextTick,
  preloadImages,
  getPagePlaceholderStyle,
  isPagePlaceholder,
  getImageLoading,
  clearRestoreRetry,
  clearRestoreBootstrap,
  startRestoreBootstrap,
  tryRestorePendingPage,
  handlePageImageLoad,
  jumpToPage,
  prevPage,
  nextPage,
  handleSliderChange,
  handleScroll,
  clearMobileSingleTapTimer,
  handleImageClick,
  toggleMenuVisibility,
  togglePageMode,
  toggleSinglePageBrowsing,
  exitZoomMode,
  handleWheel,
  handleReaderTouchStart,
  handleReaderTouchMove,
  handleReaderTouchEnd,
  startDrag,
  startZoomDrag,
  toggleFullscreen,
  startZoomTouch,
  handleZoomTouchMove,
  endZoomTouch,
  handleZoomWheel,
  resetRestoreRetryCount,
  resetScrollDirectionTracking,
  getRestoreSessionToken,
  cancelProgressSaveTimer
} = useReaderEngine({
  flushProgressSave: (...args) => flushProgressSave(...args),
  commitReadingPage: (...args) => commitReadingPage(...args),
  processLoadQueue: (...args) => processLoadQueue(...args),
  rebuildLoadQueue: (...args) => rebuildLoadQueue(...args),
  loadImages: (...args) => loadImages(...args),
  flushProgressBeforeLeave: (...args) => flushProgressBeforeLeave(...args),
  handleVisibilityChange: (...args) => handleVisibilityChange(...args)
})

const comicStore = useComicStore()

const isThirdPartyMode = computed(() => route.query.mode === 'third_party')

const platform = computed(() => route.query.platform)

const comicId = computed(() => route.params.id)

const flushProgressSave = async (page) => {
  if (!comicId.value || totalPage.value <= 0) return
  const safePage = clampPage(page, totalPage.value)
  if (safePage === lastSavedPage.value) return

  try {
    await comicStore.saveProgress(comicId.value, safePage)
    lastSavedPage.value = safePage
  } catch (err) {
    console.error('保存进度失败:', err)
  }
}

const commitReadingPage = (page, immediateProgress = false) => {
  const safePage = writeDisplayedPage(page)

  if (safePage !== lastCommittedPage.value) {
    lastCommittedPage.value = safePage
    if (!isThirdPartyMode.value) {
      preloadImages(safePage)
    }
  }

  if (!isThirdPartyMode.value) {
    scheduleProgressSave(safePage, immediateProgress)
  }
  return safePage
}

const rebuildLoadQueue = (centerPage) => {
  if (totalPage.value <= 0) {
    loadQueue.value = []
    return
  }

  const focusPage =
    pendingRestorePage.value != null
      ? clampPage(pendingRestorePage.value, totalPage.value)
      : clampPage(centerPage, totalPage.value)
  const baseSequence = calculateLoadSequence(focusPage, totalPage.value)
  const sequence = isRestoreBootstrap.value
    ? baseSequence.filter((pageNum) => {
        const minPage = Math.max(1, focusPage - 1)
        const maxPage = Math.min(totalPage.value, focusPage + 24)
        return pageNum >= minPage && pageNum <= maxPage
      })
    : baseSequence

  const nextQueue = []
  for (const pageNum of sequence) {
    if (loadedPages.value.has(pageNum) || loadingPages.value.has(pageNum)) {
      continue
    }
    nextQueue.push(pageNum)
  }
  loadQueue.value = nextQueue
}

const processLoadQueue = () => {
  const adaptiveMaxConcurrent = getAdaptiveMaxConcurrent({
    isMobileViewport: isMobile.value,
    lanHost: isLikelyLanHost()
  })
  const maxConcurrent = isRestoreBootstrap.value
    ? Math.max(2, Math.min(adaptiveMaxConcurrent, 4))
    : pendingRestorePage.value != null
      ? Math.max(3, Math.min(adaptiveMaxConcurrent, 6))
      : adaptiveMaxConcurrent

  while (loadQueue.value.length > 0 && loadingPages.value.size < maxConcurrent) {
    const pageNum = loadQueue.value.shift()
    if (loadedPages.value.has(pageNum) || loadingPages.value.has(pageNum)) {
      continue
    }

    loadingPages.value.add(pageNum)

    const img = new Image()
    const imageUrl = buildImageUrl(comicId.value, pageNum)

    img.onload = () => {
      const markLoaded = () => {
        loadedPages.value.add(pageNum)
        loadingPages.value.delete(pageNum)
        queueProcessNextTick()
      }
      // 预加载时顺便解码，翻到这一页时就不用在主线程上临时解码大图（翻页卡顿的来源之一）
      if (typeof img.decode === 'function') {
        img.decode().then(markLoaded, markLoaded)
      } else {
        markLoaded()
      }
    }

    img.onerror = () => {
      loadingPages.value.delete(pageNum)
      queueProcessNextTick()
    }

    img.src = imageUrl
  }
}

const getImageSrc = (pageNum) => {
  const safePage = clampPage(pageNum, totalPage.value)
  // 第三方模式：图片 URL 已全部可用，直接返回
  if (isThirdPartyMode.value) {
    return images.value[safePage - 1] || ''
  }
  if (!loadedPages.value.has(safePage)) {
    return ''
  }
  return images.value[safePage - 1] || ''
}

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
      const comic = await comicStore.fetchComicDetail(comicId.value)
      const imageData = await fetchImagesWithSoftRefPasswordFallback()

      if (!imageData || imageData.length === 0) {
        throw new Error('empty images')
      }

      images.value = imageData.map((_, index) => buildImageUrl(comicId.value, index + 1))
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

const flushProgressBeforeLeave = () => {
  if (isThirdPartyMode.value) return
  cancelProgressSaveTimer()
  if (totalPage.value > 0) {
    void flushProgressSave(clampPage(currentPage.value, totalPage.value))
  }
}

const handleVisibilityChange = () => {
  if (isThirdPartyMode.value) return
  if (getVisibilityState() === 'hidden') {
    flushProgressBeforeLeave()
    flushReadTime()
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

<style scoped src="@/styles/comic-reader.css"></style>


