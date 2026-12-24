<template>
  <div class="folder-grid" :class="`mode-${mode}`">
    <div v-for="item in folders" :key="item.path" class="folder-tile">
      <button type="button" class="folder-tile__open" @click="emit('open', item.path)">
        <span class="folder-tile__covers" :class="`is-${item.covers.length}`">
          <img v-for="url in item.covers" :key="url" :src="toBackendUrl(url)" alt="" loading="lazy">
          <UiIcon v-if="!item.covers.length" name="video-o" />
        </span>
        <span class="folder-tile__text">
          <span class="folder-tile__name" :title="item.name"><UiIcon name="folder-o" />{{ item.name }}</span>
          <span class="folder-tile__count">{{ item.count }} 个视频<template v-if="item.size"> · {{ formatSize(item.size) }}</template></span>
        </span>
      </button>
      <LastWatchedButton v-if="item.last_watched" :last="item.last_watched" class="folder-tile__resume" @play="emit('play', $event)" />
    </div>
  </div>
</template>

<script setup>
import { UiIcon } from '@/components/ui'
import LastWatchedButton from '@/components/library/LastWatchedButton.vue'
import { toBackendUrl } from '@/utils/url'
import { formatSize } from '@/utils/videoKind'

defineProps({
  folders: { type: Array, required: true },
  // large / medium / small / list，和视频卡片的显示模式一致
  mode: { type: String, default: 'medium' }
})
const emit = defineEmits(['open', 'play'])
</script>

<style scoped>
.folder-grid {
  display: grid;
  grid-template-columns: repeat(auto-fill, minmax(240px, 1fr));
  gap: 14px;
  padding: 12px 16px;
}

.folder-grid.mode-large {
  grid-template-columns: repeat(auto-fill, minmax(420px, 1fr));
  gap: 16px;
}

.folder-grid.mode-small {
  grid-template-columns: repeat(auto-fill, minmax(150px, 1fr));
  gap: 10px;
}

.folder-grid.mode-list {
  grid-template-columns: 1fr;
  gap: 6px;
  width: 100%;
  max-width: 1100px;
  margin: 0 auto;
}

.folder-tile {
  display: flex;
  flex-direction: column;
  min-width: 0;
  overflow: hidden;
  border: 1px solid var(--border-soft);
  border-radius: var(--radius-md);
  background: var(--surface-3);
  transition: border-color var(--motion-base) var(--ease-standard);
}

.folder-tile__open {
  display: flex;
  flex: 1;
  flex-direction: column;
  min-width: 0;
  padding: 0;
  border: 0;
  background: none;
  color: inherit;
  font: inherit;
  text-align: left;
  cursor: pointer;
}

.folder-tile__resume {
  margin: 0 8px 8px;
}

.folder-tile:hover {
  border-color: rgb(var(--brand-rgb) / 0.45);
}

.mode-list .folder-tile,
.mode-list .folder-tile__open {
  flex-direction: row;
  align-items: center;
}

.mode-list .folder-tile__resume {
  flex-shrink: 0;
  max-width: 45%;
  margin: 0 12px;
}

.folder-tile__covers {
  display: grid;
  flex-shrink: 0;
  grid-template: 1fr 1fr / 1fr 1fr;
  gap: 2px;
  aspect-ratio: 16 / 9;
  overflow: hidden;
  background: var(--surface-sunken);
}

.mode-list .folder-tile__covers {
  width: 96px;
}

.folder-tile__covers.is-0,
.folder-tile__covers.is-1 {
  grid-template: 1fr / 1fr;
}

.folder-tile__covers.is-2 {
  grid-template: 1fr / 1fr 1fr;
}

.folder-tile__covers.is-3 img:first-child {
  grid-row: span 2;
}

.folder-tile__covers img {
  width: 100%;
  height: 100%;
  min-height: 0;
  object-fit: cover;
}

.folder-tile__covers .van-icon,
.folder-tile__covers .ui-icon {
  margin: auto;
  color: var(--text-tertiary);
  font-size: 30px;
}

.folder-tile__text {
  display: flex;
  flex: 1;
  flex-direction: column;
  gap: 3px;
  min-width: 0;
  padding: 9px 10px;
}

.folder-tile__name {
  display: -webkit-box;
  overflow: hidden;
  -webkit-box-orient: vertical;
  -webkit-line-clamp: 2;
  color: var(--text-strong);
  font-size: 14px;
  font-weight: 600;
  line-height: 1.4;
  overflow-wrap: anywhere;
}

.mode-large .folder-tile__name {
  font-size: 15px;
}

.mode-small .folder-tile__name {
  font-size: 13px;
}

.folder-tile__name .van-icon,
.folder-tile__name .ui-icon {
  margin-right: 5px;
  color: var(--brand-600);
}

.folder-tile__count {
  margin-top: auto;
  color: var(--text-tertiary);
  font-size: 12px;
}

@media (max-width: 767px) {
  .folder-grid {
    grid-template-columns: 1fr 1fr;
    gap: 10px;
    padding: 10px 12px;
  }

  .folder-grid.mode-large {
    grid-template-columns: 1fr;
  }

  .folder-grid.mode-small {
    grid-template-columns: repeat(3, 1fr);
    gap: 8px;
  }

  .mode-small .folder-tile__text {
    padding: 7px 8px;
  }
}
</style>
