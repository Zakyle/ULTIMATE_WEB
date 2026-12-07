// 触屏手势（只处理 pointerType 为 touch / pen 的事件，鼠标交给播放器原来的单击 / 双击）：
// - 单击：显示 / 隐藏控制栏；双击：左侧快退、右侧快进、中间暂停 / 播放
// - 左右滑：拖进度（松手才跳，中间显示预览图和目标时间）
// - 全屏时左半边上下滑调亮度、右半边上下滑调音量
// - 长按：临时倍速播放，按住不放左右移动选倍数，松手恢复
// 参数参考西瓜播放器 mobile 插件 / ArtPlayer：整屏宽度对应 6 分钟（短片按全长），长按 450ms 触发。
import { ref } from 'vue'

const MOVE_THRESHOLD = 10
const PRESS_DELAY = 450
const DOUBLE_TAP_MS = 260
const SEEK_SPAN_SECONDS = 360
const PRESS_STEP_PX = 44

export function useTouchGestures(options) {
  const hud = ref(null)
  let state = null
  let tapTimer = 0
  let lastTap = null

  function clamp(v, lo, hi) {
    return Math.max(lo, Math.min(hi, v))
  }

  function zoneOf(x, rect) {
    const ratio = (x - rect.left) / rect.width
    return ratio < 0.35 ? 'left' : ratio > 0.65 ? 'right' : 'center'
  }

  function onPointerDown(event) {
    if (event.pointerType === 'mouse') return false
    const rect = options.getRect()
    if (!rect) return false
    state = {
      id: event.pointerId,
      x: event.clientX,
      y: event.clientY,
      rect,
      mode: '',
      moved: false,
      startValue: 0,
      pressTimer: 0
    }
    if (options.locked()) return true
    state.pressTimer = setTimeout(startPress, PRESS_DELAY)
    event.currentTarget?.setPointerCapture?.(event.pointerId)
    return true
  }

  function startPress() {
    if (!state || state.moved || !options.canPress()) return
    clearTimeout(tapTimer)
    lastTap = null
    const rates = options.pressRates()
    const base = Math.max(0, rates.indexOf(options.pressRate()))
    state.mode = 'press'
    state.pressBase = base
    state.pressIndex = base
    navigator.vibrate?.(12)
    options.setTempRate(rates[base])
    hud.value = { type: 'press', rate: rates[base], rates }
  }

  function decideMode(dx, dy) {
    const { rect } = state
    if (Math.abs(dx) >= Math.abs(dy)) return options.canSeek() ? 'seek' : 'none'
    if (!options.canVertical()) return 'none'
    return state.x - rect.left < rect.width / 2 ? 'brightness' : 'volume'
  }

  function onPointerMove(event) {
    if (!state || event.pointerId !== state.id || options.locked()) return
    const dx = event.clientX - state.x
    const dy = event.clientY - state.y
    if (state.mode === 'press') {
      const rates = options.pressRates()
      const index = clamp(state.pressBase + Math.round(dx / PRESS_STEP_PX), 0, rates.length - 1)
      if (index !== state.pressIndex) {
        state.pressIndex = index
        options.setTempRate(rates[index])
        navigator.vibrate?.(8)
        hud.value = { type: 'press', rate: rates[index], rates }
      }
      return
    }
    if (!state.moved) {
      if (Math.hypot(dx, dy) < MOVE_THRESHOLD) return
      state.moved = true
      clearTimeout(state.pressTimer)
      state.mode = decideMode(dx, dy)
      if (state.mode === 'seek') state.startValue = options.currentTime()
      if (state.mode === 'brightness') state.startValue = options.brightness.get()
      if (state.mode === 'volume') state.startValue = options.volume.get()
    }
    const { rect } = state
    if (state.mode === 'seek') {
      const duration = options.duration()
      if (!duration) return
      const span = Math.min(duration, SEEK_SPAN_SECONDS)
      const time = clamp(state.startValue + (dx / rect.width) * span, 0, Math.max(0, duration - 0.5))
      state.target = time
      hud.value = { type: 'seek', time, delta: time - state.startValue, duration }
      options.onSeekPreview?.(time)
    } else if (state.mode === 'brightness' || state.mode === 'volume') {
      const value = clamp(state.startValue - dy / (rect.height * 0.75), 0, 1)
      options[state.mode].set(value)
      hud.value = { type: state.mode, value }
    }
  }

  function finish(event, cancelled = false) {
    if (!state || (event && event.pointerId !== state.id)) return
    const current = state
    state = null
    clearTimeout(current.pressTimer)
    if (current.mode === 'press') {
      options.setTempRate(null)
      hud.value = null
      return
    }
    if (current.mode === 'seek' && Number.isFinite(current.target) && !cancelled) {
      options.commitSeek(current.target)
    }
    if (current.moved) {
      setTimeout(() => { hud.value = null }, current.mode === 'seek' ? 0 : 500)
      return
    }
    if (cancelled) return
    // 单击 / 双击
    const now = Date.now()
    if (!options.locked() && lastTap && now - lastTap.t < DOUBLE_TAP_MS && Math.hypot(current.x - lastTap.x, current.y - lastTap.y) < 60) {
      clearTimeout(tapTimer)
      lastTap = null
      options.onDoubleTap(zoneOf(current.x, current.rect))
      return
    }
    lastTap = { t: now, x: current.x, y: current.y }
    clearTimeout(tapTimer)
    tapTimer = setTimeout(() => {
      lastTap = null
      options.onTap()
    }, options.locked() ? 0 : DOUBLE_TAP_MS)
  }

  function onPointerUp(event) {
    finish(event, false)
  }

  function onPointerCancel(event) {
    // 浏览器接管了滚动（非全屏时竖向滑动）
    finish(event, true)
  }

  function dispose() {
    clearTimeout(tapTimer)
    if (state) clearTimeout(state.pressTimer)
    state = null
  }

  return { hud, onPointerDown, onPointerMove, onPointerUp, onPointerCancel, dispose }
}
