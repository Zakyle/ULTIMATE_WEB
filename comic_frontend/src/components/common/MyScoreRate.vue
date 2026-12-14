<template>
  <div class="my-score">
    <UiRate
      :model-value="Number(modelValue) || 0"
      :count="5"
      allow-half
      class="my-score__rate"
      @change="onChange"
    />
    <span class="my-score__value" :class="{ 'is-empty': !hasScore }">{{ scoreText }}</span>
    <button
      v-if="hasScore && clearable"
      type="button"
      class="my-score__clear"
      title="清除评分"
      @click="onChange(null)"
    >清除</button>
  </div>
</template>

<script setup>
import { computed } from 'vue'
import { UiRate } from '@/components/ui'

/**
 * 「我的评分」：5 分满分、0.5 一档，默认不评分（null）。漫画 / 视频 / 预览库详情页共用。
 * 选中后发 update:modelValue + change；点「清除」回到不评分（null）。
 */
const props = defineProps({
  modelValue: { type: [Number, String], default: null },
  clearable: { type: Boolean, default: true }
})
const emit = defineEmits(['update:modelValue', 'change'])

const hasScore = computed(() => Number(props.modelValue) > 0)
const scoreText = computed(() => {
  if (!hasScore.value) return '未评分'
  const score = Number(props.modelValue)
  return `${Number.isInteger(score) ? score : score.toFixed(1)} / 5`
})

function onChange(value) {
  const next = Number(value) > 0 ? Number(value) : null
  emit('update:modelValue', next)
  emit('change', next)
}
</script>

<style scoped>
.my-score {
  display: inline-flex;
  align-items: center;
  flex-wrap: wrap;
  gap: 10px;
}

.my-score__rate {
  --van-rate-icon-size: 20px;
  --van-rate-icon-gutter: 4px;
}

.my-score__value {
  color: var(--brand-600);
  font-size: 13px;
  font-weight: 700;
  font-variant-numeric: tabular-nums;
}

.my-score__value.is-empty {
  color: var(--text-tertiary);
  font-weight: 500;
}

.my-score__clear {
  padding: 0;
  border: 0;
  background: none;
  color: var(--text-tertiary);
  font-size: 12px;
  cursor: pointer;
}

.my-score__clear:hover {
  color: var(--brand-600);
}
</style>
