<template>
  <teleport v-if="desktopUi" to="body">
    <transition name="ui-preview">
      <div
        v-if="show && images.length"
        ref="rootRef"
        class="ui-preview"
        role="dialog"
        aria-modal="true"
        aria-label="图片预览"
        tabindex="-1"
        @keydown.esc.stop="close"
        @keydown.left.prevent="go(-1)"
        @keydown.right.prevent="go(1)"
        @wheel.prevent="onWheel"
        @click.self="close"
      >
        <img :key="current" class="ui-preview__img" :src="images[current]" alt="" draggable="false" @click.self="close">
        <span class="ui-preview__count">{{ current + 1 }} / {{ images.length }}</span>
        <button type="button" class="ui-preview__btn is-close f-glyph" aria-label="关闭（Esc）" @click="close">&#xE711;</button>
        <button
          v-if="images.length > 1"
          type="button"
          class="ui-preview__btn is-prev f-glyph"
          aria-label="上一张（←）"
          :disabled="current === 0"
          @click="go(-1)"
        >&#xE76B;</button>
        <button
          v-if="images.length > 1"
          type="button"
          class="ui-preview__btn is-next f-glyph"
          aria-label="下一张（→）"
          :disabled="current >= images.length - 1"
          @click="go(1)"
        >&#xE76C;</button>
      </div>
    </transition>
  </teleport>
  <van-image-preview
    v-else
    :show="show"
    :images="images"
    :start-position="startPosition"
    :closeable="closeable"
    :close-icon="closeIcon"
    @update:show="emit('update:show', $event)"
    @change="emit('change', $event)"
  />
</template>

<script setup>
// 图片预览：桌面版是全窗口的看图层（←/→ 或滚轮翻页，Esc 或点空白处关闭，显示页码），手机版照旧 van-image-preview。
import { nextTick, ref, watch } from 'vue'
import { desktopUi } from '@/desktop/desktopUi'

const props = defineProps({
  show: { type: Boolean, default: false },
  images: { type: Array, default: () => [] },
  startPosition: { type: Number, default: 0 },
  closeable: { type: Boolean, default: false },
  closeIcon: { type: String, default: 'clear' }
})
const emit = defineEmits(['update:show', 'change'])
const current = ref(0)
const rootRef = ref(null)
let wheelAt = 0

watch(() => props.show, async (value) => {
  if (!value) return
  current.value = Math.min(Math.max(0, props.startPosition), Math.max(0, props.images.length - 1))
  await nextTick()
  rootRef.value?.focus()
})

function close() {
  emit('update:show', false)
}

function go(step) {
  const next = Math.min(Math.max(0, current.value + step), props.images.length - 1)
  if (next === current.value) return
  current.value = next
  emit('change', next)
}

function onWheel(event) {
  // 触控板一次滑动会连发很多次，间隔太近的只算一次
  const now = Date.now()
  if (now - wheelAt < 220 || Math.abs(event.deltaY) < 8) return
  wheelAt = now
  go(event.deltaY > 0 ? 1 : -1)
}
</script>

<style>
.ui-preview {
  position: fixed;
  inset: 0;
  z-index: 3200;
  display: grid;
  place-items: center;
  background: rgb(0 0 0 / 0.88);
  outline: none;
}
.ui-preview__img {
  max-width: calc(100vw - 160px);
  max-height: calc(100vh - 96px);
  object-fit: contain;
  box-shadow: 0 16px 48px rgb(0 0 0 / 0.5);
  user-select: none;
}
.ui-preview__count {
  position: absolute;
  bottom: 20px;
  left: 50%;
  padding: 4px 12px;
  border-radius: 12px;
  background: rgb(255 255 255 / 0.12);
  color: #fff;
  font: 400 13px/18px var(--f-font);
  transform: translateX(-50%);
}
.ui-preview__btn {
  position: absolute;
  display: grid;
  place-items: center;
  width: 44px;
  height: 44px;
  border: 0;
  border-radius: 50%;
  background: rgb(255 255 255 / 0.1);
  color: #fff;
  font-size: 16px;
  cursor: default;
  transition: background var(--f-fast) var(--f-ease);
}
.ui-preview__btn:hover:not(:disabled) { background: rgb(255 255 255 / 0.22); }
.ui-preview__btn:disabled { opacity: 0.3; }
.ui-preview__btn.is-close { top: 20px; right: 20px; }
.ui-preview__btn.is-prev { left: 24px; top: 50%; transform: translateY(-50%); }
.ui-preview__btn.is-next { right: 24px; top: 50%; transform: translateY(-50%); }
.ui-preview-enter-active,
.ui-preview-leave-active { transition: opacity var(--f-fast) var(--f-ease); }
.ui-preview-enter-from,
.ui-preview-leave-to { opacity: 0; }
</style>
