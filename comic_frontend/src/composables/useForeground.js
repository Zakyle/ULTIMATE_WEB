import { onActivated, onBeforeUnmount, onDeactivated, onMounted } from 'vue'

const MIN_GAP_MS = 5000

/** 回到这个窗口 / App 时调用一次：别的设备可能看过了，进度要更新。被保留在后台的页面不调。 */
export function useForeground(refresh) {
  let active = true
  let last = 0

  function run() {
    if (!active || document.visibilityState === 'hidden' || Date.now() - last < MIN_GAP_MS) return
    last = Date.now()
    refresh()
  }

  onActivated(() => { active = true })
  onDeactivated(() => { active = false })
  onMounted(() => {
    document.addEventListener('visibilitychange', run)
    window.addEventListener('focus', run)
  })
  onBeforeUnmount(() => {
    document.removeEventListener('visibilitychange', run)
    window.removeEventListener('focus', run)
  })
}