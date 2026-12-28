/**
 * 阅读器附加功能：自动阅读、保持亮屏、音量键翻页、设置改动后重新对齐当前页。
 */
import { nextTick, onBeforeUnmount, onMounted, ref, watch } from 'vue'
import { androidKeepScreenOn, androidSetVolumeKeys } from '@/runtime/androidShell'
import { noteActivity } from '@/runtime/appLock'
import { readerPrefs } from '@/composables/readerPrefs'

export function useReaderExtras({
  activeContainer, currentPage, totalPage, pageMode, isSinglePageBrowsing, zoomLevel,
  showMenu, loading, nextPage, prevPage, jumpToPage
}) {
  const panel = ref('')
  const autoPlaying = ref(false)

  // ---------- 自动阅读：上下连续浏览匀速滚动，其余按间隔翻页；菜单或面板打开、放大、切到后台时暂停
  let frame = 0
  let lastTick = 0
  let pageElapsed = 0
  let scrollTarget = null

  const isPaused = () =>
    showMenu.value || panel.value || loading.value || zoomLevel.value > 1 || document.hidden

  function stopAuto() {
    autoPlaying.value = false
    cancelAnimationFrame(frame)
  }

  function tick(now) {
    if (!autoPlaying.value) return
    frame = requestAnimationFrame(tick)
    const seconds = Math.min(0.1, Math.max(0, (now - lastTick) / 1000))
    lastTick = now
    const container = activeContainer.value
    if (isPaused() || !container) {
      scrollTarget = null
      return
    }
    if (pageMode.value === 'up_down' && !isSinglePageBrowsing.value) {
      // 滚动位置可能被取整，自己累计小数；用户手动滚动过就从新位置继续
      if (scrollTarget === null || Math.abs(container.scrollTop - scrollTarget) > 4) scrollTarget = container.scrollTop
      scrollTarget += readerPrefs.autoSpeed * seconds
      container.scrollTop = scrollTarget
      if (container.scrollTop + container.clientHeight >= container.scrollHeight - 2) stopAuto()
      return
    }
    pageElapsed += seconds
    if (pageElapsed < readerPrefs.autoInterval) return
    pageElapsed = 0
    if (currentPage.value >= totalPage.value) stopAuto()
    else nextPage()
  }

  function toggleAuto() {
    if (autoPlaying.value) {
      stopAuto()
      return
    }
    showMenu.value = false
    panel.value = ''
    autoPlaying.value = true
    pageElapsed = 0
    scrollTarget = null
    lastTick = performance.now()
    frame = requestAnimationFrame(tick)
  }

  // 手动翻页后重新计时
  watch(currentPage, () => {
    pageElapsed = 0
    // 自动翻页时没有操作，别让它锁屏
    if (autoPlaying.value) noteActivity()
  })

  function openPanel(name) {
    showMenu.value = false
    panel.value = name
  }

  // ---------- 图片尺寸相关的设置变了，停在原来那一页
  watch(
    () => [readerPrefs.fit, readerPrefs.stretch, readerPrefs.sidePadding, readerPrefs.pageGap],
    async () => {
      if (totalPage.value <= 0) return
      const page = currentPage.value
      await nextTick()
      void jumpToPage(page, false, { reason: 'viewport-align' })
    },
    // 同步取页码：排版变化引发的滚动事件会先改掉 currentPage
    { flush: 'sync' }
  )

  // ---------- 保持亮屏
  let wakeLock = null
  let disposed = false

  function releaseWake() {
    wakeLock?.release?.().catch(() => {})
    wakeLock = null
  }

  async function syncWake() {
    const on = readerPrefs.keepAwake
    androidKeepScreenOn(on)
    if (!on) {
      releaseWake()
      return
    }
    if (document.hidden || !navigator.wakeLock || (wakeLock && !wakeLock.released)) return
    try {
      const lock = await navigator.wakeLock.request('screen')
      if (disposed || !readerPrefs.keepAwake) lock.release().catch(() => {})
      else wakeLock = lock
    } catch (_) {
      // 非 https 或省电模式下不可用
    }
  }

  watch(() => readerPrefs.keepAwake, syncWake)

  // ---------- 音量键翻页（安卓版）
  function onVolumeKey(event) {
    if (panel.value || loading.value) return
    if (event.detail === 'down') nextPage()
    else prevPage()
  }

  watch(() => readerPrefs.volumeKeys, (on) => androidSetVolumeKeys(on))

  onMounted(() => {
    void syncWake()
    androidSetVolumeKeys(readerPrefs.volumeKeys)
    document.addEventListener('visibilitychange', syncWake)
    window.addEventListener('ulw-volume-key', onVolumeKey)
  })

  onBeforeUnmount(() => {
    disposed = true
    stopAuto()
    document.removeEventListener('visibilitychange', syncWake)
    window.removeEventListener('ulw-volume-key', onVolumeKey)
    releaseWake()
    androidKeepScreenOn(false)
    androidSetVolumeKeys(false)
  })

  return { panel, openPanel, autoPlaying, toggleAuto }
}
