<template>
  <label
    v-if="desktopUi"
    class="f-field ui-field"
    :class="{ 'f-field--inline': !label }"
  >
    <span v-if="label" class="f-field__label">{{ label }}</span>
    <!-- #input：自定义内容（如开关、选择器），不画输入框 -->
    <span v-if="$slots.input" class="ui-field__custom"><slot name="input" /></span>
    <span
      v-else
      class="f-textbox"
      :class="{ 'is-disabled': disabled, 'is-multiline': isTextarea, 'is-readonly': readonly }"
    >
      <textarea
        v-if="isTextarea"
        ref="inputRef"
        :value="modelValue ?? ''"
        :rows="rows || 2"
        :placeholder="placeholder"
        :readonly="readonly"
        :disabled="disabled"
        :maxlength="maxlength"
        :aria-label="label || placeholder"
        spellcheck="false"
        @input="onInput"
      />
      <input
        v-else
        ref="inputRef"
        :value="modelValue ?? ''"
        :type="inputType"
        :inputmode="inputMode"
        :placeholder="placeholder"
        :readonly="readonly"
        :disabled="disabled"
        :maxlength="maxlength"
        :min="min"
        :max="max"
        :autocomplete="autocomplete || 'off'"
        :aria-label="label || placeholder"
        spellcheck="false"
        @input="onInput"
      >
      <button
        v-if="clearable && modelValue !== '' && modelValue !== null && modelValue !== undefined && !readonly && !disabled"
        type="button"
        class="f-textbox__clear f-glyph"
        aria-label="清空"
        tabindex="-1"
        @click.prevent="emit('update:modelValue', '')"
      >&#xE711;</button>
      <span v-if="$slots['right-icon'] || $slots.button" class="ui-field__extra" @click.prevent>
        <slot name="right-icon" />
        <slot name="button" />
      </span>
    </span>
  </label>
  <van-field
    v-else
    :model-value="modelValue"
    :label="label"
    :placeholder="placeholder"
    :type="type"
    :rows="rows"
    :autosize="autosize"
    :readonly="readonly"
    :disabled="disabled"
    :clearable="clearable"
    :maxlength="maxlength"
    :min="min"
    :max="max"
    :autocomplete="autocomplete"
    @update:model-value="emit('update:modelValue', $event)"
  >
    <template v-if="$slots.input" #input><slot name="input" /></template>
    <template v-if="$slots['right-icon']" #right-icon><slot name="right-icon" /></template>
    <template v-if="$slots.button" #button><slot name="button" /></template>
  </van-field>
</template>

<script setup>
// 输入框：桌面版是 Fluent 文本框（标题在上），手机版照旧 van-field。
// 支持 v-model（含 .number / .trim）、type textarea（rows / autosize）、readonly、clearable，
// 以及 Vant 的 #input / #right-icon / #button 插槽。@click、@keyup.enter 等透传到根元素。
import { computed, nextTick, onMounted, ref, watch } from 'vue'
import { desktopUi } from '@/desktop/desktopUi'
// 只为了 .f-field / .f-textbox 的样式
import '@/desktop/ui/FTextBox.vue'

const props = defineProps({
  modelValue: { type: [String, Number], default: '' },
  label: { type: String, default: '' },
  placeholder: { type: String, default: '' },
  type: { type: String, default: 'text' },
  rows: { type: [Number, String], default: undefined },
  autosize: { type: [Boolean, Object], default: false },
  readonly: { type: Boolean, default: false },
  disabled: { type: Boolean, default: false },
  clearable: { type: Boolean, default: false },
  maxlength: { type: [Number, String], default: undefined },
  min: { type: [Number, String], default: undefined },
  max: { type: [Number, String], default: undefined },
  autocomplete: { type: String, default: undefined }
})
const emit = defineEmits(['update:modelValue'])
const inputRef = ref(null)

const isTextarea = computed(() => props.type === 'textarea')
const inputType = computed(() => {
  if (props.type === 'digit' || props.type === 'number') return 'number'
  if (props.type === 'password' || props.type === 'tel' || props.type === 'search') return props.type
  return 'text'
})
const inputMode = computed(() => (props.type === 'digit' ? 'numeric' : props.type === 'number' ? 'decimal' : undefined))

function fitHeight() {
  if (!props.autosize || !isTextarea.value) return
  const el = inputRef.value
  if (!el) return
  el.style.height = 'auto'
  const max = typeof props.autosize === 'object' && props.autosize.maxHeight ? Number(props.autosize.maxHeight) : Infinity
  const min = typeof props.autosize === 'object' && props.autosize.minHeight ? Number(props.autosize.minHeight) : 0
  el.style.height = `${Math.min(max, Math.max(min, el.scrollHeight))}px`
}

function onInput(event) {
  emit('update:modelValue', event.target.value)
  fitHeight()
}

watch(() => props.modelValue, () => nextTick(fitHeight))
onMounted(fitHeight)

defineExpose({ focus: () => inputRef.value?.focus(), blur: () => inputRef.value?.blur() })
</script>

<style>
.ui-field .f-textbox.is-multiline {
  height: auto;
  align-items: stretch;
}
.ui-field .f-textbox textarea {
  flex: 1;
  min-width: 0;
  padding: 6px 10px 6px 11px;
  border: 0;
  outline: none;
  background: transparent;
  color: var(--f-text-1);
  font: 400 14px/20px var(--f-font);
  resize: vertical;
}
.ui-field .f-textbox textarea::placeholder { color: var(--f-text-2); }
.ui-field .f-textbox.is-readonly { cursor: pointer; }
.ui-field .f-textbox.is-readonly input { cursor: pointer; }
.ui-field__extra {
  display: inline-flex;
  flex: none;
  align-items: center;
  gap: 4px;
  padding-right: 4px;
}
.ui-field__custom {
  display: flex;
  align-items: center;
  min-height: 32px;
}
</style>
