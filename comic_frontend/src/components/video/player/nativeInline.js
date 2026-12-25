// 安卓 App：原生播放器放在详情页的播放器位置里，网页负责把那块地方钉在顶栏下面、告诉外壳它在哪里。
// 原生画面盖在网页上面，跟着网页滚动会慢半拍，所以放的时候位置固定不动，下面的内容照常滚。
import { nativeInlinePlayer, nativePost } from '@/runtime/nativeHost'

// 弹层后面的半透明遮罩：盖住画面没关系，弹层本身碰到画面才要让开
const MASKS = '.van-overlay, .f-dialog-smoke, .f-pane-scrim, .f-menu-catcher'
const POLL_MS = 200

export function useNativeInline(rootRef) {
  let stage = null
  let timer = 0
  let frame = 0
  let last = ''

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

  /** 有弹层、菜单、大图盖在画面上 */
  function covered(root, box) {
    for (const fx of [0.06, 0.35, 0.65, 0.94]) {
      for (const fy of [0.08, 0.5, 0.92]) {
        const hit = document.elementFromPoint(box.left + box.width * fx, box.top + box.height * fy)
        if (hit && !root.contains(hit) && !hit.contains(root) && !hit.matches(MASKS) && !hit.closest('.van-toast')) return true
      }
    }
    return false
  }

  function measure() {
    const root = rootRef.value
    if (!root?.isConnected) return null
    stage?.style.setProperty('--inline-top', `${barBottom(root)}px`)
    const box = root.getBoundingClientRect()
    if (box.width < 1 || box.height < 1) return null
    const scale = window.devicePixelRatio || 1
    return {
      x: Math.round(box.left * scale),
      y: Math.round(box.top * scale),
      w: Math.round(box.width * scale),
      h: Math.round(box.height * scale),
      hidden: covered(root, box)
    }
  }

  function send() {
    frame = 0
    if (!stage) return
    const rect = measure()
    if (!rect) return
    const key = JSON.stringify(rect)
    if (key === last) return
    last = key
    nativePost('player.layout', rect)
  }

  const schedule = () => { if (!frame) frame = requestAnimationFrame(send) }

  /** 开始放：腾好位置，返回位置（随 player.open 一起发）；这个外壳不会窗口播放时返回 null */
  function start() {
    if (!nativeInlinePlayer) return null
    if (!stage) {
      stage = rootRef.value?.closest('.video-stage') || null
      if (!stage) return null
      stage.classList.add('is-native-inline')
      timer = setInterval(send, POLL_MS)
      window.addEventListener('scroll', schedule, { passive: true })
      window.addEventListener('resize', schedule)
    }
    const rect = measure()
    last = JSON.stringify(rect)
    return rect
  }

  function stop() {
    if (!stage) return
    stage.classList.remove('is-native-inline')
    stage.style.removeProperty('--inline-top')
    stage = null
    clearInterval(timer)
    cancelAnimationFrame(frame)
    frame = 0
    window.removeEventListener('scroll', schedule)
    window.removeEventListener('resize', schedule)
  }

  return { start, stop }
}
