/**
 * 漫画阅读器引擎：翻页模式、缩放/拖拽/手势、懒加载队列、进度恢复与保存调度。
 *
 * 本地漫画阅读器（ComicReader）与预览库阅读器（RecommendationReader）共用。
 * 页面只负责「数据从哪来」，通过 hooks 注入：
 * - loadImages():                  加载页面列表并初始化恢复位置
 * - commitReadingPage(page, now):  确认当前阅读页（预加载 / 安排进度保存）
 * - flushProgressSave(page):       立即保存进度
 * - rebuildLoadQueue(center) / processLoadQueue(): 图片预加载队列
 * - flushProgressBeforeLeave() / handleVisibilityChange(): 离开页面时落盘
 * - onDispose():                   可选，卸载时的额外清理
 */
import { useRoute } from 'vue-router'
import { useConfigStore } from '@/stores'
import {
  computed,
  nextTick,
  onMounted,
  onUnmounted,
  ref,
  shallowRef,
  watch
} from 'vue'
import {
  buildPagePlaceholderStyle,
  clampPage,
  createVisiblePageTracker,
  nextAnimationFrame,
  updateViewportHeightCssVar,
  withTimeout
} from '@/composables/readerShared'
import {
  addDocumentListener,
  addWindowListener,
  cancelFrame,
  exitFullscreen,
  getDocument,
  getDocumentElement,
  getFullscreenElement,
  getNavigator,
  getScrollX,
  getScrollY,
  getViewportHeight,
  getViewportWidth,
  getWindow,
  isOntouchstartSupported,
  matchMediaQuery,
  removeDocumentListener,
  removeWindowListener,
  requestFullscreen,
  requestNextFrame
} from '@/runtime/browser'

import {
  getSavedReaderMode,
  readerClasses,
  readerPrefs,
  readerStyleVars,
  resolveTapZone,
  saveReaderMode
} from '@/composables/readerPrefs'
import { useReaderExtras } from '@/composables/useReaderExtras'

export function useReaderEngine(hooks) {
  const flushProgressSave = (...args) => hooks.flushProgressSave(...args)
  const commitReadingPage = (...args) => hooks.commitReadingPage(...args)
  const processLoadQueue = (...args) => hooks.processLoadQueue(...args)
  const rebuildLoadQueue = (...args) => hooks.rebuildLoadQueue(...args)
  const loadImages = (...args) => hooks.loadImages(...args)
  const flushProgressBeforeLeave = (...args) => hooks.flushProgressBeforeLeave(...args)
  const handleVisibilityChange = (...args) => hooks.handleVisibilityChange(...args)

  const route = useRoute()

  const configStore = useConfigStore()

  const resolvePageMode = (mode) => (mode === 'left_right' || mode === 'up_down' ? mode : 'up_down')

  const images = ref([])

  const currentPage = ref(1)

  const totalPage = ref(0)

  const loading = ref(true)

  const error = ref(false)

  const showMenu = ref(false)

  const pageMode = ref(resolvePageMode(getSavedReaderMode(route.params.id) || configStore.defaultPageMode))

  const readerStyle = computed(() => readerStyleVars(readerPrefs))

  const readerClass = computed(() => readerClasses(readerPrefs))

  const readerRoot = ref(null)

  const leftRightContainer = ref(null)

  const upDownContainer = ref(null)

  const readerContent = ref(null)

  const sliderPage = ref(1)

  const loadedPages = ref(new Set())

  const loadingPages = ref(new Set())

  const loadQueue = ref([])

  // 每页宽高（下标 = 页码 - 1），用于图片加载前预留占位；为空表示未知，退回原有逻辑
  const pageDims = shallowRef([])

  const PAGE_DIMS_WAIT_MS = 1500

  const visiblePageTracker = createVisiblePageTracker()

  // 已真正渲染完成的 <img>（按"模式:方向:页码"记录）；懒加载的离屏图片即使有 src 也可能尚未加载，
  // 在其 load 事件之前继续使用占位尺寸
  const renderedPages = ref(new Set())

  const zoomLevel = ref(1)

  const panX = ref(0)

  const panY = ref(0)

  const isZoomMode = ref(false)

  const isZoomDragging = ref(false)

  const zoomDragStartX = ref(0)

  const zoomDragStartY = ref(0)

  const zoomDragStartPanX = ref(0)

  const zoomDragStartPanY = ref(0)

  const lastTouchDistance = ref(0)

  const touchPanActive = ref(false)

  const touchPanStartX = ref(0)

  const touchPanStartY = ref(0)

  const touchPanStartPanX = ref(0)

  const touchPanStartPanY = ref(0)

  const touchPanLastX = ref(0)

  const touchPanLastY = ref(0)

  const touchPanLastTime = ref(0)

  const touchPanVelocityX = ref(0)

  const touchPanVelocityY = ref(0)

  const touchPinchLastDistance = ref(0)

  const touchPinchLastCenterX = ref(0)

  const touchPinchLastCenterY = ref(0)

  const touchTapStartX = ref(0)

  const touchTapStartY = ref(0)

  const touchTapStartTime = ref(0)

  const touchTapLastX = ref(0)

  const touchTapLastY = ref(0)

  const touchTapLastTime = ref(0)

  const touchTapSuppressImageClickUntil = ref(0)

  const isDragging = ref(false)

  const dragStartX = ref(0)

  const dragStartY = ref(0)

  const dragStartScrollX = ref(0)

  const dragStartScrollY = ref(0)

  const detectMobileDevice = () => {
    if (!getWindow() || !getNavigator()) return false
    const ua = getNavigator()?.userAgent || ''
    const mobileUa = /Android|iPhone|iPad|iPod|Mobile|HarmonyOS/i.test(ua)
    // iPadOS 的 Safari 默认伪装成 Mac，只能靠多点触控识别
    const iPadOs = /Macintosh/i.test(ua) && (getNavigator()?.maxTouchPoints || 0) > 1
    if (iPadOs) return true
    const coarsePointer =
      matchMediaQuery('(pointer: coarse)')
    const narrowViewport = getViewportWidth() <= 1024
    return mobileUa || (coarsePointer && narrowViewport)
  }

  const detectTouchSupport = () => {
    if (!getWindow() || !getNavigator()) return false
    return (getNavigator()?.maxTouchPoints || 0) > 0 || isOntouchstartSupported()
  }

  const isProgrammaticScroll = ref(false)

  const isMobile = ref(detectMobileDevice())

  const supportsTouch = ref(detectTouchSupport())

  const isSinglePageBrowsing = computed(() => Boolean(configStore.singlePageBrowsing))

  // 点按 / 方向键 / 按钮 / 滚轮翻页的效果：none 即时切换（默认），fade 原地淡入，slide 滑动
  const pageTurnEffect = computed(() => configStore.pageTurnEffect || 'none')

  const isLeftRightReadingReversed = computed(() =>
    pageMode.value === 'left_right' && Boolean(configStore.leftRightReadingReversed)
  )

  // ---------- 双页并排：电脑上左右翻页 + 单页浏览、窗口够宽时，一屏放两页
  // 一屏叫一「组」（1 页或 2 页）：封面可单独一组，横向的跨页大图单独一组。
  // 页码按组算：每组的「当前页」取这一组的最后一页，这样读到最后一组时进度就是最后一页。
  const isWideViewport = () => {
    const win = getWindow()
    return Boolean(win) && win.innerWidth >= 900 && win.innerWidth > win.innerHeight
  }
  const viewportWide = ref(isWideViewport())
  const isDoublePage = computed(() =>
    Boolean(readerPrefs.doublePage) &&
    pageMode.value === 'left_right' &&
    isSinglePageBrowsing.value &&
    !isMobile.value &&
    viewportWide.value
  )
  // 后端没给页面尺寸时，用图片加载后的真实宽高补上（只记横竖，避免每张图都触发重新分组）
  const loadedWidePages = ref({})
  const isWidePage = (page) => {
    if (page in loadedWidePages.value) return loadedWidePages.value[page]
    const dims = pageDims.value[page - 1]
    return Boolean(dims && dims.w > dims.h * 1.1)
  }
  const spreads = computed(() => {
    const total = totalPage.value
    if (!isDoublePage.value || total <= 0) return []
    const list = []
    let page = 1
    if (readerPrefs.doublePageCover) {
      list.push([1])
      page = 2
    }
    while (page <= total) {
      if (page === total || isWidePage(page) || isWidePage(page + 1)) {
        list.push([page])
        page += 1
      } else {
        list.push([page, page + 1])
        page += 2
      }
    }
    return list
  })
  const spreadIndexByPage = computed(() => {
    const map = []
    spreads.value.forEach((spread, index) => spread.forEach((page) => { map[page] = index }))
    return map
  })
  const spreadIndexOf = (page) => spreadIndexByPage.value[clampPage(page, totalPage.value)] ?? 0
  const spreadEndPage = (index) => {
    const spread = spreads.value[Math.max(0, Math.min(spreads.value.length - 1, index))]
    return spread ? spread[spread.length - 1] : 1
  }
  /** 当前这一组的页码文字：双页时是「4-5」，否则就是页码 */
  const currentPageLabel = computed(() => {
    const page = clampPage(Math.round(currentPage.value || 1), totalPage.value || 1)
    if (!isDoublePage.value || !spreads.value.length) return String(page)
    const spread = spreads.value[spreadIndexOf(page)] || [page]
    return spread.join('-')
  })

  const lastCommittedPage = ref(1)

  const lastSavedPage = ref(0)

  const pendingRestorePage = ref(null)

  const isRestoreBootstrap = ref(false)

  const singlePageSwipeActive = ref(false)

  const singlePageSwipeStartX = ref(0)

  const singlePageSwipeStartY = ref(0)

  const singlePageSwipeStartAt = ref(0)

  let saveProgressTimer = null

  let scrollIdleTimer = null

  let programmaticScrollTimer = null

  let resizeAlignTimer = null

  let scrollRafId = 0

  let restoreRetryTimer = null

  let restoreRetryCount = 0

  let pageUpdateRafId = 0

  let inertiaRafId = 0

  let programmaticScrollAnimationRafId = 0

  let programmaticScrollAnimationToken = 0

  let restoreBootstrapTimer = null

  let scrollObservationToken = 0

  let restoreSessionToken = 0

  let mobileSingleTapTimer = null

  const SINGLE_PAGE_SWITCH_THRESHOLD = 0.38

  // 120ms 太短，换页像是「跳」过去的；220ms + 缓出曲线更接近原生翻页手感
  const SINGLE_PAGE_ANIMATION_DURATION_MS = 220

  const SINGLE_PAGE_SETTLE_DELAY_MS = 100

  const SINGLE_PAGE_PROGRAMMATIC_GUARD_MS = SINGLE_PAGE_ANIMATION_DURATION_MS + 90

  const DOUBLE_TAP_INTERVAL_MS = 280

  // 单页模式下的滚轮翻页：鼠标滚轮一格翻一页；触控板的一次滑动（含惯性）只翻一页
  const SINGLE_PAGE_WHEEL_NOTCH_PX = 50
  const SINGLE_PAGE_WHEEL_TRACKPAD_THRESHOLD_PX = 36
  const SINGLE_PAGE_WHEEL_GESTURE_IDLE_MS = 180
  let singlePageWheelAccum = 0
  let singlePageWheelGestureConsumed = false
  let singlePageWheelLockedUntil = 0
  let singlePageWheelIdleTimer = null

  const DOUBLE_TAP_MAX_DISTANCE_PX = 36

  const TAP_MAX_DURATION_MS = 260

  const TAP_MAX_MOVE_PX = 18

  const MOBILE_DOUBLE_TAP_ZOOM_LEVEL = 2.2

  let lastObservedScrollPosition = 0

  let lastSinglePageDirection = 0

  const activeContainer = computed(() =>
    pageMode.value === 'left_right' ? leftRightContainer.value : upDownContainer.value
  )

  const currentZoomImage = computed(() => {
    const pageIndex = clampPage(currentPage.value, totalPage.value) - 1
    return images.value[pageIndex] || ''
  })

  const displayedPageNumbers = computed(() => {
    if (totalPage.value <= 0) return []
    if (isLeftRightReadingReversed.value) {
      return Array.from({ length: totalPage.value }, (_, index) => totalPage.value - index)
    }
    return Array.from({ length: totalPage.value }, (_, index) => index + 1)
  })

  // 左右模式里每个 .page 放哪几页（按屏幕上从左到右的顺序）；不是双页时每格一页
  const displayedSlots = computed(() => {
    if (!isDoublePage.value) return displayedPageNumbers.value.map((page) => [page])
    const reversed = isLeftRightReadingReversed.value
    const ordered = reversed ? [...spreads.value].reverse() : spreads.value
    return ordered.map((spread) => (reversed ? [...spread].reverse() : spread))
  })

  const getDisplayIndexFromPage = (page, total = totalPage.value) => {
    if (isDoublePage.value && spreads.value.length) {
      const index = spreadIndexOf(page)
      return isLeftRightReadingReversed.value ? spreads.value.length - 1 - index : index
    }
    if (total <= 0) return 0
    const safePage = clampPage(page, total)
    if (isLeftRightReadingReversed.value) {
      return total - safePage
    }
    return safePage - 1
  }

  const getPageFromDisplayIndex = (index, total = totalPage.value) => {
    if (isDoublePage.value && spreads.value.length) {
      const count = spreads.value.length
      const safeIndex = Math.max(0, Math.min(count - 1, Number(index) || 0))
      return spreadEndPage(isLeftRightReadingReversed.value ? count - 1 - safeIndex : safeIndex)
    }
    if (total <= 0) return 1
    const safeIndex = Math.max(0, Math.min(total - 1, Number(index) || 0))
    if (isLeftRightReadingReversed.value) {
      return clampPage(total - safeIndex, total)
    }
    return clampPage(safeIndex + 1, total)
  }

  const getContainerStyle = computed(() => {
    if (zoomLevel.value <= 1 || isZoomMode.value) {
      return {}
    }

    return {
      touchAction: 'none'
    }
  })

  const getContentStyle = computed(() => {
    if (zoomLevel.value <= 1 || isZoomMode.value) {
      return {}
    }

    return {
      transform: `translate3d(${panX.value}px, ${panY.value}px, 0) scale(${zoomLevel.value})`,
      transformOrigin: 'left top'
    }
  })

  const getTouchDistance = (touch1, touch2) =>
    Math.hypot(touch2.clientX - touch1.clientX, touch2.clientY - touch1.clientY)

  const getTouchCenterPoint = (touch1, touch2, container) => {
    const centerX = (touch1.clientX + touch2.clientX) / 2
    const centerY = (touch1.clientY + touch2.clientY) / 2
    if (!container || typeof container.getBoundingClientRect !== 'function') {
      return { x: centerX, y: centerY }
    }
    const rect = container.getBoundingClientRect()
    const scrollX =
      typeof container.scrollLeft === 'number'
        ? container.scrollLeft
        : Boolean(getWindow())
          ? getScrollX()
          : 0
    const scrollY =
      typeof container.scrollTop === 'number'
        ? container.scrollTop
        : Boolean(getWindow())
          ? getScrollY()
          : 0
    return {
      x: centerX - rect.left + scrollX,
      y: centerY - rect.top + scrollY
    }
  }

  const applyPinchAtPoint = (distance, centerX, centerY) => {
    if (distance <= 0) return
    if (touchPinchLastDistance.value <= 0) {
      touchPinchLastDistance.value = distance
      touchPinchLastCenterX.value = centerX
      touchPinchLastCenterY.value = centerY
      return
    }

    const prevZoom = zoomLevel.value
    if (!Number.isFinite(prevZoom) || prevZoom <= 0) return

    const scaleDelta = distance / touchPinchLastDistance.value
    const nextZoom = Math.max(1, Math.min(5, Number((prevZoom * scaleDelta).toFixed(3))))
    const appliedScale = nextZoom / prevZoom
    const centerDeltaX = centerX - touchPinchLastCenterX.value
    const centerDeltaY = centerY - touchPinchLastCenterY.value

    panX.value = centerX - (centerX - panX.value) * appliedScale + centerDeltaX
    panY.value = centerY - (centerY - panY.value) * appliedScale + centerDeltaY
    applyZoomLevel(nextZoom)

    touchPinchLastDistance.value = distance
    touchPinchLastCenterX.value = centerX
    touchPinchLastCenterY.value = centerY
  }

  const clearPanInertia = () => {
    if (inertiaRafId && Boolean(getWindow())) {
      cancelFrame(inertiaRafId)
    }
    inertiaRafId = 0
  }

  const syncScrollFromZoomState = () => {
    if (zoomLevel.value <= 1 || isZoomMode.value) return

    const container = activeContainer.value
    if (!container) return

    const currentZoom = zoomLevel.value
    if (!Number.isFinite(currentZoom) || currentZoom <= 0) return

    const currentLeft = typeof container.scrollLeft === 'number' ? container.scrollLeft : 0
    const currentTop = typeof container.scrollTop === 'number' ? container.scrollTop : 0
    const nextLeftRaw = (currentLeft - panX.value) / currentZoom
    const nextTopRaw = (currentTop - panY.value) / currentZoom

    const maxLeft = Math.max(0, (container.scrollWidth || 0) - (container.clientWidth || 0))
    const maxTop = Math.max(0, (container.scrollHeight || 0) - (container.clientHeight || 0))
    const nextLeft = Math.min(maxLeft, Math.max(0, nextLeftRaw))
    const nextTop = Math.min(maxTop, Math.max(0, nextTopRaw))

    invalidateScrollObservation()
    markProgrammaticScroll(120)
    container.scrollTo({
      left: nextLeft,
      top: nextTop,
      behavior: 'auto'
    })
  }

  const resetZoomState = () => {
    clearPanInertia()
    syncScrollFromZoomState()
    zoomLevel.value = 1
    panX.value = 0
    panY.value = 0
    isZoomDragging.value = false
    touchPanVelocityX.value = 0
    touchPanVelocityY.value = 0
    touchPanLastTime.value = 0
    if (activeContainer.value) {
      updatePageFromScroll()
    }
  }

  const applyZoomLevel = (nextLevel) => {
    const clamped = Math.max(1, Math.min(5, Number(nextLevel.toFixed(3))))

    if (clamped <= 1 && zoomLevel.value > 1) {
      clearPanInertia()
      syncScrollFromZoomState()
    }

    zoomLevel.value = clamped
    if (clamped <= 1) {
      panX.value = 0
      panY.value = 0
      isZoomDragging.value = false
      touchPanVelocityX.value = 0
      touchPanVelocityY.value = 0
      touchPanLastTime.value = 0
      if (activeContainer.value) {
        updatePageFromScroll()
      }
    }
  }

  const getZoomContainer = () => activeContainer.value || readerContent.value

  const getContainerAnchorPoint = (container, clientX, clientY) => {
    if (!container || typeof container.getBoundingClientRect !== 'function') {
      return { x: 0, y: 0 }
    }

    const rect = container.getBoundingClientRect()
    const rawX = clientX - rect.left
    const rawY = clientY - rect.top
    return {
      x: Math.max(0, Math.min(container.clientWidth || 0, rawX)),
      y: Math.max(0, Math.min(container.clientHeight || 0, rawY))
    }
  }

  const zoomAtPoint = (nextLevel, anchorPoint, container) => {
    const prevZoom = zoomLevel.value
    const clamped = Math.max(1, Math.min(5, Number(nextLevel.toFixed(3))))

    if (!Number.isFinite(prevZoom) || prevZoom <= 0) {
      applyZoomLevel(clamped)
      return
    }

    if (Math.abs(clamped - prevZoom) < 0.0001) return

    if (!container || !anchorPoint || clamped <= 1) {
      applyZoomLevel(clamped)
      return
    }

    const scrollX = typeof container.scrollLeft === 'number' ? container.scrollLeft : 0
    const scrollY = typeof container.scrollTop === 'number' ? container.scrollTop : 0
    const scaleRatio = clamped / prevZoom

    panX.value =
      anchorPoint.x +
      scrollX -
      (anchorPoint.x + scrollX - panX.value) * scaleRatio
    panY.value =
      anchorPoint.y +
      scrollY -
      (anchorPoint.y + scrollY - panY.value) * scaleRatio

    applyZoomLevel(clamped)
    if (activeContainer.value) {
      updatePageFromScroll()
    }
  }

  const updateDeviceState = () => {
    if (!getWindow()) return
    viewportWide.value = isWideViewport()
    isMobile.value = detectMobileDevice()
    supportsTouch.value = detectTouchSupport()
  }

  const updateReaderViewport = () => {
    updateViewportHeightCssVar('--reader-vh')
  }

  const markProgrammaticScroll = (duration = 220) => {
    isProgrammaticScroll.value = true
    if (programmaticScrollTimer) {
      clearTimeout(programmaticScrollTimer)
    }
    programmaticScrollTimer = setTimeout(() => {
      isProgrammaticScroll.value = false
    }, duration)
  }

  const clearProgrammaticScrollAnimation = () => {
    if (programmaticScrollAnimationRafId && Boolean(getWindow())) {
      cancelFrame(programmaticScrollAnimationRafId)
    }
    programmaticScrollAnimationRafId = 0
    programmaticScrollAnimationToken += 1
  }

  const clearScrollCommitTimer = () => {
    if (scrollIdleTimer) {
      clearTimeout(scrollIdleTimer)
      scrollIdleTimer = null
    }
  }

  const nextScrollObservation = () => {
    scrollObservationToken += 1
    return scrollObservationToken
  }

  const invalidateScrollObservation = () => {
    nextScrollObservation()
    clearScrollCommitTimer()
  }

  const nextRestoreSessionToken = () => {
    restoreSessionToken += 1
    return restoreSessionToken
  }

  const getPageElements = (container) => {
    if (!container) return []
    const selector = pageMode.value === 'left_right' ? '.page' : '.up-down-page'
    return Array.from(container.querySelectorAll(selector))
  }

  const getAxisStart = (element) => {
    if (!element) return 0
    return pageMode.value === 'left_right' ? element.offsetLeft : element.offsetTop
  }

  const getAxisExtent = (element) => {
    if (!element) return 0
    return pageMode.value === 'left_right' ? element.offsetWidth : element.offsetHeight
  }

  const getRectAxisStart = (rect) => {
    if (!rect) return 0
    return pageMode.value === 'left_right' ? rect.left : rect.top
  }

  const getRectAxisEnd = (rect) => {
    if (!rect) return 0
    return pageMode.value === 'left_right' ? rect.right : rect.bottom
  }

  const getRectAxisCenter = (rect) => {
    if (!rect) return 0
    return (getRectAxisStart(rect) + getRectAxisEnd(rect)) / 2
  }

  const getPageElementByNumber = (container, page) => {
    const pages = getPageElements(container)
    if (!pages.length) return null
    const index = getDisplayIndexFromPage(page, pages.length)
    return pages[index] || null
  }

  const getViewportExtent = (container) => {
    if (!container) return 0
    return pageMode.value === 'left_right' ? container.clientWidth : container.clientHeight
  }

  const getContainerScrollPosition = (container) => {
    if (!container) return 0
    return pageMode.value === 'left_right' ? container.scrollLeft : container.scrollTop
  }

  const isPageExtentReady = (container, page) => {
    const element = getPageElementByNumber(container, page)
    return getAxisExtent(element) > 0
  }

  const isScrollAlignedWithPage = (container, page) => {
    if (!container) return false
    if (!isPageExtentReady(container, page)) return false

    const element = getPageElementByNumber(container, page)
    if (!element) return false

    const containerRect = container.getBoundingClientRect()
    const elementRect = element.getBoundingClientRect()
    const targetOffset = getRectAxisStart(elementRect)
    const currentOffset = getRectAxisStart(containerRect)
    const tolerance = Math.max(2, getViewportExtent(container) * 0.02)
    if (Math.abs(currentOffset - targetOffset) <= tolerance) return true

    // 目标页起点超出最大滚动距离（例如最后一页比视口窄）时，已滚动到底即视为对齐，
    // 否则恢复逻辑会一直重试并锁定页码，期间忽略用户滚动
    const maxScroll =
      pageMode.value === 'left_right'
        ? container.scrollWidth - container.clientWidth
        : container.scrollHeight - container.clientHeight
    return getContainerScrollPosition(container) >= maxScroll - tolerance && targetOffset > currentOffset
  }

  const scrollToPosition = (container, position, behavior) => {
    if (!container) return
    if (pageMode.value === 'left_right') {
      container.scrollTo({ left: position, behavior })
    } else {
      container.scrollTo({ top: position, behavior })
    }
  }

  const animateSinglePageScroll = (container, position) => {
    if (!container) return

    const duration = SINGLE_PAGE_ANIMATION_DURATION_MS
    if (!Boolean(getWindow()) || duration <= 0) {
      scrollToPosition(container, position, 'auto')
      return
    }

    clearProgrammaticScrollAnimation()
    const animationToken = programmaticScrollAnimationToken
    const startPosition = getContainerScrollPosition(container)
    const distance = position - startPosition

    if (Math.abs(distance) <= 0.5) {
      scrollToPosition(container, position, 'auto')
      return
    }

    const startedAt =
      typeof performance !== 'undefined' && typeof performance.now === 'function'
        ? performance.now()
        : Date.now()

    const step = (timestamp) => {
      if (animationToken !== programmaticScrollAnimationToken) return

      const now =
        Number.isFinite(timestamp)
          ? timestamp
          : typeof performance !== 'undefined' && typeof performance.now === 'function'
            ? performance.now()
            : Date.now()
      const progress = Math.min(1, (now - startedAt) / duration)
      const easedProgress =
        progress < 0.5 ? 4 * progress * progress * progress : 1 - Math.pow(-2 * progress + 2, 3) / 2
      const nextPosition = startPosition + distance * easedProgress

      if (pageMode.value === 'left_right') {
        container.scrollLeft = nextPosition
      } else {
        container.scrollTop = nextPosition
      }

      if (progress < 1) {
        programmaticScrollAnimationRafId = requestNextFrame(step)
        return
      }

      programmaticScrollAnimationRafId = 0
      scrollToPosition(container, position, 'auto')
    }

    programmaticScrollAnimationRafId = requestNextFrame(step)
  }

  const getPageScrollOffset = (container, page) => {
    const pages = getPageElements(container)
    if (!pages.length) return 0
    const targetIndex = getDisplayIndexFromPage(page, pages.length)
    return getAxisStart(pages[targetIndex])
  }

  const shouldHoldRestoreLock = (targetPage) =>
    pageMode.value === 'left_right' &&
    !isSinglePageBrowsing.value &&
    targetPage > 1 &&
    isRestoreBootstrap.value

  const estimatePageFromScroll = (container, options = {}) => {
    const pages = getPageElements(container)
    if (!pages.length || totalPage.value <= 0) return 1

    const safeCurrentPage = clampPage(currentPage.value, totalPage.value)
    const containerRect = container.getBoundingClientRect()
    const viewportStart = getRectAxisStart(containerRect)
    const viewportEnd = getRectAxisEnd(containerRect)
    const viewportCenter = getRectAxisCenter(containerRect)
    const epsilon = 0.5

    if (isSinglePageBrowsing.value) {
      const viewportExtent = Math.max(1, getViewportExtent(container))
      const currentScroll = getContainerScrollPosition(container)
      const delta = currentScroll - lastObservedScrollPosition
      const normalizedDelta = isLeftRightReadingReversed.value ? -delta : delta
      if (Math.abs(normalizedDelta) > 0.5) {
        lastSinglePageDirection = normalizedDelta > 0 ? 1 : -1
      }
      lastObservedScrollPosition = currentScroll

      const probeRatio =
        lastSinglePageDirection > 0
          ? 1 - SINGLE_PAGE_SWITCH_THRESHOLD
          : lastSinglePageDirection < 0
            ? SINGLE_PAGE_SWITCH_THRESHOLD
            : 0.5
      const probePosition = currentScroll + viewportExtent * probeRatio

      for (let index = 0; index < pages.length; index += 1) {
        const extent = getAxisExtent(pages[index])
        if (extent <= 0) continue
        const start = getAxisStart(pages[index])
        const end = start + extent
        if (probePosition >= start - epsilon && probePosition < end - epsilon) {
          return getPageFromDisplayIndex(index, totalPage.value)
        }
      }

      if (probePosition <= 0) {
        return isLeftRightReadingReversed.value ? clampPage(totalPage.value, totalPage.value) : 1
      }
      return isLeftRightReadingReversed.value ? 1 : clampPage(totalPage.value, totalPage.value)
    }

    let bestPage = safeCurrentPage
    let bestVisible = -1
    let bestDistance = Number.POSITIVE_INFINITY

    // 只测量可视区附近的页面（IntersectionObserver 提供），避免每帧对所有页面强制布局
    const candidateIndices = options.exhaustive
      ? null
      : visiblePageTracker.getCandidateIndices(pages.length, [
          getDisplayIndexFromPage(safeCurrentPage, pages.length)
        ])
    const scanCount = candidateIndices ? candidateIndices.length : pages.length

    for (let cursor = 0; cursor < scanCount; cursor += 1) {
      const index = candidateIndices ? candidateIndices[cursor] : cursor
      const rect = pages[index].getBoundingClientRect()
      const extent = pageMode.value === 'left_right' ? rect.width : rect.height
      if (extent <= 0) continue

      const pageStart = getRectAxisStart(rect)
      const pageEnd = getRectAxisEnd(rect)
      const visibleExtent = Math.max(0, Math.min(pageEnd, viewportEnd) - Math.max(pageStart, viewportStart))
      if (visibleExtent <= 0 && bestVisible >= 0) {
        continue
      }

      // 左右连续浏览：页面比窗口窄时一屏能同时看全好几页，按「露出的比例」比较，
      // 都看全了就取阅读方向上最靠前的那一页；按露出的宽度比会总是选中最宽的那页，
      // 翻到第 2 页时页码却跳到最后一页
      const isLeftRight = pageMode.value === 'left_right'
      const score = isLeftRight ? visibleExtent / extent : visibleExtent
      const scoreEpsilon = isLeftRight ? 0.01 : epsilon
      const distance = isLeftRight
        ? isLeftRightReadingReversed.value
          ? Math.abs(viewportEnd - pageEnd)
          : Math.abs(pageStart - viewportStart)
        : Math.abs(getRectAxisCenter(rect) - viewportCenter)
      if (
        score > bestVisible + scoreEpsilon ||
        (Math.abs(score - bestVisible) <= scoreEpsilon && distance < bestDistance - epsilon)
      ) {
        bestPage = getPageFromDisplayIndex(index, totalPage.value)
        bestVisible = score
        bestDistance = distance
      }
    }

    if (bestVisible > 0) {
      return clampPage(bestPage, totalPage.value)
    }

    for (let index = 0; index < pages.length; index += 1) {
      const rect = pages[index].getBoundingClientRect()
      const extent = pageMode.value === 'left_right' ? rect.width : rect.height
      if (extent <= 0) continue
      if (getRectAxisEnd(rect) > viewportStart + epsilon) {
        return getPageFromDisplayIndex(index, totalPage.value)
      }
    }

    return safeCurrentPage
  }

  const scheduleProgressSave = (page, immediate = false) => {
    if (totalPage.value <= 0) return
    const safePage = clampPage(page, totalPage.value)

    if (saveProgressTimer) {
      clearTimeout(saveProgressTimer)
      saveProgressTimer = null
    }

    if (immediate) {
      void flushProgressSave(safePage)
      return
    }

    saveProgressTimer = setTimeout(() => {
      void flushProgressSave(safePage)
    }, 1600)
  }

  const writeDisplayedPage = (page) => {
    if (totalPage.value <= 0) return 1
    const safePage = clampPage(page, totalPage.value)
    currentPage.value = safePage
    sliderPage.value = safePage
    return safePage
  }

  const scheduleScrollCommit = (observationToken = scrollObservationToken) => {
    clearScrollCommitTimer()
    const settleDelay =
      isSinglePageBrowsing.value && zoomLevel.value <= 1
        ? SINGLE_PAGE_SETTLE_DELAY_MS
        : 220

    scrollIdleTimer = setTimeout(() => {
      if (observationToken !== scrollObservationToken) return
      if (isProgrammaticScroll.value || totalPage.value <= 0) return
      const container = activeContainer.value
      if (container && isSinglePageBrowsing.value && zoomLevel.value <= 1 && pendingRestorePage.value == null) {
        const settledPage = estimatePageFromScroll(container)
        commitReadingPage(settledPage)

        const targetOffset = getPageScrollOffset(container, settledPage)
        const currentOffset = getContainerScrollPosition(container)
        const settleTolerance = Math.max(2, getViewportExtent(container) * 0.02)
        if (Math.abs(currentOffset - targetOffset) > settleTolerance) {
          void jumpToPage(settledPage, true, { reason: 'single-page-settle' })
        }
        return
      }
      // 滚动停止后做一次全量精确计算，弥补观察器回调可能滞后一帧
      const settledPage =
        container && pendingRestorePage.value == null
          ? estimatePageFromScroll(container, { exhaustive: true })
          : currentPage.value
      commitReadingPage(settledPage)
    }, settleDelay)
  }

  const queueProcessNextTick = () => {
    if (typeof queueMicrotask === 'function') {
      queueMicrotask(() => processLoadQueue())
    } else {
      setTimeout(() => processLoadQueue(), 0)
    }
  }

  const preloadImages = (startPage) => {
    rebuildLoadQueue(startPage)
    processLoadQueue()
  }

  const getPageDims = (pageNum) => {
    if (totalPage.value <= 0) return null
    return pageDims.value[clampPage(pageNum, totalPage.value) - 1] || null
  }

  const getPagePlaceholderStyle = (pageNum) => buildPagePlaceholderStyle(getPageDims(pageNum))

  const getRenderKey = (pageNum) =>
    `${pageMode.value}:${isLeftRightReadingReversed.value ? 'r' : 'n'}:${pageNum}`

  const isPagePlaceholder = (pageNum) =>
    Boolean(getPageDims(pageNum)) && !renderedPages.value.has(getRenderKey(pageNum))

  const refreshVisiblePageTracking = () => {
    const container = activeContainer.value
    if (!container || totalPage.value <= 0) {
      visiblePageTracker.disconnect()
      return
    }
    visiblePageTracker.observe(container, getPageElements(container))
    probeMissingPageDims()
  }

  const getLoadFocusPage = () => {
    if (totalPage.value <= 0) return 1
    const focus = pendingRestorePage.value != null ? pendingRestorePage.value : currentPage.value
    return clampPage(focus, totalPage.value)
  }

  const getImageLoading = (pageNum) => {
    const safePage = clampPage(pageNum, totalPage.value)
    const focusPage = getLoadFocusPage()
    const eagerStart = Math.max(1, focusPage - 1)
    const eagerEnd = Math.min(totalPage.value, focusPage + 4)
    return safePage >= eagerStart && safePage <= eagerEnd ? 'eager' : 'lazy'
  }

  const clearRestoreRetry = () => {
    if (restoreRetryTimer) {
      clearTimeout(restoreRetryTimer)
      restoreRetryTimer = null
    }
  }

  const clearRestoreBootstrap = () => {
    if (restoreBootstrapTimer) {
      clearTimeout(restoreBootstrapTimer)
      restoreBootstrapTimer = null
    }
    isRestoreBootstrap.value = false
  }

  const startRestoreBootstrap = (duration = 2200) => {
    clearRestoreBootstrap()
    isRestoreBootstrap.value = true
    restoreBootstrapTimer = setTimeout(() => {
      isRestoreBootstrap.value = false
      restoreBootstrapTimer = null
      if (pendingRestorePage.value != null) {
        restoreRetryCount = 0
        clearRestoreRetry()
        void tryRestorePendingPage(restoreSessionToken)
      }
      if (totalPage.value > 0) {
        preloadImages(clampPage(currentPage.value, totalPage.value))
      }
    }, duration)
  }

  const scheduleRestoreRetry = (delay, restoreSession = restoreSessionToken) => {
    if (restoreSession !== restoreSessionToken) return
    if (pendingRestorePage.value == null) return

    restoreRetryCount += 1
    if (restoreRetryCount >= 90) {
      pendingRestorePage.value = null
      clearRestoreRetry()
      return
    }
    const nextDelay =
      typeof delay === 'number' && delay >= 0
        ? delay
        : Math.min(1200, 120 + restoreRetryCount * 45)

    clearRestoreRetry()
    restoreRetryTimer = setTimeout(() => {
      void tryRestorePendingPage(restoreSession)
    }, nextDelay)
  }

  const tryRestorePendingPage = async (restoreSession = restoreSessionToken) => {
    if (restoreSession !== restoreSessionToken) return
    if (pendingRestorePage.value == null || totalPage.value <= 0) return

    const targetPage = clampPage(pendingRestorePage.value, totalPage.value)
    await nextTick()
    await nextAnimationFrame()
    if (restoreSession !== restoreSessionToken) return

    const containerBeforeJump = activeContainer.value
    if (!containerBeforeJump) {
      scheduleRestoreRetry(120, restoreSession)
      return
    }

    await jumpToPage(targetPage, false, { reason: 'restore' })
    if (restoreSession !== restoreSessionToken) return

    const container = activeContainer.value
    if (container && isScrollAlignedWithPage(container, targetPage)) {
      if (shouldHoldRestoreLock(targetPage)) {
        scheduleRestoreRetry(120, restoreSession)
        return
      }
      pendingRestorePage.value = null
      restoreRetryCount = 0
      clearRestoreRetry()
      return
    }

    scheduleRestoreRetry(undefined, restoreSession)
  }

  // 双页时缺尺寸的页：屏幕外的图是懒加载、不会触发 load，这里用图片地址在后台探一下宽高
  const probingPages = new Set()
  const probeMissingPageDims = () => {
    const container = activeContainer.value
    const win = getWindow()
    if (!isDoublePage.value || !container || !win?.Image) return
    for (const img of container.querySelectorAll('img[data-page]')) {
      const pageNum = Number(img.dataset.page)
      const src = img.getAttribute('src')
      if (!src || pageDims.value[pageNum - 1] || pageNum in loadedWidePages.value || probingPages.has(pageNum)) continue
      probingPages.add(pageNum)
      const probe = new win.Image()
      probe.onload = () => {
        probingPages.delete(pageNum)
        if (probe.naturalWidth && probe.naturalHeight) {
          loadedWidePages.value = { ...loadedWidePages.value, [pageNum]: probe.naturalWidth > probe.naturalHeight * 1.1 }
        }
      }
      probe.onerror = () => probingPages.delete(pageNum)
      probe.src = src
    }
  }

  const handlePageImageLoad = (pageNum) => {
    renderedPages.value.add(getRenderKey(pageNum))
    probeMissingPageDims()
    const pendingPage = pendingRestorePage.value
    if (pendingPage == null) return

    if (pageNum <= pendingPage + 1) {
      restoreRetryCount = 0
      clearRestoreRetry()
      void tryRestorePendingPage(restoreSessionToken)
    }
  }

  // 翻页前把目标页（以及前后几页）提前解码：已下载但没解码的大图切过去会先黑 / 白一帧
  const PAGE_DECODE_WAIT_MS = 120
  const PAGE_FADE_DURATION_MS = 160
  let instantTurnToken = 0

  const getPageImageElement = (container, page) => {
    const element = getPageElementByNumber(container, page)
    // 双页时一格里有两张图，按页码找
    return element ? element.querySelector(`img[data-page="${page}"]`) || element.querySelector('img') : null
  }

  const decodePageImage = (container, page) => {
    if (!container || totalPage.value <= 0) return Promise.resolve()
    const img = getPageImageElement(container, clampPage(page, totalPage.value))
    if (!img || !img.getAttribute('src') || typeof img.decode !== 'function') return Promise.resolve()
    return img.decode().catch(() => {})
  }

  const predecodeNeighborPages = (page) => {
    const container = activeContainer.value
    if (!container || totalPage.value <= 0) return
    for (const offset of [1, -1, 2]) {
      const neighbor = page + offset
      if (neighbor >= 1 && neighbor <= totalPage.value) void decodePageImage(container, neighbor)
    }
  }

  const playPageFade = (container, page) => {
    const element = getPageElementByNumber(container, page)
    if (!element || typeof element.animate !== 'function') return
    element.animate(
      [{ opacity: 0.4 }, { opacity: 1 }],
      { duration: PAGE_FADE_DURATION_MS, easing: 'ease-out' }
    )
  }

  const jumpToPage = async (page, smooth = true, options = {}) => {
    if (totalPage.value <= 0) return
    const reason = options.reason || 'navigation'
    // 双页时跳到某一页，就是跳到它所在的那一组
    const targetPage = isDoublePage.value && spreads.value.length
      ? spreadEndPage(spreadIndexOf(page))
      : clampPage(page, totalPage.value)
    const behavior = smooth ? 'smooth' : 'auto'
    const useInstantTurn =
      smooth && reason === 'step' && zoomLevel.value <= 1 && pageTurnEffect.value !== 'slide'

    if (reason !== 'restore' && pendingRestorePage.value != null) {
      pendingRestorePage.value = null
      restoreRetryCount = 0
      clearRestoreRetry()
      nextRestoreSessionToken()
    }
    invalidateScrollObservation()
    commitReadingPage(targetPage, !smooth)

    if (!activeContainer.value) {
      await nextTick()
      await nextAnimationFrame()
    }

    if (useInstantTurn) {
      const turnToken = ++instantTurnToken
      const instantContainer = activeContainer.value
      if (!instantContainer) return
      clearProgrammaticScrollAnimation()
      markProgrammaticScroll(PAGE_DECODE_WAIT_MS + 160)
      await withTimeout(decodePageImage(instantContainer, targetPage), PAGE_DECODE_WAIT_MS)
      // 连点时只执行最后一次，避免中间页一闪而过
      if (turnToken !== instantTurnToken) return
      const instantPosition = getPageElementByNumber(instantContainer, targetPage)
        ? getPageScrollOffset(instantContainer, targetPage)
        : (isDoublePage.value ? getDisplayIndexFromPage(targetPage) : targetPage - 1) * getViewportExtent(instantContainer)
      lastObservedScrollPosition = instantPosition
      lastSinglePageDirection = 0
      markProgrammaticScroll(120)
      scrollToPosition(instantContainer, instantPosition, 'auto')
      if (pageTurnEffect.value === 'fade') playPageFade(instantContainer, targetPage)
      predecodeNeighborPages(targetPage)
      return
    }

    const container = activeContainer.value
    if (container) {
      const preferredOffset = getPageScrollOffset(container, targetPage)
      const fallbackOffset = (isDoublePage.value ? getDisplayIndexFromPage(targetPage) : targetPage - 1) * getViewportExtent(container)
      const hasPreferredElement = Boolean(getPageElementByNumber(container, targetPage))
      const scrollPosition =
        hasPreferredElement ? preferredOffset : fallbackOffset
      // 单步翻页（点击/按钮/方向键）统一用 220ms 的自绘动画：比浏览器原生 smooth 快且各平台一致，
      // 安卓浏览器的原生 smooth 滚动明显偏慢
      const shouldAnimateSinglePage =
        smooth && zoomLevel.value <= 1 && (isSinglePageBrowsing.value || reason === 'step')
      const programmaticGuardDuration = smooth
        ? shouldAnimateSinglePage
          ? SINGLE_PAGE_PROGRAMMATIC_GUARD_MS
          : 260
        : 120

      lastObservedScrollPosition = scrollPosition
      lastSinglePageDirection = 0
      markProgrammaticScroll(programmaticGuardDuration)
      if (shouldAnimateSinglePage) {
        animateSinglePageScroll(container, scrollPosition)
      } else {
        clearProgrammaticScrollAnimation()
        scrollToPosition(container, scrollPosition, behavior)
      }
      predecodeNeighborPages(targetPage)
    }
  }

  const prevPage = () => {
    if (isDoublePage.value && spreads.value.length) {
      const index = spreadIndexOf(currentPage.value)
      if (index > 0) void jumpToPage(spreadEndPage(index - 1), true, { reason: 'step' })
      return
    }
    const targetPage = Math.max(1, clampPage(currentPage.value, totalPage.value) - 1)
    void jumpToPage(targetPage, true, { reason: 'step' })
  }

  const nextPage = () => {
    if (isDoublePage.value && spreads.value.length) {
      const index = spreadIndexOf(currentPage.value)
      if (index < spreads.value.length - 1) void jumpToPage(spreadEndPage(index + 1), true, { reason: 'step' })
      return
    }
    const targetPage = Math.min(totalPage.value, clampPage(currentPage.value, totalPage.value) + 1)
    void jumpToPage(targetPage, true, { reason: 'step' })
  }

  const handleSliderChange = () => {
    const page = parseInt(sliderPage.value, 10)
    if (page >= 1 && page <= totalPage.value) {
      void jumpToPage(page, false, { reason: 'slider' })
    }
  }

  const updatePageFromScroll = () => {
    const container = activeContainer.value
    if (!container || totalPage.value <= 0) return
    const observationToken = nextScrollObservation()

    if (pendingRestorePage.value != null) {
      const lockedPage = clampPage(pendingRestorePage.value, totalPage.value)
      writeDisplayedPage(lockedPage)
      return
    }

    const estimatedPage = estimatePageFromScroll(container)
    writeDisplayedPage(estimatedPage)

    scheduleScrollCommit(observationToken)
  }

  const handleScroll = () => {
    if (!getWindow()) {
      updatePageFromScroll()
      return
    }

    if (scrollRafId) return
    scrollRafId = requestNextFrame(() => {
      scrollRafId = 0
      updatePageFromScroll()
    })
  }

  const clearMobileSingleTapTimer = () => {
    if (mobileSingleTapTimer) {
      clearTimeout(mobileSingleTapTimer)
      mobileSingleTapTimer = null
    }
  }

  const triggerDoubleTapZoom = (clientX, clientY) => {
    const container = getZoomContainer()
    if (zoomLevel.value > 1) {
      resetZoomState()
      return
    }

    const anchorPoint = container
      ? getContainerAnchorPoint(container, clientX, clientY)
      : { x: 0, y: 0 }
    zoomAtPoint(MOBILE_DOUBLE_TAP_ZOOM_LEVEL, anchorPoint, container)
    showMenu.value = false
  }

  const handleMobileTapGesture = (clientX, clientY) => {
    // 翻页区域的点击直接翻页，不等双击判定（双击放大保留在其余区域）
    const sideZone = getTapZone(clientX, clientY)
    if (sideZone && !showMenu.value && zoomLevel.value <= 1) {
      clearMobileSingleTapTimer()
      touchTapLastTime.value = 0
      if (sideZone === 'prev') prevPage()
      else nextPage()
      return false
    }

    const now = Date.now()
    const timeDelta = now - touchTapLastTime.value
    const distance = Math.hypot(clientX - touchTapLastX.value, clientY - touchTapLastY.value)

    if (
      touchTapLastTime.value > 0 &&
      timeDelta > 0 &&
      timeDelta <= DOUBLE_TAP_INTERVAL_MS &&
      distance <= DOUBLE_TAP_MAX_DISTANCE_PX
    ) {
      clearMobileSingleTapTimer()
      touchTapLastTime.value = 0
      triggerDoubleTapZoom(clientX, clientY)
      return true
    }

    touchTapLastTime.value = now
    touchTapLastX.value = clientX
    touchTapLastY.value = clientY
    clearMobileSingleTapTimer()
    mobileSingleTapTimer = setTimeout(() => {
      mobileSingleTapTimer = null
      if (Date.now() - touchTapLastTime.value >= DOUBLE_TAP_INTERVAL_MS - 8) {
        handleTapZone(clientX, clientY)
        touchTapLastTime.value = 0
      }
    }, DOUBLE_TAP_INTERVAL_MS)
    return false
  }

  // 单击分区（布局由阅读设置决定）：prev / next / ''（呼出菜单）
  const getTapZone = (clientX, clientY) => {
    const rect = readerRoot.value?.getBoundingClientRect?.()
    const width = rect?.width || getViewportWidth() || 0
    const height = rect?.height || getViewportHeight() || 0
    if (!width || !height) return ''
    return resolveTapZone(
      (Number(clientX) - (rect?.left || 0)) / width,
      (Number(clientY) - (rect?.top || 0)) / height,
      { rtl: pageMode.value === 'left_right' && isLeftRightReadingReversed.value }
    )
  }

  const handleTapZone = (clientX, clientY) => {
    // 设置栏开着时，点哪里都先收起，避免误翻页
    if (showMenu.value) {
      showMenu.value = false
      return
    }
    // 放大查看时只切换设置栏，不翻页（左右点击用于看局部容易误触）
    if (zoomLevel.value > 1) {
      toggleMenuVisibility()
      return
    }
    const zone = getTapZone(clientX, clientY)
    if (zone === 'prev') prevPage()
    else if (zone === 'next') nextPage()
    else toggleMenuVisibility()
  }

  const handleImageClick = (event) => {
    if (isDragging.value) return

    if (isMobile.value && supportsTouch.value) {
      if (Date.now() <= touchTapSuppressImageClickUntil.value) return
      const clientX = Number(event?.clientX || 0)
      const clientY = Number(event?.clientY || 0)
      handleMobileTapGesture(clientX, clientY)
      return
    }

    if (readerPrefs.clickTurn) handleTapZone(event.clientX, event.clientY)
    else toggleMenuVisibility()
  }

  const toggleMenuVisibility = () => {
    showMenu.value = !showMenu.value
  }

  const togglePageMode = async () => {
    if (totalPage.value <= 0) return
    const anchorPage = clampPage(currentPage.value, totalPage.value)
    const restoreSession = nextRestoreSessionToken()
    pendingRestorePage.value = anchorPage
    restoreRetryCount = 0
    clearRestoreRetry()
    pageMode.value = pageMode.value === 'left_right' ? 'up_down' : 'left_right'
    if (readerPrefs.rememberMode) saveReaderMode(route.params.id, pageMode.value)
    else configStore.setPageMode(pageMode.value)
    writeDisplayedPage(anchorPage)
    preloadImages(anchorPage)

    await nextTick()
    await nextAnimationFrame()
    await tryRestorePendingPage(restoreSession)
  }

  // 单页 / 多页切换：保持当前页不变
  const toggleSinglePageBrowsing = async () => {
    if (totalPage.value <= 0) return
    const anchorPage = clampPage(currentPage.value, totalPage.value)
    const restoreSession = nextRestoreSessionToken()
    pendingRestorePage.value = anchorPage
    restoreRetryCount = 0
    clearRestoreRetry()
    resetZoomState()
    configStore.setSinglePageBrowsing(!isSinglePageBrowsing.value)
    writeDisplayedPage(anchorPage)
    preloadImages(anchorPage)

    await nextTick()
    await nextAnimationFrame()
    await tryRestorePendingPage(restoreSession)
  }

  const enterZoomMode = () => {
    if (!supportsTouch.value) return
    isZoomMode.value = true
    showMenu.value = false
    resetZoomState()
  }

  const exitZoomMode = () => {
    isZoomMode.value = false
    resetZoomState()
  }

  const zoomIn = () => {
    const container = getZoomContainer()
    if (!container) {
      applyZoomLevel(zoomLevel.value + 0.2)
      return
    }

    const anchorPoint = {
      x: (container.clientWidth || 0) / 2,
      y: (container.clientHeight || 0) / 2
    }
    zoomAtPoint(zoomLevel.value + 0.2, anchorPoint, container)
  }

  const zoomOut = () => {
    const container = getZoomContainer()
    if (!container) {
      applyZoomLevel(zoomLevel.value - 0.2)
      return
    }

    const anchorPoint = {
      x: (container.clientWidth || 0) / 2,
      y: (container.clientHeight || 0) / 2
    }
    zoomAtPoint(zoomLevel.value - 0.2, anchorPoint, container)
  }

  const queuePageUpdate = () => {
    if (!getWindow()) {
      updatePageFromScroll()
      return
    }

    if (pageUpdateRafId) return
    pageUpdateRafId = requestNextFrame(() => {
      pageUpdateRafId = 0
      updatePageFromScroll()
    })
  }

  const startPanInertia = () => {
    if (!getWindow() || zoomLevel.value <= 1 || isZoomMode.value) return

    let velocityX = touchPanVelocityX.value
    let velocityY = touchPanVelocityY.value
    if (Math.hypot(velocityX, velocityY) < 0.05) return

    clearPanInertia()

    const frictionPerFrame = 0.92
    const stopSpeed = 0.015
    const maxDuration = 1400
    let elapsed = 0
    let lastTime = performance.now()

    const step = (now) => {
      const dt = Math.max(1, now - lastTime)
      lastTime = now
      elapsed += dt

      panX.value += velocityX * dt
      panY.value += velocityY * dt

      const decay = Math.pow(frictionPerFrame, dt / 16.667)
      velocityX *= decay
      velocityY *= decay
      queuePageUpdate()

      if (elapsed >= maxDuration || Math.hypot(velocityX, velocityY) <= stopSpeed) {
        inertiaRafId = 0
        touchPanVelocityX.value = 0
        touchPanVelocityY.value = 0
        queuePageUpdate()
        return
      }

      inertiaRafId = requestNextFrame(step)
    }

    inertiaRafId = requestNextFrame(step)
  }

  const handleSinglePageWheel = (event) => {
    const rawDelta = Math.abs(event.deltaY) >= Math.abs(event.deltaX) ? event.deltaY : event.deltaX
    const delta = event.deltaMode === 1 ? rawDelta * 16 : event.deltaMode === 2 ? rawDelta * 400 : rawDelta
    if (!delta) return

    const now = typeof performance !== 'undefined' ? performance.now() : Date.now()
    if (singlePageWheelIdleTimer) clearTimeout(singlePageWheelIdleTimer)
    singlePageWheelIdleTimer = setTimeout(() => {
      singlePageWheelIdleTimer = null
      singlePageWheelAccum = 0
      singlePageWheelGestureConsumed = false
    }, SINGLE_PAGE_WHEEL_GESTURE_IDLE_MS)

    const turn = (forward) => {
      singlePageWheelAccum = 0
      singlePageWheelLockedUntil = now + SINGLE_PAGE_ANIMATION_DURATION_MS * 0.6
      if (forward) {
        nextPage()
      } else {
        prevPage()
      }
    }

    // 鼠标滚轮：每一格都是一次明确的大位移，翻页动画过半就允许下一格
    if (Math.abs(delta) >= SINGLE_PAGE_WHEEL_NOTCH_PX) {
      if (now >= singlePageWheelLockedUntil) turn(delta > 0)
      return
    }

    // 触控板：小位移连续触发且带惯性，一次手势只翻一页，停顿后才能再翻
    if (singlePageWheelGestureConsumed) return
    singlePageWheelAccum += delta
    if (Math.abs(singlePageWheelAccum) >= SINGLE_PAGE_WHEEL_TRACKPAD_THRESHOLD_PX) {
      singlePageWheelGestureConsumed = true
      turn(singlePageWheelAccum > 0)
    }
  }

  const handleWheel = (event) => {
    if (isZoomMode.value) return

    if (event.ctrlKey) {
      event.preventDefault()
      const container = getZoomContainer()
      const anchorPoint = container
        ? getContainerAnchorPoint(container, event.clientX, event.clientY)
        : { x: 0, y: 0 }
      const nextZoom = event.deltaY > 0 ? zoomLevel.value - 0.2 : zoomLevel.value + 0.2
      zoomAtPoint(nextZoom, anchorPoint, container)
      return
    }

    if (zoomLevel.value > 1) {
      event.preventDefault()
      clearPanInertia()
      panX.value -= event.deltaX
      panY.value -= event.deltaY
      queuePageUpdate()
      return
    }

    if (isMobile.value) return

    if (isSinglePageBrowsing.value) {
      // 单页模式不让滚轮自由滚动：自由滚动停下后还要「吸附」到整页，看起来就是一顿一顿的
      event.preventDefault()
      handleSinglePageWheel(event)
      return
    }

    if (pageMode.value === 'left_right' && leftRightContainer.value) {
      if (Math.abs(event.deltaY) > Math.abs(event.deltaX)) {
        event.preventDefault()
        const scrollDelta = isLeftRightReadingReversed.value ? -event.deltaY : event.deltaY
        leftRightContainer.value.scrollLeft += scrollDelta
      }
    }
  }

  const handleReaderTouchStart = (event) => {
    if (!supportsTouch.value || isZoomMode.value) return

    if (event.touches.length === 1) {
      const touch = event.touches[0]
      touchTapStartX.value = touch.clientX
      touchTapStartY.value = touch.clientY
      touchTapStartTime.value = Date.now()
    }

    if (event.touches.length === 2) {
      event.preventDefault()
      clearPanInertia()
      touchPanActive.value = false
      touchPanVelocityX.value = 0
      touchPanVelocityY.value = 0
      touchPanLastTime.value = 0
      const container = activeContainer.value || readerContent.value
      const center = getTouchCenterPoint(event.touches[0], event.touches[1], container)
      touchPinchLastDistance.value = getTouchDistance(event.touches[0], event.touches[1])
      touchPinchLastCenterX.value = center.x
      touchPinchLastCenterY.value = center.y
      return
    }

    if (event.touches.length === 1 && zoomLevel.value > 1) {
      event.preventDefault()
      clearPanInertia()
      const touch = event.touches[0]
      touchPanActive.value = true
      touchPanStartX.value = touch.clientX
      touchPanStartY.value = touch.clientY
      touchPanStartPanX.value = panX.value
      touchPanStartPanY.value = panY.value
      touchPanLastX.value = touch.clientX
      touchPanLastY.value = touch.clientY
      touchPanLastTime.value =
        typeof performance !== 'undefined' ? performance.now() : Date.now()
      touchPanVelocityX.value = 0
      touchPanVelocityY.value = 0
    }
  }

  const handleReaderTouchMove = (event) => {
    if (!supportsTouch.value || isZoomMode.value) return

    if (event.touches.length === 2) {
      event.preventDefault()
      clearPanInertia()
      const container = activeContainer.value || readerContent.value
      const center = getTouchCenterPoint(event.touches[0], event.touches[1], container)
      const distance = getTouchDistance(event.touches[0], event.touches[1])
      applyPinchAtPoint(distance, center.x, center.y)
      queuePageUpdate()
      touchPanActive.value = false
      touchPanVelocityX.value = 0
      touchPanVelocityY.value = 0
      touchPanLastTime.value = 0
      return
    }

    if (event.touches.length === 1 && zoomLevel.value > 1) {
      event.preventDefault()
      const touch = event.touches[0]
      if (!touchPanActive.value) {
        touchPanActive.value = true
        touchPanStartX.value = touch.clientX
        touchPanStartY.value = touch.clientY
        touchPanStartPanX.value = panX.value
        touchPanStartPanY.value = panY.value
        touchPanLastX.value = touch.clientX
        touchPanLastY.value = touch.clientY
        touchPanLastTime.value =
          typeof performance !== 'undefined' ? performance.now() : Date.now()
        touchPanVelocityX.value = 0
        touchPanVelocityY.value = 0
        return
      }

      const now = typeof performance !== 'undefined' ? performance.now() : Date.now()
      const dt = Math.max(1, now - (touchPanLastTime.value || now))
      const instantVX = (touch.clientX - touchPanLastX.value) / dt
      const instantVY = (touch.clientY - touchPanLastY.value) / dt
      touchPanVelocityX.value = touchPanVelocityX.value * 0.72 + instantVX * 0.28
      touchPanVelocityY.value = touchPanVelocityY.value * 0.72 + instantVY * 0.28
      touchPanLastX.value = touch.clientX
      touchPanLastY.value = touch.clientY
      touchPanLastTime.value = now

      panX.value = touchPanStartPanX.value + (touch.clientX - touchPanStartX.value)
      panY.value = touchPanStartPanY.value + (touch.clientY - touchPanStartY.value)
      queuePageUpdate()
    }
  }

  const handleReaderTouchEnd = (event) => {
    if (!supportsTouch.value || isZoomMode.value) return

    if (event.touches.length === 0 && event.changedTouches.length === 1 && isMobile.value) {
      const endedTouch = event.changedTouches[0]
      const now = Date.now()
      const touchDuration = now - (touchTapStartTime.value || now)
      const moveDistance = Math.hypot(
        endedTouch.clientX - touchTapStartX.value,
        endedTouch.clientY - touchTapStartY.value
      )
      const isTap = touchDuration <= TAP_MAX_DURATION_MS && moveDistance <= TAP_MAX_MOVE_PX

      if (isTap) {
        touchTapSuppressImageClickUntil.value = now + DOUBLE_TAP_INTERVAL_MS + 120
        handleMobileTapGesture(endedTouch.clientX, endedTouch.clientY)
        touchPanActive.value = false
        touchPinchLastDistance.value = 0
        touchPinchLastCenterX.value = 0
        touchPinchLastCenterY.value = 0
        touchPanLastTime.value = 0
        touchPanVelocityX.value = 0
        touchPanVelocityY.value = 0
        return
      }
    }

    if (event.touches.length === 1 && zoomLevel.value > 1) {
      clearPanInertia()
      const touch = event.touches[0]
      touchPanActive.value = true
      touchPanStartX.value = touch.clientX
      touchPanStartY.value = touch.clientY
      touchPanStartPanX.value = panX.value
      touchPanStartPanY.value = panY.value
      touchPanLastX.value = touch.clientX
      touchPanLastY.value = touch.clientY
      touchPanLastTime.value =
        typeof performance !== 'undefined' ? performance.now() : Date.now()
      touchPanVelocityX.value = 0
      touchPanVelocityY.value = 0
      touchPinchLastDistance.value = 0
      return
    }

    const canInertia =
      zoomLevel.value > 1 &&
      Math.hypot(touchPanVelocityX.value, touchPanVelocityY.value) >= 0.05

    touchPanActive.value = false
    touchPinchLastDistance.value = 0
    touchPinchLastCenterX.value = 0
    touchPinchLastCenterY.value = 0
    touchPanLastTime.value = 0
    if (canInertia) {
      startPanInertia()
      return
    }
    touchPanVelocityX.value = 0
    touchPanVelocityY.value = 0
    if (zoomLevel.value > 1) {
      queuePageUpdate()
    }
  }

  const startDrag = (event) => {
    if (event.button !== 0) return

    const container = activeContainer.value
    if (!container) return

    isDragging.value = false
    event.preventDefault()

    dragStartX.value = event.clientX
    dragStartY.value = event.clientY
    dragStartScrollX.value = container.scrollLeft
    dragStartScrollY.value = container.scrollTop
    const dragZoomedContent = zoomLevel.value > 1 && !isZoomMode.value

    if (dragZoomedContent) {
      zoomDragStartPanX.value = panX.value
      zoomDragStartPanY.value = panY.value
    }

    const handleDragMove = (moveEvent) => {
      const deltaX = Math.abs(moveEvent.clientX - dragStartX.value)
      const deltaY = Math.abs(moveEvent.clientY - dragStartY.value)

      if (deltaX > 5 || deltaY > 5) {
        isDragging.value = true
      }

      if (dragZoomedContent) {
        clearPanInertia()
        panX.value = zoomDragStartPanX.value + (moveEvent.clientX - dragStartX.value)
        panY.value = zoomDragStartPanY.value + (moveEvent.clientY - dragStartY.value)
        queuePageUpdate()
        return
      }

      const speed = zoomLevel.value > 1 ? zoomLevel.value : 1
      if (pageMode.value === 'left_right') {
        container.scrollLeft = dragStartScrollX.value - (moveEvent.clientX - dragStartX.value) * speed
      } else {
        container.scrollTop = dragStartScrollY.value - (moveEvent.clientY - dragStartY.value) * speed
      }
    }

    const handleDragEnd = () => {
      setTimeout(() => {
        isDragging.value = false
      }, 100)

      removeDocumentListener('mousemove', handleDragMove)
      removeDocumentListener('mouseup', handleDragEnd)
      if (!dragZoomedContent) {
        scheduleScrollCommit()
      }
    }

    addDocumentListener('mousemove', handleDragMove)
    addDocumentListener('mouseup', handleDragEnd)
  }

  const startZoomDrag = (event) => {
    if (zoomLevel.value <= 1) return
    isZoomDragging.value = true
    zoomDragStartX.value = event.clientX
    zoomDragStartY.value = event.clientY
    zoomDragStartPanX.value = panX.value
    zoomDragStartPanY.value = panY.value
    addDocumentListener('mousemove', handleZoomDrag)
    addDocumentListener('mouseup', endZoomDrag)
  }

  const handleZoomDrag = (event) => {
    if (!isZoomDragging.value) return

    const deltaX = event.clientX - zoomDragStartX.value
    const deltaY = event.clientY - zoomDragStartY.value
    panX.value = zoomDragStartPanX.value + deltaX
    panY.value = zoomDragStartPanY.value + deltaY
  }

  const endZoomDrag = () => {
    isZoomDragging.value = false
    removeDocumentListener('mousemove', handleZoomDrag)
    removeDocumentListener('mouseup', endZoomDrag)
  }

  let lastAlignedViewportWidth = 0
  let lastAlignedViewportHeight = 0

  const alignToCurrentPageAfterViewportChange = () => {
    // 移动浏览器地址栏收起/展开只会让高度小幅变化，此时重新对齐会造成画面一闪一闪
    const width = getViewportWidth() || 0
    const height = getViewportHeight() || 0
    const widthChanged = Math.abs(width - lastAlignedViewportWidth) > 1
    const heightDelta = Math.abs(height - lastAlignedViewportHeight)
    if (lastAlignedViewportWidth && !widthChanged && heightDelta < 160 && !getFullscreenElement()) {
      return
    }
    lastAlignedViewportWidth = width
    lastAlignedViewportHeight = height
    if (resizeAlignTimer) {
      clearTimeout(resizeAlignTimer)
    }

    resizeAlignTimer = setTimeout(async () => {
      if (totalPage.value <= 0) return
      const anchorPage = clampPage(currentPage.value, totalPage.value)
      await jumpToPage(anchorPage, false, { reason: 'viewport-align' })
    }, 140)
  }

  const toggleFullscreen = async () => {
    if (!getDocument()) return

    const targetEl = readerRoot.value || getDocumentElement()
    try {
      if (!getFullscreenElement()) {
        if (targetEl.requestFullscreen) {
          await requestFullscreen(targetEl)
        }
      } else {
        await exitFullscreen()
      }
    } catch (err) {
      console.error('全屏失败:', err)
    }
  }

  const handleFullscreenChange = () => {
    updateReaderViewport()
    alignToCurrentPageAfterViewportChange()
  }

  const startTouchDrag = (event) => {
    if (!supportsTouch.value) return
    if (isZoomMode.value || event.touches.length !== 1 || zoomLevel.value <= 1) return

    event.preventDefault()
    isDragging.value = true
    const touch = event.touches[0]
    zoomDragStartX.value = touch.clientX
    zoomDragStartY.value = touch.clientY
    zoomDragStartPanX.value = panX.value
    zoomDragStartPanY.value = panY.value

    const handleTouchMove = (moveEvent) => {
      if (moveEvent.touches.length !== 1) return
      moveEvent.preventDefault()
      const moveTouch = moveEvent.touches[0]
      panX.value = zoomDragStartPanX.value + (moveTouch.clientX - zoomDragStartX.value)
      panY.value = zoomDragStartPanY.value + (moveTouch.clientY - zoomDragStartY.value)
    }

    const handleTouchEnd = () => {
      isDragging.value = false
      removeDocumentListener('touchmove', handleTouchMove)
      removeDocumentListener('touchend', handleTouchEnd)
      removeDocumentListener('touchcancel', handleTouchEnd)
    }

    addDocumentListener('touchmove', handleTouchMove, { passive: false })
    addDocumentListener('touchend', handleTouchEnd)
    addDocumentListener('touchcancel', handleTouchEnd)
  }

  const startZoomTouch = (event) => {
    if (!supportsTouch.value) return

    if (event.touches.length === 2) {
      event.preventDefault()
      const touch1 = event.touches[0]
      const touch2 = event.touches[1]
      const center = getTouchCenterPoint(touch1, touch2, event.currentTarget)
      const distance = getTouchDistance(touch1, touch2)
      touchPinchLastDistance.value = distance
      touchPinchLastCenterX.value = center.x
      touchPinchLastCenterY.value = center.y
      lastTouchDistance.value = distance
    } else if (event.touches.length === 1 && zoomLevel.value > 1) {
      isZoomDragging.value = true
      zoomDragStartX.value = event.touches[0].clientX
      zoomDragStartY.value = event.touches[0].clientY
      zoomDragStartPanX.value = panX.value
      zoomDragStartPanY.value = panY.value
    }
  }

  const handleZoomTouchMove = (event) => {
    if (!supportsTouch.value) return

    if (event.touches.length === 2) {
      event.preventDefault()
      const touch1 = event.touches[0]
      const touch2 = event.touches[1]
      const center = getTouchCenterPoint(touch1, touch2, event.currentTarget)
      const distance = getTouchDistance(touch1, touch2)
      applyPinchAtPoint(distance, center.x, center.y)
      lastTouchDistance.value = distance
    } else if (event.touches.length === 1 && zoomLevel.value > 1) {
      event.preventDefault()
      const touch = event.touches[0]
      if (!isZoomDragging.value) {
        isZoomDragging.value = true
        zoomDragStartX.value = touch.clientX
        zoomDragStartY.value = touch.clientY
        zoomDragStartPanX.value = panX.value
        zoomDragStartPanY.value = panY.value
        return
      }

      const deltaX = touch.clientX - zoomDragStartX.value
      const deltaY = touch.clientY - zoomDragStartY.value
      panX.value = zoomDragStartPanX.value + deltaX
      panY.value = zoomDragStartPanY.value + deltaY
    }
  }

  const endZoomTouch = () => {
    lastTouchDistance.value = 0
    isZoomDragging.value = false
    touchPinchLastDistance.value = 0
    touchPinchLastCenterX.value = 0
    touchPinchLastCenterY.value = 0
  }

  const handleZoomWheel = (event) => {
    if (!supportsTouch.value) return
    event.preventDefault()
    if (event.deltaY > 0) {
      zoomOut()
    } else {
      zoomIn()
    }
  }

  const handleDoubleClick = () => {
    if (!isMobile.value && zoomLevel.value > 1) {
      resetZoomState()
    }
  }

  const handleKeydown = (event) => {
    if (isMobile.value || totalPage.value <= 0 || loading.value || error.value) return

    const target = event.target
    const tagName = target?.tagName?.toLowerCase()
    const isEditable =
      tagName === 'input' ||
      tagName === 'textarea' ||
      target?.isContentEditable
    if (isEditable) return

    switch (event.key) {
      case 'ArrowLeft':
        event.preventDefault()
        if (pageMode.value === 'left_right' && isLeftRightReadingReversed.value) {
          nextPage()
        } else {
          prevPage()
        }
        break
      case 'ArrowRight':
        event.preventDefault()
        if (pageMode.value === 'left_right' && isLeftRightReadingReversed.value) {
          prevPage()
        } else {
          nextPage()
        }
        break
      case 'ArrowUp':
      case 'PageUp':
        event.preventDefault()
        prevPage()
        break
      case 'ArrowDown':
      case 'PageDown':
      case ' ':
        event.preventDefault()
        nextPage()
        break
      case 'Home':
        event.preventDefault()
        void jumpToPage(1, false, { reason: 'keyboard' })
        break
      case 'End':
        event.preventDefault()
        void jumpToPage(totalPage.value, false, { reason: 'keyboard' })
        break
      case 'm':
      case 'M':
        showMenu.value = !showMenu.value
        break
      case 'f':
      case 'F':
        event.preventDefault()
        void toggleFullscreen()
        break
      case '0':
        resetZoomState()
        break
      case '+':
      case '=':
        if (event.ctrlKey) {
          event.preventDefault()
          zoomIn()
        }
        break
      case '-':
        if (event.ctrlKey) {
          event.preventDefault()
          zoomOut()
        }
        break
      default:
        break
    }
  }

  const resetRestoreRetryCount = () => {
    restoreRetryCount = 0
  }

  const resetScrollDirectionTracking = () => {
    lastObservedScrollPosition = 0
    lastSinglePageDirection = 0
  }

  const getRestoreSessionToken = () => restoreSessionToken

  const cancelProgressSaveTimer = () => {
    if (saveProgressTimer) {
      clearTimeout(saveProgressTimer)
      saveProgressTimer = null
    }
  }

  const { panel, openPanel, autoPlaying, toggleAuto } = useReaderExtras({
    activeContainer, currentPage, totalPage, pageMode, isSinglePageBrowsing, zoomLevel,
    showMenu, loading, nextPage, prevPage, jumpToPage
  })

  // 滑动 / 滚动停下后也把前后页解码好，下一次点按翻页就不会闪
  watch(currentPage, (page) => {
    predecodeNeighborPages(page)
  }, { flush: 'post' })

  watch(
    () => [displayedSlots.value, pageMode.value, activeContainer.value],
    async () => {
      await nextTick()
      refreshVisiblePageTracking()
    },
    { flush: 'post' }
  )

  // 换了一本 / 一章：清掉上一本按加载图片记下的横竖
  watch(() => route.params.id, () => { loadedWidePages.value = {} })
  watch(totalPage, () => { loadedWidePages.value = {} })

  // 开关双页、窗口变宽变窄：重新对齐到当前这一组
  watch(isDoublePage, async () => {
    if (totalPage.value <= 0) return
    const anchorPage = clampPage(currentPage.value, totalPage.value)
    await nextTick()
    await nextAnimationFrame()
    refreshVisiblePageTracking()
    await jumpToPage(anchorPage, false, { reason: 'viewport-align' })
  }, { flush: 'post' })

  watch(() => route.params.id, async (newId, oldId) => {
    if (newId && newId !== oldId) {
      const savedMode = getSavedReaderMode(newId)
      if (savedMode) pageMode.value = resolvePageMode(savedMode)
      await loadImages()
    }
  })

  onMounted(() => {
    updateDeviceState()
    updateReaderViewport()
    void loadImages()

    if (readerContent.value) {
      readerContent.value.addEventListener('dblclick', handleDoubleClick)
    }

    addDocumentListener('fullscreenchange', handleFullscreenChange)
    addDocumentListener('visibilitychange', handleVisibilityChange)
    addWindowListener('resize', updateDeviceState)
    addWindowListener('resize', updateReaderViewport)
    addWindowListener('resize', alignToCurrentPageAfterViewportChange)
    addWindowListener('orientationchange', updateReaderViewport)
    addWindowListener('orientationchange', alignToCurrentPageAfterViewportChange)
    addWindowListener('keydown', handleKeydown)
    addWindowListener('pagehide', flushProgressBeforeLeave)
  })

  onUnmounted(() => {
    visiblePageTracker.disconnect()
    removeDocumentListener('mousemove', handleZoomDrag)
    removeDocumentListener('mouseup', endZoomDrag)
    removeDocumentListener('fullscreenchange', handleFullscreenChange)
    removeDocumentListener('visibilitychange', handleVisibilityChange)
    removeWindowListener('resize', updateDeviceState)
    removeWindowListener('resize', updateReaderViewport)
    removeWindowListener('resize', alignToCurrentPageAfterViewportChange)
    removeWindowListener('orientationchange', updateReaderViewport)
    removeWindowListener('orientationchange', alignToCurrentPageAfterViewportChange)
    removeWindowListener('keydown', handleKeydown)
    removeWindowListener('pagehide', flushProgressBeforeLeave)

    if (saveProgressTimer) {
      clearTimeout(saveProgressTimer)
    }
    if (scrollIdleTimer) {
      clearTimeout(scrollIdleTimer)
    }
    if (programmaticScrollTimer) {
      clearTimeout(programmaticScrollTimer)
    }
    clearProgrammaticScrollAnimation()
    if (singlePageWheelIdleTimer) {
      clearTimeout(singlePageWheelIdleTimer)
      singlePageWheelIdleTimer = null
    }
    if (resizeAlignTimer) {
      clearTimeout(resizeAlignTimer)
    }
    hooks.onDispose?.()
    clearRestoreRetry()
    clearRestoreBootstrap()
    clearPanInertia()
    if (scrollRafId && Boolean(getWindow())) {
      cancelFrame(scrollRafId)
    }
    if (pageUpdateRafId && Boolean(getWindow())) {
      cancelFrame(pageUpdateRafId)
      pageUpdateRafId = 0
    }

    flushProgressBeforeLeave()
    clearMobileSingleTapTimer()

    if (readerContent.value) {
      readerContent.value.removeEventListener('dblclick', handleDoubleClick)
    }
  })

  return {
    route,
    configStore,
    resolvePageMode,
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
    isZoomDragging,
    zoomDragStartX,
    zoomDragStartY,
    zoomDragStartPanX,
    zoomDragStartPanY,
    lastTouchDistance,
    touchPanActive,
    touchPanStartX,
    touchPanStartY,
    touchPanStartPanX,
    touchPanStartPanY,
    touchPanLastX,
    touchPanLastY,
    touchPanLastTime,
    touchPanVelocityX,
    touchPanVelocityY,
    touchPinchLastDistance,
    touchPinchLastCenterX,
    touchPinchLastCenterY,
    touchTapStartX,
    touchTapStartY,
    touchTapStartTime,
    touchTapLastX,
    touchTapLastY,
    touchTapLastTime,
    touchTapSuppressImageClickUntil,
    isDragging,
    dragStartX,
    dragStartY,
    dragStartScrollX,
    dragStartScrollY,
    detectMobileDevice,
    detectTouchSupport,
    isProgrammaticScroll,
    isMobile,
    supportsTouch,
    isSinglePageBrowsing,
    isLeftRightReadingReversed,
    lastCommittedPage,
    lastSavedPage,
    pendingRestorePage,
    isRestoreBootstrap,
    singlePageSwipeActive,
    singlePageSwipeStartX,
    singlePageSwipeStartY,
    singlePageSwipeStartAt,
    SINGLE_PAGE_SWITCH_THRESHOLD,
    SINGLE_PAGE_ANIMATION_DURATION_MS,
    SINGLE_PAGE_SETTLE_DELAY_MS,
    SINGLE_PAGE_PROGRAMMATIC_GUARD_MS,
    DOUBLE_TAP_INTERVAL_MS,
    DOUBLE_TAP_MAX_DISTANCE_PX,
    TAP_MAX_DURATION_MS,
    TAP_MAX_MOVE_PX,
    MOBILE_DOUBLE_TAP_ZOOM_LEVEL,
    activeContainer,
    currentZoomImage,
    displayedPageNumbers,
    displayedSlots,
    isDoublePage,
    spreads,
    currentPageLabel,
    getDisplayIndexFromPage,
    getPageFromDisplayIndex,
    getContainerStyle,
    getContentStyle,
    getTouchDistance,
    getTouchCenterPoint,
    applyPinchAtPoint,
    clearPanInertia,
    syncScrollFromZoomState,
    resetZoomState,
    applyZoomLevel,
    getZoomContainer,
    getContainerAnchorPoint,
    zoomAtPoint,
    updateDeviceState,
    updateReaderViewport,
    markProgrammaticScroll,
    clearProgrammaticScrollAnimation,
    clearScrollCommitTimer,
    nextScrollObservation,
    invalidateScrollObservation,
    nextRestoreSessionToken,
    getPageElements,
    getAxisStart,
    getAxisExtent,
    getRectAxisStart,
    getRectAxisEnd,
    getRectAxisCenter,
    getPageElementByNumber,
    getViewportExtent,
    getContainerScrollPosition,
    isPageExtentReady,
    isScrollAlignedWithPage,
    scrollToPosition,
    animateSinglePageScroll,
    getPageScrollOffset,
    shouldHoldRestoreLock,
    estimatePageFromScroll,
    scheduleProgressSave,
    writeDisplayedPage,
    scheduleScrollCommit,
    queueProcessNextTick,
    preloadImages,
    getPageDims,
    getPagePlaceholderStyle,
    getRenderKey,
    isPagePlaceholder,
    refreshVisiblePageTracking,
    getLoadFocusPage,
    getImageLoading,
    clearRestoreRetry,
    clearRestoreBootstrap,
    startRestoreBootstrap,
    scheduleRestoreRetry,
    tryRestorePendingPage,
    handlePageImageLoad,
    jumpToPage,
    prevPage,
    nextPage,
    handleSliderChange,
    updatePageFromScroll,
    handleScroll,
    clearMobileSingleTapTimer,
    triggerDoubleTapZoom,
    handleMobileTapGesture,
    handleImageClick,
    toggleMenuVisibility,
    togglePageMode,
    toggleSinglePageBrowsing,
    enterZoomMode,
    exitZoomMode,
    zoomIn,
    zoomOut,
    queuePageUpdate,
    startPanInertia,
    handleWheel,
    handleReaderTouchStart,
    handleReaderTouchMove,
    handleReaderTouchEnd,
    startDrag,
    startZoomDrag,
    handleZoomDrag,
    endZoomDrag,
    alignToCurrentPageAfterViewportChange,
    toggleFullscreen,
    handleFullscreenChange,
    startTouchDrag,
    startZoomTouch,
    handleZoomTouchMove,
    endZoomTouch,
    handleZoomWheel,
    handleDoubleClick,
    handleKeydown,
    resetRestoreRetryCount,
    resetScrollDirectionTracking,
    getRestoreSessionToken,
    cancelProgressSaveTimer
  }
}
