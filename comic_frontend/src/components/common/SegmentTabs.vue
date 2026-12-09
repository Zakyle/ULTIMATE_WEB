<template>
  <div v-if="segments.length > 1" class="segment-tabs" role="tablist" :aria-label="ariaLabel">
    <button
      v-for="segment in segments"
      :key="segment.index"
      type="button"
      role="tab"
      class="segment-tab"
      :class="{ 'is-active': segment.index === modelValue }"
      :aria-selected="segment.index === modelValue"
      @click="$emit('update:modelValue', segment.index)"
    >
      {{ segment.label }}
    </button>
  </div>
</template>

<script setup>
defineProps({
  segments: { type: Array, default: () => [] },
  modelValue: { type: Number, default: 0 },
  ariaLabel: { type: String, default: '分段' }
})

defineEmits(['update:modelValue'])
</script>

<style scoped>
.segment-tabs {
  display: flex;
  gap: 6px;
  overflow-x: auto;
  padding-bottom: 2px;
  scrollbar-width: none;
}

.segment-tab {
  flex: 0 0 auto;
  padding: 4px 12px;
  border: 1px solid var(--border-soft);
  border-radius: var(--radius-full);
  background: var(--surface-1, transparent);
  color: var(--text-secondary);
  font-size: 12px;
  font-variant-numeric: tabular-nums;
  line-height: 1.6;
  cursor: pointer;
  transition: background 0.15s, color 0.15s, border-color 0.15s;
}

.segment-tab:hover {
  border-color: var(--brand-500);
  color: var(--brand-600);
}

.segment-tab.is-active {
  border-color: var(--brand-600);
  background: var(--brand-soft);
  color: var(--brand-600);
  font-weight: 600;
}
</style>
