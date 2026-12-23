<template>
  <div class="hi-page">
    <FPageHeader
      title="浏览历史"
      :subtitle="`最近访问的${modeLabel}，自动保留 30 条 · 当前 ${currentItems.length} 条`"
    >
      <FButton glyph="&#xE72C;" :disabled="historyStore.loading" @click="reload">刷新</FButton>
    </FPageHeader>

    <div v-if="historyStore.loading && currentItems.length === 0" class="hi-loading"><FSpinner /></div>
    <FEmpty
      v-else-if="currentItems.length === 0"
      glyph="&#xE81C;"
      :title="`还没有${modeLabel}访问记录`"
      :description="`打开过的${modeLabel}会出现在这里，本地库和预览库分开标记`"
    />

    <section v-for="group in groups" v-else :key="group.key" class="hi-group">
      <h2 class="hi-group__title">{{ group.label }}</h2>
      <div class="hi-grid" :class="{ 'is-video': isVideoMode }">
        <button
          v-for="item in group.items"
          :key="`${item.source}-${item.id}`"
          type="button"
          class="hi-card"
          data-testid="history-card"
          :title="item.title || item.id"
          @click="openItem(item)"
          @contextmenu="openMenu($event, item)"
        >
          <span class="hi-card__cover">
            <img :src="buildCoverUrl(item)" :alt="item.title || item.id" loading="lazy" />
            <span class="hi-card__badge" :class="{ 'is-preview': item.source === 'preview' }">
              {{ item.source === 'preview' ? '预览' : '本地' }}
            </span>
          </span>
          <span class="hi-card__title">{{ item.title || item.id }}</span>
          <span class="hi-card__meta">
            <template v-if="isVideoMode">{{ item.code || primaryActors(item) || '视频' }}</template>
            <template v-else>{{ item.author || '未知作者' }}</template>
          </span>
          <span class="hi-card__time">
            {{ formatTime(item.visited_at, group.key) }}
            <template v-if="item.score"> · ★ {{ item.score }}</template>
          </span>
        </button>
      </div>
    </section>
  </div>
</template>

<script setup>
// 桌面版浏览历史：按访问日期分组的封面墙，右键可直接阅读
import { useForeground } from '@/composables/useForeground'
import { computed, onMounted, watch } from 'vue'
import { useRouter } from 'vue-router'
import { onPageReturn } from '@/composables/useKeptPage'
import { useHistoryStore, useModeStore } from '@/stores'
import { buildCoverUrl } from '@/api/image'
import { readingAction } from '@/utils'
import FButton from '@/desktop/ui/FButton.vue'
import FEmpty from '@/desktop/ui/FEmpty.vue'
import FPageHeader from '@/desktop/ui/FPageHeader.vue'
import FSpinner from '@/desktop/ui/FSpinner.vue'
import { showMenu } from '@/desktop/ui/overlays'

defineOptions({ name: 'ReadingHistoryDesktop' })

const router = useRouter()
const modeStore = useModeStore()
const historyStore = useHistoryStore()

const isVideoMode = computed(() => modeStore.isVideoMode)
const contentType = computed(() => (isVideoMode.value ? 'video' : 'comic'))
const modeLabel = computed(() => (isVideoMode.value ? '视频' : '漫画'))
const currentItems = computed(() => (isVideoMode.value ? historyStore.videoItems : historyStore.comicItems))

function parseTime(value) {
  const raw = String(value || '').trim()
  if (!raw) return null
  const date = new Date(raw.replace(' ', 'T'))
  return Number.isNaN(date.getTime()) ? null : date
}

const DAY = 24 * 60 * 60 * 1000
function groupKey(item) {
  const date = parseTime(item.visited_at)
  if (!date) return 'today'
  const today = new Date()
  today.setHours(0, 0, 0, 0)
  if (date >= today) return 'today'
  if (date >= today.getTime() - DAY) return 'yesterday'
  if (date >= today.getTime() - 6 * DAY) return 'week'
  return 'older'
}

const GROUPS = [
  { key: 'today', label: '今天' },
  { key: 'yesterday', label: '昨天' },
  { key: 'week', label: '最近 7 天' },
  { key: 'older', label: '更早' }
]

const groups = computed(() => {
  const buckets = new Map(GROUPS.map((group) => [group.key, []]))
  currentItems.value.forEach((item) => buckets.get(groupKey(item)).push(item))
  return GROUPS.map((group) => ({ ...group, items: buckets.get(group.key) })).filter((group) => group.items.length)
})

function formatTime(value, group) {
  const date = parseTime(value)
  if (!date) return '刚刚'
  const pad = (n) => String(n).padStart(2, '0')
  const time = `${pad(date.getHours())}:${pad(date.getMinutes())}`
  if (group === 'today' || group === 'yesterday') return time
  return `${date.getMonth() + 1}月${date.getDate()}日 ${time}`
}

function primaryActors(item) {
  const actors = Array.isArray(item?.actors) ? item.actors : []
  return actors.slice(0, 2).join(' / ')
}

function detailRoute(item) {
  const preview = item.source === 'preview'
  if (item.content_type === 'video') {
    return { name: preview ? 'VideoRecommendationDetail' : 'VideoDetail', params: { id: item.id } }
  }
  return { name: preview ? 'RecommendationDetail' : 'ComicDetail', params: { id: item.id } }
}

function openItem(item) {
  if (item?.id) router.push(detailRoute(item))
}

function openMenu(event, item) {
  const isComic = item.content_type !== 'video'
  const restart = isComic && readingAction(item) === 'restart'
  showMenu(event, [
    { label: '查看详情', glyph: '', onClick: () => openItem(item) },
    isComic && {
      label: restart ? '重新阅读' : '继续阅读',
      glyph: '',
      onClick: () => router.push({ name: item.source === 'preview' ? 'RecommendationReader' : 'ComicReader', params: { id: item.id }, query: restart ? { page: '1' } : {} })
    }
  ])
}

async function reload() {
  await historyStore.fetchHistory(contentType.value)
}

onMounted(reload)
onPageReturn(reload)
useForeground(reload)
watch(contentType, reload)
</script>

<style scoped>
.hi-page { padding-bottom: 40px; }
.hi-loading { display: grid; place-items: center; padding: 96px 0; }

.hi-group + .hi-group { margin-top: 24px; }
.hi-group__title {
  margin: 0 0 10px;
  color: var(--f-text-1);
  font: 600 14px/20px var(--f-font);
}

.hi-grid {
  display: grid;
  grid-template-columns: repeat(auto-fill, minmax(150px, 1fr));
  gap: 16px 14px;
}
.hi-grid.is-video { grid-template-columns: repeat(auto-fill, minmax(240px, 1fr)); }

.hi-card {
  display: flex;
  flex-direction: column;
  min-width: 0;
  padding: 0;
  border: 0;
  background: transparent;
  color: var(--f-text-1);
  text-align: left;
  cursor: default;
}
.hi-card__cover {
  position: relative;
  display: block;
  aspect-ratio: 3 / 4;
  overflow: hidden;
  border-radius: var(--f-radius-overlay);
  background: var(--f-control);
  box-shadow: 0 0 0 1px var(--f-card-stroke);
  transition: transform var(--f-normal) var(--f-ease), box-shadow var(--f-normal) var(--f-ease);
}
.is-video .hi-card__cover { aspect-ratio: 16 / 9; }
.hi-card__cover img { width: 100%; height: 100%; object-fit: cover; }
.hi-card:hover .hi-card__cover {
  transform: translateY(-2px);
  box-shadow: 0 0 0 1px var(--f-card-stroke), var(--f-shadow-flyout);
}
.hi-card:focus-visible { outline: none; }
.hi-card:focus-visible .hi-card__cover { outline: 2px solid var(--f-text-1); outline-offset: 2px; }
.hi-card__badge {
  position: absolute;
  top: 6px;
  left: 6px;
  padding: 1px 6px 2px;
  border-radius: 4px;
  background: rgb(0 0 0 / 0.55);
  color: #fff;
  font: 600 11px/15px var(--f-font-small);
  backdrop-filter: blur(6px);
}
.hi-card__badge.is-preview { background: color-mix(in srgb, var(--f-accent) 85%, black); }
.hi-card__title {
  display: -webkit-box;
  margin-top: 8px;
  overflow: hidden;
  font: 600 13px/18px var(--f-font);
  -webkit-line-clamp: 2;
  -webkit-box-orient: vertical;
}
.hi-card__meta,
.hi-card__time {
  overflow: hidden;
  color: var(--f-text-2);
  font: 400 12px/16px var(--f-font-small);
  white-space: nowrap;
  text-overflow: ellipsis;
}
.hi-card__time { color: var(--f-text-3); }
</style>
