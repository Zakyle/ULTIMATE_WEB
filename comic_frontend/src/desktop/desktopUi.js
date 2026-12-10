// 桌面版界面开关：Ultimate 桌面窗口里一律用；浏览器里够宽、用鼠标时也用；
// 手机、平板、安卓 App、iOS App 继续用原来的移动版界面。
import { computed, ref, watch } from 'vue'
import { isDesktopShell } from '@/runtime/desktopShell'
import { isIosApp } from '@/runtime/iosShell'
import { isAndroidShell } from '@/runtime/androidShell'

const ENTER_WIDTH = 1024
// 已经是桌面版时窗口拖窄一点不来回切换，窄到这里以下才换回移动版
const LEAVE_WIDTH = 900

const hasWindow = typeof window !== 'undefined'
const inShell = ref(hasWindow && isDesktopShell())
const width = ref(hasWindow ? window.innerWidth : 0)
const finePointer = ref(hasWindow && Boolean(window.matchMedia?.('(pointer: fine)').matches))
let current = false

export const desktopUi = computed(() => {
  if (isIosApp || isAndroidShell) return (current = false)
  if (inShell.value) return (current = true)
  const limit = current ? LEAVE_WIDTH : ENTER_WIDTH
  return (current = finePointer.value && width.value >= limit)
})

if (hasWindow) {
  window.addEventListener('resize', () => { width.value = window.innerWidth }, { passive: true })
  window.addEventListener('pywebviewready', () => { inShell.value = true })
  window.matchMedia?.('(pointer: fine)').addEventListener?.('change', (event) => { finePointer.value = event.matches })
  watch(desktopUi, (on) => document.documentElement.classList.toggle('ui-desktop', on), { immediate: true })
}
