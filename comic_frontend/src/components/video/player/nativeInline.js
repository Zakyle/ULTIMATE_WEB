// 安卓 App：原生播放器盖在详情页播放器的位置上，大小、圆角都和封面一样。
// 往下滚时它的上沿停在顶栏下面，下沿继续跟着页面走，画面随之缩小，缩到 min 就固定住。
// 滚动时网页不用报位置（报了也会慢半拍）：这里给的是它在整个页面里的位置，外壳按网页滚到哪里自己算（PlayerWindow.follow）。
// 缩小后两边和上面空出来的地方由 .video-shade 垫一层不透明的底色，页面内容从它后面滚过去。
import { nativeInlinePlayer, nativePost } from '@/runtime/nativeHost'

// 弹层后面的半透明遮罩：盖住画面没关系，弹层本身碰到画面才要让开
const MASKS = '.van-overlay, .f-dialog-smoke, .f-pane-scrim, .f-menu-catcher'
const POLL_MS = 200
// 固定住时离顶栏、离下面内容的空隙
const GAP = 10

export function useNativeInline(rootRef) {
  let timer = 0
  let frame = 0
  let last = ''
  let shade = null

  /** 顶栏（手机的返回栏、平板的标题栏）下沿 */
  function barBottom(root) {
    const bars = [root.closest('.video-detail')?.querySelector(':scope > .van-nav-bar, :scope > .ui-nav-bar'), document.querySelector('.f-titlebar')]
    let bottom = 0
    for (const bar of bars) {
      if (!bar) continue
      const style = getComputedStyle(bar)
      if (style.display === 'none' || !['sticky', 'fixed'].includes(style.position)) continue
      bottom = Math.max(bottom, (parseFloat(style.top) || 0) + bar.offsetHeight)
    }
    return bottom
  }

  /** 画面现在占的地方，和外壳算的一样 */
  function shown(box, pin, min) {
    if (box.top >= pin) return box
    const height = Math.max(min, box.bottom - pin)
    const width = box.width * height / box.height
    return { left: box.left + (box.width - width) / 2, top: pin, width, height }
  }

  /** 有弹层、菜单、大图盖在画面上 */
  function covered(root, { left, top, width, height }) {
    for (const fx of [0.06, 0.35, 0.65, 0.94]) {
      for (const fy of [0.08, 0.5, 0.92]) {
        const hit = document.elementFromPoint(left + width * fx, top + height * fy)
        if (hit && hit !== shade && !root.contains(hit) && !hit.contains(root) && !hit.matches(MASKS) && !hit.closest('.van-toast')) return true
      }
    }
    return false
  }

  function placeShade(stage, height, range) {
    // 左边是屏幕边（手机，只差页边距）就铺到头，是侧边栏就从侧边栏开始
    const { left } = stage.getBoundingClientRect()
    const style = `left:${left > 40 ? left : 0}px;right:0;--shade-height:${height}px;--shade-range:${range}px`
    if (shade.getAttribute('style') !== style) shade.setAttribute('style', style)
  }

  function measure() {
    const root = rootRef.value
    if (!root?.isConnected) return null
    const box = root.getBoundingClientRect()
    if (box.width < 1 || box.height < 1) return null
    const scale = window.devicePixelRatio || 1
    const top = box.top + window.scrollY
    const bar = barBottom(root)
    const pin = bar + Math.max(0, Math.min(GAP, top - bar))
    // 手机缩到七成；平板的窗口高，再小一点，下面留出大半屏
    const min = box.height * Math.min(0.7, Math.max(0.55, window.innerHeight * 0.36 / box.height))
    if (shade) placeShade(root.closest('.video-stage'), pin + min + GAP, top - pin + box.height - min)
    const card = root.closest('.video-player-section')
    return {
      x: Math.round((box.left + window.scrollX) * scale),
      y: Math.round(top * scale),
      w: Math.round(box.width * scale),
      h: Math.round(box.height * scale),
      pin: Math.round(pin * scale),
      min: Math.round(min * scale),
      radius: Math.round((card ? parseFloat(getComputedStyle(card).borderTopLeftRadius) || 0 : 0) * scale),
      hidden: covered(root, shown(box, pin, min))
    }
  }

  function send() {
    frame = 0
    if (!timer) return
    const rect = measure()
    if (!rect) return
    const key = JSON.stringify(rect)
    if (key === last) return
    last = key
    nativePost('player.layout', rect)
  }

  const schedule = () => { if (!frame) frame = requestAnimationFrame(send) }

  /** 开始放：返回位置（随 player.open 一起发）；这个外壳不会窗口播放时返回 null */
  function start() {
    const stage = rootRef.value?.closest('.video-stage')
    if (!nativeInlinePlayer || !stage) return null
    if (!shade) {
      shade = document.createElement('div')
      shade.className = 'video-shade'
      shade.setAttribute('aria-hidden', 'true')
    }
    if (shade.parentNode !== stage.parentNode) stage.before(shade)
    stage.classList.add('is-native-inline')
    const rect = measure()
    if (!rect) {
      stop()
      return null
    }
    last = JSON.stringify(rect)
    if (!timer) {
      timer = setInterval(send, POLL_MS)
      window.addEventListener('resize', schedule)
    }
    return rect
  }

  function stop() {
    shade?.nextElementSibling?.classList.remove('is-native-inline')
    shade?.remove()
    shade = null
    if (!timer) return
    clearInterval(timer)
    timer = 0
    cancelAnimationFrame(frame)
    frame = 0
    window.removeEventListener('resize', schedule)
  }

  return { start, stop }
}
