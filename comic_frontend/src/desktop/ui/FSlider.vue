<template>
  <span class="f-slider">
    <input
      type="range"
      :min="min"
      :max="max"
      :step="step"
      :value="modelValue"
      :aria-label="ariaLabel"
      :style="{ '--f-slider-fill': `${percent}%` }"
      @input="emit('update:modelValue', Number($event.target.value))"
    >
    <span v-if="showValue" class="f-slider__value">{{ display }}</span>
  </span>
</template>

<script setup>
// Fluent 滑块：强调色填充的轨道 + 带内圈的圆形滑钮
import { computed } from 'vue'

const props = defineProps({
  modelValue: { type: Number, default: 0 },
  min: { type: Number, default: 0 },
  max: { type: Number, default: 100 },
  step: { type: Number, default: 1 },
  unit: { type: String, default: '' },
  showValue: { type: Boolean, default: true },
  ariaLabel: { type: String, default: '' }
})
const emit = defineEmits(['update:modelValue'])

const percent = computed(() => {
  const span = props.max - props.min
  return span > 0 ? ((props.modelValue - props.min) / span) * 100 : 0
})
const display = computed(() => `${props.modelValue}${props.unit}`)
</script>

<style>
.f-slider {
  display: inline-flex;
  align-items: center;
  gap: 12px;
}
.f-slider input {
  width: 180px;
  height: 20px;
  margin: 0;
  background: transparent;
  -webkit-appearance: none;
  appearance: none;
}
.f-slider input::-webkit-slider-runnable-track {
  height: 4px;
  border-radius: 2px;
  background: linear-gradient(90deg, var(--f-accent) var(--f-slider-fill), var(--f-control-strong) var(--f-slider-fill));
}
.f-slider input::-webkit-slider-thumb {
  width: 20px;
  height: 20px;
  margin-top: -8px;
  border: 1px solid var(--f-control-stroke);
  border-radius: 50%;
  background: radial-gradient(circle, var(--f-accent) 0 5px, var(--f-card-solid) 5.5px);
  box-shadow: 0 1px 2px rgb(0 0 0 / 0.16);
  -webkit-appearance: none;
  transition: background var(--f-fast) var(--f-ease);
}
.f-slider input:hover::-webkit-slider-thumb {
  background: radial-gradient(circle, var(--f-accent) 0 6.5px, var(--f-card-solid) 7px);
}
.f-slider input:active::-webkit-slider-thumb {
  background: radial-gradient(circle, var(--f-accent) 0 4px, var(--f-card-solid) 4.5px);
}
.f-slider input:focus-visible { outline: none; }
.f-slider input:focus-visible::-webkit-slider-thumb { box-shadow: 0 0 0 2px var(--f-text-1); }
.f-slider__value {
  min-width: 44px;
  color: var(--f-text-2);
  font: 400 13px/18px var(--f-font);
  text-align: right;
  font-variant-numeric: tabular-nums;
}
</style>
