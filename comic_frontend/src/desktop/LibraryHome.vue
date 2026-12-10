<template>
  <section v-if="heroItems.length" class="lib-home" @mouseenter="pauseHero = true" @mouseleave="pauseHero = false">
    <!-- 顶部大图：最近看过的几部轮播，背景是封面虚化 -->
    <div class="lib-hero">
      <transition-group name="lib-hero-fade">
        <div v-for="item in [heroItem]" :key="item.id" class="lib-hero__slide">
          <div class="lib-hero__bg" :style="{ backgroundImage: cssUrl(coverOf(item)) }" />
          <div class="lib-hero__shade" />
          <div class="lib-hero__body">
            <div class="lib-hero__info">
              <div class="lib-hero__eyebrow">{{ heroEyebrow(item) }}</div>
              <h1 class="lib-hero__title" :title="item.title">{{ item.title }}</h1>
              <div class="lib-hero__meta">
                <span v-for="(part, index) in metaParts(item)" :key="index" :class="{ 'is-star': part.star }">{{ part.text }}</span>
              </div>
              <p v-if="item.desc" class="lib-hero__desc">{{ item.desc }}</p>
              <div class="lib-hero__actions">
                <button type="button" class="lib-btn lib-btn--primary" @click="resume(item)">
                  <span class="f-glyph" aria-hidden="true">&#xE768;</span>{{ resumeLabel(item) }}
                </button>
                <button type="button" class="lib-btn lib-btn--ghost" @click="emit('open', item)">
                  <span class="f-glyph" aria-hidden="true">&#xE946;</span>详情
                </button>
              </div>
            </div>
            <button type="button" class="lib-hero__art" :class="{ 'is-wide': isWide(item) }" :aria-label="`打开 ${item.title}`" @click="emit('open', item)">
              <img v-if="coverOf(item)" :src="coverOf(item)" alt="" draggable="false">
            </button>
          </div>
        </div>
      </transition-group>
      <div v-if="heroItems.length > 1" class="lib-hero__dots" role="tablist" aria-label="切换">
        <button
          v-for="(item, index) in heroItems"
          :key="item.id"
          type="button"
          role="tab"
          :class="{ on: index === heroIndex }"
          :aria-selected="index === heroIndex"
          :aria-label="item.title"
          @click="heroIndex = index"
        />
      </div>
    </div>

    <!-- 继续看 / 继续读 -->
    <div v-if="continueItems.length" class="lib-row">
      <div class="lib-row__head">
        <h2>{{ isVideo ? '继续看' : '继续读' }}</h2>
        <router-link class="lib-row__more" to="/history">浏览历史 ›</router-link>
      </div>
      <LibraryRow>
        <button
          v-for="item in continueItems"
          :key="item.id"
          type="button"
          class="lib-card"
          :class="isVideo ? 'is-wide' : 'is-poster'"
          :title="item.title"
          @click="resume(item)"
          @contextmenu="emit('context-menu', $event, item)"
        >
          <span class="lib-card__art">
            <img v-if="coverOf(item)" :src="coverOf(item)" alt="" loading="lazy" draggable="false">
            <span class="lib-card__play f-glyph" aria-hidden="true">&#xE768;</span>
            <span v-if="progressOf(item) > 0" class="lib-card__bar"><i :style="{ width: `${progressOf(item)}%` }" /></span>
          </span>
          <span class="lib-card__title">{{ item.title }}</span>
          <span class="lib-card__sub">{{ continueText(item) }}</span>
        </button>
      </LibraryRow>
    </div>

    <!-- 最近添加 -->
    <div v-if="recentItems.length" class="lib-row">
      <div class="lib-row__head">
        <h2>最近添加</h2>
      </div>
      <LibraryRow>
        <button
          v-for="item in recentItems"
          :key="item.id"
          type="button"
          class="lib-card"
          :class="isVideo ? 'is-wide' : 'is-poster'"
          :title="item.title"
          @click="emit('open', item)"
          @contextmenu="emit('context-menu', $event, item)"
        >
          <span class="lib-card__art">
            <img v-if="coverOf(item)" :src="coverOf(item)" alt="" loading="lazy" draggable="false">
            <span v-if="isNew(item)" class="lib-card__new">新</span>
          </span>
          <span class="lib-card__title">{{ item.title }}</span>
          <span class="lib-card__sub">{{ addedText(item) }}</span>
        </button>
      </LibraryRow>
    </div>
  </section>
</template>

<script setup>
import { computed, onActivated, onBeforeUnmount, onDeactivated, onMounted, ref, watch } from 'vue'
import { historyApi } from '@/api/history'
import { comicApi } from '@/api/comic'
import { videoApi } from '@/api/video'
import { getCoverUrl } from '@/utils'
import { formatClock } from '@/utils/videoKind'
import LibraryRow from './LibraryRow.vue'

// 桌面版本地库首屏：大图 + 继续看 + 最近添加。只在第一页、没搜没筛时显示，见 MediaBrowsePage
const props = defineProps({
  isVideo: { type: Boolean, default: false },
  // 视频分类：'' 全部 / movie / general；两排都只放这个分类里的
  kind: { type: String, default: '' }
})
const emit = defineEmits(['open', 'play', 'read', 'context-menu'])

const ROW_LIMIT = 16
const HERO_LIMIT = 5
const HERO_INTERVAL = 9000
const PROGRESS_PREFIX = 'ultimate.player.progress:video:'

const history = ref([])
const recent = ref([])
let loadSeq = 0

// 库是分页取的，两排都单独请求：浏览历史 + 按入库时间倒序的头几个
async function load() {
  const seq = ++loadSeq
  const isVideo = props.isVideo
  const listParams = { paginate: 1, summary: 1, page: 1, page_size: ROW_LIMIT, sort_type: 'create_time', sort_order: 'desc' }
  if (isVideo && props.kind) listParams.video_kind = props.kind
  const [historyResult, recentResult] = await Promise.allSettled([
    historyApi.list(isVideo ? 'video' : 'comic'),
    isVideo ? videoApi.getList(listParams) : comicApi.getList(listParams)
  ])
  if (seq !== loadSeq) return
  if (historyResult.status === 'fulfilled') {
    const list = historyResult.value?.data?.items
    history.value = Array.isArray(list) ? list : []
  } else {
    console.warn('读取浏览历史失败:', historyResult.reason)
  }
  if (recentResult.status === 'fulfilled') {
    const list = recentResult.value?.data?.items
    recent.value = Array.isArray(list) ? list : []
  } else {
    console.warn('读取最近添加失败:', recentResult.reason)
  }
}

// 本地库里的、没删的、属于当前分类的
const continueItems = computed(() => (
  history.value
    .filter((item) => item && item.source !== 'preview' && !item.is_deleted)
    .filter((item) => !props.isVideo || !props.kind || (item.video_kind || 'movie') === props.kind)
    .slice(0, ROW_LIMIT)
))

const recentItems = computed(() => recent.value.filter((item) => item && !item.is_deleted))

const heroItems = computed(() => {
  const source = continueItems.value.length ? continueItems.value : recentItems.value
  return source.filter((item) => coverOf(item)).slice(0, HERO_LIMIT)
})
const heroIndex = ref(0)
const heroItem = computed(() => heroItems.value[Math.min(heroIndex.value, heroItems.value.length - 1)])
const pauseHero = ref(false)
let heroTimer = 0

function startHeroTimer() {
  stopHeroTimer()
  heroTimer = window.setInterval(() => {
    if (pauseHero.value || document.hidden || heroItems.value.length < 2) return
    heroIndex.value = (heroIndex.value + 1) % heroItems.value.length
  }, HERO_INTERVAL)
}
function stopHeroTimer() {
  if (heroTimer) window.clearInterval(heroTimer)
  heroTimer = 0
}

watch(() => [props.isVideo, props.kind], () => {
  heroIndex.value = 0
  history.value = []
  recent.value = []
  void load()
})
watch(() => heroItems.value.length, (length) => {
  if (heroIndex.value >= length) heroIndex.value = 0
})

onMounted(() => {
  void load()
  startHeroTimer()
})
onActivated(() => {
  void load()
  startHeroTimer()
})
onDeactivated(stopHeroTimer)
onBeforeUnmount(stopHeroTimer)

// ---------- 展示

function coverOf(item) {
  if (item?.cover_thumbnail_url) return getCoverUrl({ ...item, cover_url: item.cover_thumbnail_url })
  return getCoverUrl(item)
}

function cssUrl(url) {
  return url ? `url("${String(url).replace(/"/g, '%22')}")` : 'none'
}

/** 视频封面多是横的；有尺寸信息的竖版视频按竖的放 */
function isWide(item) {
  if (!props.isVideo) return false
  const width = Number(item?.media_width) || 0
  const height = Number(item?.media_height) || 0
  return !(width && height && height > width && item?.video_kind === 'general')
}

function videoPosition(item) {
  try {
    return Number(localStorage.getItem(`${PROGRESS_PREFIX}${item.id}:${Number(item.current_unit) || 1}`)) || 0
  } catch {
    return 0
  }
}

function progressOf(item) {
  if (props.isVideo) {
    const duration = Number(item?.media_duration) || 0
    const position = videoPosition(item)
    return duration > 0 && position > 0 ? Math.max(2, Math.min(100, Math.round((position / duration) * 100))) : 0
  }
  const current = Number(item?.current_page) || 0
  const total = Number(item?.total_page) || 0
  return current > 1 && total > 0 ? Math.max(2, Math.min(100, Math.round((current / total) * 100))) : 0
}

function relativeTime(value) {
  const time = new Date(String(value || '')).getTime()
  if (!Number.isFinite(time)) return ''
  const diff = Date.now() - time
  const minute = 60 * 1000
  const hour = 60 * minute
  const day = 24 * hour
  if (diff < minute) return '刚刚'
  if (diff < hour) return `${Math.floor(diff / minute)} 分钟前`
  if (diff < day) return `${Math.floor(diff / hour)} 小时前`
  if (diff < 30 * day) return `${Math.floor(diff / day)} 天前`
  return String(value).slice(0, 10)
}

function continueText(item) {
  if (props.isVideo) {
    const parts = Number(item?.media_parts) || Number(item?.total_units) || 0
    const unit = Number(item?.current_unit) || 1
    const position = videoPosition(item)
    const duration = Number(item?.media_duration) || 0
    const prefix = parts > 1 ? `第 ${unit} 集 · ` : ''
    if (position > 0 && duration > position) return `${prefix}剩 ${Math.max(1, Math.round((duration - position) / 60))} 分钟`
    return `${prefix}${relativeTime(item.visited_at)}看过`
  }
  const current = Number(item?.current_page) || 0
  const total = Number(item?.total_page) || 0
  if (current > 1 && total > 0) return `读到 ${current} / ${total} 页`
  return `${relativeTime(item.visited_at)}看过`
}

function addedText(item) {
  const when = relativeTime(item.create_time)
  return when ? `${when}添加` : ''
}

function isNew(item) {
  const time = new Date(String(item?.create_time || '')).getTime()
  return Number.isFinite(time) && Date.now() - time < 3 * 24 * 3600 * 1000
}

function heroEyebrow(item) {
  if (!continueItems.value.length) return '最近添加'
  const text = continueText(item)
  return `${props.isVideo ? '继续看' : '继续读'} · ${text}`
}

function scoreOf(item) {
  const score = Number(item?.score) || 0
  return score > 0 ? score : 0
}

function metaParts(item) {
  const parts = []
  if (scoreOf(item)) parts.push({ text: `★ ${scoreOf(item).toFixed(1)}`, star: true })
  if (props.isVideo) {
    if (item.code) parts.push({ text: item.code })
    if (item.date) parts.push({ text: String(item.date).slice(0, 4) })
    if (item.media_duration) parts.push({ text: formatClock(item.media_duration) })
    const people = Array.isArray(item.actors) ? item.actors.filter(Boolean) : []
    if (people.length) parts.push({ text: people.slice(0, 3).join('、') })
    else if (item.creator) parts.push({ text: item.creator })
  } else {
    if (item.author) parts.push({ text: item.author })
    if (item.total_page) parts.push({ text: `${item.total_page} 页` })
    if (item.series) parts.push({ text: item.series })
  }
  return parts
}

function resumeLabel(item) {
  if (props.isVideo) return progressOf(item) > 0 ? '继续播放' : '播放'
  return Number(item?.current_page) > 1 ? '继续阅读' : '开始阅读'
}

function resume(item) {
  emit(props.isVideo ? 'play' : 'read', item)
}
</script>

<style scoped>
.lib-home {
  /* 大图铺满内容区宽度：抵掉外层留白 */
  margin: calc(-1 * var(--layout-pad, 24px)) calc(-1 * var(--layout-pad, 24px)) 8px;
}

/* ---------- 大图 ---------- */
.lib-hero {
  position: relative;
  height: clamp(300px, 38vh, 400px);
  overflow: hidden;
  background: var(--f-mica);
}
.lib-hero__slide {
  position: absolute;
  inset: 0;
}
.lib-hero__bg {
  position: absolute;
  inset: -60px;
  background-position: center;
  background-size: cover;
  filter: blur(48px) saturate(1.4);
  opacity: 0.75;
  transform: scale(1.1);
}
.lib-hero__shade {
  position: absolute;
  inset: 0;
  background:
    linear-gradient(90deg, rgb(0 0 0 / 0.72) 0%, rgb(0 0 0 / 0.38) 45%, rgb(0 0 0 / 0.05) 80%),
    linear-gradient(0deg, var(--f-layer-solid) 0%, transparent 38%);
}
html:not([data-theme='dark']) .lib-hero__shade {
  background:
    linear-gradient(90deg, rgb(0 0 0 / 0.62) 0%, rgb(0 0 0 / 0.3) 45%, transparent 80%),
    linear-gradient(0deg, var(--f-layer-solid) 0%, transparent 30%);
}
.lib-hero__body {
  position: absolute;
  inset: 0;
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 40px;
  padding: 24px calc(var(--layout-pad, 24px) + 16px) 44px;
}
.lib-hero__info {
  min-width: 0;
  max-width: 560px;
  color: #fff;
}
.lib-hero__eyebrow {
  margin-bottom: 8px;
  color: rgb(255 255 255 / 0.78);
  font: 600 12px/16px var(--f-font);
  letter-spacing: 0.04em;
}
.lib-hero__title {
  display: -webkit-box;
  margin: 0 0 10px;
  overflow: hidden;
  font: 600 32px/40px var(--f-font-display);
  text-shadow: 0 2px 16px rgb(0 0 0 / 0.35);
  -webkit-box-orient: vertical;
  -webkit-line-clamp: 2;
}
.lib-hero__meta {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  gap: 4px 0;
  margin-bottom: 12px;
  color: rgb(255 255 255 / 0.82);
  font: 400 13px/18px var(--f-font);
}
.lib-hero__meta span + span::before {
  content: '·';
  margin: 0 8px;
  color: rgb(255 255 255 / 0.5);
}
.lib-hero__meta .is-star { color: #ffc83d; font-weight: 600; }
.lib-hero__desc {
  display: -webkit-box;
  margin: 0 0 18px;
  overflow: hidden;
  color: rgb(255 255 255 / 0.74);
  font: 400 13px/20px var(--f-font);
  -webkit-box-orient: vertical;
  -webkit-line-clamp: 2;
}
.lib-hero__actions {
  display: flex;
  gap: 8px;
  margin-top: 18px;
}
.lib-hero__desc + .lib-hero__actions { margin-top: 0; }
.lib-btn {
  display: inline-flex;
  align-items: center;
  gap: 8px;
  height: 36px;
  padding: 0 18px;
  border: 0;
  border-radius: var(--f-radius-control);
  font: 600 14px/1 var(--f-font);
  white-space: nowrap;
  cursor: default;
  transition: background var(--f-fast) var(--f-ease);
}
.lib-btn .f-glyph { font-size: 13px; }
.lib-btn--primary { background: #fff; color: #000; }
.lib-btn--primary:hover { background: rgb(255 255 255 / 0.85); }
.lib-btn--ghost {
  background: rgb(255 255 255 / 0.16);
  color: #fff;
  backdrop-filter: blur(20px);
}
.lib-btn--ghost:hover { background: rgb(255 255 255 / 0.24); }

/* 右边清晰的封面，竖的、横的都按原比例放 */
.lib-hero__art {
  flex: none;
  height: 82%;
  max-width: 46%;
  padding: 0;
  border: 0;
  background: none;
  cursor: pointer;
}
.lib-hero__art img {
  display: block;
  height: 100%;
  max-width: 100%;
  object-fit: contain;
  border-radius: 8px;
  box-shadow: 0 24px 60px rgb(0 0 0 / 0.55), 0 0 0 1px rgb(255 255 255 / 0.1);
  transition: transform var(--f-normal) var(--f-ease);
}
.lib-hero__art:hover img { transform: translateY(-4px); }
.lib-hero__art.is-wide { height: 74%; }

.lib-hero__dots {
  position: absolute;
  left: calc(var(--layout-pad, 24px) + 16px);
  bottom: 22px;
  z-index: 2;
  display: flex;
  gap: 6px;
}
.lib-hero__dots button {
  width: 6px;
  height: 6px;
  padding: 0;
  border: 0;
  border-radius: 3px;
  background: var(--f-text-3);
  cursor: default;
  transition: width var(--f-normal) var(--f-ease), background var(--f-fast) var(--f-ease);
}
.lib-hero__dots button.on { width: 20px; background: var(--f-text-1); }

.lib-hero-fade-enter-active,
.lib-hero-fade-leave-active { transition: opacity 600ms var(--f-ease); }
.lib-hero-fade-enter-from,
.lib-hero-fade-leave-to { opacity: 0; }

/* ---------- 横排 ---------- */
.lib-row {
  padding: 0 var(--layout-pad, 24px);
  margin-top: 22px;
}
.lib-row__head {
  display: flex;
  align-items: baseline;
  gap: 12px;
  margin-bottom: 10px;
}
.lib-row__head h2 {
  margin: 0;
  color: var(--f-text-1);
  font: 600 18px/24px var(--f-font-display);
}
.lib-row__more {
  color: var(--f-text-3);
  font: 400 13px/18px var(--f-font);
  text-decoration: none;
}
.lib-row__more:hover { color: var(--f-text-1); }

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
.lib-card.is-wide { width: 248px; }
.lib-card.is-poster { width: 156px; }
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
  width: 100%;
  height: 100%;
  object-fit: cover;
  display: block;
}
.lib-card:hover .lib-card__art {
  transform: translateY(-4px);
  box-shadow: 0 14px 28px rgb(0 0 0 / 0.3), 0 0 0 1px var(--f-control-stroke-bottom);
}
html[data-theme='dark'] .lib-card:hover .lib-card__art {
  box-shadow: 0 14px 30px rgb(0 0 0 / 0.6), 0 0 0 1px rgb(255 255 255 / 0.14);
}
.lib-card__play {
  position: absolute;
  inset: 0;
  display: grid;
  place-items: center;
  background: rgb(0 0 0 / 0.35);
  color: #fff;
  font-size: 26px;
  opacity: 0;
  transition: opacity var(--f-fast) var(--f-ease);
}
.lib-card:hover .lib-card__play { opacity: 1; }
.lib-card__bar {
  position: absolute;
  left: 0;
  right: 0;
  bottom: 0;
  height: 3px;
  background: rgb(255 255 255 / 0.25);
}
.lib-card__bar i {
  display: block;
  height: 100%;
  background: var(--f-accent);
}
.lib-card__new {
  position: absolute;
  top: 8px;
  left: 8px;
  padding: 0 6px;
  border-radius: 4px;
  background: var(--f-accent);
  color: var(--f-accent-text);
  font: 600 11px/18px var(--f-font);
}
.lib-card__title {
  margin-top: 8px;
  overflow: hidden;
  color: var(--f-text-1);
  font: 500 14px/20px var(--f-font);
  white-space: nowrap;
  text-overflow: ellipsis;
}
.lib-card__sub {
  overflow: hidden;
  color: var(--f-text-3);
  font: 400 12px/18px var(--f-font);
  white-space: nowrap;
  text-overflow: ellipsis;
}

@media (prefers-reduced-motion: reduce) {
  .lib-hero-fade-enter-active,
  .lib-hero-fade-leave-active { transition: none; }
}
</style>
