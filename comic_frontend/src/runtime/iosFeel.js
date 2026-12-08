// iOS App 的手感：震动反馈、底部弹层可以往下拖着关。
import { iosPost, isIosApp } from './iosShell'
import { closeTopOverlay } from './overlayBack'

const TICK = '.van-switch, .van-checkbox, .van-radio, .van-rate__item, .van-tab, .van-stepper button, [role="switch"], [role="tab"], '
  + '.mode-switch, .segment-tab, .actions-group--views button'
const TAP = '.favorite-btn, .van-swipe-cell__right, .van-dialog__confirm, .van-action-sheet__item'

const SHEET = '.van-popup--bottom'
const NO_DRAG = 'input, textarea, select, .van-slider, .van-picker, .van-rate, .van-swipe, [draggable="true"], [data-no-drag]'
const CURVE = 'cubic-bezier(0.32, 0.72, 0, 1)'

export function iosHaptic(style = 'tick') {
  iosPost('haptic', { style })
}

function scrollerOf(target, sheet) {
  for (let el = target; el && el !== sheet.parentElement; el = el.parentElement) {
    if (el.scrollHeight > el.clientHeight + 2 && ['auto', 'scroll'].includes(getComputedStyle(el).overflowY)) return el
  }
  return null
}

function overlayFor(sheet) {
  const prev = sheet.previousElementSibling
  return prev?.classList.contains('van-overlay') ? prev : null
}

function setupSheetDrag() {
  let drag = null

  document.addEventListener('touchstart', (event) => {
    drag = null
    const sheet = event.target.closest?.(SHEET)
    if (!sheet || window.innerWidth >= 768 || event.touches.length !== 1 || event.target.closest(NO_DRAG)) return
    const touch = event.touches[0]
    drag = {
      sheet,
      overlay: overlayFor(sheet),
      scroller: scrollerOf(event.target, sheet),
      x: touch.clientX,
      y: touch.clientY,
      startY: 0,
      dy: 0,
      active: false,
      at: performance.now(),
      speed: 0
    }
  }, { capture: true, passive: true })

  document.addEventListener('touchmove', (event) => {
    if (!drag) return
    const touch = event.touches[0]
    const dx = touch.clientX - drag.x
    const dy = touch.clientY - drag.y
    if (!drag.active) {
      if (Math.abs(dx) < 6 && Math.abs(dy) < 6) return
      // 往上、横着划，或者里面的列表没到顶：照常滚动
      if (dy <= Math.abs(dx) || (drag.scroller && drag.scroller.scrollTop > 0)) {
        drag = null
        return
      }
      drag.active = true
      drag.startY = touch.clientY
      drag.sheet.style.transition = 'none'
      if (drag.overlay) drag.overlay.style.transition = 'none'
    }
    event.preventDefault()
    event.stopPropagation()
    const next = Math.max(0, touch.clientY - drag.startY)
    const now = performance.now()
    drag.speed = drag.speed * 0.4 + ((next - drag.dy) / Math.max(1, now - drag.at)) * 0.6
    drag.at = now
    drag.dy = next
    drag.sheet.style.transform = `translate3d(0, ${next}px, 0)`
    if (drag.overlay) drag.overlay.style.opacity = String(Math.max(0, 1 - next / drag.sheet.offsetHeight))
  }, { capture: true, passive: false })

  const end = () => {
    const current = drag
    drag = null
    if (!current?.active) return
    const { sheet, overlay, dy, speed } = current
    const close = speed > 0.5 || (dy > sheet.offsetHeight * 0.35 && speed > -0.2)
    sheet.style.transition = `transform 0.3s ${CURVE}`
    if (overlay) overlay.style.transition = 'opacity 0.25s ease'
    const reset = () => {
      sheet.style.transition = ''
      sheet.style.transform = ''
      if (overlay) {
        overlay.style.transition = ''
        overlay.style.opacity = ''
      }
    }
    if (!close) {
      sheet.style.transform = 'translate3d(0, 0, 0)'
      if (overlay) overlay.style.opacity = '1'
      setTimeout(reset, 320)
      return
    }
    sheet.style.transform = 'translate3d(0, 100%, 0)'
    if (overlay) overlay.style.opacity = '0'
    setTimeout(closeTopOverlay, 200)
    // 等它自己的关闭动画也走完再还原；关不掉的弹层会滑回来
    setTimeout(reset, 900)
  }
  document.addEventListener('touchend', end, true)
  document.addEventListener('touchcancel', end, true)
}

export function setupIosFeel() {
  if (!isIosApp) return
  document.addEventListener('click', (event) => {
    if (event.target.closest?.(TAP)) iosHaptic('tap')
    else if (event.target.closest?.(TICK)) iosHaptic('tick')
  }, true)
  setupSheetDrag()
}
