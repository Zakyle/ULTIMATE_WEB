<template>
  <label class="f-field" :class="{ 'f-field--inline': !label }">
    <span v-if="label" class="f-field__label">{{ label }}</span>
    <span class="f-textbox" :class="{ 'is-disabled': disabled, 'has-glyph': glyph }">
      <i v-if="glyph" class="f-glyph f-textbox__glyph" aria-hidden="true">{{ glyph }}</i>
      <input
        ref="inputRef"
        :value="modelValue"
        :type="type"
        :placeholder="placeholder"
        :disabled="disabled"
        :autofocus="autofocus || undefined"
        :aria-label="label || placeholder"
        spellcheck="false"
        autocomplete="off"
        @input="emit('update:modelValue', $event.target.value)"
        @keydown.esc="onEsc"
      >
      <button
        v-if="clearable && modelValue"
        type="button"
        class="f-textbox__clear f-glyph"
        aria-label="清空"
        tabindex="-1"
        @click.prevent="clear"
      >&#xE711;</button>
    </span>
    <span v-if="hint" class="f-dialog__hint">{{ hint }}</span>
  </label>
</template>

<script setup>
// 单行文本框：v-model，可带标题、说明、左侧图标、清空按钮。esc-clears 时 Esc 先清空（搜索框）
import { ref } from 'vue'

const props = defineProps({
  modelValue: { type: [String, Number], default: '' },
  label: { type: String, default: '' },
  placeholder: { type: String, default: '' },
  hint: { type: String, default: '' },
  glyph: { type: String, default: '' },
  type: { type: String, default: 'text' },
  clearable: { type: Boolean, default: true },
  disabled: { type: Boolean, default: false },
  autofocus: { type: Boolean, default: false },
  // 搜索框用：Esc 先清空内容，空了再交给外层
  escClears: { type: Boolean, default: false }
})
const emit = defineEmits(['update:modelValue'])
const inputRef = ref(null)

function clear() {
  emit('update:modelValue', '')
  inputRef.value?.focus()
}

function onEsc(event) {
  if (!props.escClears || !props.modelValue) return
  event.stopPropagation()
  clear()
}

defineExpose({ focus: () => inputRef.value?.focus() })
</script>

<style>
.f-field {
  display: flex;
  flex-direction: column;
  gap: 8px;
  min-width: 0;
}
.f-field--inline { gap: 0; }
.f-field__label {
  color: var(--f-text-1);
  font: 400 14px/20px var(--f-font);
}
.f-textbox {
  position: relative;
  display: flex;
  align-items: center;
  height: 32px;
  border: 1px solid var(--f-control-stroke);
  border-bottom-color: var(--f-control-strong);
  border-radius: var(--f-radius-control);
  background: var(--f-input);
  background-clip: padding-box;
  transition: background var(--f-fast) var(--f-ease);
}
.f-textbox:hover { background: var(--f-control-hover); }
.f-textbox:focus-within {
  background: var(--f-input-focus);
  border-bottom-color: transparent;
}
/* 聚焦时底边变成 2px 强调色线 */
.f-textbox::after {
  content: '';
  position: absolute;
  left: -1px;
  right: -1px;
  bottom: -1px;
  height: 2px;
  border-radius: 0 0 var(--f-radius-control) var(--f-radius-control);
  background: var(--f-accent);
  transform: scaleX(0);
  transition: transform var(--f-fast) var(--f-ease);
}
.f-textbox:focus-within::after { transform: scaleX(1); }
.f-textbox.is-disabled { opacity: 0.6; }
.f-textbox input {
  flex: 1;
  min-width: 0;
  height: 100%;
  padding: 0 10px 1px 11px;
  border: 0;
  outline: none;
  background: transparent;
  color: var(--f-text-1);
  font: 400 14px/20px var(--f-font);
}
.f-textbox input::placeholder { color: var(--f-text-2); }
.f-textbox.has-glyph input { padding-left: 34px; }
.f-textbox__glyph {
  position: absolute;
  left: 11px;
  color: var(--f-text-2);
  font-size: 14px;
  pointer-events: none;
}
.f-textbox__clear {
  flex: none;
  display: grid;
  place-items: center;
  width: 28px;
  height: 24px;
  margin-right: 2px;
  border: 0;
  border-radius: var(--f-radius-control);
  background: transparent;
  color: var(--f-text-2);
  font-size: 10px;
}
.f-textbox__clear:hover { background: var(--f-subtle-hover); }
</style>
