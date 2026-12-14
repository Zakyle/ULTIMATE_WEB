<template>
  <UiModal
    :show="show"
    round
    position="center"
    class="cover-crop-popup"
    teleport="body"
    :close-on-click-overlay="!saving"
    @update:show="(value) => emit('update:show', value)"
    @opened="onOpened"
  >
    <div class="crop-editor">
      <div class="crop-head">
        <div>
          <div class="crop-title">调整封面显示区域</div>
          <div class="crop-hint">拖动框选择要显示的部分，拖四个角或滚动滚轮缩放</div>
        </div>
        <button type="button" class="crop-close" aria-label="关闭" @click="emit('update:show', false)">
          <UiIcon name="cross" />
        </button>
      </div>

      <div class="crop-body">
        <div class="crop-stage" @wheel.prevent="onWheel">
          <div class="crop-canvas">
          <img
            ref="imgRef"
            :src="src"
            class="crop-source"
            alt=""
            draggable="false"
            @load="onImageLoad"
          >
          <div
            v-if="frame"
            class="crop-frame"
            :style="frameStyle"
            @pointerdown="(event) => startDrag(event, 'move')"
          >
            <span class="crop-grid" aria-hidden="true" />
            <span
              v-for="corner in CORNERS"
              :key="corner"
              class="crop-handle"
              :class="corner"
              @pointerdown.stop="(event) => startDrag(event, corner)"
            />
          </div>
          </div>
        </div>

        <div class="crop-side">
          <div class="preview-label">卡片预览</div>
          <div class="crop-preview" :style="{ aspectRatio: String(aspect) }" v-cover-crop="draftCrop">
            <img :src="src" alt="">
          </div>
        </div>
      </div>

      <div class="crop-actions">
        <UiButton size="small" plain :disabled="saving" @click="emit('save', null)">恢复默认</UiButton>
        <span class="crop-spacer" />
        <UiButton size="small" :disabled="saving" @click="emit('update:show', false)">取消</UiButton>
        <UiButton size="small" type="primary" :loading="saving" :disabled="!frame" @click="save">保存</UiButton>
      </div>
    </div>
  </UiModal>
</template>

<script setup>
import { computed, nextTick, onBeforeUnmount, ref, watch } from 'vue'
import { normalizeCoverCrop } from '@/utils/coverCrop'
import { UiButton, UiIcon, UiModal } from '@/components/ui'

const props = defineProps({
  show: { type: Boolean, default: false },
  src: { type: String, default: '' },
  // 卡片封面框的宽高比（宽 / 高），框按这个比例锁定
  aspect: { type: Number, default: 2 / 3 },
  crop: { type: Object, default: null },
  // 没有框选过时，默认框放在哪：和卡片默认显示的一致（横版视频封面默认显示右半边）
  defaultAlign: { type: String, default: 'center' },
  saving: { type: Boolean, default: false }
})

const emit = defineEmits(['update:show', 'save'])

const CORNERS = ['nw', 'ne', 'sw', 'se']
const MIN_SIZE = 24

const imgRef = ref(null)
const display = ref({ w: 0, h: 0 })
// 框，单位是显示尺寸下的像素
const frame = ref(null)
let drag = null

const frameStyle = computed(() => {
  const f = frame.value
  if (!f) return {}
  return { left: `${f.x}px`, top: `${f.y}px`, width: `${f.w}px`, height: `${f.h}px` }
})

const draftCrop = computed(() => {
  const f = frame.value
  const { w, h } = display.value
  if (!f || !w || !h) return null
  return normalizeCoverCrop({ x: f.x / w, y: f.y / h, w: f.w / w, h: f.h / h })
})

/** 显示尺寸下，宽 / 高（像素）的比例：卡片比例。 */
function fitSize(maxW, maxH) {
  let w = maxW
  let h = w / props.aspect
  if (h > maxH) {
    h = maxH
    w = h * props.aspect
  }
  return { w, h }
}

function clampFrame(f) {
  const { w: dw, h: dh } = display.value
  const size = fitSize(Math.min(f.w, dw), Math.min(f.h, dh))
  const w = Math.max(Math.min(size.w, dw), Math.min(MIN_SIZE, dw))
  const h = w / props.aspect
  return {
    w,
    h,
    x: Math.min(Math.max(f.x, 0), dw - w),
    y: Math.min(Math.max(f.y, 0), dh - h)
  }
}

function initFrame() {
  const img = imgRef.value
  if (!img || !img.naturalWidth) return
  display.value = { w: img.clientWidth, h: img.clientHeight }
  const { w: dw, h: dh } = display.value
  const saved = normalizeCoverCrop(props.crop)
  if (saved) {
    // 已保存的框按中心还原，比例对不上时按卡片比例收一下
    const cx = (saved.x + saved.w / 2) * dw
    const cy = (saved.y + saved.h / 2) * dh
    const size = fitSize(saved.w * dw, saved.h * dh)
    frame.value = clampFrame({ x: cx - size.w / 2, y: cy - size.h / 2, w: size.w, h: size.h })
    return
  }
  const size = fitSize(dw, dh)
  // 横版视频封面（封底 + 书脊 + 封面拼图）卡片默认显示右半边
  const alignRight = props.defaultAlign === 'right' && img.naturalWidth / img.naturalHeight > 1.2
  const x = alignRight ? dw - size.w : (dw - size.w) / 2
  frame.value = clampFrame({ x, y: (dh - size.h) / 2, w: size.w, h: size.h })
}

function onImageLoad() {
  initFrame()
}

function onOpened() {
  nextTick(() => {
    if (imgRef.value?.complete) initFrame()
  })
}

watch(() => [props.show, props.src], ([show]) => {
  if (!show) {
    frame.value = null
    return
  }
  nextTick(() => {
    if (imgRef.value?.complete) initFrame()
  })
})

function startDrag(event, mode) {
  if (!frame.value || event.button > 0) return
  event.preventDefault()
  drag = { mode, startX: event.clientX, startY: event.clientY, origin: { ...frame.value } }
  window.addEventListener('pointermove', onDragMove)
  window.addEventListener('pointerup', stopDrag)
  window.addEventListener('pointercancel', stopDrag)
}

function onDragMove(event) {
  if (!drag) return
  const dx = event.clientX - drag.startX
  const dy = event.clientY - drag.startY
  const o = drag.origin
  if (drag.mode === 'move') {
    frame.value = clampFrame({ ...o, x: o.x + dx, y: o.y + dy })
    return
  }
  // 拖角：对角固定，宽高按卡片比例联动，取拖动幅度大的方向
  const { w: dw, h: dh } = display.value
  const east = drag.mode.includes('e')
  const south = drag.mode.includes('s')
  const anchorX = east ? o.x : o.x + o.w
  const anchorY = south ? o.y : o.y + o.h
  const rawW = east ? o.w + dx : o.w - dx
  const rawH = south ? o.h + dy : o.h - dy
  let w = Math.max(rawW, rawH * props.aspect, MIN_SIZE)
  const maxW = Math.min(east ? dw - anchorX : anchorX, (south ? dh - anchorY : anchorY) * props.aspect)
  w = Math.min(w, maxW)
  const h = w / props.aspect
  frame.value = {
    w,
    h,
    x: east ? anchorX : anchorX - w,
    y: south ? anchorY : anchorY - h
  }
}

function stopDrag() {
  drag = null
  window.removeEventListener('pointermove', onDragMove)
  window.removeEventListener('pointerup', stopDrag)
  window.removeEventListener('pointercancel', stopDrag)
}

function onWheel(event) {
  const f = frame.value
  if (!f) return
  const factor = event.deltaY > 0 ? 1.06 : 1 / 1.06
  const w = f.w * factor
  const h = w / props.aspect
  frame.value = clampFrame({ x: f.x + (f.w - w) / 2, y: f.y + (f.h - h) / 2, w, h })
}

function save() {
  emit('save', draftCrop.value)
}

onBeforeUnmount(stopDrag)
</script>

<style scoped>
.cover-crop-popup {
  width: min(92vw, 860px);
  max-height: 92vh;
  overflow: hidden;
}

/* 桌面版是 Fluent 对话框外壳（UiModal），宽度由内容决定 */
html.ui-desktop .crop-editor {
  box-sizing: border-box;
  width: min(calc(100vw - 48px), 860px);
}

.crop-editor {
  display: flex;
  flex-direction: column;
  gap: 14px;
  padding: 18px 20px 16px;
}

.crop-head {
  display: flex;
  align-items: flex-start;
  justify-content: space-between;
  gap: 12px;
}

.crop-title {
  color: var(--text-strong);
  font-size: 16px;
  font-weight: 650;
}

.crop-hint {
  margin-top: 3px;
  color: var(--text-tertiary);
  font-size: 12px;
}

.crop-close {
  display: inline-flex;
  padding: 4px;
  border: 0;
  background: none;
  color: var(--text-tertiary);
  font-size: 18px;
  cursor: pointer;
}

.crop-body {
  display: flex;
  align-items: flex-start;
  gap: 18px;
}

.crop-stage {
  position: relative;
  flex: 1;
  min-width: 0;
  display: flex;
  justify-content: center;
  overflow: hidden;
  border-radius: var(--radius-md);
  background: var(--surface-sunken);
  user-select: none;
  touch-action: none;
}

.crop-source {
  display: block;
  max-width: 100%;
  max-height: 62vh;
  pointer-events: none;
}

.crop-frame {
  position: absolute;
  border: 2px solid #fff;
  border-radius: 2px;
  box-shadow: 0 0 0 9999px rgba(0, 0, 0, 0.55), 0 0 0 1px rgba(0, 0, 0, 0.35) inset;
  cursor: move;
  touch-action: none;
}

/* 图片和框放在同一个容器里，框的坐标相对图片 */
.crop-canvas {
  max-width: 100%;
  position: relative;
  line-height: 0;
}

.crop-grid {
  position: absolute;
  inset: 0;
  background:
    linear-gradient(to right, transparent 33.2%, rgba(255, 255, 255, 0.35) 33.3%, transparent 33.5%,
      transparent 66.5%, rgba(255, 255, 255, 0.35) 66.6%, transparent 66.8%),
    linear-gradient(to bottom, transparent 33.2%, rgba(255, 255, 255, 0.35) 33.3%, transparent 33.5%,
      transparent 66.5%, rgba(255, 255, 255, 0.35) 66.6%, transparent 66.8%);
  pointer-events: none;
}

.crop-handle {
  position: absolute;
  width: 14px;
  height: 14px;
  border: 2px solid #fff;
  border-radius: 3px;
  background: var(--brand-500, #6d5dfc);
}

.crop-handle.nw { left: -8px; top: -8px; cursor: nwse-resize; }
.crop-handle.ne { right: -8px; top: -8px; cursor: nesw-resize; }
.crop-handle.sw { left: -8px; bottom: -8px; cursor: nesw-resize; }
.crop-handle.se { right: -8px; bottom: -8px; cursor: nwse-resize; }

.crop-side {
  flex: 0 0 140px;
  display: flex;
  flex-direction: column;
  gap: 8px;
}

.preview-label {
  color: var(--text-tertiary);
  font-size: 12px;
}

.crop-preview {
  position: relative;
  width: 100%;
  overflow: hidden;
  border: 1px solid var(--border-soft);
  border-radius: var(--radius-md);
  background: var(--surface-sunken);
}

.crop-preview img {
  display: block;
  width: 100%;
  height: 100%;
  object-fit: cover;
}

.crop-actions {
  display: flex;
  align-items: center;
  gap: 8px;
}

.crop-spacer {
  flex: 1;
}

@media (max-width: 767px) {
  .crop-body {
    flex-direction: column;
  }

  .crop-side {
    flex-basis: auto;
    width: 110px;
  }
}
</style>
