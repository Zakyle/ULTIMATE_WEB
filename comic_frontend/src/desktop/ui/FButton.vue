<template>
  <button
    :type="type"
    class="f-btn"
    :class="[`f-btn--${variant}`, {
      'f-btn--icon': iconOnly,
      'f-btn--compact': compact,
      'f-btn--danger': danger && variant === 'accent',
      'f-btn--danger-text': danger && variant !== 'accent',
      'f-btn--block': block,
      'is-loading': loading
    }]"
    :disabled="disabled || loading"
    :aria-busy="loading || undefined"
  >
    <FSpinner v-if="loading" :size="16" />
    <i v-else-if="glyph" class="f-glyph f-btn__glyph">{{ glyph }}</i>
    <span v-if="$slots.default" class="f-btn__text"><slot /></span>
  </button>
</template>

<script setup>
import { computed, useSlots } from 'vue'
import FSpinner from './FSpinner.vue'

// variant: standard（默认，白底描边）/ accent（强调色实心）/ subtle（透明，悬停才有底）
// danger：删除类（红字；accent 时红底）；loading：转圈并禁用；block：占满一行
defineProps({
  variant: { type: String, default: 'standard' },
  glyph: { type: String, default: '' },
  type: { type: String, default: 'button' },
  disabled: { type: Boolean, default: false },
  compact: { type: Boolean, default: false },
  danger: { type: Boolean, default: false },
  loading: { type: Boolean, default: false },
  block: { type: Boolean, default: false }
})
const slots = useSlots()
const iconOnly = computed(() => !slots.default)
</script>

<style>
.f-btn {
  display: inline-flex;
  align-items: center;
  justify-content: center;
  gap: 8px;
  min-width: 32px;
  height: 32px;
  padding: 0 12px;
  border: 1px solid var(--f-control-stroke);
  border-bottom-color: var(--f-control-stroke-bottom);
  border-radius: var(--f-radius-control);
  background: var(--f-control);
  background-clip: padding-box;
  color: var(--f-text-1);
  font: 400 14px/20px var(--f-font);
  white-space: nowrap;
  cursor: default;
  user-select: none;
  transition: background var(--f-fast) var(--f-ease), color var(--f-fast) var(--f-ease);
}
.f-btn:hover:not(:disabled) { background: var(--f-control-hover); }
.f-btn:active:not(:disabled) {
  background: var(--f-control-pressed);
  border-bottom-color: var(--f-control-stroke);
  color: var(--f-text-2);
}
.f-btn:disabled {
  background: var(--f-control-disabled);
  color: var(--f-text-disabled);
}
.f-btn--compact { height: 28px; padding: 0 10px; font-size: 13px; }
.f-btn--icon { width: 32px; padding: 0; }
.f-btn--compact.f-btn--icon { width: 28px; }
.f-btn__glyph { font-size: 14px; }

.f-btn--accent {
  border-color: rgba(255, 255, 255, 0.08);
  border-bottom-color: rgba(0, 0, 0, 0.4);
  background: var(--f-accent);
  color: var(--f-accent-text);
}
.f-btn--accent:hover:not(:disabled) { background: var(--f-accent-hover); }
.f-btn--accent:active:not(:disabled) {
  background: var(--f-accent-pressed);
  border-bottom-color: transparent;
  color: var(--f-accent-text);
  opacity: 0.9;
}
.f-btn--accent:disabled {
  border-color: transparent;
  background: var(--f-text-disabled);
  color: var(--f-accent-text-disabled);
}

.f-btn--subtle {
  border-color: transparent;
  background: transparent;
}
.f-btn--subtle:hover:not(:disabled) { background: var(--f-subtle-hover); }
.f-btn--subtle:active:not(:disabled) { background: var(--f-subtle-pressed); border-color: transparent; }
.f-btn--subtle:disabled { background: transparent; }
/* 选中态（用作切换按钮时） */
.f-btn--subtle[aria-pressed='true'] { background: var(--f-subtle-hover); color: var(--f-accent-fg); }

.f-btn--block { display: flex; width: 100%; }
.f-btn.is-loading:disabled { color: var(--f-text-2); }
.f-btn--accent.is-loading:disabled { background: var(--f-accent); color: var(--f-accent-text); opacity: 0.75; }
/* 删除类：普通按钮红字（f-btn--danger-text）；强调按钮红底用 FOverlayHost 里已有的 .f-btn--danger */
.f-btn--danger-text { color: var(--f-danger); }
.f-btn--danger-text:disabled { color: var(--f-text-disabled); }
</style>
