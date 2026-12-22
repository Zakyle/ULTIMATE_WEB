// iOS App 的切页动画：画面由 App 来动（推入、退出、从封面放大、侧滑返回），网页只管切内容。
// 顺序：切之前 page.prepare（App 给旧页面拍一张盖住）→ 网页换成新页面 → page.run（开始动）。
import { nextTick } from 'vue'
import { isFolderMove, pageReady } from './pageReady'
import { iosCall, iosPost, isIosApp, onIosEvent } from './iosShell'
import { isNativeRoute } from './iosNative'

export const TAB_ROOTS = new Set(['Home', 'Library', 'Preview', 'RandomFeed', 'TeleDriveImport', 'Subscribe', 'Mine'])
const READERS = new Set(['ComicReader', 'RecommendationReader'])
// 从封面放大进入的页面
const ZOOM_TARGETS = new Set(['ComicDetail', 'VideoDetail', 'RecommendationDetail', 'VideoRecommendationDetail'])
const COVER = '.media-cover, .van-image, img'
// 在这些东西上横着划，不当作返回
const NO_SWIPE = 'input, textarea, .van-slider, .van-swipe, .van-swipe-cell, .van-rate, .vp, video, .floating-mode-switch, [data-no-swipe]'
const EDGE = 28

let tapped = null
let popped = false
let replacing = false
let swiping = false

// 必须比 vue-router 的 popstate 监听更早注册（本模块在 createWebHistory 之前加载）
if (isIosApp) window.addEventListener('popstate', () => { popped = true }, true)

const position = () => Number(window.history.state?.position) || 0

export function overlayOpen() {
  return Array.from(document.querySelectorAll('.van-overlay, .reader-panel-mask')).some((el) => (
    el.getClientRects().length && getComputedStyle(el).display !== 'none' && !el.className.includes('leave-active')
  ))
}

function scrollsSideways(el) {
  if (el.scrollWidth <= el.clientWidth + 4) return false
  return ['auto', 'scroll'].includes(getComputedStyle(el).overflowX)
}

/** 从手指按下的地方往右划，能不能返回上一页 */
function canSwipeBack(event, routeName) {
  if (event.touches.length !== 1 || overlayOpen()) return false
  if (event.touches[0].clientX < EDGE) return true
  if (READERS.has(routeName) || event.target.closest?.(NO_SWIPE)) return false
  for (let el = event.target; el && el !== document.body; el = el.parentElement) {
    if (scrollsSideways(el)) return false
  }
  return true
}

/** 刚点的封面在屏幕上的位置 */
function tappedCover(to) {
  if (!tapped || !ZOOM_TARGETS.has(String(to.name)) || performance.now() - tapped.at > 1500) return null
  const card = tapped.target.closest?.('[class*="card"], [class*="item"], li, a')
  const cover = tapped.target.closest?.(COVER) || card?.querySelector(COVER)
  const box = cover?.getBoundingClientRect()
  if (!box || box.width < 40 || box.height < 40 || box.bottom < 0 || box.top > window.innerHeight) return null
  return { x: box.left, y: box.top, width: box.width, height: box.height, radius: parseFloat(getComputedStyle(cover).borderTopLeftRadius) || 12 }
}

function nextFrame() {
  return new Promise((resolve) => requestAnimationFrame(() => requestAnimationFrame(resolve)))
}

export function setupIosPages(router) {
  if (!isIosApp) return

  const replace = router.replace.bind(router)
  router.replace = (...args) => {
    replacing = true
    return replace(...args).finally(() => { replacing = false })
  }
  document.addEventListener('click', (event) => { tapped = { target: event.target, at: performance.now() } }, true)
  document.addEventListener('touchstart', (event) => {
    iosPost('page.swipe', { ok: canSwipeBack(event, String(router.currentRoute.value.name)) })
  }, { capture: true, passive: true })

  onIosEvent((type) => {
    if (type !== 'page.back') return
    swiping = true
    router.back()
    // 页面没让走（比如有没保存的内容）：把盖着的画面撤掉
    setTimeout(() => {
      if (!swiping) return
      swiping = false
      iosPost('page.cancel')
    }, 1500)
  })

  let last = position()
  let prepared = false

  router.beforeEach(() => {
    // 侧滑返回时画面已经动完了
    prepared = false
  })

  router.beforeResolve(async (to, from) => {
    const back = popped
    popped = false
    // 原生页面盖着的时候网页怎么换都看不见
    if (isNativeRoute(to) || isNativeRoute(from) || to.query.web === '1' && from.name === to.name) return
    if (swiping || !from.matched.length || (to.path === from.path && !isFolderMove(to, from)) || replacing) return
    const delta = back ? position() - last : 1
    let kind = delta < 0 ? 'pop' : 'push'
    // 点路径回到上级文件夹，但浏览记录里没有它
    if (kind === 'push' && isFolderMove(to, from) && String(from.query.folder || '').startsWith(String(to.query.folder || ''))) kind = 'up'
    if (to.name !== from.name && TAB_ROOTS.has(String(to.name)) && TAB_ROOTS.has(String(from.name))) kind = 'tab'
    if (to.name === 'Login' || from.name === 'Login') kind = 'tab'
    prepared = true
    await iosCall('page.prepare', { kind, count: Math.abs(delta), cover: kind === 'push' ? tappedCover(to) : null })
  })

  router.afterEach(async (_to, _from, failure) => {
    const fromSwipe = swiping
    swiping = false
    popped = false
    if (failure) {
      if (prepared || fromSwipe) iosPost('page.cancel')
      prepared = false
      return
    }
    last = position()
    if (!prepared && !fromSwipe) return
    prepared = false
    await nextTick()
    await pageReady()
    await nextFrame()
    iosPost('page.run')
  })
}
