<template>
  <!-- 整页的滚动条：浮在内容右边，不占宽度，背景（窗口材质 / 壁纸）能一直铺到窗口边。
       键盘和滚轮仍由浏览器处理，这里只画滑块并接管拖动、点按 -->
  <div
    v-show="overflowing"
    ref="trackRef"
    class="f-page-bar"
    :class="{ 'is-dragging': dragging, 'is-scrolling': scrolling }"
    aria-hidden="true"
    @pointerdown="onDown"
    @pointermove="onMove"
    @pointerup="onUp"
    @pointercancel="onUp"
  >
    <span ref="thumbRef" class="f-page-bar__thumb" />
  </div>
</template>

<script setup>
import { onMounted, onUnmounted, ref } from 'vue'

const MIN_THUMB = 40

const trackRef = ref(null)
const thumbRef = ref(null)
const overflowing = ref(false)
const scrolling = ref(false)
const dragging = ref(false)

const root = document.documentElement
let frame = 0
let idleTimer = 0
let observer = null
let grabOffset = 0

// 滑块的大小和位置；轨道的高度由样式决定：从标题栏下面到窗口底部
function measure() {
  const track = trackRef.value.clientHeight
  const view = root.clientHeight
  const total = root.scrollHeight
  const size = Math.max(MIN_THUMB, Math.round(track * view / total))
  return { track, size, room: Math.max(1, track - size), range: Math.max(1, total - view) }
}

function update() {
  frame = 0
  if (!trackRef.value) return
  const more = root.scrollHeight - root.clientHeight > 1
  overflowing.value = more
  if (!more) return
  // 刚从隐藏变成显示时轨道还没有高度，下一帧再算
  if (!trackRef.value.clientHeight) {
    schedule()
    return
  }
  const { size, room, range } = measure()
  const top = Math.min(1, Math.max(0, window.scrollY / range)) * room
  thumbRef.value.style.height = `${size}px`
  thumbRef.value.style.transform = `translateY(${top}px)`
}

function schedule() {
  if (!frame) frame = requestAnimationFrame(update)
}

function onScroll() {
  schedule()
  scrolling.value = true
  clearTimeout(idleTimer)
  idleTimer = setTimeout(() => { scrolling.value = false }, 900)
}

function scrollToThumb(clientY) {
  const { room, range } = measure()
  const top = clientY - trackRef.value.getBoundingClientRect().top - grabOffset
  window.scrollTo({ top: Math.min(1, Math.max(0, top / room)) * range, behavior: 'instant' })
}

// 按住滑块拖；点在空白处，滑块中心先跳到那里再继续拖
function onDown(event) {
  if (event.button !== 0) return
  event.preventDefault()
  const thumb = thumbRef.value.getBoundingClientRect()
  const inside = event.clientY >= thumb.top && event.clientY <= thumb.bottom
  grabOffset = inside ? event.clientY - thumb.top : thumb.height / 2
  dragging.value = true
  trackRef.value.setPointerCapture(event.pointerId)
  if (!inside) scrollToThumb(event.clientY)
}
function onMove(event) {
  if (dragging.value) scrollToThumb(event.clientY)
}
function onUp() {
  dragging.value = false
}

onMounted(() => {
  root.classList.add('f-own-scrollbar')
  window.addEventListener('scroll', onScroll, { passive: true })
  window.addEventListener('resize', schedule, { passive: true })
  // 内容变长变短（翻页、加载更多、换页面）时重新算
  observer = new ResizeObserver(schedule)
  observer.observe(document.body)
  schedule()
})

onUnmounted(() => {
  root.classList.remove('f-own-scrollbar')
  window.removeEventListener('scroll', onScroll)
  window.removeEventListener('resize', schedule)
  observer?.disconnect()
  cancelAnimationFrame(frame)
  clearTimeout(idleTimer)
})
</script>

<style scoped>
.f-page-bar {
  position: fixed;
  top: var(--f-titlebar-h);
  right: 0;
  bottom: 0;
  z-index: 240;
  width: 14px;
  touch-action: none;
  user-select: none;
}
.f-page-bar__thumb {
  position: absolute;
  top: 0;
  right: 0;
  width: 100%;
}
.f-page-bar__thumb::before {
  content: '';
  position: absolute;
  top: 4px;
  right: 4px;
  bottom: 4px;
  width: 4px;
  border-radius: 4px;
  background: color-mix(in srgb, var(--f-text-1) 30%, transparent);
  transition: width var(--f-fast) var(--f-ease), background var(--f-fast) var(--f-ease);
}
.f-page-bar:hover .f-page-bar__thumb::before,
.f-page-bar.is-dragging .f-page-bar__thumb::before {
  width: 8px;
  background: color-mix(in srgb, var(--f-text-1) 50%, transparent);
}

/* 触屏：滚动时才出现，停下来淡出；看得见的时候可以按住快速拖 */
:root.ui-touch .f-page-bar {
  width: 24px;
  opacity: 0;
  pointer-events: none;
  transition: opacity 240ms var(--f-ease);
}
:root.ui-touch .f-page-bar:is(.is-scrolling, .is-dragging) {
  opacity: 1;
  pointer-events: auto;
}
</style>
