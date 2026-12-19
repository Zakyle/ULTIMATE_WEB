<template>
  <nav
    class="f-pane"
    :class="{ 'is-rail': rail, 'is-drawer': drawer, 'is-hidden': hidden }"
    aria-label="主导航"
    :aria-hidden="hidden || undefined"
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

      <div class="pn-group">
        <div v-if="!rail" class="pn-head">
          <span>我的</span>
          <router-link class="pn-head__more" to="/lists" @click="emit('navigate')">全部清单</router-link>
        </div>
        <button
          v-if="favorites"
          type="button"
          class="nav-item"
          :class="{ active: isListActive(favorites.id) }"
          :aria-current="isListActive(favorites.id) ? 'page' : undefined"
          @click="openList(favorites)"
          @contextmenu="listMenu($event, favorites)"
        >
          <span class="nav-icon"><i class="f-glyph nav-glyph is-star" aria-hidden="true">&#xE735;</i></span>
          <span class="nav-label">收藏</span>
          <span v-if="!rail && listCount(favorites)" class="nav-count">{{ listCount(favorites) }}</span>
        </button>
        <router-link v-slot="{ href, navigate }" to="/history" custom>
          <a
            :href="href"
            class="nav-item"
            :class="{ active: route.name === 'ReadingHistory' }"
            :title="rail ? '浏览历史' : undefined"
            :aria-current="route.name === 'ReadingHistory' ? 'page' : undefined"
            @click="go('/history', navigate, $event)"
          >
            <span class="nav-icon"><i class="f-glyph nav-glyph" aria-hidden="true">&#xE81C;</i></span>
            <span class="nav-label">{{ rail ? '历史' : '浏览历史' }}</span>
          </a>
        </router-link>
        <button
          v-for="list in (rail ? [] : shownLists)"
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
// 桌面布局的导航侧栏，两种形态用同一套图标、选中底色和左侧指示条：
// - 展开（宽屏默认）：顶部漫画 / 视频切换，主入口带数量，「我的」一组放收藏、浏览历史和清单
// - 窄栏（窄屏、竖着的平板，或手动收起）：图标下面带两字标签；「我的」只留收藏和历史
// 两个都一直在页面里，由 useNavPane 决定显示哪个、怎么滑；窄屏时展开的侧栏是盖在上面的抽屉（drawer）。
import { computed } from 'vue'
import { useRoute, useRouter } from 'vue-router'
import { useModeStore } from '@/stores'
import { showMenu } from './ui/overlays'

const props = defineProps({
  items: { type: Array, required: true },
  activePath: { type: String, default: '' },
  rail: { type: Boolean, default: false },
  /** 窄屏：展开的侧栏是盖在内容上的抽屉 */
  drawer: { type: Boolean, default: false },
  hidden: { type: Boolean, default: false },
  /** useNavPaneData() 的结果，两个形态共用一份 */
  data: { type: Object, required: true },
  onNavClick: { type: Function, required: true }
})
const emit = defineEmits(['navigate'])

const MODES = [
  { value: 'comic', label: '漫画', glyph: '', key: '1' },
  { value: 'video', label: '视频', glyph: '', key: '2' }
]

const route = useRoute()
const router = useRouter()
const modeStore = useModeStore()
const { countOf, favorites, pinned, shownLists, listCount, togglePin } = props.data

const mainItems = computed(() => props.items.filter((item) => !item.pinBottom))
const bottomItems = computed(() => props.items.filter((item) => item.pinBottom))

function setMode(value) {
  modeStore.setMode(value)
}

function go(path, navigate, event) {
  props.onNavClick(path, navigate, event)
  emit('navigate')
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
  box-sizing: border-box;
  width: var(--f-pane-w);
  padding: 10px 8px;
  border-right: 1px solid var(--f-shell-line);
  background: var(--f-shell-bg);
  overflow: hidden;
  touch-action: pan-y; /* 横向手势留给滑动展开 / 收回，竖向照常滚动 */
}

/* ---------- 漫画 / 视频 ---------- */
.pn-mode {
  flex: none;
  display: flex;
  gap: 2px;
  margin-bottom: 10px;
  padding: 3px;
  border-radius: 8px;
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
  padding: 0;
  border: 0;
  border-radius: 6px;
  background: transparent;
  color: var(--f-text-2);
  font: 400 13px/18px var(--f-font);
  white-space: nowrap;
  cursor: default;
  transition: background var(--f-fast) var(--f-ease), color var(--f-fast) var(--f-ease), box-shadow var(--f-fast) var(--f-ease);
}
.pn-mode__btn .f-glyph { font-size: 14px; }
.pn-mode__btn:hover:not(.active) { color: var(--f-text-1); background: var(--f-subtle-hover); }
.pn-mode__btn.active {
  background: var(--f-shell-raised);
  color: var(--f-accent-fg, var(--f-text-1));
  font-weight: 600;
  box-shadow: 0 1px 3px rgb(0 0 0 / 0.12);
}

/* ---------- 分组：两种形态都用一条细线隔开 ---------- */
.pn-scroll {
  flex: 1;
  min-height: 0;
  overflow-y: auto;
  overflow-x: hidden;
  scrollbar-width: none;
  touch-action: pan-y; /* 它自己是滚动容器，touch-action 不会从外层继承过来 */
}
.pn-scroll::-webkit-scrollbar { display: none; }
.pn-group {
  display: flex;
  flex-direction: column;
  gap: 2px;
}
.pn-group + .pn-group {
  margin-top: 8px;
  padding-top: 8px;
  border-top: 1px solid var(--f-divider);
}
.pn-head {
  display: flex;
  align-items: baseline;
  justify-content: space-between;
  padding: 4px 10px 6px 12px;
  color: var(--f-text-2);
  font: 600 12px/16px var(--f-font-small);
}
.pn-head__more {
  color: var(--f-text-2);
  font-weight: 400;
  text-decoration: none;
}
.pn-head__more:hover { color: var(--f-accent-fg, var(--f-accent)); }
.pn-footer {
  flex: none;
  display: flex;
  flex-direction: column;
  gap: 2px;
  margin-top: 8px;
  padding-top: 8px;
  border-top: 1px solid var(--f-divider);
}

/* ---------- 导航项 ---------- */
.nav-item {
  position: relative;
  flex: none;
  display: flex;
  align-items: center;
  gap: 12px;
  height: 38px;
  padding: 0 12px 0 10px;
  border: 0;
  border-radius: 6px;
  background: transparent;
  color: var(--f-text-1);
  font: 400 14px/20px var(--f-font);
  text-decoration: none;
  text-align: left;
  white-space: nowrap;
  cursor: default;
  transition: background var(--f-fast) var(--f-ease), color var(--f-fast) var(--f-ease);
}
/* 选中项左边的强调色短条，选中时从中间长出来 */
.nav-item::before {
  content: '';
  position: absolute;
  top: 50%;
  left: 0;
  width: 3px;
  height: 18px;
  margin-top: -9px;
  border-radius: 2px;
  background: var(--f-accent);
  transform: scaleY(0);
  transition: transform var(--f-normal) var(--f-ease);
}
.nav-item.active::before { transform: none; }
.nav-item:hover { background: var(--f-subtle-hover); }
.nav-item:active { background: var(--f-subtle-pressed); }
.nav-item.active {
  background: color-mix(in srgb, var(--f-accent) 12%, transparent);
  color: var(--f-accent-fg, var(--f-text-1));
  font-weight: 600;
}
.nav-item.active:hover { background: color-mix(in srgb, var(--f-accent) 18%, transparent); }
.nav-icon {
  flex: none;
  display: grid;
  place-items: center;
  width: 22px;
  height: 22px;
}
.nav-glyph { font-size: 18px; }
.nav-item.active .nav-glyph { color: var(--f-accent-fg, var(--f-accent)); }
.nav-glyph.is-star,
.nav-item.active .nav-glyph.is-star { color: #e69500; }
:root[data-theme='dark'] .nav-glyph.is-star { color: #ffc83d; }
.nav-label {
  flex: 1;
  min-width: 0;
  overflow: hidden;
  text-overflow: ellipsis;
}
.nav-count {
  flex: none;
  color: var(--f-text-2);
  font: 400 12px/16px var(--f-font-small);
  font-variant-numeric: tabular-nums;
}
.nav-item.active .nav-count { color: inherit; }
.pn-pin { flex: none; color: var(--f-text-2); font-size: 11px; }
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

/* ---------- 窄栏：同样的底色和指示条，图标下面带两字标签 ---------- */
.f-pane.is-rail { width: var(--f-pane-compact-w); }
.is-rail .pn-mode { flex-direction: column; }
.is-rail .pn-mode__btn {
  flex: none;
  flex-direction: column;
  gap: 2px;
  height: 44px;
  font-size: 11px;
  line-height: 14px;
}
.is-rail .nav-item {
  flex-direction: column;
  justify-content: center;
  gap: 2px;
  height: 52px;
  padding: 0;
  font-size: 11px;
  line-height: 14px;
  text-align: center;
}
.is-rail .nav-label { flex: none; width: 100%; }
.is-rail .nav-item:not(.active) .nav-label { color: var(--f-text-2); }

.f-pane.is-hidden { visibility: hidden; }

/* ---------- 抽屉（窄屏）：和固定的侧栏一个样，盖在内容上；滑入滑出在 useNavPane.js ---------- */
.f-pane.is-drawer {
  z-index: 320;
  max-width: 86vw;
  background: var(--f-shell-solid, var(--f-shell-bg));
  will-change: transform;
}
.f-pane.is-drawer:not(.is-hidden) { box-shadow: 0 0 24px rgb(0 0 0 / 0.2); }
/* 铺了壁纸时侧栏平时是半透明的；抽屉下面是页面内容，不能真的透，
   所以自己垫一张同样位置的壁纸，再盖同样的底色，看起来和固定的侧栏没有区别 */
:root.has-wallpaper .f-pane.is-drawer::before {
  content: '';
  position: absolute;
  top: calc(var(--f-titlebar-h) * -1 - var(--f-wallpaper-blur, 0px) * 2);
  left: calc(var(--f-wallpaper-blur, 0px) * -2);
  z-index: -2;
  width: calc(100vw + var(--f-wallpaper-blur, 0px) * 4);
  height: calc(100vh + var(--f-wallpaper-blur, 0px) * 4);
  background: var(--f-wallpaper) center / cover no-repeat;
  filter: blur(var(--f-wallpaper-blur, 0px));
}
:root.has-wallpaper .f-pane.is-drawer::after {
  content: '';
  position: absolute;
  inset: 0;
  z-index: -1;
  background: var(--f-shell-bg);
}

@media (prefers-reduced-motion: reduce) {
  .nav-item::before { transition: none; }
}
</style>
