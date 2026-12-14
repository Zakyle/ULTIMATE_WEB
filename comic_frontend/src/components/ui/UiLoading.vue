<template>
  <span v-if="desktopUi" class="ui-loading" :class="{ 'is-vertical': vertical }" role="status">
    <FSpinner :size="spinnerSize" :style="color ? { stroke: color } : undefined" />
    <span v-if="$slots.default" class="ui-loading__text"><slot /></span>
  </span>
  <van-loading v-else :size="size" :type="type" :color="color" :vertical="vertical">
    <slot />
  </van-loading>
</template>

<script setup>
// 加载中：桌面版 Fluent 进度环（FSpinner），手机版照旧 van-loading。
import { computed } from 'vue'
import FSpinner from '@/desktop/ui/FSpinner.vue'
import { desktopUi } from '@/desktop/desktopUi'

const props = defineProps({
  size: { type: [Number, String], default: undefined },
  type: { type: String, default: 'circular' },
  color: { type: String, default: undefined },
  vertical: { type: Boolean, default: false }
})
const spinnerSize = computed(() => {
  const value = parseFloat(String(props.size ?? ''))
  return Number.isFinite(value) && value > 0 ? value : 24
})
</script>

<style>
.ui-loading {
  display: inline-flex;
  align-items: center;
  justify-content: center;
  gap: 8px;
  color: var(--f-text-2);
  font: 400 13px/18px var(--f-font);
}
.ui-loading.is-vertical { flex-direction: column; }
</style>
