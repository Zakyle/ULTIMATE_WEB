<template>
  <div
    class="mode-switch"
    :class="{ 'is-video': mode === 'video' }"
    role="group"
    aria-label="内容类型"
  >
    <div class="switch-track">
      <div class="switch-indicator" aria-hidden="true"></div>
      <button
        type="button"
        class="switch-option option-comic"
        :class="{ active: mode === 'comic' }"
        :aria-pressed="mode === 'comic'"
        @click="select('comic')"
      >
        <AppIcon name="book" :size="15" />
        <span class="text">漫画</span>
      </button>
      <button
        type="button"
        class="switch-option option-video"
        :class="{ active: mode === 'video' }"
        :aria-pressed="mode === 'video'"
        @click="select('video')"
      >
        <AppIcon name="play" :size="13" />
        <span class="text">视频</span>
      </button>
    </div>
  </div>
</template>

<script setup>
import { computed } from 'vue'
import { useModeStore } from '@/stores/mode'
import AppIcon from '@/components/common/AppIcon.vue'

const modeStore = useModeStore()
const mode = computed(() => modeStore.currentMode)

function select(target) {
  if (mode.value !== target) modeStore.toggleMode()
}
</script>

<style scoped>
.mode-switch {
  display: inline-block;
  user-select: none;
}

.switch-track {
  position: relative;
  display: grid;
  grid-template-columns: 1fr 1fr;
  width: 100%;
  min-width: 148px;
  height: 36px;
  padding: 3px;
  border-radius: 11px;
  background: var(--surface-sunken);
}

.switch-indicator {
  position: absolute;
  top: 3px;
  bottom: 3px;
  left: 3px;
  width: calc(50% - 3px);
  border-radius: 8px;
  background: var(--surface-3);
  box-shadow: 0 1px 2px rgba(0, 0, 0, 0.08), 0 2px 8px rgba(0, 0, 0, 0.06);
  transition: transform 420ms var(--ease-spring);
}

html[data-theme='dark'] .switch-indicator {
  background: rgba(255, 255, 255, 0.1);
}

.mode-switch.is-video .switch-indicator {
  transform: translateX(100%);
}

.switch-option {
  position: relative;
  z-index: 1;
  display: flex;
  align-items: center;
  justify-content: center;
  gap: 6px;
  padding: 0;
  border: 0;
  background: transparent;
  color: var(--text-tertiary);
  font: inherit;
  font-size: 13px;
  font-weight: 600;
  cursor: pointer;
  transition: color var(--motion-base) var(--ease-standard);
}

.switch-option:hover {
  color: var(--text-secondary);
}

.switch-option.active {
  color: var(--text-strong);
}

.option-comic.active :deep(.app-icon) {
  color: #ff8a1f;
}

.option-video.active :deep(.app-icon) {
  color: var(--brand-600);
}
</style>
