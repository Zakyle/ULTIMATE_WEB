<template>
  <transition name="f-cmdbar">
    <div v-if="show ?? count > 0" class="f-cmdbar" role="toolbar" :aria-label="label">
      <span class="f-cmdbar__count">已选 {{ count }} 项</span>
      <slot />
      <FButton v-tip="'清除选择（Esc）'" variant="subtle" glyph="&#xE711;" aria-label="清除选择" @click="emit('clear')" />
    </div>
  </transition>
</template>

<script setup>
// 多选后浮在内容区底部中间的命令栏：「已选 N 项」+ 操作按钮 + 清除选择
import FButton from './FButton.vue'
import { vTip } from './overlays'

defineProps({
  count: { type: Number, default: 0 },
  // 不传时有选中项才显示；本地库的批量管理模式下没选也要显示
  show: { type: Boolean, default: undefined },
  label: { type: String, default: '对选中的项目操作' }
})
const emit = defineEmits(['clear'])
</script>

<style>
.f-cmdbar {
  position: fixed;
  left: calc(50vw + var(--f-pane-w, 0px) / 2);
  bottom: 24px;
  z-index: 40;
  display: flex;
  align-items: center;
  gap: 8px;
  padding: 8px 8px 8px 16px;
  border: 1px solid var(--f-flyout-stroke);
  border-radius: var(--f-radius-overlay);
  background: var(--f-flyout-solid);
  box-shadow: var(--f-shadow-flyout);
  transform: translateX(-50%);
}
.pane-compact .f-cmdbar { left: calc(50vw + var(--f-pane-compact-w, 0px) / 2); }
.f-cmdbar__count {
  margin-right: 8px;
  color: var(--f-text-1);
  font: 600 14px/20px var(--f-font);
  white-space: nowrap;
}
.f-cmdbar-enter-active { transition: opacity var(--f-fast) var(--f-ease), transform var(--f-normal) var(--f-ease); }
.f-cmdbar-leave-active { transition: opacity 120ms linear; }
.f-cmdbar-enter-from { opacity: 0; transform: translate(-50%, 16px); }
.f-cmdbar-leave-to { opacity: 0; }
</style>
