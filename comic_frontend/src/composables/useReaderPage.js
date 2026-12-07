import {
  calculateLoadSequence,
  clampPage,
  getAdaptiveMaxConcurrent,
  isLikelyLanHost
} from '@/composables/readerShared'
import { getVisibilityState } from '@/runtime/browser'
import { useReaderEngine } from '@/composables/useReaderEngine'

/**
 * 两个阅读器（本地库 / 预览库）共用：在阅读引擎上补齐图片预加载队列和进度保存。
 * 界面在 components/reader/ReaderView.vue。
 *
 * - saveProgress(page)    保存进度，没有可保存的对象时什么都不做
 * - pageUrl(page)         预加载用的图片地址
 * - canLoadPage(page)     这一页现在能不能加载（预览库只加载已缓存的）
 * - isDirect()            图片地址直接可用、不预加载也不记进度（第三方站点在线看）
 * - loadImages()          加载图片列表
 * - onHidden() / onDispose()
 */
export function useReaderPage({
  saveProgress,
  pageUrl,
  canLoadPage = () => true,
  isDirect = () => false,
  loadImages,
  onHidden,
  onDispose
}) {
  const handleVisibilityChange = () => {
    if (isDirect() || getVisibilityState() !== 'hidden') return
    flushProgressBeforeLeave()
    onHidden?.()
  }

  const engine = useReaderEngine({
    flushProgressSave: (...args) => flushProgressSave(...args),
    commitReadingPage: (...args) => commitReadingPage(...args),
    processLoadQueue: (...args) => processLoadQueue(...args),
    rebuildLoadQueue: (...args) => rebuildLoadQueue(...args),
    loadImages,
    flushProgressBeforeLeave: () => flushProgressBeforeLeave(),
    handleVisibilityChange,
    onDispose
  })
  const {
    images,
    currentPage,
    totalPage,
    error,
    loadedPages,
    loadingPages,
    loadQueue,
    isMobile,
    lastCommittedPage,
    lastSavedPage,
    pendingRestorePage,
    isRestoreBootstrap,
    scheduleProgressSave,
    writeDisplayedPage,
    queueProcessNextTick,
    preloadImages,
    cancelProgressSaveTimer
  } = engine

  const flushProgressSave = async (page) => {
    if (totalPage.value <= 0) return
    const safePage = clampPage(page, totalPage.value)
    if (safePage === lastSavedPage.value) return

    try {
      await saveProgress(safePage)
      lastSavedPage.value = safePage
    } catch (err) {
      console.error('保存进度失败:', err)
    }
  }

  const commitReadingPage = (page, immediateProgress = false) => {
    const safePage = writeDisplayedPage(page)

    if (safePage !== lastCommittedPage.value) {
      lastCommittedPage.value = safePage
      if (!isDirect()) {
        preloadImages(safePage)
      }
    }

    if (!isDirect()) {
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
      if (!canLoadPage(pageNum)) {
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
      const imageUrl = pageUrl(pageNum)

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
    // 直连模式：图片 URL 已全部可用，直接返回
    if (isDirect()) {
      return images.value[safePage - 1] || ''
    }
    if (!loadedPages.value.has(safePage)) {
      return ''
    }
    return images.value[safePage - 1] || ''
  }

  const flushProgressBeforeLeave = () => {
    if (isDirect()) return
    cancelProgressSaveTimer()
    if (totalPage.value > 0) {
      void flushProgressSave(clampPage(currentPage.value, totalPage.value))
    }
  }

  return { ...engine, loadImages, getImageSrc, processLoadQueue, rebuildLoadQueue, commitReadingPage, flushProgressSave }
}
