import { onBeforeUnmount, onMounted, ref, watch } from 'vue'
import {
  calculateLoadSequence,
  clampPage,
  getAdaptiveMaxConcurrent,
  isLikelyLanHost
} from '@/composables/readerShared'
import { getVisibilityState } from '@/runtime/browser'
import { useReaderEngine } from '@/composables/useReaderEngine'
import { showToast } from '@/composables/vantFeedback'
import { useForeground } from '@/composables/useForeground'
import { useReaderBookmarks } from '@/composables/useReaderBookmarks'

/**
 * 两个阅读器（本地库 / 预览库）共用：在阅读引擎上补齐图片预加载队列和进度保存。
 * 界面在 components/reader/ReaderView.vue。
 *
 * - saveProgress(page)    保存进度，没有可保存的对象时什么都不做
 * - fetchLatest()         取电脑上最新的详情，回到前台时看别的设备读到哪了
 * - pageUrl(page)         预加载用的图片地址
 * - animatedUrl(page)     这一页是动图时的原图地址；pageUrl 给的是第一帧静态图
 * - canLoadPage(page)     这一页现在能不能加载（预览库只加载已缓存的）
 * - isDirect()            图片地址直接可用、不预加载也不记进度（第三方站点在线看）
 * - loadImages()          加载图片列表
 * - markRead()            确认读完，返回是否成功
 * - canFinish()           现在的最后一页是不是真的最后一页（预览库可能还没下完）
 * - bookmarkId()          书签存在哪本漫画名下，空的没有书签
 * - onHidden() / onDispose()
 */
export function useReaderPage({
  saveProgress,
  pageUrl,
  animatedUrl = () => '',
  canLoadPage = () => true,
  isDirect = () => false,
  loadImages,
  markRead = async () => false,
  canFinish = () => true,
  bookmarkId = () => '',
  onHidden,
  onDispose,
  fetchLatest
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
    onPastEnd: () => showDonePrompt(),
    onDispose
  })
  const {
    route,
    loading,
    pageMode,
    activeContainer,
    isSinglePageBrowsing,
    isLeftRightReadingReversed,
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

  const bookmark = useReaderBookmarks({
    comicId: () => (isDirect() ? '' : bookmarkId()),
    currentPage,
    currentPageLabel: engine.currentPageLabel,
    totalPage
  })

  // 开着没关，期间在别的设备上读到了后面：回来时跟过去。只往后跟，免得刚才没存上时又退回去
  useForeground(async () => {
    const page = currentPage.value
    if (!fetchLatest || isDirect() || loading.value || page !== lastSavedPage.value) return
    try {
      const latest = await fetchLatest()
      const target = Math.min(Number(latest?.current_page) || 0, totalPage.value)
      if (latest?.reading_status === 'read' || target <= page || currentPage.value !== page) return
      lastSavedPage.value = target
      await engine.jumpToPage(target, false)
      showToast(`已跳到别的设备读到的第 ${target} 页`)
    } catch (_) {
      // 连不上就留在原处
    }
  })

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

  // ---------- 动图：一张常有几十上百 MB，平时都显示第一帧，只有当前页（电脑上加前后各一页）换成原图播放，翻走就换回来
  // 后面一页（电脑上两页）是动图时提前下：只拿电脑已经转好的 WebP（小得多），没转好不下，翻到时再说
  const ANIMATED_DELAY_MS = 250
  const animatedReady = ref(new Map()) // 页码 -> 可以直接显示的地址
  const animatedLoading = ref(new Set())
  const animatedJobs = new Map() // 页码 -> { controller, img, objectUrl }
  let animatedTimer = null

  const dropAnimated = (pageNum) => {
    const job = animatedJobs.get(pageNum)
    animatedJobs.delete(pageNum)
    animatedReady.value.delete(pageNum)
    animatedLoading.value.delete(pageNum)
    job?.controller.abort()
    // 等页面换回静态图之后再释放
    if (job?.objectUrl) setTimeout(() => URL.revokeObjectURL(job.objectUrl), 1000)
  }

  const loadAnimated = async (pageNum, prefetch = false) => {
    const url = animatedUrl(pageNum)
    if (!url) return
    const existing = animatedJobs.get(pageNum)
    if (existing) {
      // 提前下的没成（电脑还没转好）或还在下：现在翻到了，改成正常下
      if (prefetch || !existing.prefetch) return
      if (animatedReady.value.has(pageNum)) {
        existing.prefetch = false
        return
      }
      dropAnimated(pageNum)
    }
    const job = { controller: new AbortController(), img: null, objectUrl: '', prefetch }
    const dropped = () => animatedJobs.get(pageNum) !== job
    animatedJobs.set(pageNum, job)
    if (!prefetch) animatedLoading.value.add(pageNum)
    let src = url
    try {
      // 先整个下完再显示：直接给地址的话浏览器边下边存成碎块，170 MB 的图光解码就要 8 秒，这样只要 0.1 秒
      // 能显示 WebP：电脑把动图转好后给小得多的 WebP
      const target = prefetch ? `${url}${url.includes('?') ? '&' : '?'}prefetch=1` : url
      const response = await fetch(target, {
        signal: job.controller.signal,
        headers: { Accept: 'image/webp,image/*;q=0.9,*/*;q=0.5' }
      })
      if (prefetch && response.status === 204) {
        // 电脑还没转好：先不下
        if (!dropped()) dropAnimated(pageNum)
        return
      }
      if (!response.ok) throw new Error(`HTTP ${response.status}`)
      const blob = await response.blob()
      if (dropped()) return
      job.objectUrl = URL.createObjectURL(blob)
      src = job.objectUrl
    } catch {
      // 翻走了就算了；提前下的失败了等翻到再下；其它情况（比如跨域取不了）退回直接用地址
      if (dropped()) return
      if (prefetch) {
        dropAnimated(pageNum)
        return
      }
    }
    try {
      job.img = new Image()
      job.img.src = src
      await job.img.decode()
    } catch {
      if (!dropped()) dropAnimated(pageNum)
      return
    }
    if (dropped()) return
    animatedLoading.value.delete(pageNum)
    animatedReady.value.set(pageNum, src)
  }

  const refreshAnimated = () => {
    animatedTimer = null
    const center = clampPage(Math.round(currentPage.value), totalPage.value)
    const radius = isMobile.value ? 0 : 1
    const ahead = radius + 1
    for (const [pageNum, job] of [...animatedJobs.entries()]) {
      // 翻回去了：后面那页正在播的换回静态图，只留提前下的
      const keep = pageNum >= center - radius && (pageNum <= center + radius || (job.prefetch && pageNum <= center + ahead))
      if (!keep) dropAnimated(pageNum)
    }
    if (isDirect() || totalPage.value <= 0) return
    // 当前页先下
    for (const pageNum of radius ? [center, center + 1, center - 1] : [center]) {
      if (pageNum >= 1 && pageNum <= totalPage.value) loadAnimated(pageNum)
    }
    if (center + ahead <= totalPage.value) loadAnimated(center + ahead, true)
  }

  const clearAnimated = () => {
    if (animatedTimer) clearTimeout(animatedTimer)
    animatedTimer = null
    for (const pageNum of [...animatedJobs.keys()]) dropAnimated(pageNum)
  }

  // 换了一本：旧的全部丢掉
  watch(images, clearAnimated, { flush: 'sync' })
  // 连续快速翻页时不下载路过的动图
  watch([images, currentPage, totalPage], () => {
    if (animatedTimer) clearTimeout(animatedTimer)
    animatedTimer = setTimeout(refreshAnimated, ANIMATED_DELAY_MS)
  })
  onBeforeUnmount(clearAnimated)

  const isAnimatedLoading = (pageNum) => animatedLoading.value.has(Math.round(pageNum))

  const getImageSrc = (pageNum) => {
    const safePage = clampPage(pageNum, totalPage.value)
    // 直连模式：图片 URL 已全部可用，直接返回
    if (isDirect()) {
      return images.value[safePage - 1] || ''
    }
    if (!loadedPages.value.has(safePage)) {
      return ''
    }
    return animatedReady.value.get(safePage) || images.value[safePage - 1] || ''
  }

  // ---------- 读完确认：停在最后（连续滚动时是滚到底）一会儿就问，翻回去自己收起；答了「还没有」这次不再问
  const DONE_TICK_MS = 500
  const DONE_TICKS = 3
  const readingStatus = ref('') // 打开时由阅读器填；空的不问（第三方在线看）
  const donePrompt = ref(false)
  const doneBusy = ref(false)
  let doneDismissed = false
  let doneTicks = 0
  let doneTimer = null

  const atEnd = () => {
    const total = totalPage.value
    if (loading.value || error.value || total <= 0 || pendingRestorePage.value != null) return false
    if (!loadedPages.value.has(total)) return false
    const box = activeContainer.value
    if (isSinglePageBrowsing.value || !box) return Math.round(currentPage.value) >= total
    if (pageMode.value === 'up_down') return box.scrollTop + box.clientHeight >= box.scrollHeight - 4
    if (isLeftRightReadingReversed.value) return box.scrollLeft <= 4
    return box.scrollLeft + box.clientWidth >= box.scrollWidth - 4
  }

  const canAskDone = () =>
    Boolean(readingStatus.value) && readingStatus.value !== 'read' && !doneDismissed && !isDirect() && canFinish() && atEnd()

  const showDonePrompt = () => {
    if (!canAskDone()) return
    doneTicks = DONE_TICKS
    donePrompt.value = true
  }

  const checkDone = () => {
    if (doneBusy.value || getVisibilityState() === 'hidden') return
    if (!canAskDone()) {
      doneTicks = 0
      donePrompt.value = false
      return
    }
    doneTicks += 1
    if (doneTicks >= DONE_TICKS) donePrompt.value = true
  }

  const dismissDone = () => {
    doneDismissed = true
    donePrompt.value = false
  }

  const confirmDone = async () => {
    if (doneBusy.value) return
    doneBusy.value = true
    cancelProgressSaveTimer()
    try {
      if (await markRead()) {
        readingStatus.value = 'read'
        donePrompt.value = false
        showToast('已标为已读')
      } else {
        showToast('没有保存成功，请再试一次')
      }
    } finally {
      doneBusy.value = false
    }
  }

  watch(() => route.params.id, () => {
    readingStatus.value = ''
    doneDismissed = false
    doneTicks = 0
    donePrompt.value = false
  }, { flush: 'sync' })
  onMounted(() => { doneTimer = setInterval(checkDone, DONE_TICK_MS) })
  onBeforeUnmount(() => clearInterval(doneTimer))

  const flushProgressBeforeLeave = () => {
    if (isDirect()) return
    cancelProgressSaveTimer()
    if (totalPage.value > 0) {
      void flushProgressSave(clampPage(currentPage.value, totalPage.value))
    }
  }

  return { ...engine, ...bookmark, readingStatus, donePrompt, doneBusy, confirmDone, dismissDone, loadImages, getImageSrc, isAnimatedLoading, processLoadQueue, rebuildLoadQueue, commitReadingPage, flushProgressSave }
}
