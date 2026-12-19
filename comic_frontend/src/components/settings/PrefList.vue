<template>
  <div class="pref-list">
    <div v-for="item in visibleItems" :key="item.key" class="pref-row" :class="`pref-row--${item.type}`" :data-pref="item.key">
      <div class="pref-copy">
        <span class="pref-label">{{ item.label }}</span>
        <span v-if="item.desc" class="pref-desc">{{ item.desc }}</span>
      </div>
      <van-switch
        v-if="item.type === 'switch'"
        :model-value="Boolean(values[item.key])"
        :aria-label="item.label"
        @update:model-value="$emit('change', item.key, $event)"
      />
      <div v-else-if="item.type === 'select'" class="pref-chips" role="radiogroup" :aria-label="item.label">
        <button
          v-for="option in item.options"
          :key="option.value"
          type="button"
          role="radio"
          class="pref-chip"
          :class="{ 'is-active': values[item.key] === option.value }"
          :aria-checked="values[item.key] === option.value"
          @click="$emit('change', item.key, option.value)"
        >{{ option.label }}</button>
      </div>
      <div v-else class="pref-range">
        <input
          type="range"
          :min="item.min"
          :max="item.max"
          :step="item.step"
          :value="values[item.key]"
          :aria-label="item.label"
          @input="$emit('change', item.key, Number($event.target.value))"
        />
        <span class="pref-range-value">{{ values[item.key] }}{{ item.unit }}</span>
      </div>
    </div>
  </div>
</template>

<script setup>
import { desktopUi } from '@/desktop/desktopUi'
import { computed } from 'vue'
import { isAndroidShell } from '@/runtime/androidShell'

// 按清单渲染的一组设置项：开关 / 单选 / 滑块
const props = defineProps({
  items: { type: Array, required: true },
  values: { type: Object, required: true }
})
defineEmits(['change'])

const visibleItems = computed(() => props.items.filter((item) => (!item.androidOnly || isAndroidShell) && (!item.desktopOnly || desktopUi.value) && (!item.visible || item.visible(props.values))))
</script>

<style scoped>
.pref-row {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 10px 16px;
  min-height: 56px;
  padding: 10px 16px;
}

.pref-row + .pref-row {
  border-top: 1px solid var(--border-soft);
}

.pref-row > :deep(.van-switch) {
  flex: none;
}

.pref-copy {
  display: grid;
  gap: 3px;
  min-width: 0;
}

.pref-label {
  color: var(--text-primary);
  font-size: 14px;
  line-height: 1.35;
}

.pref-desc {
  color: var(--text-tertiary);
  font-size: 12px;
  line-height: 1.45;
}

.pref-chips {
  display: flex;
  flex-wrap: wrap;
  justify-content: flex-end;
  gap: 6px;
}

.pref-chip {
  padding: 5px 12px;
  border: 1px solid var(--border-soft);
  border-radius: var(--radius-full);
  background: transparent;
  color: var(--text-secondary);
  font-size: 13px;
  line-height: 1.5;
  white-space: nowrap;
  cursor: pointer;
}

.pref-chip.is-active {
  border-color: var(--brand-600);
  background: var(--brand-600);
  color: #fff;
  font-weight: 600;
}

.pref-range {
  display: flex;
  flex: 0 1 300px;
  align-items: center;
  gap: 12px;
}

.pref-range input {
  flex: 1;
  min-width: 0;
  accent-color: var(--brand-600);
}

.pref-range-value {
  min-width: 48px;
  color: var(--text-secondary);
  font-size: 13px;
  font-variant-numeric: tabular-nums;
  text-align: right;
  white-space: nowrap;
}

@media (max-width: 600px) {
  .pref-row--select,
  .pref-row--range {
    flex-direction: column;
    align-items: stretch;
  }

  .pref-chips {
    justify-content: flex-start;
  }

  .pref-range {
    flex: none;
  }
}
</style>
