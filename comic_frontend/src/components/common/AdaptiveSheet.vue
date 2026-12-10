<template>
  <FDialog
    v-if="desktopUi"
    :open="show"
    :title="title"
    :primary-text="primaryText"
    :close-text="closeText"
    :primary-disabled="primaryDisabled"
    :busy="busy"
    :wide="wide"
    @update:open="emit('update:show', $event)"
    @primary="emit('primary')"
  >
    <div class="adaptive-sheet">
      <slot />
    </div>
  </FDialog>
  <van-popup v-else v-bind="$attrs" :show="show" @update:show="emit('update:show', $event)">
    <slot />
  </van-popup>
</template>

<script setup>
// 手机版是底部弹层（van-popup，position / round / style 等照常传），桌面版是 Fluent 对话框：
// 标题在左上，主按钮和「取消」在底部。弹层里原来的 van-nav-bar 只在手机版显示（v-if="!desktopUi"）。
import FDialog from '@/desktop/ui/FDialog.vue'
import { desktopUi } from '@/desktop/desktopUi'

defineOptions({ inheritAttrs: false })
defineProps({
  show: { type: Boolean, default: false },
  title: { type: String, default: '' },
  primaryText: { type: String, default: '' },
  closeText: { type: String, default: '取消' },
  primaryDisabled: { type: Boolean, default: false },
  busy: { type: Boolean, default: false },
  wide: { type: Boolean, default: false }
})
const emit = defineEmits(['update:show', 'primary'])
</script>
