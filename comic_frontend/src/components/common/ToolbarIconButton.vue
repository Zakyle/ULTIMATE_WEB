<template>
  <button
    type="button"
    class="tib toolbar-action-btn"
    :class="{ 'is-active': active, 'tip-end': tipAlign === 'end' }"
    :aria-label="label"
    :aria-pressed="pressable ? String(Boolean(active)) : undefined"
    :data-tip="tip || label"
    @click="$emit('click', $event)"
  >
    <slot>
      <UiIcon v-if="icon" :name="icon" />
    </slot>
    <span v-if="badge" class="tib__badge">{{ badge }}</span>
  </button>
</template>

<script setup>
import { UiIcon } from '@/components/ui'
/**
 * 工具栏图标按钮：鼠标停留时立即在按钮下方显示功能说明（不用浏览器 title 的延迟气泡），
 * 读屏用 aria-label。active 表示当前生效（如已选中的显示模式、已有筛选条件）。
 */
defineProps({
  label: { type: String, required: true },
  tip: { type: String, default: '' },
  icon: { type: String, default: '' },
  active: { type: Boolean, default: false },
  pressable: { type: Boolean, default: false },
  badge: { type: [String, Number], default: '' },
  // 靠屏幕右边的按钮用 end，提示框右对齐，免得超出屏幕
  tipAlign: { type: String, default: 'center' }
})
defineEmits(['click'])
</script>

<style scoped>
.tib {
  position: relative;
  display: inline-flex;
  align-items: center;
  justify-content: center;
  cursor: pointer;
  font: inherit;
}

.tib :deep(svg) {
  width: 18px;
  height: 18px;
}

.tib.is-active {
  color: var(--brand-600);
  background: var(--brand-soft);
}

.tib__badge {
  position: absolute;
  top: 1px;
  right: 1px;
  min-width: 15px;
  height: 15px;
  padding: 0 4px;
  border-radius: var(--radius-full);
  background: var(--brand-600);
  color: #fff;
  font-size: 11px;
  font-weight: 700;
  line-height: 15px;
  text-align: center;
  pointer-events: none;
}

.tib::after {
  content: attr(data-tip);
  position: absolute;
  top: calc(100% + 8px);
  left: 50%;
  z-index: 30;
  width: max-content;
  max-width: 220px;
  padding: 6px 9px;
  border-radius: var(--radius-sm);
  background: rgba(20, 22, 28, 0.92);
  color: #fff;
  font-size: 12px;
  font-weight: 500;
  line-height: 1.45;
  white-space: normal;
  text-align: left;
  box-shadow: 0 6px 18px rgba(0, 0, 0, 0.18);
  opacity: 0;
  transform: translate(-50%, -4px);
  transition: opacity 120ms ease, transform 120ms ease;
  pointer-events: none;
}

.tib.tip-end::after {
  left: auto;
  right: 0;
  transform: translate(0, -4px);
}

@media (hover: none) {
  .tib::after {
    display: none;
  }
}

@media (hover: hover) {
  .tib:hover::after,
  .tib:focus-visible::after {
    opacity: 1;
    transform: translate(-50%, 0);
  }

  .tib.tip-end:hover::after,
  .tib.tip-end:focus-visible::after {
    transform: translate(0, 0);
  }
}
</style>
