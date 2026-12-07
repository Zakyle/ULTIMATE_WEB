<template>
  <div class="skeleton-grid" :class="[`mode-${resolvedViewMode}`, { 'is-mobile': isMobile }]" aria-busy="true" aria-label="加载中">
    <div v-for="n in count" :key="n" class="skeleton-card" :style="{ '--i': n }">
      <div class="ui-skeleton skeleton-cover" />
      <div class="skeleton-body">
        <div class="ui-skeleton skeleton-line" />
        <div class="ui-skeleton skeleton-line short" />
        <div class="ui-skeleton skeleton-chip" />
      </div>
    </div>
  </div>
</template>

<script setup>
import { computed } from 'vue'
import { useDevice } from '@/composables/useDevice'
import { useModeStore } from '@/stores'

const props = defineProps({
  count: { type: Number, default: 12 },
  viewMode: { type: String, default: '' }
})

const { isMobile } = useDevice()
const modeStore = useModeStore()
const resolvedViewMode = computed(() => props.viewMode || modeStore.mediaViewMode || 'large')
</script>

<style scoped>
.skeleton-grid {
  display: grid;
  grid-template-columns: repeat(auto-fill, minmax(208px, 1fr));
  gap: 18px 16px;
  padding: 16px;
}

.skeleton-grid.mode-medium {
  grid-template-columns: repeat(auto-fill, minmax(172px, 1fr));
  gap: 16px 14px;
}

.skeleton-grid.mode-small {
  grid-template-columns: repeat(auto-fill, minmax(136px, 1fr));
  gap: 12px 10px;
  padding: 12px;
}

.skeleton-grid.mode-list {
  grid-template-columns: 1fr;
  gap: 10px;
}

.skeleton-grid.is-mobile {
  grid-template-columns: repeat(2, 1fr);
  gap: 12px 10px;
  padding: 10px 12px;
}

.skeleton-grid.is-mobile.mode-medium,
.skeleton-grid.is-mobile.mode-small {
  grid-template-columns: repeat(3, 1fr);
  gap: 10px 8px;
}

.skeleton-card {
  overflow: hidden;
  border: 1px solid var(--border-soft);
  border-radius: var(--radius-md);
  background: var(--surface-3);
  opacity: 0;
  animation: skeletonIn 400ms var(--ease-out) both;
  animation-delay: calc(var(--i) * 30ms);
}

.skeleton-cover {
  aspect-ratio: 7 / 10;
  border-radius: 0;
}

.skeleton-body {
  padding: 10px;
}

.mode-list .skeleton-card {
  border: 0;
  background: transparent;
}

.mode-list .skeleton-body {
  padding: 0;
}

.skeleton-chip {
  width: 40%;
  height: 20px;
  margin-top: 12px;
  border-radius: var(--radius-full);
}

.mode-list .skeleton-chip {
  display: none;
}

.mode-list .skeleton-cover {
  display: none;
}

.skeleton-line {
  height: 12px;
  margin-top: 2px;
  border-radius: var(--radius-xs);
}

.skeleton-line.short {
  width: 55%;
  height: 10px;
  margin-top: 8px;
}

@keyframes skeletonIn {
  to {
    opacity: 1;
  }
}
</style>
