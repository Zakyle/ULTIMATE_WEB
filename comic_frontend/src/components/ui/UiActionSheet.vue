<template>
  <FDialog
    v-if="desktopUi"
    :open="show"
    :title="title || description || '请选择'"
    primary-text=""
    :close-text="cancelText || '取消'"
    light-dismiss
    @update:open="emit('update:show', $event)"
    @close="emit('cancel')"
  >
    <p v-if="title && description" class="ui-action-sheet__desc">{{ description }}</p>
    <div v-if="$slots.default" class="ui-action-sheet__custom"><slot /></div>
    <div v-if="actions.length" class="ui-action-sheet" role="menu">
      <button
        v-for="(action, index) in actions"
        :key="index"
        type="button"
        role="menuitem"
        class="ui-action-sheet__item"
        :class="{ 'is-danger': isDanger(action) }"
        :disabled="action.disabled || action.loading"
        :style="action.color && !isDanger(action) ? { color: action.color } : undefined"
        @click="select(action, index)"
      >
        <span class="ui-action-sheet__name">{{ action.name }}</span>
        <span v-if="action.subname" class="ui-action-sheet__sub">{{ action.subname }}</span>
      </button>
    </div>
  </FDialog>
  <van-action-sheet
    v-else
    v-bind="$attrs"
    :show="show"
    :actions="actions"
    :title="title"
    :description="description"
    :cancel-text="cancelText"
    :close-on-click-action="closeOnClickAction"
    @update:show="emit('update:show', $event)"
    @select="(action, index) => emit('select', action, index)"
    @cancel="emit('cancel')"
  >
    <template v-if="$slots.default" #default><slot /></template>
  </van-action-sheet>
</template>

<script setup>
// 动作面板：手机版照旧 van-action-sheet（底部弹出）；桌面版是 Fluent 对话框里的一列选项。
// 详情页「更多」这类有锚点的菜单，桌面版应直接用 overlays.js 的 showActionMenu；
// 这里兜底的是由代码弹出、没有锚点的选择（如选择下载器）。
import FDialog from '@/desktop/ui/FDialog.vue'
import { desktopUi } from '@/desktop/desktopUi'

defineOptions({ inheritAttrs: false })
const props = defineProps({
  show: { type: Boolean, default: false },
  actions: { type: Array, default: () => [] },
  title: { type: String, default: '' },
  description: { type: String, default: '' },
  cancelText: { type: String, default: '' },
  closeOnClickAction: { type: Boolean, default: false }
})
const emit = defineEmits(['update:show', 'select', 'cancel'])

function isDanger(action) {
  return /danger|#ee0a24|red/i.test(String(action.color || '')) || action.value === 'trash' || action.value === 'delete'
}

function select(action, index) {
  emit('select', action, index)
  // 桌面版选完就关（Vant 默认不关，页面通常会在 select 里自己关；这里统一关掉免得留着）
  if (props.show) emit('update:show', false)
}
</script>

<style>
.ui-action-sheet {
  display: flex;
  flex-direction: column;
  gap: 2px;
  margin: 0 -12px;
}
.ui-action-sheet__desc {
  margin: -4px 0 12px;
  color: var(--f-text-2);
  font: 400 13px/18px var(--f-font);
}
.ui-action-sheet__item {
  display: flex;
  flex-direction: column;
  align-items: flex-start;
  min-height: 36px;
  padding: 7px 12px;
  border: 0;
  border-radius: var(--f-radius-control);
  background: transparent;
  color: var(--f-text-1);
  font: 400 14px/20px var(--f-font);
  text-align: left;
  cursor: default;
}
.ui-action-sheet__item:hover:not(:disabled) { background: var(--f-subtle-hover); }
.ui-action-sheet__item:active:not(:disabled) { background: var(--f-subtle-pressed); }
.ui-action-sheet__item:disabled { color: var(--f-text-disabled); }
.ui-action-sheet__item.is-danger { color: var(--f-danger); }
.ui-action-sheet__sub { color: var(--f-text-2); font-size: 12px; line-height: 16px; }
.ui-action-sheet__custom { display: flex; flex-direction: column; gap: 8px; }
</style>
