<template>
  <button
    ref="buttonRef"
    type="button"
    class="f-combo"
    :disabled="disabled"
    aria-haspopup="menu"
    :aria-label="ariaLabel || currentLabel"
    @click="open"
  >
    <span class="f-combo__value">{{ currentLabel }}</span>
    <i class="f-glyph f-combo__chevron" aria-hidden="true">&#xE70D;</i>
  </button>
</template>

<script setup>
// 下拉选择框：点开是菜单，当前项打勾。options: [{ value, label }]（也认 text）
import { computed, ref } from 'vue'
import { showMenu } from './overlays'

const props = defineProps({
  modelValue: { type: [String, Number, Boolean], default: '' },
  options: { type: Array, default: () => [] },
  placeholder: { type: String, default: '请选择' },
  disabled: { type: Boolean, default: false },
  ariaLabel: { type: String, default: '' }
})
const emit = defineEmits(['update:modelValue', 'change'])
const buttonRef = ref(null)

const labelOf = (option) => option?.label ?? option?.text ?? String(option?.value ?? '')
const currentLabel = computed(() => {
  const found = props.options.find((option) => option.value === props.modelValue)
  return found ? labelOf(found) : props.placeholder
})

function open() {
  showMenu(buttonRef.value, props.options.map((option) => ({
    label: labelOf(option),
    checked: option.value === props.modelValue,
    disabled: option.disabled,
    onClick: () => {
      if (option.value === props.modelValue) return
      emit('update:modelValue', option.value)
      emit('change', option.value)
    }
  })))
}
</script>

<style>
.f-combo {
  display: inline-flex;
  align-items: center;
  justify-content: space-between;
  gap: 12px;
  min-width: 140px;
  max-width: 100%;
  height: 32px;
  padding: 0 11px 0 12px;
  border: 1px solid var(--f-control-stroke);
  border-bottom-color: var(--f-control-stroke-bottom);
  border-radius: var(--f-radius-control);
  background: var(--f-control);
  background-clip: padding-box;
  color: var(--f-text-1);
  font: 400 14px/20px var(--f-font);
  text-align: left;
  cursor: default;
}
.f-combo:hover:not(:disabled) { background: var(--f-control-hover); }
.f-combo:active:not(:disabled) { background: var(--f-control-pressed); color: var(--f-text-2); }
.f-combo:disabled { color: var(--f-text-disabled); }
.f-combo__value {
  overflow: hidden;
  white-space: nowrap;
  text-overflow: ellipsis;
}
.f-combo__chevron { flex: none; color: var(--f-text-2); font-size: 11px; }
</style>
