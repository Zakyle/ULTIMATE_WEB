<template>
  <div v-if="desktopUi" class="ui-checkbox-group" :class="`is-${direction}`" role="group">
    <slot />
  </div>
  <van-checkbox-group
    v-else
    :model-value="modelValue"
    :disabled="disabled"
    :direction="direction"
    @update:model-value="onChange"
  >
    <slot />
  </van-checkbox-group>
</template>

<script setup>
// 复选框组：v-model 是选中项 name 的数组。桌面版把状态交给里面的 UiCheckbox（provide），手机版照旧 van-checkbox-group。
import { computed, provide } from 'vue'
import { desktopUi } from '@/desktop/desktopUi'
import { CHECKBOX_GROUP_KEY } from './checkboxGroup'

const props = defineProps({
  modelValue: { type: Array, default: () => [] },
  disabled: { type: Boolean, default: false },
  direction: { type: String, default: 'vertical' }
})
const emit = defineEmits(['update:modelValue', 'change'])

function onChange(value) {
  emit('update:modelValue', value)
  emit('change', value)
}

provide(CHECKBOX_GROUP_KEY, {
  disabled: computed(() => props.disabled),
  isChecked: (name) => props.modelValue.includes(name),
  toggle(name, checked) {
    const has = props.modelValue.includes(name)
    if (checked === has) return
    onChange(checked ? [...props.modelValue, name] : props.modelValue.filter((item) => item !== name))
  }
})
</script>

<style>
.ui-checkbox-group { display: flex; flex-direction: column; gap: 4px; }
.ui-checkbox-group.is-horizontal { flex-direction: row; flex-wrap: wrap; gap: 4px 16px; }
</style>
