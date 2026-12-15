// 桌面版界面开关：Ultimate 桌面窗口里一律用；浏览器里够宽、用鼠标时也用；
// 安卓 App 里的平板默认也用（触屏版桌面布局，见 tabletLayout.js，可在设置里换回手机布局）；
// 手机、iOS App 继续用原来的移动版界面。
import { computed, ref, watch } from 'vue'
import { isDesktopShell } from '@/runtime/desktopShell'
import { isIosApp } from '@/runtime/iosShell'
import { isAndroidShell } from '@/runtime/androidShell'
import { isTouchDevice, tabletLayoutPref, tabletWantsDesktop } from './tabletLayout'

const ENTER_WIDTH = 1024
// 已经是桌面版时窗口拖窄一点不来回切换，窄到这里以下才换回移动版
const LEAVE_WIDTH = 900

const hasWindow = typeof window !== 'undefined'
const inShell = ref(hasWindow && isDesktopShell())
const width = ref(hasWindow ? window.innerWidth : 0)
const finePointer = ref(hasWindow && Boolean(window.matchMedia?.('(pointer: fine)').matches))
let current = false

export const desktopUi = computed(() => {
  if (isIosApp) return (current = false)
  if (inShell.value) return (current = true)
  // 平板：横竖屏都用同一种布局，不随宽度来回切换
  if (tabletWantsDesktop(tabletLayoutPref.value)) return (current = true)
  if (isAndroidShell) return (current = false)
  const limit = current ? LEAVE_WIDTH : ENTER_WIDTH
  return (current = finePointer.value && width.value >= limit)
})

/** 桌面布局 + 触屏（安卓平板）：按钮加大、悬停才出现的东西常显、提示气泡不弹 */
export const touchDesktopUi = computed(() => desktopUi.value && !inShell.value && isTouchDevice)

if (hasWindow) {
  window.addEventListener('resize', () => { width.value = window.innerWidth }, { passive: true })
  window.addEventListener('pywebviewready', () => { inShell.value = true })
  window.matchMedia?.('(pointer: fine)').addEventListener?.('change', (event) => { finePointer.value = event.matches })
  watch(desktopUi, (on) => document.documentElement.classList.toggle('ui-desktop', on), { immediate: true })
  watch(touchDesktopUi, (on) => document.documentElement.classList.toggle('ui-touch', on), { immediate: true })
}
