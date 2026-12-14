<template>
  <div
    v-if="desktopUi"
    class="ui-rate"
    role="radiogroup"
    tabindex="0"
    :aria-label="`${ariaLabel}：${Number(modelValue) || 0} / ${count}`"
    @pointerleave="hover = null"
    @keydown.left.prevent="step(-1)"
    @keydown.down.prevent="step(-1)"
    @keydown.right.prevent="step(1)"
    @keydown.up.prevent="step(1)"
  >
    <!-- 和 van-rate 一样每颗星是 radio，aria-checked 表示这颗已点亮 -->
    <span
      v-for="index in count"
      :key="index"
      class="ui-rate__star"
      role="radio"
      :aria-checked="String((Number(modelValue) || 0) >= index)"
      :aria-label="`${index} 星`"
      @pointermove="(event) => onMove(event, index)"
      @click="(event) => onPick(event, index)"
    >
      <i class="f-glyph ui-rate__base" aria-hidden="true">&#xE734;</i>
      <i class="f-glyph ui-rate__fill" :style="{ width: `${fillOf(index) * 100}%` }" aria-hidden="true">&#xE735;</i>
    </span>
  </div>
  <van-rate
    v-else
    :model-value="Number(modelValue) || 0"
    :count="count"
    :allow-half="allowHalf"
    @update:model-value="emit('update:modelValue', $event)"
    @change="emit('change', $event)"
  />
</template>

<script setup>
// 星级评分：桌面版是 Fluent 星星（悬停预览，allow-half 时点星星左半边是半颗；方向键调），手机版照旧 van-rate。
import { computed, ref } from 'vue'
import { desktopUi } from '@/desktop/desktopUi'

const props = defineProps({
  modelValue: { type: [Number, String], default: 0 },
  count: { type: Number, default: 5 },
  allowHalf: { type: Boolean, default: false },
  ariaLabel: { type: String, default: '评分' }
})
const emit = defineEmits(['update:modelValue', 'change'])
const hover = ref(null)

const shown = computed(() => (hover.value ?? (Number(props.modelValue) || 0)))

function fillOf(index) {
  return Math.min(1, Math.max(0, shown.value - (index - 1)))
}

function valueAt(event, index) {
  if (!props.allowHalf) return index
  const rect = event.currentTarget.getBoundingClientRect()
  return event.clientX - rect.left < rect.width / 2 ? index - 0.5 : index
}

function onMove(event, index) {
  hover.value = valueAt(event, index)
}

function pick(value) {
  emit('update:modelValue', value)
  emit('change', value)
}

function onPick(event, index) {
  pick(valueAt(event, index))
}

function step(direction) {
  const unit = props.allowHalf ? 0.5 : 1
  const current = Number(props.modelValue) || 0
  pick(Math.min(props.count, Math.max(0, current + direction * unit)))
}
</script>

<style>
.ui-rate {
  display: inline-flex;
  gap: 4px;
  outline: none;
}
.ui-rate:focus-visible { box-shadow: 0 0 0 2px var(--f-focus-outer, var(--f-accent)); border-radius: 4px; }
.ui-rate__star {
  position: relative;
  display: inline-block;
  width: 20px;
  height: 20px;
  font-size: 20px;
  line-height: 20px;
  cursor: default;
}
.ui-rate__base,
.ui-rate__fill {
  position: absolute;
  top: 0;
  left: 0;
  font-style: normal;
}
.ui-rate__base { color: var(--f-text-3); }
.ui-rate__fill {
  overflow: hidden;
  color: #f7b500;
  white-space: nowrap;
}
</style>
