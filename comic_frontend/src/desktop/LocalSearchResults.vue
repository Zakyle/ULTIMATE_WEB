<template>
  <!-- 全网搜索页顶部：先看本地库和预览库里已经有的，再看全网结果 -->
  <section v-if="groups.length || loading" class="local-search" aria-label="本地已有">
    <div class="local-search__head">
      <h2>本地已有</h2>
      <span v-if="loading" class="local-search__hint">正在查找…</span>
      <span v-else class="local-search__hint">共 {{ total }} 项</span>
    </div>
    <div v-for="group in groups" :key="group.key" class="local-search__group">
      <div class="local-search__label">
        <span>{{ group.label }}</span>
        <span class="local-search__count">{{ group.items.length }}{{ group.truncated ? '+' : '' }}</span>
      </div>
      <LibraryRow>
        <button
          v-for="item in group.items"
          :key="item.id"
          type="button"
          class="lib-card"
          :class="mode === 'video' ? 'is-wide' : 'is-poster'"
          :title="item.title"
          @click="open(group, item)"
        >
          <span class="lib-card__art">
            <img v-if="coverOf(item)" :src="coverOf(item)" alt="" loading="lazy" draggable="false">
          </span>
          <span class="lib-card__title">{{ item.title }}</span>
          <span class="lib-card__sub">{{ subOf(item) }}</span>
        </button>
      </LibraryRow>
    </div>
  </section>
</template>

<script setup>
import { computed, ref, watch } from 'vue'
import { useRouter } from 'vue-router'
import { comicApi, recommendationApi, videoApi } from '@/api'
import { getCoverUrl } from '@/utils'
import LibraryRow from '@/desktop/LibraryRow.vue'

const props = defineProps({
  /** 已经执行的搜索词（不是输入框里正在打的字） */
  keyword: { type: String, default: '' },
  /** comic / video：跟着标题栏的「漫画 / 视频」 */
  mode: { type: String, default: 'comic' }
})

// 每组最多显示多少；更多的去对应的库里看
const LIMIT = 24

const SOURCES = {
  comic: [
    { key: 'library', label: '本地库', search: (kw) => comicApi.search(kw), route: 'ComicDetail' },
    { key: 'preview', label: '预览库', search: (kw) => recommendationApi.search(kw), route: 'RecommendationDetail' }
  ],
  video: [
    { key: 'library', label: '本地库', search: (kw) => videoApi.search(kw), route: 'VideoDetail' },
    { key: 'preview', label: '预览库', search: (kw) => videoApi.searchRecommendations(kw), route: 'VideoRecommendationDetail' }
  ]
}

const router = useRouter()
const loading = ref(false)
const groups = ref([])
const total = computed(() => groups.value.reduce((sum, group) => sum + group.count, 0))
let requestSeq = 0

async function load() {
  const keyword = String(props.keyword || '').trim()
  const seq = ++requestSeq
  if (!keyword) {
    groups.value = []
    loading.value = false
    return
  }
  loading.value = true
  const sources = SOURCES[props.mode] || SOURCES.comic
  const settled = await Promise.allSettled(sources.map((source) => source.search(keyword)))
  if (seq !== requestSeq) return // 已经换了关键词或模式
  const next = []
  settled.forEach((result, index) => {
    if (result.status !== 'fulfilled') return
    const res = result.value
    const list = res?.code === 200 && Array.isArray(res.data) ? res.data.filter((item) => item?.id) : []
    if (!list.length) return
    const source = sources[index]
    next.push({
      key: source.key,
      label: source.label,
      route: source.route,
      count: list.length,
      truncated: list.length > LIMIT,
      items: list.slice(0, LIMIT)
    })
  })
  groups.value = next
  loading.value = false
}

watch(() => [props.keyword, props.mode], load, { immediate: true })

function coverOf(item) {
  if (item?.cover_thumbnail_url) return getCoverUrl({ ...item, cover_url: item.cover_thumbnail_url })
  return getCoverUrl(item)
}

function subOf(item) {
  if (props.mode === 'video') {
    return [item.code, Array.isArray(item.actors) ? item.actors[0] : ''].filter(Boolean).join(' · ')
  }
  const pages = Number(item.total_page) > 0 ? `${item.total_page} 页` : ''
  return [item.author, pages].filter(Boolean).join(' · ')
}

function open(group, item) {
  router.push({ name: group.route, params: { id: item.id } })
}
</script>

<style scoped>
.local-search {
  padding: 4px 0 8px;
}
.local-search__head {
  display: flex;
  align-items: baseline;
  gap: 12px;
  margin-bottom: 6px;
}
.local-search__head h2 {
  margin: 0;
  color: var(--f-text-1);
  font: 600 18px/24px var(--f-font-display);
}
.local-search__hint {
  color: var(--f-text-3);
  font: 400 13px/18px var(--f-font);
}
.local-search__group { margin-top: 8px; }
.local-search__label {
  display: flex;
  align-items: center;
  gap: 8px;
  margin-bottom: 8px;
  color: var(--f-text-2);
  font: 600 13px/18px var(--f-font);
}
.local-search__count {
  padding: 0 6px;
  border-radius: 9px;
  background: var(--f-control);
  color: var(--f-text-3);
  font: 400 12px/18px var(--f-font);
}

/* 卡片和首页「最近添加」一样 */
.lib-card {
  flex: none;
  display: flex;
  flex-direction: column;
  padding: 0;
  border: 0;
  background: none;
  color: inherit;
  text-align: left;
  cursor: pointer;
}
.lib-card.is-wide { width: 220px; }
.lib-card.is-poster { width: 132px; }
.lib-card__art {
  position: relative;
  display: block;
  overflow: hidden;
  border-radius: 6px;
  background: var(--surface-sunken);
  box-shadow: 0 0 0 1px var(--f-card-stroke);
  transition: transform var(--f-normal) var(--f-ease), box-shadow var(--f-normal) var(--f-ease);
}
.is-wide .lib-card__art { aspect-ratio: 16 / 9; }
.is-poster .lib-card__art { aspect-ratio: 2 / 3; }
.lib-card__art img {
  display: block;
  width: 100%;
  height: 100%;
  object-fit: cover;
}
.lib-card:hover .lib-card__art {
  transform: translateY(-4px);
  box-shadow: 0 14px 28px rgb(0 0 0 / 0.3), 0 0 0 1px var(--f-control-stroke-bottom);
}
html[data-theme='dark'] .lib-card:hover .lib-card__art {
  box-shadow: 0 14px 30px rgb(0 0 0 / 0.6), 0 0 0 1px rgb(255 255 255 / 0.14);
}
.lib-card:focus-visible { outline: none; }
.lib-card:focus-visible .lib-card__art { box-shadow: 0 0 0 2px var(--f-focus-outer, var(--f-accent)); }
.lib-card__title {
  display: -webkit-box;
  margin-top: 8px;
  overflow: hidden;
  color: var(--f-text-1);
  font: 500 13px/18px var(--f-font);
  -webkit-box-orient: vertical;
  -webkit-line-clamp: 2;
}
.lib-card__sub {
  overflow: hidden;
  color: var(--f-text-3);
  font: 400 12px/18px var(--f-font);
  white-space: nowrap;
  text-overflow: ellipsis;
}
@media (prefers-reduced-motion: reduce) {
  .lib-card__art { transition: none; }
  .lib-card:hover .lib-card__art { transform: none; }
}
</style>
