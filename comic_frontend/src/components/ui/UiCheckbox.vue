<template>
  <span
    v-if="desktopUi"
    class="ui-checkbox"
    :class="{ 'is-checked': checked, 'is-indeterminate': indeterminate && !checked, 'is-disabled': isDisabled, 'is-round': shape === 'round' }"
    role="checkbox"
    :aria-checked="indeterminate && !checked ? 'mixed' : checked"
    :aria-disabled="isDisabled || undefined"
    tabindex="0"
    @click="toggle"
    @keydown.space.prevent="toggle"
  >
    <span class="ui-checkbox__box" :style="boxStyle" aria-hidden="true">
      <i class="f-glyph">{{ checked ? '' : indeterminate ? '' : '' }}</i>
    </span>
    <span v-if="$slots.default" class="ui-checkbox__label"><slot /></span>
  </span>
  <van-checkbox
    v-else
    :model-value="modelValue"
    :name="name"
    :disabled="disabled"
    :shape="shape"
    :icon-size="iconSize"
    :indeterminate="indeterminate"
    @update:model-value="onModel"
  >
    <slot />
  </van-checkbox>
</template>

<script setup>
// 复选框：桌面版是 Fluent 方形复选框，手机版照旧 van-checkbox。
// 单独用时 v-model 是布尔值；放在 UiCheckboxGroup 里时用 name，选中状态由组管理。@click 透传。
import { computed, inject } from 'vue'
import { desktopUi } from '@/desktop/desktopUi'
import { CHECKBOX_GROUP_KEY } from './checkboxGroup'

const props = defineProps({
  modelValue: { type: Boolean, default: undefined },
  name: { type: [String, Number], default: undefined },
  disabled: { type: Boolean, default: false },
  shape: { type: String, default: 'round' },
  iconSize: { type: [Number, String], default: undefined },
  indeterminate: { type: Boolean, default: false }
})
const emit = defineEmits(['update:modelValue', 'change'])
const group = inject(CHECKBOX_GROUP_KEY, null)

const inGroup = computed(() => Boolean(group) && props.name !== undefined && props.modelValue === undefined)
const checked = computed(() => (inGroup.value ? group.isChecked(props.name) : Boolean(props.modelValue)))
const isDisabled = computed(() => props.disabled || Boolean(group?.disabled?.value))
const boxStyle = computed(() => {
  if (props.iconSize === undefined || props.iconSize === '') return undefined
  const size = typeof props.iconSize === 'number' || /^\d+$/.test(String(props.iconSize)) ? `${props.iconSize}px` : props.iconSize
  return { width: size, height: size }
})

function onModel(value) {
  emit('update:modelValue', value)
  emit('change', value)
}

function toggle() {
  if (isDisabled.value) return
  const next = !checked.value
  if (inGroup.value) group.toggle(props.name, next)
  else onModel(next)
}
</script>

<style>
.ui-checkbox {
  display: inline-flex;
  align-items: center;
  gap: 8px;
  min-height: 20px;
  color: var(--f-text-1);
  font: 400 14px/20px var(--f-font);
  cursor: default;
  user-select: none;
  outline: none;
}
.ui-checkbox__box {
  display: grid;
  flex: none;
  place-items: center;
  width: 20px;
  height: 20px;
  border: 1px solid var(--f-control-strong);
  border-radius: 4px;
  background: var(--f-control);
  color: var(--f-accent-text);
  transition: background var(--f-fast) var(--f-ease), border-color var(--f-fast) var(--f-ease);
}
.ui-checkbox__box .f-glyph { font-size: 12px; }
.ui-checkbox:hover .ui-checkbox__box { background: var(--f-control-hover); }
.ui-checkbox.is-checked .ui-checkbox__box,
.ui-checkbox.is-indeterminate .ui-checkbox__box {
  border-color: var(--f-accent);
  background: var(--f-accent);
}
.ui-checkbox.is-checked:hover .ui-checkbox__box,
.ui-checkbox.is-indeterminate:hover .ui-checkbox__box { background: var(--f-accent-hover); }
.ui-checkbox:focus-visible .ui-checkbox__box { box-shadow: 0 0 0 2px var(--f-focus-outer, var(--f-accent)); }
.ui-checkbox.is-disabled { opacity: 0.5; }
</style>
