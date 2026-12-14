<template>
  <FToggle
    v-if="desktopUi"
    class="ui-switch"
    :class="{ 'is-loading': loading }"
    :model-value="Boolean(modelValue)"
    :disabled="disabled || loading"
    @update:model-value="onChange"
  />
  <van-switch
    v-else
    :model-value="modelValue"
    :disabled="disabled"
    :loading="loading"
    :size="size"
    @update:model-value="onChange"
  />
</template>

<script setup>
// 开关：桌面版 Fluent 拨动开关（FToggle），手机版照旧 van-switch。v-model / @change 同 Vant。
import FToggle from '@/desktop/ui/FToggle.vue'
import { desktopUi } from '@/desktop/desktopUi'

defineProps({
  modelValue: { type: Boolean, default: false },
  disabled: { type: Boolean, default: false },
  loading: { type: Boolean, default: false },
  size: { type: [Number, String], default: undefined }
})
const emit = defineEmits(['update:modelValue', 'change'])

function onChange(value) {
  emit('update:modelValue', value)
  emit('change', value)
}
</script>

<style>
.ui-switch.is-loading { opacity: 0.6; }
</style>
