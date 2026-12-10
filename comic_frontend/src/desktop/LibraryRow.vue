<template>
  <div class="lib-strip" :class="{ 'can-prev': canPrev, 'can-next': canNext }">
    <div ref="trackEl" class="lib-strip__track" @scroll.passive="update" @wheel="onWheel">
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

// 一排横着滚的卡片：左右两头悬停出箭头，一次翻一屏；竖滚轮在这里只有按住 Shift 才横着走
const trackEl = ref(null)
const canPrev = ref(false)
const canNext = ref(false)
let observer = null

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
onBeforeUnmount(() => observer?.disconnect())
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
