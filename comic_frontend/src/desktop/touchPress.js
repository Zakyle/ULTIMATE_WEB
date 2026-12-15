// 触屏按下反馈：手指按到卡片、按钮上时加 .is-pressed，抬起 / 取消 / 开始滚动时去掉。
// 不只靠 CSS 的 :active —— 安卓 WebView 为了区分点按和滚动会推迟 :active，按下去要等一下才有反应。
// 样式在 touch.css 里（html.ui-touch 下才有）。

const PRESSABLE = [
  '.media-card', '.lib-card', '.f-tile', '.lib-hero__art',
  '.f-btn', '.tb-btn', '.pn-mode__btn', '.lib-btn', '.tib', '.lib-hero__step',
  '.nav-item', '.f-menu__item', '.f-pivot__item', '.f-settings-card', '.mg-stat'
].join(',')
const CARD = '.media-card, .lib-card, .f-tile'
const MOVE_CANCEL = 10 // 手指移动超过这么多像素就算滚动，不再显示按下

let pressed = []
let start = null

function clear() {
  for (const el of pressed) el.classList.remove('is-pressed')
  pressed = []
  start = null
}

function onDown(event) {
  if (event.pointerType !== 'touch' || !document.documentElement.classList.contains('ui-touch')) return
  clear()
  const target = event.target instanceof Element ? event.target.closest(PRESSABLE) : null
  if (!target || target.matches(':disabled, [aria-disabled="true"]')) return
  pressed = [target]
  // 按的是卡片本身（不是卡片里的按钮）时，卡片整体缩小
  if (!target.matches(CARD)) {
    const card = target.closest(CARD)
    if (card && !target.matches('button, a, .f-btn')) pressed.push(card)
  }
  start = { x: event.clientX, y: event.clientY, id: event.pointerId }
  for (const el of pressed) el.classList.add('is-pressed')
}

function onMove(event) {
  if (!start || event.pointerId !== start.id) return
  if (Math.hypot(event.clientX - start.x, event.clientY - start.y) > MOVE_CANCEL) clear()
}

export function installTouchPress() {
  if (typeof window === 'undefined' || window.__ulwTouchPress) return
  window.__ulwTouchPress = true
  document.addEventListener('pointerdown', onDown, { passive: true, capture: true })
  document.addEventListener('pointermove', onMove, { passive: true, capture: true })
  for (const type of ['pointerup', 'pointercancel']) {
    document.addEventListener(type, () => {
      // 稍等一下再弹回，快速点一下也看得到按下的效果
      const list = pressed
      start = null
      setTimeout(() => {
        for (const el of list) el.classList.remove('is-pressed')
        if (pressed === list) pressed = []
      }, 80)
    }, { passive: true, capture: true })
  }
  window.addEventListener('scroll', clear, { passive: true, capture: true })
  window.addEventListener('blur', clear)
}
