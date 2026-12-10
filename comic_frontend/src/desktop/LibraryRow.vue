<template>
  <div class="lib-strip" :class="{ 'can-prev': canPrev, 'can-next': canNext, 'is-dragging': dragging }">
    <div
      ref="trackEl"
      class="lib-strip__track"
      @scroll.passive="update"
      @wheel="onWheel"
      @pointerdown="onPointerDown"
      @click.capture="onClickCapture"
      @dragstart.prevent
    >
      <slot />
    </div>
    <button type="button" class="lib-strip__nav is-prev" aria-label="向左滚动" tabindex="-1" @click="page(-1)">
      <span class="f-glyph" aria-hidden="true">&#xE76B;</span>
    </button>
    <button type="button" class="lib-strip__nav is-next" aria-label="向右滚动" tabindex="-1" @click="page(1)">
      <span class="f-glyph" aria-hidden="true">&#xE76C;</span>
    </button>
  </div>
</template>

<script setup>
import { nextTick, onActivated, onBeforeUnmount, onMounted, ref } from 'vue'

// 一排横着滚的卡片：左右两头悬停出箭头，一次翻一屏；竖滚轮在这里只有按住 Shift 才横着走；
// 鼠标按住可以左右拖，松手带一点惯性，拖过就不算点击
const trackEl = ref(null)
const canPrev = ref(false)
const canNext = ref(false)
let observer = null

// ---------- 鼠标拖动
const DRAG_THRESHOLD = 6
const dragging = ref(false)
let drag = null
let inertiaFrame = 0
let suppressClick = false

function stopInertia() {
  if (inertiaFrame) cancelAnimationFrame(inertiaFrame)
  inertiaFrame = 0
}

function onPointerDown(event) {
  if (event.pointerType !== 'mouse' || event.button !== 0) return
  stopInertia()
  const el = trackEl.value
  drag = { x: event.clientX, left: el.scrollLeft, id: event.pointerId, moved: false, lastX: event.clientX, lastT: performance.now(), v: 0 }
  window.addEventListener('pointermove', onPointerMove)
  window.addEventListener('pointerup', onPointerUp)
  window.addEventListener('pointercancel', onPointerUp)
}

function onPointerMove(event) {
  if (!drag || event.pointerId !== drag.id) return
  const dx = event.clientX - drag.x
  if (!drag.moved) {
    if (Math.abs(dx) < DRAG_THRESHOLD) return
    drag.moved = true
    dragging.value = true
    trackEl.value?.setPointerCapture?.(event.pointerId)
  }
  const now = performance.now()
  const dt = Math.max(1, now - drag.lastT)
  drag.v = 0.8 * ((event.clientX - drag.lastX) / dt) + 0.2 * drag.v
  drag.lastX = event.clientX
  drag.lastT = now
  trackEl.value.scrollLeft = drag.left - dx
}

function onPointerUp(event) {
  window.removeEventListener('pointermove', onPointerMove)
  window.removeEventListener('pointerup', onPointerUp)
  window.removeEventListener('pointercancel', onPointerUp)
  if (!drag) return
  const { moved, v, lastT } = drag
  drag = null
  dragging.value = false
  if (!moved) return
  suppressClick = true
  setTimeout(() => { suppressClick = false }, 0)
  if (event?.type === 'pointerup' && performance.now() - lastT < 80) startInertia(-v * 16)
}

// 松手时的速度（像素/帧）逐帧衰减
function startInertia(speed) {
  let velocity = speed
  const step = () => {
    const el = trackEl.value
    if (!el || Math.abs(velocity) < 0.5) { inertiaFrame = 0; return }
    el.scrollLeft += velocity
    velocity *= 0.94
    inertiaFrame = requestAnimationFrame(step)
  }
  inertiaFrame = requestAnimationFrame(step)
}

// 拖完松手那一下浏览器还会补一个 click，这里吞掉，免得拖完就打开了卡片
function onClickCapture(event) {
  if (!suppressClick) return
  event.preventDefault()
  event.stopPropagation()
  suppressClick = false
}

function update() {
  const el = trackEl.value
  if (!el) return
  canPrev.value = el.scrollLeft > 2
  canNext.value = el.scrollLeft + el.clientWidth < el.scrollWidth - 2
}

function page(direction) {
  const el = trackEl.value
  if (!el) return
  el.scrollBy({ left: direction * Math.max(200, el.clientWidth * 0.85), behavior: 'smooth' })
}

function onWheel(event) {
  // 触控板横向手势原样处理；Shift + 滚轮换成横向
  if (!event.shiftKey || Math.abs(event.deltaX) > 0) return
  event.preventDefault()
  trackEl.value?.scrollBy({ left: event.deltaY })
}

onMounted(() => {
  nextTick(update)
  observer = new ResizeObserver(update)
  if (trackEl.value) observer.observe(trackEl.value)
})
onActivated(() => nextTick(update))
onBeforeUnmount(() => {
  observer?.disconnect()
  stopInertia()
  onPointerUp()
})
</script>

<style scoped>
.lib-strip {
  position: relative;
}
.lib-strip__track {
  display: flex;
  gap: 14px;
  /* 留出卡片悬停上浮和阴影的空间 */
  margin: -8px calc(-1 * var(--layout-pad, 24px)) -18px;
  padding: 8px var(--layout-pad, 24px) 18px;
  overflow-x: auto;
  overflow-y: hidden;
  scroll-padding-inline: var(--layout-pad, 24px);
  scrollbar-width: none;
}
.lib-strip__track::-webkit-scrollbar { display: none; }
.lib-strip.is-dragging .lib-strip__track {
  cursor: grabbing;
  user-select: none;
}
/* 拖动时卡片不要跟着悬停上浮 */
.lib-strip.is-dragging .lib-strip__track :deep(*) { pointer-events: none; }

.lib-strip__nav {
  position: absolute;
  top: 0;
  bottom: 40px;
  z-index: 2;
  display: grid;
  place-items: center;
  width: 36px;
  padding: 0;
  border: 1px solid var(--f-flyout-stroke);
  border-radius: var(--f-radius-control);
  background: var(--f-flyout);
  color: var(--f-text-1);
  font-size: 12px;
  box-shadow: var(--f-shadow-tip);
  backdrop-filter: blur(20px);
  opacity: 0;
  pointer-events: none;
  cursor: default;
  transition: opacity var(--f-fast) var(--f-ease), background var(--f-fast) var(--f-ease);
}
.lib-strip__nav.is-prev { left: calc(-1 * var(--layout-pad, 24px) + 4px); }
.lib-strip__nav.is-next { right: calc(-1 * var(--layout-pad, 24px) + 4px); }
.lib-strip__nav:hover { background: var(--f-flyout-solid); }
.lib-strip.can-prev:hover .is-prev,
.lib-strip.can-next:hover .is-next {
  opacity: 1;
  pointer-events: auto;
}
</style>
