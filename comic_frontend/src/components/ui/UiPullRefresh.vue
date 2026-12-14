<template>
  <div v-if="desktopUi" class="ui-pull-refresh"><slot /></div>
  <van-pull-refresh
    v-else
    :model-value="modelValue"
    :disabled="disabled"
    :success-text="successText"
    @update:model-value="emit('update:modelValue', $event)"
    @refresh="emit('refresh')"
  >
    <slot />
  </van-pull-refresh>
</template>

<script setup>
// 下拉刷新：只有手机版有（van-pull-refresh）；桌面版用鼠标，没有下拉，直接是个普通容器。
import { desktopUi } from '@/desktop/desktopUi'

defineProps({
  modelValue: { type: Boolean, default: false },
  disabled: { type: Boolean, default: false },
  successText: { type: String, default: '' }
})
const emit = defineEmits(['update:modelValue', 'refresh'])
</script>
