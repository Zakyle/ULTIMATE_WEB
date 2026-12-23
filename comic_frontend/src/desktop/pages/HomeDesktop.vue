<template>
  <div class="home-page">
    <section
      v-if="heroItems.length"
      class="lib-home"
      @mouseenter="pauseHero = true"
      @mouseleave="pauseHero = false"
    >
      <!-- 顶部大图：最近看过的几部轮播，背景是封面虚化；鼠标按住或手指左右拖可以换一张 -->
      <div
        class="lib-hero"
        :class="{ 'is-dragging': heroDrag.active }"
        :style="{ '--hero-dir': heroDir }"
        aria-roledescription="轮播"
        @pointerdown="onHeroPointerDown"
        @click.capture="onHeroClickCapture"
        @dragstart.prevent
      >
        <transition-group name="lib-hero-fade">
          <div v-for="item in [heroItem]" :key="item.id" class="lib-hero__slide">
            <div class="lib-hero__bg" :style="{ backgroundImage: cssUrl(coverOf(item)) }" />
            <div class="lib-hero__shade" />
            <div class="lib-hero__body" :style="heroDrag.active ? { transform: `translateX(${heroDrag.dx * 0.5}px)`, opacity: 1 - Math.min(0.5, Math.abs(heroDrag.dx) / 600) } : null">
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
                  <button type="button" class="lib-btn lib-btn--ghost" @click="openItem(item)">
                    <span class="f-glyph" aria-hidden="true">&#xE946;</span>详情
                  </button>
                </div>
              </div>
              <button type="button" class="lib-hero__art" :class="{ 'is-wide': isWide(item) }" :aria-label="`打开 ${item.title}`" @click="openItem(item)">
                <img v-if="coverOf(item)" :src="coverOf(item)" alt="" draggable="false">
              </button>
            </div>
          </div>
        </transition-group>
        <template v-if="heroItems.length > 1">
          <button type="button" class="lib-hero__step is-prev" aria-label="上一张" @click="stepHero(-1)">
            <span class="f-glyph" aria-hidden="true">&#xE76B;</span>
          </button>
          <button type="button" class="lib-hero__step is-next" aria-label="下一张" @click="stepHero(1)">
            <span class="f-glyph" aria-hidden="true">&#xE76C;</span>
          </button>
          <div class="lib-hero__dots" role="tablist" aria-label="切换">
            <button
              v-for="(item, index) in heroItems"
              :key="item.id"
              type="button"
              role="tab"
              :class="{ on: index === heroIndex }"
              :aria-selected="index === heroIndex"
              :aria-label="item.title"
              @click="goHero(index)"
            />
          </div>
        </template>
      </div>
    </section>
    <header v-else-if="loaded" class="home-head">
      <h1>{{ isVideo ? '视频' : '漫画' }}首页</h1>
      <p>本地库里还没有{{ isVideo ? '视频' : '漫画' }}。去「管理 → 导入」把文件夹加进来，这里就会出现最近添加、继续{{ isVideo ? '看' : '读' }}等内容。</p>
      <FButton variant="accent" glyph="&#xE710;" @click="router.push({ name: 'ImportCenter' })">导入</FButton>
    </header>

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
          :class="cardShape"
          :title="item.title"
          @click="resume(item)"
          @contextmenu="openItemMenu($event, item)"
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
        <router-link class="lib-row__more" to="/library">本地库 ›</router-link>
      </div>
      <LibraryRow>
        <button
          v-for="item in recentItems"
          :key="item.id"
          type="button"
          class="lib-card"
          :class="cardShape"
          :title="item.title"
          @click="openItem(item)"
          @contextmenu="openItemMenu($event, item)"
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

    <!-- 评分最高 -->
    <div v-if="topItems.length" class="lib-row">
      <div class="lib-row__head">
        <h2>评分最高</h2>
      </div>
      <LibraryRow>
        <button
          v-for="(item, index) in topItems"
          :key="item.id"
          type="button"
          class="lib-card"
          :class="cardShape"
          :title="item.title"
          @click="openItem(item)"
          @contextmenu="openItemMenu($event, item)"
        >
          <span class="lib-card__art">
            <img v-if="coverOf(item)" :src="coverOf(item)" alt="" loading="lazy" draggable="false">
            <span class="lib-card__rank">{{ index + 1 }}</span>
          </span>
          <span class="lib-card__title">{{ item.title }}</span>
          <span class="lib-card__sub"><span class="is-star">★ {{ compositeOf(item).toFixed(2) }}</span> · {{ subline(item) }}</span>
        </button>
      </LibraryRow>
    </div>

    <!-- 随便看看：库里随机挑，可以换一批 -->
    <div v-if="randomItems.length" class="lib-row">
      <div class="lib-row__head">
        <h2>随便看看</h2>
        <button type="button" class="lib-row__more lib-row__action" :disabled="randomLoading" @click="loadRandom">
          <span class="f-glyph" aria-hidden="true">&#xE72C;</span>换一批
        </button>
      </div>
      <LibraryRow>
        <button
          v-for="item in randomItems"
          :key="item.id"
          type="button"
          class="lib-card"
          :class="cardShape"
          :title="item.title"
          @click="openItem(item)"
          @contextmenu="openItemMenu($event, item)"
        >
          <span class="lib-card__art">
            <img v-if="coverOf(item)" :src="coverOf(item)" alt="" loading="lazy" draggable="false">
          </span>
          <span class="lib-card__title">{{ item.title }}</span>
          <span class="lib-card__sub">{{ subline(item) }}</span>
        </button>
      </LibraryRow>
    </div>

    <!-- 我的清单 -->
    <div v-if="lists.length" class="lib-row">
      <div class="lib-row__head">
        <h2>我的清单</h2>
        <router-link class="lib-row__more" to="/lists">全部清单 ›</router-link>
      </div>
      <LibraryRow>
        <button
          v-for="list in lists"
          :key="list.id"
          type="button"
          class="home-list"
          :title="list.desc || list.name"
          @click="router.push({ name: 'ListDetail', params: { id: list.id } })"
        >
          <span class="home-list__glyph f-glyph" aria-hidden="true">{{ list.is_default ? '' : '' }}</span>
          <span class="home-list__name">{{ list.name }}</span>
          <span class="home-list__count">{{ listCount(list) }} {{ isVideo ? '部视频' : '本漫画' }}</span>
        </button>
      </LibraryRow>
    </div>

    <!-- 常用标签 -->
    <div v-if="tags.length" class="lib-row">
      <div class="lib-row__head">
        <h2>常用标签</h2>
        <router-link class="lib-row__more" :to="isVideo ? '/video-tags' : '/tags'">管理标签 ›</router-link>
      </div>
      <div class="home-tags">
        <router-link
          v-for="tag in tags"
          :key="tag.id"
          class="home-tag"
          :to="isVideo ? `/video-tag/${tag.id}` : `/tag/${tag.id}`"
        >{{ tag.name }}<span>{{ tagCount(tag) }}</span></router-link>
      </div>
    </div>
  </div>
</template>

<script setup>
// 桌面版首页：大图轮播 + 继续看 + 最近添加 + 评分最高 + 随便看看 + 我的清单 + 常用标签。
// 内容跟着标题栏的「漫画 / 视频」开关走；各排都能用鼠标按住左右拖。
import { useForeground } from '@/composables/useForeground'
import { readPosition, syncPositions } from '@/runtime/playbackPositions'
import { computed, onActivated, onBeforeUnmount, onDeactivated, onMounted, reactive, ref, watch } from 'vue'
import { useRouter } from 'vue-router'
import { historyApi } from '@/api/history'
import { comicApi } from '@/api/comic'
import { videoApi } from '@/api/video'
import { listApi } from '@/api/list'
import { tagApi } from '@/api/tag'
import { useModeStore } from '@/stores'
import { getCoverUrl, READING_ACTION_LABELS, readingAction } from '@/utils'
import { formatClock } from '@/utils/videoKind'
import LibraryRow from '@/desktop/LibraryRow.vue'
import FButton from '@/desktop/ui/FButton.vue'
import { showMenu } from '@/desktop/ui/overlays'

defineOptions({ name: 'HomeDesktop' })

const router = useRouter()
const modeStore = useModeStore()
const isVideo = computed(() => modeStore.isVideoMode)
const cardShape = computed(() => (isVideo.value ? 'is-wide' : 'is-poster'))

const ROW_LIMIT = 16
const HERO_LIMIT = 6
const HERO_INTERVAL = 9000
const TAG_LIMIT = 24
const positionKey = (item) => `video:${item.id}:${Number(item.current_unit) || 1}`
// 从电脑取到新位置后加一，让进度条重算
const positionsVersion = ref(0)

const history = ref([])
const recent = ref([])
const top = ref([])
const random = ref([])
const allLists = ref([])
const allTags = ref([])
const loaded = ref(false)
const randomLoading = ref(false)
let loadSeq = 0

function listParams(extra) {
  return { paginate: 1, summary: 1, page: 1, page_size: ROW_LIMIT, ...extra }
}

function fetchItems(video, params) {
  return video ? videoApi.getList(params) : comicApi.getList(params)
}

function itemsOf(result, label) {
  if (result.status === 'fulfilled') {
    const list = result.value?.data?.items ?? result.value?.data
    return Array.isArray(list) ? list : []
  }
  console.warn(`读取${label}失败:`, result.reason)
  return []
}

// 库是分页取的，每排单独请求；任何一排失败都不影响别的
async function load() {
  const seq = ++loadSeq
  const video = isVideo.value
  const type = video ? 'video' : 'comic'
  const results = await Promise.allSettled([
    historyApi.list(type),
    fetchItems(video, listParams({ sort_type: 'create_time', sort_order: 'desc' })),
    fetchItems(video, listParams({ sort_type: 'composite', sort_order: 'desc' })),
    fetchItems(video, listParams({ sort_type: 'random' })),
    listApi.getListAll(type),
    tagApi.list(type)
  ])
  if (seq !== loadSeq) return
  history.value = itemsOf(results[0], '浏览历史')
  recent.value = itemsOf(results[1], '最近添加')
  top.value = itemsOf(results[2], '评分最高')
  random.value = itemsOf(results[3], '随便看看')
  allLists.value = itemsOf(results[4], '清单')
  allTags.value = itemsOf(results[5], '标签')
  loaded.value = true
  void loadPositions()
}

async function loadPositions() {
  if (!isVideo.value) return
  await syncPositions(continueItems.value.map(positionKey))
  positionsVersion.value += 1
}

/** 回到窗口：别的设备可能看过了，只更新「继续看」 */
useForeground(async () => {
  const seq = loadSeq
  try {
    const response = await historyApi.list(isVideo.value ? 'video' : 'comic')
    if (seq !== loadSeq || !loaded.value) return
    history.value = response?.data?.items || []
    void loadPositions()
  } catch (error) {
    console.warn('更新浏览历史失败:', error)
  }
})

async function loadRandom() {
  randomLoading.value = true
  const video = isVideo.value
  try {
    const response = await fetchItems(video, listParams({ sort_type: 'random' }))
    if (video === isVideo.value) random.value = response?.data?.items || []
  } catch (error) {
    console.warn('读取随便看看失败:', error)
  } finally {
    randomLoading.value = false
  }
}

const usable = (item) => item && !item.is_deleted

// 本地库里的、没删的
const continueItems = computed(() => (
  history.value.filter((item) => usable(item) && item.source !== 'preview').slice(0, ROW_LIMIT)
))
const recentItems = computed(() => recent.value.filter(usable))
const topItems = computed(() => top.value.filter((item) => usable(item) && compositeOf(item) > 0))
const randomItems = computed(() => random.value.filter(usable))
const lists = computed(() => allLists.value.filter((list) => list.is_default || listCount(list) > 0))
const tags = computed(() => (
  allTags.value
    .filter((tag) => tagCount(tag) > 0)
    .sort((a, b) => tagCount(b) - tagCount(a))
    .slice(0, TAG_LIMIT)
))

function listCount(list) {
  return Number(isVideo.value ? list.video_count : list.comic_count) || 0
}
function tagCount(tag) {
  return Number(isVideo.value ? tag.video_count : tag.comic_count) || 0
}

// ---------- 轮播
const heroItems = computed(() => {
  const source = continueItems.value.length ? continueItems.value : recentItems.value
  return source.filter((item) => coverOf(item)).slice(0, HERO_LIMIT)
})
const heroIndex = ref(0)
const heroItem = computed(() => heroItems.value[Math.min(heroIndex.value, heroItems.value.length - 1)])
const pauseHero = ref(false)
let heroTimer = 0

// 切换方向：1 = 下一张（新的从右边进来），-1 = 上一张
const heroDir = ref(1)

function stepHero(direction) {
  const count = heroItems.value.length
  if (count < 2) return
  heroDir.value = direction
  heroIndex.value = (heroIndex.value + direction + count) % count
  startHeroTimer()
}

function goHero(index) {
  if (index === heroIndex.value) return
  heroDir.value = index > heroIndex.value ? 1 : -1
  heroIndex.value = index
  startHeroTimer()
}

function startHeroTimer() {
  stopHeroTimer()
  heroTimer = window.setInterval(() => {
    if (pauseHero.value || document.hidden || heroItems.value.length < 2) return
    heroDir.value = 1
    heroIndex.value = (heroIndex.value + 1) % heroItems.value.length
  }, HERO_INTERVAL)
}
function stopHeroTimer() {
  if (heroTimer) window.clearInterval(heroTimer)
  heroTimer = 0
}

// 鼠标按住或手指左右拖：拖过一段距离（或快速一甩）换一张；拖过就不算点击
const HERO_SWIPE = 80
const HERO_FLICK = 0.45 // 像素 / 毫秒
const heroDrag = reactive({ active: false, dx: 0 })
let heroStart = null
let heroSuppressClick = false

function onHeroPointerDown(event) {
  if (event.button !== 0 || !event.isPrimary || heroItems.value.length < 2) return
  heroStart = { x: event.clientX, y: event.clientY, id: event.pointerId, t: event.timeStamp }
  window.addEventListener('pointermove', onHeroPointerMove)
  window.addEventListener('pointerup', onHeroPointerUp)
  window.addEventListener('pointercancel', onHeroPointerUp)
}
function onHeroPointerMove(event) {
  if (!heroStart || event.pointerId !== heroStart.id) return
  const dx = event.clientX - heroStart.x
  if (!heroDrag.active) {
    if (Math.abs(dx) < 8 || Math.abs(dx) < Math.abs(event.clientY - heroStart.y)) return
    heroDrag.active = true
  }
  heroDrag.dx = dx
}
function onHeroPointerUp(event) {
  window.removeEventListener('pointermove', onHeroPointerMove)
  window.removeEventListener('pointerup', onHeroPointerUp)
  window.removeEventListener('pointercancel', onHeroPointerUp)
  const wasDragging = heroDrag.active
  const dx = heroDrag.dx
  const speed = heroStart && event ? Math.abs(dx) / Math.max(1, event.timeStamp - heroStart.t) : 0
  heroStart = null
  heroDrag.active = false
  heroDrag.dx = 0
  if (!wasDragging) return
  heroSuppressClick = true
  setTimeout(() => { heroSuppressClick = false }, 0)
  if (event?.type === 'pointerup' && (Math.abs(dx) >= HERO_SWIPE || (Math.abs(dx) >= 24 && speed >= HERO_FLICK))) {
    stepHero(dx < 0 ? 1 : -1)
  }
}
function onHeroClickCapture(event) {
  if (!heroSuppressClick) return
  event.preventDefault()
  event.stopPropagation()
  heroSuppressClick = false
}

watch(isVideo, () => {
  heroIndex.value = 0
  history.value = []
  recent.value = []
  top.value = []
  random.value = []
  allLists.value = []
  allTags.value = []
  loaded.value = false
  void load()
})
watch(() => heroItems.value.length, (length) => {
  if (heroIndex.value >= length) heroIndex.value = 0
})

let mounted = false
onMounted(() => {
  mounted = true
  void load()
  startHeroTimer()
})
onActivated(() => {
  // 第一次显示时 onMounted 已经加载过
  if (!mounted) void load()
  mounted = false
  startHeroTimer()
})
onDeactivated(stopHeroTimer)
onBeforeUnmount(() => {
  stopHeroTimer()
  onHeroPointerUp()
})

// ---------- 打开
function openItem(item) {
  router.push({ name: isVideo.value ? 'VideoDetail' : 'ComicDetail', params: { id: item.id } })
}

function resume(item) {
  if (isVideo.value) router.push({ name: 'VideoDetail', params: { id: item.id }, query: { autoplay: '1' } })
  else router.push({ name: 'ComicDetail', params: { id: item.id }, query: { autoread: '1' } })
}

function openItemMenu(event, item) {
  showMenu(event, [
    { label: resumeLabel(item), glyph: '', onClick: () => resume(item) },
    { label: '查看详情', glyph: '', onClick: () => openItem(item) }
  ])
}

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
  if (!isVideo.value) return false
  const width = Number(item?.media_width) || 0
  const height = Number(item?.media_height) || 0
  return !(width && height && height > width && item?.video_kind === 'general')
}

function videoPosition(item) {
  return positionsVersion.value >= 0 ? readPosition(positionKey(item)) : 0
}

function progressOf(item) {
  if (isVideo.value) {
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
  if (isVideo.value) {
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

/** 第二行小字：视频是番号或演员，漫画是作者 */
function subline(item) {
  if (isVideo.value) {
    const people = Array.isArray(item.actors) ? item.actors.filter(Boolean) : []
    return item.code || people.slice(0, 2).join('、') || item.creator || (item.media_duration ? formatClock(item.media_duration) : '')
  }
  return item.author || (item.total_page ? `${item.total_page} 页` : '')
}

function isNew(item) {
  const time = new Date(String(item?.create_time || '')).getTime()
  return Number.isFinite(time) && Date.now() - time < 3 * 24 * 3600 * 1000
}

function heroEyebrow(item) {
  if (!continueItems.value.length) return '最近添加'
  return `${isVideo.value ? '继续看' : '继续读'} · ${continueText(item)}`
}

// 综合评分，「评分最高」那一排用
function compositeOf(item) {
  return Number(item?.composite_score?.score) || 0
}

function scoreOf(item) {
  const score = Number(item?.score) || 0
  return score > 0 ? score : 0
}

function metaParts(item) {
  const parts = []
  if (scoreOf(item)) parts.push({ text: `★ ${scoreOf(item).toFixed(1)}`, star: true })
  if (isVideo.value) {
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
  if (isVideo.value) return progressOf(item) > 0 ? '继续播放' : '播放'
  return READING_ACTION_LABELS[readingAction(item)]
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
/* 文字和封面跟着切换方向滑：下一张从右边进来、旧的往左边出去 */
.lib-hero-fade-enter-active .lib-hero__body,
.lib-hero-fade-leave-active .lib-hero__body {
  transition: transform 520ms cubic-bezier(0.16, 1, 0.3, 1), opacity 520ms var(--f-ease);
}
.lib-hero-fade-enter-from .lib-hero__body { transform: translateX(calc(var(--hero-dir, 1) * 64px)); }
.lib-hero-fade-leave-to .lib-hero__body { transform: translateX(calc(var(--hero-dir, 1) * -64px)); }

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
  display: -webkit-box;
  margin-top: 8px;
  overflow: hidden;
  color: var(--f-text-1);
  font: 500 14px/20px var(--f-font);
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
  .lib-hero-fade-enter-active,
  .lib-hero-fade-leave-active,
  .lib-hero-fade-enter-active .lib-hero__body,
  .lib-hero-fade-leave-active .lib-hero__body { transition: none; }
}

/* ---------- 首页新增 ---------- */
.home-page { padding-bottom: 40px; }
.lib-hero { user-select: none; touch-action: pan-y; }
.lib-hero.is-dragging { cursor: grabbing; }
.lib-hero.is-dragging .lib-hero__body { transition: none; }
.lib-hero__body { transition: transform var(--f-normal) var(--f-ease), opacity var(--f-normal) var(--f-ease); }
.lib-hero__step {
  position: absolute;
  top: 50%;
  z-index: 2;
  display: grid;
  place-items: center;
  width: 36px;
  height: 56px;
  margin-top: -28px;
  padding: 0;
  border: 0;
  border-radius: var(--f-radius-control);
  background: rgb(0 0 0 / 0.28);
  color: #fff;
  font-size: 14px;
  opacity: 0;
  cursor: default;
  backdrop-filter: blur(20px);
  transition: opacity var(--f-fast) var(--f-ease), background var(--f-fast) var(--f-ease);
}
.lib-hero__step.is-prev { left: 8px; }
.lib-hero__step.is-next { right: 8px; }
.lib-hero:hover .lib-hero__step { opacity: 1; }
.lib-hero__step:hover { background: rgb(0 0 0 / 0.45); }

.home-head {
  padding: 8px 0 12px;
}
.home-head h1 { margin: 0 0 6px; color: var(--f-text-1); font: 600 28px/36px var(--f-font-display); }
.home-head p { margin: 0 0 16px; color: var(--f-text-2); font: 400 14px/20px var(--f-font); }
/* 没有大图时各排不用再往里缩 */
.home-head ~ .lib-row { padding: 0; }

.lib-row__action {
  display: inline-flex;
  align-items: center;
  gap: 6px;
  padding: 0;
  border: 0;
  background: none;
  cursor: default;
}
.lib-row__action .f-glyph { font-size: 11px; }
.lib-row__action:disabled { opacity: 0.5; }

.lib-card__rank {
  position: absolute;
  left: 0;
  bottom: 0;
  min-width: 30px;
  padding: 2px 8px;
  border-top-right-radius: 6px;
  background: rgb(0 0 0 / 0.62);
  color: #fff;
  font: 700 15px/22px var(--f-font-display);
  text-align: center;
}
.lib-card__sub .is-star { color: #e3a008; font-weight: 600; }

.home-list {
  flex: none;
  display: flex;
  flex-direction: column;
  justify-content: flex-end;
  gap: 2px;
  width: 200px;
  height: 104px;
  padding: 14px 16px;
  border: 1px solid var(--f-card-stroke);
  border-radius: 8px;
  background: var(--f-card);
  background-clip: padding-box;
  color: inherit;
  text-align: left;
  cursor: pointer;
  transition: transform var(--f-normal) var(--f-ease), background var(--f-fast) var(--f-ease);
}
.home-list:hover { background: var(--f-card-hover); transform: translateY(-3px); }
.home-list__glyph { margin-bottom: auto; color: var(--f-accent); font-size: 18px; }
.home-list__name {
  overflow: hidden;
  color: var(--f-text-1);
  font: 600 14px/20px var(--f-font);
  white-space: nowrap;
  text-overflow: ellipsis;
}
.home-list__count { color: var(--f-text-3); font: 400 12px/16px var(--f-font); }

.home-tags {
  display: flex;
  flex-wrap: wrap;
  gap: 8px;
}
.home-tag {
  display: inline-flex;
  align-items: center;
  gap: 8px;
  height: 32px;
  padding: 0 12px;
  border: 1px solid var(--f-control-stroke);
  border-radius: 16px;
  background: var(--f-control);
  color: var(--f-text-1);
  font: 400 13px/18px var(--f-font);
  text-decoration: none;
}
.home-tag:hover { background: var(--f-control-hover); }
.home-tag span { color: var(--f-text-3); font-size: 12px; }
</style>
