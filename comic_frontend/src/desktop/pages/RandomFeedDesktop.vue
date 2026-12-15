<template>
  <div class="rf" :class="{ 'is-video': isVideoMode }">
    <header class="rf-head">
      <div class="rf-head__text">
        <h1 class="rf-head__title">{{ isVideoMode ? '视频随机流' : '漫画随机流' }}</h1>
        <p class="rf-head__sub">
          {{ isVideoMode ? '从本地视频里随机抽画面' : '从本地库和已缓存的预览库里随机抽页' }}，往下滚动会一直加载
        </p>
      </div>
      <span v-if="items.length" class="rf-head__count">已加载 {{ items.length }} 张</span>
      <FButton
        v-tip="'换一批（R）'"
        glyph="&#xE8B1;"
        data-testid="random-feed-refresh"
        :disabled="refreshing"
        @click="refresh"
      >
        换一批
      </FButton>
    </header>

    <section
      ref="scrollerRef"
      class="rf-scroller"
      data-testid="random-feed-scroller"
    >
      <div v-if="items.length" ref="wallRef" class="rf-wall" :style="{ '--rf-cols': columns.length }">
        <div v-for="(column, colIndex) in columns" :key="colIndex" class="rf-col">
          <button
            v-for="index in column"
            :key="tileKey(index)"
            type="button"
            class="rf-tile"
            :class="{ 'is-loaded': loaded[index] }"
            data-testid="random-feed-card"
            :data-index="index"
            :aria-label="items[index]?.title"
            @click="openViewer(index)"
            @contextmenu="onTileMenu($event, index)"
          >
            <span class="rf-tile__art" :style="{ aspectRatio: aspectOf(index) }">
              <img
                :src="imageOf(items[index])"
                alt=""
                loading="lazy"
                decoding="async"
                draggable="false"
                @load="onImageLoad($event, index)"
              >
            </span>
            <span class="rf-tile__info">
              <span class="rf-tile__title">{{ items[index]?.title || items[index]?.content_id }}</span>
              <span class="rf-tile__sub">{{ subText(items[index]) }}</span>
            </span>
            <span v-if="items[index]?.source === 'preview'" class="rf-tile__chip">预览</span>
          </button>
        </div>
      </div>

      <FEmpty
        v-else-if="!loading && !loadingMore"
        glyph="&#xE8B1;"
        :title="errorText ? '加载失败' : '还没有可以随机的内容'"
        :description="errorText || (isVideoMode ? '本地库里有视频后，这里会随机展示它们的画面' : '本地库或预览库里有漫画后，这里会随机展示它们的页面')"
      >
        <FButton @click="refresh">重试</FButton>
      </FEmpty>

      <div ref="sentinelRef" class="rf-tail">
        <template v-if="loading || loadingMore">
          <FSpinner size="20" />
          <span>{{ items.length ? '继续加载…' : '正在抽取…' }}</span>
        </template>
        <span v-else-if="errorText && items.length" class="rf-tail__error">{{ errorText }}</span>
      </div>
    </section>

    <!-- 大图 -->
    <transition name="rf-viewer">
      <div
        v-if="viewerOpen && viewerItem"
        class="rf-viewer"
        role="dialog"
        aria-modal="true"
        :aria-label="viewerItem.title"
      >
        <div
          ref="stageRef"
          class="rf-stage"
          :class="{ 'is-zoomed': zoom.scale > 1, 'is-dragging': zoom.dragging }"
          @wheel.prevent="onStageWheel"
          @pointerdown="onStagePointerDown"
          @dblclick="toggleZoom"
          @click.self="closeViewer"
        >
          <img
            :key="viewerIndex"
            class="rf-stage__img"
            :src="imageOf(viewerItem)"
            :alt="viewerItem.title"
            draggable="false"
            :style="{ transform: `translate(${zoom.x}px, ${zoom.y}px) scale(${zoom.scale})` }"
          >
          <button
            type="button"
            class="rf-nav rf-nav--prev f-glyph"
            aria-label="上一张"
            :disabled="viewerIndex <= 0"
            @click.stop="step(-1)"
          >&#xE76B;</button>
          <button
            type="button"
            class="rf-nav rf-nav--next f-glyph"
            aria-label="下一张"
            @click.stop="step(1)"
          >&#xE76C;</button>
          <span v-if="zoom.scale > 1" class="rf-zoom-badge">{{ Math.round(zoom.scale * 100) }}%</span>
        </div>

        <aside class="rf-side">
          <div class="rf-side__top">
            <span class="rf-side__pos">{{ viewerIndex + 1 }} / {{ items.length }}</span>
            <button v-tip="'关闭（Esc）'" type="button" class="rf-side__close f-glyph" aria-label="关闭" @click="closeViewer">&#xE8BB;</button>
          </div>
          <span class="rf-side__chip">{{ viewerItem.source === 'preview' ? '预览库缓存' : '本地库' }}</span>
          <h2 class="rf-side__title">{{ viewerItem.title || viewerItem.content_id }}</h2>
          <p v-if="viewerItem.author" class="rf-side__line">{{ viewerItem.author }}</p>
          <p class="rf-side__meta">
            <span v-if="viewerItem.page_num && !isVideoMode">第 {{ viewerItem.page_num }} 页</span>
            <span v-if="Number(viewerItem.score) > 0">★ {{ Number(viewerItem.score).toFixed(1) }}</span>
          </p>
          <div class="rf-side__actions">
            <FButton variant="accent" glyph="&#xE946;" data-testid="random-feed-detail" @click="goToDetail(viewerItem)">
              查看详情
            </FButton>
            <FButton v-if="canRead(viewerItem)" glyph="&#xE736;" @click="readFrom(viewerItem)">
              从第 {{ viewerItem.page_num }} 页开始读
            </FButton>
          </div>
          <p class="rf-side__keys">
            <span><kbd>←</kbd><kbd>→</kbd> 切换</span>
            <span>滚轮缩放，双击放大</span>
            <span><kbd>Enter</kbd> 详情 · <kbd>Esc</kbd> 关闭</span>
          </p>
        </aside>
      </div>
    </transition>
  </div>
</template>

<script setup>
// 桌面版随机流：瀑布流墙 + 点开看大图。数据和手机版共用 randomFeed store（同一个随机序列）。
import { computed, nextTick, onActivated, onDeactivated, onMounted, onUnmounted, reactive, ref, watch } from 'vue'
import { useRouter } from 'vue-router'
import { useModeStore, useRandomFeedStore } from '@/stores'
import { toBackendUrl } from '@/utils/url'
import FButton from '@/desktop/ui/FButton.vue'
import FEmpty from '@/desktop/ui/FEmpty.vue'
import FSpinner from '@/desktop/ui/FSpinner.vue'
import { showMenu, toast, vTip } from '@/desktop/ui/overlays'

defineOptions({ name: 'RandomFeedDesktop' })

const router = useRouter()
const modeStore = useModeStore()
const randomFeedStore = useRandomFeedStore()

const isVideoMode = computed(() => modeStore.isVideoMode)
const modeKey = computed(() => (isVideoMode.value ? 'video' : 'comic'))
const modeState = computed(() => randomFeedStore.getState(modeKey.value))
const items = computed(() => modeState.value.items || [])
const loading = computed(() => Boolean(modeState.value.loading))
const loadingMore = computed(() => Boolean(modeState.value.loadingMore))
const errorText = computed(() => modeState.value.error || '')

const scrollerRef = ref(null)
const wallRef = ref(null)
const sentinelRef = ref(null)
const stageRef = ref(null)
const refreshing = ref(false)

// ---------- 图片地址
function imageOf(item) {
  const text = String(item?.image_url || '').trim()
  if (!text) return ''
  if (text.startsWith('data:') || text.startsWith('blob:')) return text
  if (/^https?:\/\//.test(text) || text.startsWith('/')) return toBackendUrl(text)
  return toBackendUrl(`/${text}`)
}

function subText(item) {
  if (!item) return ''
  const parts = []
  if (item.author) parts.push(item.author)
  if (item.page_num && !isVideoMode.value) parts.push(`第 ${item.page_num} 页`)
  return parts.join(' · ')
}

const tileKey = (index) => `${modeKey.value}-${index}-${items.value[index]?.content_id || ''}`

// ---------- 瀑布流：每张图按出现顺序放进当前最矮的一列，放下后不再挪动（加载更多时不跳）
// 高度先按默认比例估，图片加载出来后用真实比例修正这一列的估计高度
const defaultRatio = computed(() => (isVideoMode.value ? 9 / 16 : 1.42))
const columns = ref([[]])
const loaded = reactive({})
const ratios = reactive({}) // index → 高/宽
let colHeights = [0]
let placedCount = 0
let placedFirstKey = ''
let colOf = []

const ratioOf = (index) => ratios[index] || defaultRatio.value
const aspectOf = (index) => `1 / ${ratioOf(index)}`

function columnCountFor(width) {
  const target = isVideoMode.value ? 340 : 232
  const gap = 12
  return Math.max(2, Math.min(8, Math.floor((width + gap) / (target + gap))))
}

function layoutAll() {
  const width = scrollerRef.value?.clientWidth || 1200
  const count = columnCountFor(width - 48)
  columns.value = Array.from({ length: count }, () => [])
  colHeights = new Array(count).fill(0)
  colOf = []
  placedCount = 0
  placedFirstKey = items.value[0] ? `${items.value[0].content_id}#${items.value[0].sequence_index}` : ''
  placeNew()
}

function placeNew() {
  const list = items.value
  if (placedCount >= list.length) return
  const next = columns.value.map((column) => column.slice())
  for (let index = placedCount; index < list.length; index += 1) {
    let target = 0
    for (let col = 1; col < colHeights.length; col += 1) {
      if (colHeights[col] < colHeights[target] - 0.01) target = col
    }
    next[target].push(index)
    colHeights[target] += ratioOf(index)
    colOf[index] = target
  }
  placedCount = list.length
  columns.value = next
}

function onImageLoad(event, index) {
  const img = event.target
  loaded[index] = true
  // 太小的是占位图，不按它的比例排
  if (!img?.naturalWidth || img.naturalWidth < 16 || ratios[index]) return
  const ratio = Math.min(3, Math.max(0.3, img.naturalHeight / img.naturalWidth))
  const col = colOf[index]
  if (col != null) colHeights[col] += ratio - defaultRatio.value
  ratios[index] = ratio
}

watch(items, (list) => {
  const firstKey = list[0] ? `${list[0].content_id}#${list[0].sequence_index}` : ''
  // 换了一批、切了漫画 / 视频：重新排；只是追加：接着往后放
  if (list.length < placedCount || firstKey !== placedFirstKey) {
    for (const key of Object.keys(ratios)) delete ratios[key]
    for (const key of Object.keys(loaded)) delete loaded[key]
    layoutAll()
    return
  }
  placeNew()
})

let resizeObserver = null
let lastColumnCount = 0
let resizeTimer = 0

function currentColumnCount() {
  const width = scrollerRef.value?.clientWidth || 0
  return width ? columnCountFor(width - 48) : 0
}

// 宽度停下来再决定要不要换列数：收起侧栏、从详情页返回时内容区宽度有一段过渡动画，
// 中途可能短暂少一列，跟着重排的话所有卡片会换位置，回来就找不到刚才看的那张
function onResize() {
  window.clearTimeout(resizeTimer)
  const count = currentColumnCount()
  if (!count || count === lastColumnCount) return
  resizeTimer = window.setTimeout(() => {
    const settled = currentColumnCount()
    if (!settled || settled === lastColumnCount) return
    lastColumnCount = settled
    relayoutInPlace()
  }, 200)
}

// 列数真的变了：重排后让视野里最上面那张图留在原来的高度
async function relayoutInPlace() {
  const scroller = scrollerRef.value
  const viewTop = scroller?.getBoundingClientRect().top || 0
  const tile = scroller?.scrollTop
    ? [...scroller.querySelectorAll('.rf-tile')]
      .map((el) => ({ index: el.dataset.index, rect: el.getBoundingClientRect() }))
      .filter(({ rect }) => rect.bottom > viewTop + 40)
      .sort((a, b) => a.rect.top - b.rect.top)[0]
    : null
  layoutAll()
  if (!tile) return
  await nextTick()
  const moved = scroller.querySelector(`.rf-tile[data-index="${tile.index}"]`)
  if (moved) scroller.scrollTop += moved.getBoundingClientRect().top - tile.rect.top
}

// ---------- 数据
async function ensureData() {
  try {
    await randomFeedStore.ensureSession(modeKey.value)
    if (!items.value.length) await loadMore()
  } catch (error) {
    toast(error?.message || '初始化随机流失败', 'error')
  }
}

let loadingPromise = null
function loadMore() {
  if (loadingPromise) return loadingPromise
  loadingPromise = randomFeedStore
    .loadMore(modeKey.value, 24)
    .catch((error) => {
      toast(error?.message || '加载随机流失败', 'error')
      return []
    })
    .finally(() => {
      loadingPromise = null
      // 一屏还没填满（窗口很高）就接着加载
      nextTick(checkSentinel)
    })
  return loadingPromise
}

async function refresh() {
  if (refreshing.value) return
  refreshing.value = true
  try {
    closeViewer()
    await randomFeedStore.refreshSequence(modeKey.value)
    await loadMore()
    if (scrollerRef.value) scrollerRef.value.scrollTop = 0
  } catch (error) {
    toast(error?.message || '换一批失败', 'error')
  } finally {
    refreshing.value = false
  }
}

let sentinelObserver = null
function checkSentinel() {
  const scroller = scrollerRef.value
  const sentinel = sentinelRef.value
  if (!scroller || !sentinel || !active) return
  const nearBottom = sentinel.offsetTop - scroller.scrollTop - scroller.clientHeight < 900
  if (nearBottom && items.value.length && !loadingMore.value && !errorText.value) loadMore()
}

// ---------- 跳转
function goToDetail(item) {
  if (!item?.detail_route_name || !item?.detail_id) {
    toast('这一项暂时不能打开详情', 'warning')
    return
  }
  router.push({ name: item.detail_route_name, params: { id: item.detail_id } })
}

const READER_OF = { ComicDetail: 'ComicReader', RecommendationDetail: 'RecommendationReader' }
const canRead = (item) => Boolean(item && !isVideoMode.value && READER_OF[item.detail_route_name] && Number(item.page_num) > 0)

function readFrom(item) {
  if (!canRead(item)) return
  router.push({ name: READER_OF[item.detail_route_name], params: { id: item.detail_id }, query: { page: item.page_num } })
}

function onTileMenu(event, index) {
  const item = items.value[index]
  if (!item) return
  showMenu(event, [
    { label: '查看大图', glyph: '', onClick: () => openViewer(index) },
    { label: '查看详情', glyph: '', onClick: () => goToDetail(item) },
    canRead(item) && { label: `从第 ${item.page_num} 页开始读`, glyph: '', onClick: () => readFrom(item) }
  ])
}

// ---------- 大图
const viewerOpen = ref(false)
const viewerIndex = ref(0)
const viewerItem = computed(() => items.value[viewerIndex.value] || null)
const zoom = reactive({ scale: 1, x: 0, y: 0, dragging: false })

function resetZoom() {
  zoom.scale = 1
  zoom.x = 0
  zoom.y = 0
}

function openViewer(index) {
  viewerIndex.value = index
  resetZoom()
  viewerOpen.value = true
}

function closeViewer() {
  if (!viewerOpen.value) return
  viewerOpen.value = false
  // 回到墙上时，刚才看的那张要在视野里
  nextTick(() => {
    const tile = scrollerRef.value?.querySelector(`.rf-tile[data-index="${viewerIndex.value}"]`)
    tile?.scrollIntoView({ block: 'nearest' })
    tile?.focus({ preventScroll: true })
  })
}

function step(delta) {
  const next = viewerIndex.value + delta
  if (next < 0) return
  if (next >= items.value.length) {
    loadMore()
    return
  }
  viewerIndex.value = next
  resetZoom()
  if (items.value.length - next < 6) loadMore()
}

function zoomTo(scale, clientX, clientY) {
  const stage = stageRef.value
  const next = Math.min(6, Math.max(1, scale))
  if (!stage || next === 1) {
    resetZoom()
    return
  }
  // 以鼠标位置为中心缩放
  const rect = stage.getBoundingClientRect()
  const cx = clientX - rect.left - rect.width / 2
  const cy = clientY - rect.top - rect.height / 2
  const factor = next / zoom.scale
  zoom.x = cx - (cx - zoom.x) * factor
  zoom.y = cy - (cy - zoom.y) * factor
  zoom.scale = next
}

function onStageWheel(event) {
  zoomTo(zoom.scale * Math.pow(1.0015, -event.deltaY), event.clientX, event.clientY)
}

function toggleZoom(event) {
  if (zoom.scale > 1) resetZoom()
  else zoomTo(2.5, event.clientX, event.clientY)
}

function onStagePointerDown(event) {
  if (zoom.scale <= 1 || event.button !== 0) return
  const startX = event.clientX - zoom.x
  const startY = event.clientY - zoom.y
  zoom.dragging = true
  const move = (e) => {
    zoom.x = e.clientX - startX
    zoom.y = e.clientY - startY
  }
  const up = () => {
    zoom.dragging = false
    window.removeEventListener('pointermove', move)
    window.removeEventListener('pointerup', up)
  }
  window.addEventListener('pointermove', move)
  window.addEventListener('pointerup', up)
}

// ---------- 键盘
function isTyping(target) {
  const tag = target?.tagName
  return tag === 'INPUT' || tag === 'TEXTAREA' || target?.isContentEditable
}

function onKeydown(event) {
  if (event.ctrlKey || event.metaKey || event.altKey || isTyping(event.target)) return
  if (viewerOpen.value) {
    const actions = {
      ArrowLeft: () => step(-1),
      ArrowRight: () => step(1),
      ArrowUp: () => step(-1),
      ArrowDown: () => step(1),
      Escape: closeViewer,
      Enter: () => goToDetail(viewerItem.value)
    }
    const action = actions[event.key]
    if (!action) return
    event.preventDefault()
    action()
    return
  }
  if (event.key === 'r' || event.key === 'R') {
    event.preventDefault()
    refresh()
  }
}

// ---------- 生命周期：页面被缓存时记住滚动位置
let active = false
let savedScrollTop = 0

// 离开页面时元素已经摘下来了，读不到滚动位置，所以滚动时就记下
function onScroll() {
  // 被 keep-alive 摘下时元素脱离文档、滚动归零，这时的滚动事件不算
  if (!active || !scrollerRef.value?.isConnected) return
  savedScrollTop = scrollerRef.value?.scrollTop || 0
  checkSentinel()
}

onMounted(async () => {
  resizeObserver = new ResizeObserver(onResize)
  if (scrollerRef.value) resizeObserver.observe(scrollerRef.value)
  sentinelObserver = new IntersectionObserver((entries) => {
    if (entries.some((entry) => entry.isIntersecting)) checkSentinel()
  }, { root: scrollerRef.value, rootMargin: '0px 0px 900px 0px' })
  if (sentinelRef.value) sentinelObserver.observe(sentinelRef.value)
  scrollerRef.value?.addEventListener('scroll', onScroll, { passive: true })
  layoutAll()
  lastColumnCount = columns.value.length
  // 不在 keep-alive 里时没有 activated，自己启动
  setTimeout(activate, 0)
})

function activate() {
  if (active) return
  active = true
  window.addEventListener('keydown', onKeydown)
  if (scrollerRef.value && savedScrollTop) scrollerRef.value.scrollTop = savedScrollTop
  ensureData()
}

function deactivate() {
  if (!active) return
  active = false
  window.removeEventListener('keydown', onKeydown)
}

onActivated(activate)
onDeactivated(deactivate)

onUnmounted(() => {
  active = false
  window.removeEventListener('keydown', onKeydown)
  window.clearTimeout(resizeTimer)
  resizeObserver?.disconnect()
  sentinelObserver?.disconnect()
  scrollerRef.value?.removeEventListener('scroll', onScroll)
})

watch(modeKey, () => {
  closeViewer()
  if (scrollerRef.value) scrollerRef.value.scrollTop = 0
  savedScrollTop = 0
  layoutAll()
  if (active) ensureData()
})
</script>

<style scoped>
.rf {
  position: relative;
  display: flex;
  flex-direction: column;
  height: 100%;
  min-height: 0;
}

/* ---------- 顶部 */
.rf-head {
  flex: none;
  display: flex;
  align-items: center;
  gap: 16px;
  padding: 20px 28px 16px;
}
.rf-head__text { flex: 1; min-width: 0; }
.rf-head__title {
  margin: 0;
  color: var(--f-text-1);
  font: 600 28px/36px var(--f-font-display);
}
.rf-head__sub {
  margin: 2px 0 0;
  color: var(--f-text-2);
  font: 400 13px/18px var(--f-font);
}
.rf-head__count {
  color: var(--f-text-3);
  font: 400 12px/16px var(--f-font-small);
  white-space: nowrap;
}

/* ---------- 墙 */
.rf-scroller {
  flex: 1;
  min-height: 0;
  overflow-y: auto;
  padding: 0 24px 24px;
  scrollbar-gutter: stable;
}
.rf-wall {
  display: grid;
  grid-template-columns: repeat(var(--rf-cols), minmax(0, 1fr));
  gap: 12px;
  align-items: start;
}
.rf-col {
  display: flex;
  flex-direction: column;
  gap: 12px;
  min-width: 0;
}
.rf-tile {
  position: relative;
  display: block;
  width: 100%;
  padding: 0;
  border: 0;
  border-radius: var(--f-radius-overlay);
  background: var(--f-card);
  overflow: hidden;
  color: #fff;
  text-align: left;
  cursor: pointer;
  box-shadow: 0 0 0 1px var(--f-card-stroke);
  transition: box-shadow var(--f-fast) var(--f-ease), transform var(--f-normal) var(--f-ease);
}
.rf-tile:hover {
  box-shadow: 0 0 0 1px var(--f-card-stroke), var(--f-shadow-flyout);
  transform: translateY(-2px);
}
.rf-tile:focus-visible { outline: 2px solid var(--f-text-1); outline-offset: 2px; }
.rf-tile__art {
  display: block;
  width: 100%;
  background: var(--f-subtle-hover);
}
.rf-tile__art img {
  display: block;
  width: 100%;
  height: 100%;
  object-fit: cover;
  opacity: 0;
  transition: opacity var(--f-normal) var(--f-ease);
}
.rf-tile.is-loaded .rf-tile__art img { opacity: 1; }
.rf-tile__info {
  position: absolute;
  left: 0;
  right: 0;
  bottom: 0;
  display: flex;
  flex-direction: column;
  padding: 28px 12px 10px;
  background: linear-gradient(0deg, rgb(0 0 0 / 0.72), transparent);
  opacity: 0;
  transform: translateY(6px);
  transition: opacity var(--f-fast) var(--f-ease), transform var(--f-normal) var(--f-ease);
  pointer-events: none;
}
.rf-tile:hover .rf-tile__info,
.rf-tile:focus-visible .rf-tile__info { opacity: 1; transform: none; }
.rf-tile__title {
  overflow: hidden;
  font: 600 13px/18px var(--f-font);
  white-space: nowrap;
  text-overflow: ellipsis;
}
.rf-tile__sub {
  overflow: hidden;
  color: rgb(255 255 255 / 0.78);
  font: 400 12px/16px var(--f-font-small);
  white-space: nowrap;
  text-overflow: ellipsis;
}
.rf-tile__chip {
  position: absolute;
  top: 8px;
  left: 8px;
  padding: 1px 6px 2px;
  border-radius: var(--f-radius-control);
  background: rgb(0 0 0 / 0.55);
  font: 400 11px/16px var(--f-font-small);
  backdrop-filter: blur(8px);
}

.rf-tail {
  display: flex;
  align-items: center;
  justify-content: center;
  gap: 10px;
  min-height: 72px;
  color: var(--f-text-2);
  font: 400 13px/18px var(--f-font);
}
.rf-tail__error { color: var(--f-danger); }

/* ---------- 大图 */
.rf-viewer {
  position: absolute;
  inset: 0;
  z-index: 20;
  display: flex;
  background: rgb(10 10 10 / 0.94);
  backdrop-filter: blur(24px);
}
.rf-stage {
  position: relative;
  flex: 1;
  min-width: 0;
  display: grid;
  place-items: center;
  overflow: hidden;
  cursor: zoom-in;
}
.rf-stage.is-zoomed { cursor: grab; }
.rf-stage.is-dragging { cursor: grabbing; }
.rf-stage__img {
  /* 铺满舞台再按比例缩进去：小图也放大到整屏高 */
  position: absolute;
  inset: 16px 72px;
  width: calc(100% - 144px);
  height: calc(100% - 32px);
  object-fit: contain;
  user-select: none;
  transform-origin: center;
  transition: transform 80ms linear;
  pointer-events: none;
  animation: rf-img-in var(--f-normal) var(--f-ease);
}
.rf-stage.is-dragging .rf-stage__img { transition: none; }
@keyframes rf-img-in { from { opacity: 0; } }
.rf-nav {
  position: absolute;
  top: 50%;
  display: grid;
  place-items: center;
  width: 40px;
  height: 64px;
  margin-top: -32px;
  border: 0;
  border-radius: var(--f-radius-overlay);
  background: rgb(255 255 255 / 0.08);
  color: #fff;
  font-size: 16px;
  cursor: pointer;
  transition: background var(--f-fast) var(--f-ease);
}
.rf-nav:hover:not(:disabled) { background: rgb(255 255 255 / 0.18); }
.rf-nav:disabled { opacity: 0.3; cursor: default; }
.rf-nav--prev { left: 16px; }
.rf-nav--next { right: 16px; }
.rf-zoom-badge {
  position: absolute;
  left: 50%;
  bottom: 16px;
  padding: 2px 10px 4px;
  border-radius: 12px;
  background: rgb(0 0 0 / 0.6);
  color: #fff;
  font: 400 12px/16px var(--f-font-small);
  transform: translateX(-50%);
  pointer-events: none;
}

.rf-side {
  flex: none;
  display: flex;
  flex-direction: column;
  width: 320px;
  padding: 16px 24px 24px;
  border-left: 1px solid rgb(255 255 255 / 0.08);
  background: rgb(32 32 32 / 0.9);
  color: #fff;
}
.rf-side__top {
  display: flex;
  align-items: center;
  justify-content: space-between;
  margin-bottom: 24px;
}
.rf-side__pos { color: rgb(255 255 255 / 0.6); font: 400 12px/16px var(--f-font-small); }
.rf-side__close {
  display: grid;
  place-items: center;
  width: 32px;
  height: 32px;
  border: 0;
  border-radius: var(--f-radius-control);
  background: transparent;
  color: #fff;
  font-size: 12px;
  cursor: pointer;
}
.rf-side__close:hover { background: rgb(255 255 255 / 0.1); }
.rf-side__chip {
  align-self: flex-start;
  padding: 1px 8px 3px;
  border-radius: var(--f-radius-control);
  background: rgb(255 255 255 / 0.1);
  color: rgb(255 255 255 / 0.8);
  font: 400 12px/16px var(--f-font-small);
}
.rf-side__title {
  margin: 12px 0 4px;
  font: 600 20px/28px var(--f-font-display);
  word-break: break-word;
}
.rf-side__line {
  margin: 0;
  color: rgb(255 255 255 / 0.78);
  font: 400 14px/20px var(--f-font);
}
.rf-side__meta {
  display: flex;
  gap: 12px;
  margin: 8px 0 0;
  color: rgb(255 255 255 / 0.6);
  font: 400 13px/18px var(--f-font);
}
.rf-side__actions {
  display: flex;
  flex-direction: column;
  gap: 8px;
  margin-top: 24px;
}
.rf-side__actions :deep(.f-btn--standard) {
  border-color: rgb(255 255 255 / 0.08);
  background: rgb(255 255 255 / 0.08);
  color: #fff;
}
.rf-side__actions :deep(.f-btn--standard:hover) { background: rgb(255 255 255 / 0.14); }
.rf-side__keys {
  display: flex;
  flex-direction: column;
  gap: 6px;
  margin: auto 0 0;
  color: rgb(255 255 255 / 0.5);
  font: 400 12px/16px var(--f-font-small);
}
.rf-side__keys kbd {
  display: inline-block;
  min-width: 18px;
  margin-right: 3px;
  padding: 0 4px;
  border: 1px solid rgb(255 255 255 / 0.2);
  border-radius: 3px;
  font: inherit;
  text-align: center;
}

.rf-viewer-enter-active { transition: opacity var(--f-normal) var(--f-ease); }
.rf-viewer-leave-active { transition: opacity 120ms linear; }
.rf-viewer-enter-from,
.rf-viewer-leave-to { opacity: 0; }
</style>
