<template>
  <div v-if="stats.length" class="stat-row">
    <div v-for="stat in stats" :key="stat.label" class="stat" :title="stat.title">
      <span class="stat-value">{{ stat.value }}</span>
      <span class="stat-label">{{ stat.label }}</span>
    </div>
  </div>
</template>

<script setup>
import { computed } from 'vue'
import { formatWatchDuration, getCompositeScore } from './videoStats'

const props = defineProps({ video: { type: Object, default: null } })

const stats = computed(() => {
  const item = props.video
  if (!item) return []
  const out = []
  const composite = getCompositeScore(item)
  if (composite) out.push({ label: '综合', value: Number(composite.score).toFixed(2), title: '综合评分，满分 5' })
  const score = Number(item.score || 0)
  out.push({ label: '评分', value: score > 0 ? (Number.isInteger(score) ? score : score.toFixed(1)) : '—', title: '我的评分' })
  if (item.video_file_size_label) {
    const count = Number(item.video_file_count || 0)
    out.push({ label: '大小', value: item.video_file_size_label, title: count > 1 ? `${count} 个视频文件合计` : '视频文件大小' })
  }
  if (composite) {
    out.push({ label: '点开', value: `${composite.view_count || 0} 次` })
    out.push({ label: '观看', value: formatWatchDuration(composite.watch_seconds) })
  }
  return out
})
</script>

<style scoped>
.stat-row {
  display: flex;
  flex-wrap: wrap;
  gap: 8px;
  margin-top: 14px;
}

.stat {
  display: flex;
  flex-direction: column;
  gap: 2px;
  min-width: 76px;
  padding: 8px 14px;
  border: 1px solid var(--border-soft);
  border-radius: var(--radius-md);
  background: color-mix(in srgb, var(--surface-1) 72%, transparent);
}

.stat-value {
  color: var(--text-strong);
  font-size: 18px;
  font-weight: 700;
  line-height: 1.2;
  font-variant-numeric: tabular-nums;
  white-space: nowrap;
}

.stat-label {
  color: var(--text-tertiary);
  font-size: 12px;
  white-space: nowrap;
}

@media (max-width: 767px) {
  .stat-row {
    display: grid;
    grid-template-columns: repeat(auto-fit, minmax(54px, 1fr));
    gap: 6px;
  }

  .stat {
    align-items: center;
    min-width: 0;
    padding: 7px 4px;
  }

  .stat-value {
    font-size: 14px;
  }
}
</style>
