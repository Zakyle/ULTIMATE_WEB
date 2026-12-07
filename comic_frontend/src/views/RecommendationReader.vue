<template>
  <div class="comic-reader" :class="readerClass" :style="readerStyle" ref="readerRoot">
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
      <div v-if="downloadProgress" class="download-progress">
        {{ downloadProgress }}
      </div>
    </div>
    
    <div v-else-if="error" class="error">
      <van-empty description="加载失败" />
      <van-button type="primary" @click="loadImages">重试</van-button>
    </div>
    
    <div v-else class="reader-content" ref="readerContent" @click.self="toggleMenuVisibility">
      <div v-if="downloadProgress" class="download-progress download-progress-inline">
        {{ downloadProgress }}
      </div>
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
import { ref, computed, nextTick } from 'vue'
import { useRecommendationStore } from '@/stores'
import { recommendationApi } from '@/api/recommendation'
import {
  calculateLoadSequence,
  clampPage,
  getAdaptiveMaxConcurrent,
  isLikelyLanHost,
  nextAnimationFrame,
  normalizePageDims,
  withTimeout
} from '@/composables/readerShared'
import { getVisibilityState } from '@/runtime/browser'
import { supportsFullscreen } from '@/runtime/browser'
import ReaderExtras from '@/components/reader/ReaderExtras.vue'
import { useReaderEngine } from '@/composables/useReaderEngine'

const canFullscreen = supportsFullscreen()

// 阅读引擎（翻页 / 缩放 / 手势 / 预加载 / 进度恢复），与本地漫画阅读器共用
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
  handleVisibilityChange: (...args) => handleVisibilityChange(...args),
  onDispose: () => clearCacheStatusPolling()
})

const recommendationStore = useRecommendationStore()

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

const recommendationId = computed(() => route.params.id)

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
    downloadProgress.value = `正在下载漫画到缓存... 已缓存 ${safeCached}/${safeTotal} 页`
  } else {
    downloadProgress.value = '正在下载漫画到缓存...'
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

const flushProgressSave = async (page) => {
  if (!recommendationId.value || totalPage.value <= 0) return
  const safePage = clampPage(page, totalPage.value)
  if (safePage === lastSavedPage.value) return

  try {
    await recommendationStore.saveProgress(recommendationId.value, safePage)
    lastSavedPage.value = safePage
  } catch (err) {
    console.error('保存进度失败:', err)
  }
}

const commitReadingPage = (page, immediateProgress = false) => {
  const safePage = writeDisplayedPage(page)

  if (safePage !== lastCommittedPage.value) {
    lastCommittedPage.value = safePage
    preloadImages(safePage)
  }

  scheduleProgressSave(safePage, immediateProgress)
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
    if (cachedPageSet.value.size > 0 && !cachedPageSet.value.has(pageNum)) {
      continue
    }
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
    const imageUrl = images.value[pageNum - 1] || ''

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
  if (!loadedPages.value.has(safePage)) {
    return ''
  }
  return images.value[safePage - 1] || ''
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
    const recommendation = await recommendationStore.fetchRecommendationDetail(recommendationId.value)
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

const flushProgressBeforeLeave = () => {
  cancelProgressSaveTimer()
  if (totalPage.value > 0) {
    void flushProgressSave(clampPage(currentPage.value, totalPage.value))
  }
}

const handleVisibilityChange = () => {
  if (getVisibilityState() === 'hidden') {
    flushProgressBeforeLeave()
  }
}
</script>

<style scoped src="@/styles/comic-reader.css"></style>

<style scoped>
/* 预览库阅读器专有：缓存下载进度提示 */
.loading,
.error {
  color: #fff;
}

.download-progress {
  margin-top: 16px;
  font-size: 14px;
  color: #999;
}

.download-progress-inline {
  position: absolute;
  top: 10px;
  left: 50%;
  transform: translateX(-50%);
  margin-top: 0;
  z-index: 1000;
  padding: 6px 12px;
  border-radius: 12px;
  color: #fff;
  background: rgba(0, 0, 0, 0.65);
}

.comic-reader.reader-fullscreen {
  position: fixed;
  inset: 0;
  z-index: 900;
}
</style>



