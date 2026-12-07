<template>
  <van-popup
    :show="show"
    position="bottom"
    round
    @update:show="emit('update:show', $event)"
  >
    <!-- 桌面端：直接点选，选中即生效 -->
    <div v-if="isDesktop" class="sort-panel">
      <header class="sort-panel-header">
        <h3>排序方式</h3>
        <button type="button" class="sort-panel-close" aria-label="关闭" @click="close">
          <van-icon name="cross" />
        </button>
      </header>
      <div class="sort-panel-grid" role="listbox" aria-label="排序方式">
        <button
          v-for="option in options"
          :key="option.value"
          type="button"
          role="option"
          class="sort-option"
          :class="{ active: option.value === normalizedValue }"
          :aria-selected="option.value === normalizedValue"
          @click="choose(option)"
        >
          <span>{{ option.text }}</span>
          <van-icon v-if="option.value === normalizedValue" name="success" class="sort-option-check" />
        </button>
      </div>
    </div>

    <!-- 移动端：保留滚轮选择器 -->
    <van-picker
      v-else
      v-model="pickerValue"
      :columns="options"
      show-toolbar
      title="排序方式"
      @confirm="emit('confirm', $event)"
      @cancel="close"
    />
  </van-popup>
</template>

<script setup>
/**
 * 列表页的排序面板。
 * confirm 事件的参数与 van-picker 一致（{ selectedOptions: [option] }），调用方无需区分端。
 */
import { computed, ref, watch } from 'vue'
import { useDevice } from '@/composables/useDevice'

const props = defineProps({
  show: { type: Boolean, default: false },
  options: { type: Array, default: () => [] },
  /** 当前排序（encodeSortSelection 的结果） */
  modelValue: { type: String, default: '' }
})

const emit = defineEmits(['update:show', 'confirm'])
const { isDesktop } = useDevice()

const normalizedValue = computed(() => {
  const value = String(props.modelValue || '')
  return props.options.some(option => option.value === value) ? value : props.options[0]?.value
})

const pickerValue = ref([])
watch(
  () => [props.show, normalizedValue.value],
  () => {
    if (props.show) pickerValue.value = normalizedValue.value ? [normalizedValue.value] : []
  },
  { immediate: true }
)

function close() {
  emit('update:show', false)
}

function choose(option) {
  emit('confirm', { selectedOptions: [option], selectedValues: [option.value] })
}
</script>

<style scoped>
.sort-panel {
  padding: 18px 20px 20px;
}

.sort-panel-header {
  display: flex;
  align-items: center;
  justify-content: space-between;
  margin-bottom: 14px;
}

.sort-panel-header h3 {
  margin: 0;
  font-size: 16px;
  font-weight: 700;
  color: var(--text-strong);
}

.sort-panel-close {
  width: 30px;
  height: 30px;
  border: none;
  border-radius: var(--radius-sm);
  background: transparent;
  color: var(--text-tertiary);
  cursor: pointer;
  display: inline-flex;
  align-items: center;
  justify-content: center;
}

.sort-panel-close:hover {
  background: var(--surface-hover);
  color: var(--text-primary);
}

.sort-panel-grid {
  display: grid;
  grid-template-columns: repeat(2, minmax(0, 1fr));
  gap: 8px;
}

.sort-option {
  appearance: none;
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 8px;
  padding: 11px 14px;
  border: 1px solid var(--border-soft);
  border-radius: var(--radius-md);
  background: var(--surface-1);
  color: var(--text-primary);
  font: inherit;
  font-size: 14px;
  text-align: left;
  cursor: pointer;
  transition: border-color var(--motion-fast) var(--ease-standard), background-color var(--motion-fast) var(--ease-standard);
}

.sort-option:hover {
  border-color: rgb(var(--brand-rgb) / 0.4);
  background: var(--surface-hover);
}

.sort-option.active {
  border-color: rgb(var(--brand-rgb) / 0.55);
  background: rgb(var(--brand-rgb) / 0.1);
  color: rgb(var(--brand-rgb));
  font-weight: 600;
}

.sort-option-check {
  font-size: 16px;
}
</style>
