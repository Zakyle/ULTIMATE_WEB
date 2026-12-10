<template>
  <label class="f-toggle" :class="{ on: modelValue, disabled }">
    <input
      type="checkbox"
      role="switch"
      :checked="modelValue"
      :disabled="disabled"
      @change="$emit('update:modelValue', $event.target.checked)"
    >
    <span class="f-toggle__track"><span class="f-toggle__thumb" /></span>
    <span v-if="$slots.default" class="f-toggle__label"><slot /></span>
  </label>
</template>

<script setup>
defineProps({
  modelValue: { type: Boolean, default: false },
  disabled: { type: Boolean, default: false }
})
defineEmits(['update:modelValue'])
</script>

<style>
.f-toggle {
  display: inline-flex;
  align-items: center;
  gap: 12px;
  cursor: default;
  user-select: none;
}
.f-toggle input { position: absolute; opacity: 0; pointer-events: none; }
.f-toggle__track {
  position: relative;
  width: 40px;
  height: 20px;
  border: 1px solid var(--f-control-strong);
  border-radius: 10px;
  background: var(--f-subtle-hover);
  transition: background var(--f-fast) var(--f-ease), border-color var(--f-fast) var(--f-ease);
}
.f-toggle__thumb {
  position: absolute;
  top: 50%;
  left: 4px;
  width: 12px;
  height: 12px;
  border-radius: 6px;
  background: var(--f-text-2);
  transform: translateY(-50%);
  transition: left var(--f-normal) var(--f-ease), width var(--f-fast) var(--f-ease), height var(--f-fast) var(--f-ease);
}
.f-toggle:hover .f-toggle__thumb { width: 14px; height: 14px; }
.f-toggle:active .f-toggle__thumb { width: 17px; }
.f-toggle.on .f-toggle__track { border-color: var(--f-accent); background: var(--f-accent); }
.f-toggle.on .f-toggle__thumb { left: calc(100% - 4px - 12px); background: var(--f-accent-text); }
.f-toggle.on:hover .f-toggle__thumb { left: calc(100% - 3px - 14px); }
.f-toggle.on:active .f-toggle__thumb { left: calc(100% - 3px - 17px); }
.f-toggle.disabled { opacity: 0.45; }
.f-toggle input:focus-visible + .f-toggle__track { outline: 2px solid var(--f-text-1); outline-offset: 2px; }
</style>
