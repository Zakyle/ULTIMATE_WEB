<template>
  <div class="skeleton-grid" :class="[`mode-${resolvedViewMode}`, { 'is-mobile': isMobile }]" aria-busy="true" aria-label="加载中">
    <div v-for="n in count" :key="n" class="skeleton-card" :style="{ '--i': n }">
      <div class="ui-skeleton skeleton-cover" />
      <div class="ui-skeleton skeleton-line" />
      <div class="ui-skeleton skeleton-line short" />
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
  grid-template-columns: repeat(auto-fill, minmax(196px, 1fr));
  gap: 28px 20px;
  padding: 16px;
}

.skeleton-grid.mode-medium {
  grid-template-columns: repeat(auto-fill, minmax(156px, 1fr));
  gap: 24px 16px;
}

.skeleton-grid.mode-small {
  grid-template-columns: repeat(auto-fill, minmax(128px, 1fr));
  gap: 18px 12px;
  padding: 12px;
}

.skeleton-grid.mode-list {
  grid-template-columns: 1fr;
  gap: 10px;
}

.skeleton-grid.is-mobile {
  grid-template-columns: repeat(2, 1fr);
  gap: 18px 10px;
  padding: 10px 12px;
}

.skeleton-grid.is-mobile.mode-medium,
.skeleton-grid.is-mobile.mode-small {
  grid-template-columns: repeat(3, 1fr);
  gap: 14px 8px;
}

.skeleton-card {
  opacity: 0;
  animation: skeletonIn 400ms var(--ease-out) both;
  animation-delay: calc(var(--i) * 30ms);
}

.skeleton-cover {
  aspect-ratio: 2 / 3;
  border-radius: 12px;
}

.mode-list .skeleton-cover {
  display: none;
}

.skeleton-line {
  height: 12px;
  margin-top: 12px;
  border-radius: 6px;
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
