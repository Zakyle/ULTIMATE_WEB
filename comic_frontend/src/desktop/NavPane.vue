<template>
  <!--
    桌面布局的导航侧栏，两种形态：
    - 展开（宽屏默认）：顶部漫画 / 视频切换，主入口带数量，「我的」一组放收藏、浏览历史和清单
    - 窄栏（窄屏、竖着的平板，或手动收起）：图标下面带两字标签，选中项是图标外的胶囊
    窄屏时点标题栏的菜单键或在窄栏上往右滑，展开的侧栏浮在内容上（overlay）。
  -->
  <nav
    class="f-pane"
    :class="{ 'is-rail': rail, 'is-overlay': overlay }"
    aria-label="主导航"
    @pointerdown="onSwipeStart"
  >
    <div class="pn-mode" role="group" aria-label="内容类型">
      <button
        v-for="item in MODES"
        :key="item.value"
        type="button"
        class="pn-mode__btn"
        :class="{ active: modeStore.currentMode === item.value }"
        :aria-pressed="modeStore.currentMode === item.value"
        :title="`${item.label}（Ctrl ${item.key}）`"
        @click="setMode(item.value)"
      >
        <i class="f-glyph" aria-hidden="true">{{ item.glyph }}</i>
        <span>{{ item.label }}</span>
      </button>
    </div>

    <div class="pn-scroll">
      <div class="pn-group">
        <router-link
          v-for="item in mainItems"
          :key="item.path"
          v-slot="{ href, navigate }"
          :to="item.path"
          custom
        >
          <a
            :href="href"
            class="nav-item"
            :class="{ active: activePath === item.path }"
            :title="rail ? item.label : undefined"
            :aria-current="activePath === item.path ? 'page' : undefined"
            @click="go(item.path, navigate, $event)"
          >
            <span class="nav-icon"><i class="f-glyph nav-glyph" aria-hidden="true">{{ item.glyph }}</i></span>
            <span class="nav-label">{{ rail ? (item.shortLabel || item.label) : item.label }}</span>
            <span v-if="!rail && countOf(item)" class="nav-count">{{ countOf(item) }}</span>
          </a>
        </router-link>
      </div>

      <div v-if="!rail" class="pn-group">
        <div class="pn-head">
          <span>我的</span>
          <router-link class="pn-head__more" to="/lists" @click="emit('navigate')">全部清单</router-link>
        </div>
        <button
          v-if="favorites"
          type="button"
          class="nav-item"
          :class="{ active: isListActive(favorites.id) }"
          @click="openList(favorites)"
          @contextmenu="listMenu($event, favorites)"
        >
          <span class="nav-icon"><i class="f-glyph nav-glyph is-star" aria-hidden="true">&#xE735;</i></span>
          <span class="nav-label">收藏</span>
          <span v-if="listCount(favorites)" class="nav-count">{{ listCount(favorites) }}</span>
        </button>
        <router-link v-slot="{ href, navigate }" to="/history" custom>
          <a
            :href="href"
            class="nav-item"
            :class="{ active: route.name === 'ReadingHistory' }"
            @click="go('/history', navigate, $event)"
          >
            <span class="nav-icon"><i class="f-glyph nav-glyph" aria-hidden="true">&#xE81C;</i></span>
            <span class="nav-label">浏览历史</span>
          </a>
        </router-link>
        <button
          v-for="list in shownLists"
          :key="list.id"
          type="button"
          class="nav-item"
          :class="{ active: isListActive(list.id) }"
          :title="list.desc || list.name"
          @click="openList(list)"
          @contextmenu="listMenu($event, list)"
        >
          <span class="nav-icon">
            <span class="pn-mono" :style="{ '--h': hueOf(list.id) }" aria-hidden="true">{{ initialOf(list.name) }}</span>
          </span>
          <span class="nav-label">{{ list.name }}</span>
          <i v-if="pinned.includes(list.id)" class="f-glyph pn-pin" aria-label="已固定">&#xE718;</i>
          <span v-else-if="listCount(list)" class="nav-count">{{ listCount(list) }}</span>
        </button>
      </div>
    </div>

    <div class="pn-footer">
      <router-link
        v-for="item in bottomItems"
        :key="item.path"
        v-slot="{ href, navigate }"
        :to="item.path"
        custom
      >
        <a
          :href="href"
          class="nav-item"
          :class="{ active: activePath === item.path }"
          :title="rail ? item.label : undefined"
          :aria-current="activePath === item.path ? 'page' : undefined"
          @click="go(item.path, navigate, $event)"
        >
          <span class="nav-icon"><i class="f-glyph nav-glyph" aria-hidden="true">{{ item.glyph }}</i></span>
          <span class="nav-label">{{ item.label }}</span>
        </a>
      </router-link>
    </div>
  </nav>
</template>

<script setup>
import { computed, onMounted, ref, watch } from 'vue'
import { useRoute, useRouter } from 'vue-router'
import { comicApi, videoApi, listApi } from '@/api'
import { useListStore, useModeStore } from '@/stores'
import { showMenu } from './ui/overlays'

const props = defineProps({
  items: { type: Array, required: true },
  activePath: { type: String, default: '' },
  rail: { type: Boolean, default: false },
  overlay: { type: Boolean, default: false },
  onNavClick: { type: Function, required: true }
})
const emit = defineEmits(['navigate', 'swipe-open'])

const MODES = [
  { value: 'comic', label: '漫画', glyph: '', key: '1' },
  { value: 'video', label: '视频', glyph: '', key: '2' }
]
const MAX_LISTS = 6
const PIN_KEY = 'ulw.nav.pinnedLists'

const route = useRoute()
const router = useRouter()
const modeStore = useModeStore()
const listStore = useListStore()

const isVideo = computed(() => modeStore.currentMode === 'video')
const mainItems = computed(() => props.items.filter((item) => !item.pinBottom))
const bottomItems = computed(() => props.items.filter((item) => item.pinBottom))

function setMode(value) {
  modeStore.setMode(value)
}

function go(path, navigate, event) {
  props.onNavClick(path, navigate, event)
  emit('navigate')
}

// ---------- 数量：本地库总数
const libraryTotal = ref(null)
let totalLoadedAt = 0

async function loadTotal(force = false) {
  if (!force && Date.now() - totalLoadedAt < 30000) return
  totalLoadedAt = Date.now()
  const video = isVideo.value
  try {
    const response = await (video ? videoApi : comicApi).getList({ paginate: true, page: 1, page_size: 1 })
    if (video !== isVideo.value) return
    const data = response?.data
    const total = Array.isArray(data) ? data.length : Number(data?.total)
    libraryTotal.value = Number.isFinite(total) ? total : null
  } catch (_) {
    libraryTotal.value = null
  }
}

function countOf(item) {
  if (item.path === '/library' && libraryTotal.value) return formatCount(libraryTotal.value)
  return ''
}

function formatCount(value) {
  if (value >= 10000) return `${Math.floor(value / 1000) / 10} 万`
  return String(value)
}

// ---------- 我的：收藏（默认清单）和自建清单
const allLists = ref([])

async function loadLists() {
  try {
    const response = await listApi.getListAll()
    if (response?.code === 200) allLists.value = response.data || []
  } catch (_) {
    // 读不到就先不显示，下次再试
  }
}

const modeLists = computed(() => {
  const type = isVideo.value ? 'video' : 'comic'
  return allLists.value.filter((list) => (list.content_type || 'comic') === type)
})
const favorites = computed(() => modeLists.value.find((list) => list.is_default))

const pinned = ref(readPinned())
function readPinned() {
  try {
    const value = JSON.parse(window.localStorage.getItem(PIN_KEY) || '[]')
    return Array.isArray(value) ? value : []
  } catch (_) {
    return []
  }
}
function savePinned() {
  try {
    window.localStorage.setItem(PIN_KEY, JSON.stringify(pinned.value))
  } catch (_) {
    // 写不进去就只在本次生效
  }
}
function togglePin(list) {
  pinned.value = pinned.value.includes(list.id)
    ? pinned.value.filter((id) => id !== list.id)
    : [...pinned.value, list.id]
  savePinned()
}

// 固定的排最前（按固定顺序），其余按内容多少，一共最多 6 个；空清单不占位置
const shownLists = computed(() => {
  const custom = modeLists.value.filter((list) => !list.is_default)
  const pinnedLists = pinned.value.map((id) => custom.find((list) => list.id === id)).filter(Boolean)
  const rest = custom
    .filter((list) => !pinned.value.includes(list.id) && listCount(list) > 0)
    .sort((a, b) => listCount(b) - listCount(a))
  return [...pinnedLists, ...rest].slice(0, Math.max(MAX_LISTS, pinnedLists.length))
})

function listCount(list) {
  return Number(isVideo.value ? list.video_count : list.comic_count) || 0
}

function isListActive(id) {
  return route.name === 'ListDetail' && String(route.params.id) === String(id)
}

function openList(list) {
  router.push({ name: 'ListDetail', params: { id: list.id } })
  emit('navigate')
}

function listMenu(event, list) {
  const isPinned = pinned.value.includes(list.id)
  showMenu(event, [
    { label: '打开', glyph: '', onClick: () => openList(list) },
    !list.is_default && { label: isPinned ? '取消固定' : '固定到侧栏', glyph: isPinned ? '' : '', onClick: () => togglePin(list) },
    { divider: true },
    { label: '管理清单', glyph: '', onClick: () => { router.push('/lists'); emit('navigate') } }
  ])
}

// 清单的小方块：取名字第一个字，颜色按 id 固定
function initialOf(name) {
  const text = String(name || '').trim()
  return text ? Array.from(text)[0].toUpperCase() : '#'
}
function hueOf(id) {
  let hash = 0
  for (const ch of String(id)) hash = (hash * 31 + ch.charCodeAt(0)) >>> 0
  return hash % 360
}

// ---------- 窄栏上往右滑：展开成浮层（不从屏幕最边上开始，避开安卓的返回手势）
let swipe = null
function onSwipeStart(event) {
  if (!props.rail || event.pointerType !== 'touch') return
  swipe = { x: event.clientX, y: event.clientY, id: event.pointerId }
  window.addEventListener('pointermove', onSwipeMove, { passive: true })
  window.addEventListener('pointerup', onSwipeEnd, { passive: true })
  window.addEventListener('pointercancel', onSwipeEnd, { passive: true })
}
function onSwipeMove(event) {
  if (!swipe || event.pointerId !== swipe.id) return
  const dx = event.clientX - swipe.x
  const dy = Math.abs(event.clientY - swipe.y)
  if (dx > 36 && dx > dy * 1.5) {
    onSwipeEnd()
    emit('swipe-open')
  }
}
function onSwipeEnd() {
  swipe = null
  window.removeEventListener('pointermove', onSwipeMove)
  window.removeEventListener('pointerup', onSwipeEnd)
  window.removeEventListener('pointercancel', onSwipeEnd)
}

// ---------- 刷新时机：切换漫画 / 视频、别的页面改了清单、离开导入和清单相关页面
watch(isVideo, () => {
  libraryTotal.value = null
  loadTotal(true)
})
watch(() => listStore.lists, () => loadLists(), { deep: false })
watch(() => route.name, (name, previous) => {
  const touched = ['ListManage', 'ListDetail', 'ImportCenter', 'ComicLocalImport', 'VideoLocalImport', 'ImportTasks', 'Trash']
  if (touched.includes(String(previous || ''))) {
    loadLists()
    loadTotal(true)
  } else {
    loadTotal()
  }
})

onMounted(() => {
  loadTotal(true)
  loadLists()
})
</script>

<style scoped>
.f-pane {
  position: fixed;
  top: var(--f-titlebar-h);
  bottom: 0;
  left: 0;
  z-index: 250;
  display: flex;
  flex-direction: column;
  width: var(--pane);
  padding: 10px 8px 10px;
  background: var(--f-shell-bg);
  overflow: hidden;
  transition: width var(--f-normal) var(--f-ease);
}

/* ---------- 漫画 / 视频 ---------- */
.pn-mode {
  flex: none;
  display: flex;
  gap: 2px;
  margin: 0 2px 10px;
  padding: 3px;
  border-radius: 10px;
  background: var(--f-shell-field);
}
.pn-mode__btn {
  flex: 1;
  display: flex;
  align-items: center;
  justify-content: center;
  gap: 6px;
  min-width: 0;
  height: 30px;
  border: 0;
  border-radius: 7px;
  background: transparent;
  color: var(--f-text-2);
  font: 400 13px/18px var(--f-font);
  white-space: nowrap;
  cursor: default;
  transition: background var(--f-fast) var(--f-ease), color var(--f-fast) var(--f-ease), box-shadow var(--f-fast) var(--f-ease);
}
.pn-mode__btn .f-glyph { font-size: 13px; }
.pn-mode__btn:hover:not(.active) { color: var(--f-text-1); background: var(--f-subtle-hover); }
.pn-mode__btn.active {
  background: var(--f-shell-raised);
  color: var(--f-accent-fg, var(--f-text-1));
  font-weight: 600;
  box-shadow: 0 1px 3px rgb(0 0 0 / 0.12);
}

/* ---------- 分组 ---------- */
.pn-scroll {
  flex: 1;
  min-height: 0;
  overflow-y: auto;
  overflow-x: hidden;
  scrollbar-width: none;
}
.pn-scroll::-webkit-scrollbar { display: none; }
.pn-group {
  display: flex;
  flex-direction: column;
  gap: 2px;
}
.pn-group + .pn-group { margin-top: 18px; }
.pn-head {
  display: flex;
  align-items: baseline;
  justify-content: space-between;
  padding: 0 10px 6px 12px;
  color: var(--f-text-3);
  font: 600 12px/16px var(--f-font-small);
  letter-spacing: 0.3px;
}
.pn-head__more {
  color: var(--f-text-3);
  font-weight: 400;
  text-decoration: none;
}
.pn-head__more:hover { color: var(--f-accent-fg, var(--f-accent)); }
.pn-footer {
  flex: none;
  display: flex;
  flex-direction: column;
  gap: 2px;
  padding-top: 8px;
  border-top: 1px solid var(--f-divider);
}

/* ---------- 导航项（展开） ---------- */
.nav-item {
  position: relative;
  display: flex;
  align-items: center;
  gap: 12px;
  height: 38px;
  padding: 0 10px 0 8px;
  border: 0;
  border-radius: 8px;
  background: transparent;
  color: var(--f-text-1);
  font: 400 14px/20px var(--f-font);
  text-decoration: none;
  text-align: left;
  white-space: nowrap;
  cursor: default;
  transition: background var(--f-fast) var(--f-ease), color var(--f-fast) var(--f-ease);
}
.nav-item:hover { background: var(--f-subtle-hover); }
.nav-item:active { background: var(--f-subtle-pressed); }
.nav-item.active {
  background: color-mix(in srgb, var(--f-accent) 13%, transparent);
  color: var(--f-accent-fg, var(--f-text-1));
  font-weight: 600;
}
.nav-item.active:hover { background: color-mix(in srgb, var(--f-accent) 19%, transparent); }
.nav-icon {
  flex: none;
  display: grid;
  place-items: center;
  width: 24px;
  height: 24px;
}
.nav-glyph {
  font-size: 17px;
  transition: transform 220ms cubic-bezier(0.2, 0.9, 0.3, 1.3);
}
.nav-item.active .nav-glyph { color: var(--f-accent-fg, var(--f-accent)); }
.nav-glyph.is-star { color: #e69500; }
:root[data-theme='dark'] .nav-glyph.is-star { color: #ffc83d; }
.nav-label {
  flex: 1;
  min-width: 0;
  overflow: hidden;
  text-overflow: ellipsis;
}
.nav-count {
  flex: none;
  color: var(--f-text-3);
  font: 400 12px/16px var(--f-font-small);
  font-variant-numeric: tabular-nums;
}
.nav-item.active .nav-count { color: inherit; opacity: 0.75; }
.pn-pin { flex: none; color: var(--f-text-3); font-size: 11px; }
.pn-mono {
  display: grid;
  place-items: center;
  width: 22px;
  height: 22px;
  border-radius: 6px;
  background: hsl(var(--h) 65% 50% / 0.16);
  color: hsl(var(--h) 55% 36%);
  font: 600 12px/1 var(--f-font);
}
:root[data-theme='dark'] .pn-mono { color: hsl(var(--h) 70% 74%); background: hsl(var(--h) 60% 50% / 0.22); }

/* ---------- 窄栏：图标下面带两字标签，选中项是图标外的胶囊 ---------- */
/* 横向手势留给「右滑展开」，竖向照常滚动 */
.f-pane.is-rail { padding: 10px 6px; touch-action: pan-y; }
.is-rail .pn-scroll { touch-action: pan-y; } /* 它自己是滚动容器，touch-action 不会从外层继承过来 */
.is-rail .pn-mode {
  flex-direction: column;
  margin: 0 4px 12px;
  padding: 3px;
  border-radius: 12px;
}
.is-rail .pn-mode__btn {
  flex-direction: column;
  gap: 1px;
  height: 44px;
  border-radius: 9px;
  font-size: 11px;
  line-height: 14px;
}
.is-rail .pn-mode__btn .f-glyph { font-size: 15px; }
.is-rail .pn-group { gap: 6px; }
.is-rail .nav-item {
  flex-direction: column;
  justify-content: center;
  gap: 3px;
  height: auto;
  padding: 4px 0 5px;
  background: transparent;
  font-size: 11px;
  line-height: 14px;
  text-align: center;
}
.is-rail .nav-item:hover,
.is-rail .nav-item:active,
.is-rail .nav-item.active,
.is-rail .nav-item.active:hover { background: transparent; }
.is-rail .nav-icon {
  width: 52px;
  height: 30px;
  border-radius: 15px;
  transition: background var(--f-fast) var(--f-ease);
}
.is-rail .nav-item:hover .nav-icon { background: var(--f-subtle-hover); }
.is-rail .nav-item:active .nav-icon { background: var(--f-subtle-pressed); }
.is-rail .nav-item.active .nav-icon { background: color-mix(in srgb, var(--f-accent) 16%, transparent); }
.is-rail .nav-item.active .nav-glyph { transform: scale(1.06); }
.is-rail .nav-label { flex: none; width: 100%; color: var(--f-text-2); }
.is-rail .nav-item.active .nav-label { color: var(--f-text-1); }
.is-rail .pn-footer { border-top: 0; }

/* ---------- 浮层（窄屏点菜单键）：盖在内容上，带阴影，从左边滑进来 ---------- */
.f-pane.is-overlay {
  z-index: 320;
  width: min(300px, 86vw);
  border-right: 1px solid var(--f-card-stroke);
  border-radius: 0 12px 12px 0;
  background: var(--f-shell-solid, var(--f-shell-bg));
  box-shadow: 0 16px 48px rgb(0 0 0 / 0.22), 0 2px 8px rgb(0 0 0 / 0.12);
  animation: pn-slide-in 260ms cubic-bezier(0.1, 0.9, 0.2, 1);
}
@keyframes pn-slide-in {
  from { transform: translateX(-24px); opacity: 0.4; }
  to { transform: none; opacity: 1; }
}

@media (prefers-reduced-motion: reduce) {
  .f-pane.is-overlay { animation: none; }
  .nav-glyph { transition: none; }
}
</style>
