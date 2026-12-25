// 安卓 App：原生播放器盖在详情页播放器的位置上，大小、圆角都和封面一样，跟着页面一起滚。
// 滚动时网页不用报位置（报了也会慢半拍）：这里给的是它在整个页面里的位置，外壳按网页滚到哪里自己减。
import { nativeInlinePlayer, nativePost } from '@/runtime/nativeHost'

// 弹层后面的半透明遮罩：盖住画面没关系，弹层本身碰到画面才要让开
const MASKS = '.van-overlay, .f-dialog-smoke, .f-pane-scrim, .f-menu-catcher'
const POLL_MS = 200

export function useNativeInline(rootRef) {
  let timer = 0
  let frame = 0
  let last = ''

  /** 顶栏（手机的返回栏、平板的标题栏）下沿：画面滚到它下面的部分要裁掉 */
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

  /** 有弹层、菜单、大图盖在画面露出来的部分上 */
  function covered(root, box, clip) {
    const top = Math.max(box.top, clip)
    const bottom = Math.min(box.bottom, window.innerHeight)
    if (bottom - top < 8) return false
    for (const fx of [0.06, 0.35, 0.65, 0.94]) {
      for (const fy of [0.08, 0.5, 0.92]) {
        const hit = document.elementFromPoint(box.left + box.width * fx, top + (bottom - top) * fy)
        if (hit && !root.contains(hit) && !hit.contains(root) && !hit.matches(MASKS) && !hit.closest('.van-toast')) return true
      }
    }
    return false
  }

  function measure() {
    const root = rootRef.value
    if (!root?.isConnected) return null
    const box = root.getBoundingClientRect()
    if (box.width < 1 || box.height < 1) return null
    const scale = window.devicePixelRatio || 1
    const clip = barBottom(root)
    const card = root.closest('.video-player-section')
    return {
      x: Math.round((box.left + window.scrollX) * scale),
      y: Math.round((box.top + window.scrollY) * scale),
      w: Math.round(box.width * scale),
      h: Math.round(box.height * scale),
      clip: Math.round(clip * scale),
      radius: Math.round((card ? parseFloat(getComputedStyle(card).borderTopLeftRadius) || 0 : 0) * scale),
      hidden: covered(root, box, clip)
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
    if (!nativeInlinePlayer || !rootRef.value?.closest('.video-stage')) return null
    const rect = measure()
    if (!rect) return null
    last = JSON.stringify(rect)
    if (!timer) {
      timer = setInterval(send, POLL_MS)
      window.addEventListener('resize', schedule)
    }
    return rect
  }

  function stop() {
    if (!timer) return
    clearInterval(timer)
    timer = 0
    cancelAnimationFrame(frame)
    frame = 0
    window.removeEventListener('resize', schedule)
  }

  return { start, stop }
}
