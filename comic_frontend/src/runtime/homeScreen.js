// iPhone / iPad「添加到主屏幕」：刘海与状态栏配色、输入框聚焦不放大。其他环境只更新 theme-color。
import { isAndroidShell } from './androidShell'

const READER_ROUTES = ['ComicReader', 'RecommendationReader']

export const isIos = typeof navigator !== 'undefined' && !isAndroidShell
  && (/iPhone|iPad|iPod/.test(navigator.userAgent) || (navigator.platform === 'MacIntel' && navigator.maxTouchPoints > 1))
const isStandalone = typeof window !== 'undefined'
  && (navigator.standalone === true || window.matchMedia?.('(display-mode: standalone)').matches)

/** 状态栏颜色：阅读器里用黑色，其余跟随主题背景 */
export function syncThemeColor() {
  const meta = document.querySelector('meta[name="theme-color"]')
  if (!meta) return
  if (document.documentElement.classList.contains('ulw-reader')) {
    meta.content = '#000000'
    return
  }
  const color = getComputedStyle(document.documentElement).getPropertyValue('--surface-0').trim()
  if (color) meta.content = color
}

export function setupHomeScreen(router) {
  const root = document.documentElement
  if (isIos) {
    root.classList.add('ulw-ios')
    // 字号小于 16px 的输入框聚焦时 iOS 会放大页面且不还原；iOS 的双指缩放不受 maximum-scale 影响
    const viewport = document.querySelector('meta[name="viewport"]')
    if (viewport) viewport.content += ', maximum-scale=1'
    if (isStandalone) root.classList.add('ulw-standalone')
  }
  router.afterEach((to) => {
    root.classList.toggle('ulw-reader', READER_ROUTES.includes(String(to.name || '')))
    syncThemeColor()
  })
}
