<template>
  <teleport to="body">
    <transition name="f-dialog">
      <div v-if="open" class="f-dialog-smoke" @keydown.esc.stop="close" @pointerdown.self="lightDismiss && close()">
        <div
          ref="dialogRef"
          class="f-dialog"
          :class="{ 'f-dialog--wide': wide }"
          role="dialog"
          aria-modal="true"
          :aria-label="title"
          tabindex="-1"
          @keydown.enter="onEnter"
        >
          <div class="f-dialog__body">
            <h2 v-if="title" class="f-dialog__title">{{ title }}</h2>
            <slot />
          </div>
          <div class="f-dialog__footer">
            <slot name="footer">
              <FButton
                v-if="primaryText"
                :variant="danger ? 'standard' : 'accent'"
                :class="{ 'f-btn--danger': danger }"
                :disabled="primaryDisabled || busy"
                data-role="primary"
                @click="emit('primary')"
              >
                <FSpinner v-if="busy" size="16" />
                {{ primaryText }}
              </FButton>
              <FButton v-if="closeText" data-role="close" @click="close">{{ closeText }}</FButton>
            </slot>
          </div>
        </div>
      </div>
    </transition>
  </teleport>
</template>

<script setup>
// 带自定义内容的对话框（表单、选项等）。纯文字确认用 overlays.js 的 confirmDialog。
//   <FDialog v-model:open="show" title="添加订阅" primary-text="订阅" :busy="saving" @primary="save">…</FDialog>
// 按 Enter（焦点不在多行输入框、按钮上时）等于点主按钮；Esc 关闭
import { nextTick, ref, watch } from 'vue'
import FButton from './FButton.vue'
import FSpinner from './FSpinner.vue'

const props = defineProps({
  open: { type: Boolean, default: false },
  title: { type: String, default: '' },
  primaryText: { type: String, default: '确定' },
  closeText: { type: String, default: '取消' },
  primaryDisabled: { type: Boolean, default: false },
  busy: { type: Boolean, default: false },
  danger: { type: Boolean, default: false },
  wide: { type: Boolean, default: false },
  lightDismiss: { type: Boolean, default: false },
  // 打开时把光标放进第一个输入框；筛选这类以点选为主的关掉，免得平板弹出键盘
  focusInput: { type: Boolean, default: true }
})
const emit = defineEmits(['update:open', 'primary', 'close'])
const dialogRef = ref(null)

function close() {
  if (props.busy) return
  emit('update:open', false)
  emit('close')
}

function onEnter(event) {
  const tag = event.target?.tagName
  if (tag === 'TEXTAREA' || tag === 'BUTTON' || event.isComposing) return
  if (!props.primaryText || props.primaryDisabled || props.busy) return
  event.preventDefault()
  emit('primary')
}

watch(() => props.open, async (value) => {
  if (!value) return
  await nextTick()
  const root = dialogRef.value
  const target = (props.focusInput && root?.querySelector('[autofocus], input, textarea, select')) || root
  target?.focus()
})
</script>

<style>
.f-dialog--wide { width: min(720px, calc(100vw - 48px)); }
.f-dialog__body > .f-field + .f-field,
.f-dialog__body > .f-field + .f-dialog__row,
.f-dialog__body > .f-dialog__row + .f-field { margin-top: 16px; }
.f-dialog__hint {
  margin: 4px 0 0;
  color: var(--f-text-2);
  font: 400 12px/16px var(--f-font-small);
}
.f-dialog__row {
  display: flex;
  align-items: center;
  gap: 8px;
}
</style>
