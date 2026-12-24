<template>
  <button
    v-if="last.video_id"
    type="button"
    class="last-watched"
    :title="`${last.text}：${last.title}`"
    @click="emit('play', { id: last.video_id })"
  >
    <UiIcon name="play" /><span>{{ last.text }}</span>
  </button>
  <span v-else class="last-watched is-done"><span>{{ last.text }}</span></span>
</template>

<script setup>
// 文件夹上次看到第几集，点了接着放。last 是接口里的 last_watched：{ text, video_id, title, index }
import { UiIcon } from '@/components/ui'

defineProps({ last: { type: Object, required: true } })
const emit = defineEmits(['play'])
</script>

<style scoped>
.last-watched {
  display: inline-flex;
  align-items: center;
  gap: 6px;
  min-width: 0;
  min-height: 32px;
  padding: 4px 10px;
  border: 0;
  border-radius: var(--radius-sm);
  background: rgb(var(--brand-rgb) / 0.12);
  color: var(--brand-600);
  font: inherit;
  font-size: 13px;
  font-weight: 600;
  text-align: left;
  cursor: pointer;
  transition: background var(--motion-base) var(--ease-standard);
}

.last-watched:hover {
  background: rgb(var(--brand-rgb) / 0.2);
}

.last-watched.is-done {
  background: none;
  color: var(--text-tertiary);
  font-weight: 400;
  cursor: default;
}

.last-watched span {
  overflow: hidden;
  min-width: 0;
  text-overflow: ellipsis;
  white-space: nowrap;
}
</style>
