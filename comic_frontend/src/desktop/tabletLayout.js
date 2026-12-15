// 平板用哪种界面：安卓 App 里的平板默认用桌面布局（宽屏、侧边导航），可以在设置里换回手机布局。
// 普通浏览器里的触屏平板默认仍是手机布局，同样可以手动改成桌面布局。只保存在这台设备。
import { ref } from 'vue'
import { isAndroidShell } from '@/runtime/androidShell'

const KEY = 'ulw.tablet.layout'
const hasWindow = typeof window !== 'undefined'

/** 屏幕短边 ≥ 600dp（安卓 sw600dp 的平板标准），和横竖屏无关 */
export const isTabletScreen = hasWindow && Math.min(window.screen?.width || 0, window.screen?.height || 0) >= 600

/** 触屏为主的设备（安卓 App 或没有鼠标的浏览器） */
export const isTouchDevice = hasWindow && (isAndroidShell || Boolean(window.matchMedia?.('(pointer: coarse)').matches && !window.matchMedia?.('(pointer: fine)').matches))

function readPref() {
  try {
    const value = localStorage.getItem(KEY)
    return value === 'desktop' || value === 'mobile' ? value : 'auto'
  } catch (_) {
    return 'auto'
  }
}

/** 'auto' | 'desktop' | 'mobile' */
export const tabletLayoutPref = ref(hasWindow ? readPref() : 'auto')

/** 这台设备能选平板布局（触屏平板）——设置页据此决定是否显示这一项 */
export const tabletLayoutSelectable = isTabletScreen && isTouchDevice

/** 当前是否让平板用桌面布局 */
export function tabletWantsDesktop(pref = tabletLayoutPref.value) {
  if (!tabletLayoutSelectable) return false
  if (pref === 'desktop') return true
  if (pref === 'mobile') return false
  return isAndroidShell
}

export function setTabletLayout(value) {
  const next = value === 'desktop' || value === 'mobile' ? value : 'auto'
  tabletLayoutPref.value = next
  try {
    if (next === 'auto') localStorage.removeItem(KEY)
    else localStorage.setItem(KEY, next)
  } catch (_) {
    // 存不了就只在这次打开里生效
  }
}
