// 框选：在网格的空白处按住鼠标拖出一个矩形，碰到的卡片都选上（按住 Ctrl 是在已选的基础上追加）。
// 卡片需要带 data-select-id；滚动时框跟着页面走（按文档坐标算）。
import { onBeforeUnmount } from 'vue'

const MIN_DRAG = 6

export function useMarqueeSelect({ container, enabled, onSelect }) {
  let start = null
  let box = null
  let additive = false
  let lastPointer = null
  let autoScroll = 0

  function docPoint(event) {
    return { x: event.clientX + window.scrollX, y: event.clientY + window.scrollY }
  }

  function draw(current) {
    const left = Math.min(start.x, current.x) - window.scrollX
    const top = Math.min(start.y, current.y) - window.scrollY
    const width = Math.abs(current.x - start.x)
    const height = Math.abs(current.y - start.y)
    if (!box) {
      if (width < MIN_DRAG && height < MIN_DRAG) return null
      box = document.createElement('div')
      box.className = 'f-marquee'
      document.body.appendChild(box)
      document.documentElement.classList.add('f-marquee-active')
    }
    Object.assign(box.style, { left: `${left}px`, top: `${top}px`, width: `${width}px`, height: `${height}px` })
    return { left, top, right: left + width, bottom: top + height }
  }

  function hits(rect) {
    const ids = []
    container.value?.querySelectorAll('[data-select-id]').forEach((el) => {
      const r = el.getBoundingClientRect()
      if (r.right > rect.left && r.left < rect.right && r.bottom > rect.top && r.top < rect.bottom) {
        ids.push(el.dataset.selectId)
      }
    })
    return ids
  }

  function update() {
    if (!start || !lastPointer) return
    const rect = draw(docPoint(lastPointer))
    if (rect) onSelect(hits(rect), { additive, final: false })
  }

  function onMove(event) {
    lastPointer = event
    update()
    // 拖到窗口上下边缘时自动滚动
    const edge = 48
    const speed = event.clientY > window.innerHeight - edge ? 18 : event.clientY < edge + 48 ? -18 : 0
    cancelAnimationFrame(autoScroll)
    if (speed && box) {
      const step = () => {
        window.scrollBy(0, speed)
        update()
        autoScroll = requestAnimationFrame(step)
      }
      autoScroll = requestAnimationFrame(step)
    }
  }

  function end(event) {
    cancelAnimationFrame(autoScroll)
    window.removeEventListener('pointermove', onMove)
    window.removeEventListener('pointerup', end)
    window.removeEventListener('pointercancel', end)
    if (box && start) {
      const rect = draw(docPoint(event))
      onSelect(hits(rect), { additive, final: true })
      // 松手时的 click 不要再触发卡片 / 空白处的点击
      window.addEventListener('click', swallow, { capture: true, once: true })
      setTimeout(() => window.removeEventListener('click', swallow, { capture: true }), 0)
    }
    box?.remove()
    box = null
    start = null
    document.documentElement.classList.remove('f-marquee-active')
  }

  function swallow(event) {
    event.stopPropagation()
    event.preventDefault()
  }

  function onPointerDown(event) {
    if (!enabled() || event.button !== 0 || event.pointerType === 'touch') return
    // 只从空白处开始：卡片、按钮、输入框上按下是正常的点击
    if (event.target.closest('[data-select-id], button, a, input, textarea, select, label, [role="button"]')) return
    start = docPoint(event)
    additive = event.ctrlKey || event.metaKey || event.shiftKey
    lastPointer = event
    window.addEventListener('pointermove', onMove)
    window.addEventListener('pointerup', end)
    window.addEventListener('pointercancel', end)
  }

  onBeforeUnmount(() => {
    if (start) end({ clientX: 0, clientY: 0 })
  })

  return { onPointerDown }
}
