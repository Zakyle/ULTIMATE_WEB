<template>
  <div
    class="f-shell"
    :class="{
      'pane-compact': paneRail,
      'is-immersive': immersive,
      'has-caption': customTitlebar,
      'is-scrolled': scrolled
    }"
  >
    <!-- 标题栏：空白处可拖动窗口、双击最大化（app-region: drag，桌面窗口里由系统处理） -->
    <header class="f-titlebar">
      <div class="tb-left">
        <button
          type="button"
          class="tb-btn"
          :title="paneExpanded ? '收起导航' : '展开导航'"
          :aria-label="paneExpanded ? '收起导航' : '展开导航'"
          :aria-expanded="paneExpanded"
          @click="togglePane"
        >
          <i class="f-glyph">&#xE700;</i>
        </button>
        <button
          type="button"
          class="tb-btn tb-back"
          :disabled="!canGoBack"
          title="返回（Alt ←）"
          aria-label="返回"
          @click="goBack"
        >
          <i class="f-glyph">&#xE72B;</i>
        </button>
        <div class="tb-app">
          <img class="tb-logo" :src="appIconUrl" alt="" aria-hidden="true" draggable="false">
          <span class="tb-title">Ultimate</span>
        </div>
      </div>

      <div class="tb-center">
        <label class="tb-search" :class="{ focused: searchFocused }">
          <i class="f-glyph tb-search-icon" aria-hidden="true">&#xE721;</i>
          <input
            ref="searchRef"
            v-model="searchText"
            type="search"
            role="searchbox"
            placeholder="全网搜索"
            aria-label="全网搜索"
            @focus="searchFocused = true"
            @blur="searchFocused = false"
            @keydown.enter="submitSearch"
            @keydown.esc="searchRef?.blur()"
          >
          <kbd v-if="!searchFocused && !searchText" class="tb-kbd">Ctrl K</kbd>
          <button
            v-if="searchText"
            type="button"
            class="tb-search-go"
            aria-label="搜索"
            @mousedown.prevent
            @click="submitSearch"
          >
            <i class="f-glyph">&#xE72A;</i>
          </button>
        </label>
      </div>

      <div class="tb-right">
        <!-- 全局的小操作：手机访问（只在桌面窗口里）、主题切换 -->
        <div class="tb-actions">
          <button
            v-if="inShell"
            type="button"
            class="tb-btn"
            title="手机 / 平板访问：显示局域网地址和二维码"
            aria-label="手机访问"
            @click="openDesktopMobileAccess"
          >
            <i class="f-glyph">&#xE8EA;</i>
          </button>
          <button
            type="button"
            class="tb-btn"
            :title="`界面主题：${themeMeta.label}（点击切换）`"
            :aria-label="`界面主题：${themeMeta.label}（点击切换）`"
            @click="cycleTheme"
          >
            <i class="f-glyph">{{ themeMeta.glyph }}</i>
          </button>
        </div>
        <div v-if="customTitlebar" class="tb-caption">
          <button type="button" class="cap-btn" aria-label="最小化" title="最小化" @click="windowCommand('minimize')">
            <i class="f-glyph">&#xE921;</i>
          </button>
          <button
            type="button"
            class="cap-btn"
            :aria-label="maximized ? '向下还原' : '最大化'"
            :title="maximized ? '向下还原' : '最大化'"
            @click="windowCommand('toggle_maximize')"
          >
            <i class="f-glyph" v-html="maximized ? '&#xE923;' : '&#xE922;'" />
          </button>
          <button type="button" class="cap-btn cap-close" aria-label="关闭" title="关闭" @click="windowCommand('close')">
            <i class="f-glyph">&#xE8BB;</i>
          </button>
        </div>
      </div>
    </header>

    <!-- 导航侧栏：宽屏展开，窄屏是带字的窄栏，点菜单键时浮在内容上展开 -->
    <transition name="f-scrim">
      <div
        v-if="overlayOpen"
        class="f-pane-scrim"
        aria-hidden="true"
        @click="closeOverlay"
        @pointerdown="paneRef?.startDrag($event)"
      />
    </transition>
    <NavPane
      v-if="!immersive"
      ref="paneRef"
      :items="visibleNavItems"
      :active-path="activeNavPath"
      :rail="paneRail && !overlayShown"
      :overlay="overlayShown"
      :drawer="narrow"
      :on-nav-click="onNavClick"
      @navigate="closeOverlay"
      @swipe-open="onSwipeOpen"
      @swipe-close="onSwipeClose"
    />

    <!-- 内容层：Mica 底上的一块圆角面板 -->
    <div class="f-layer" aria-hidden="true" />
    <main ref="mainRef" class="f-content main-content" :class="{ 'is-feed': isRandomFeedRoute, 'is-reader': isReaderRoute }">
      <router-view v-slot="{ Component, route: viewRoute }">
        <transition name="f-page" @leave="(_el, done) => done()">
          <keep-alive :include="cachedViewNames" :max="16">
            <component :is="Component" :key="viewKey(viewRoute)" />
          </keep-alive>
        </transition>
      </router-view>
    </main>
    <FPageScrollbar />
    <FOverlayHost />
  </div>
</template>

<script setup>
import { computed, nextTick, onMounted, onUnmounted, ref, watch } from 'vue'
import { useJavdbCookieWatch } from '@/composables/useJavdbCookieWatch'
import { useAppNav } from '@/composables/useAppNav'
import FOverlayHost from './ui/FOverlayHost.vue'
import FPageScrollbar from './ui/FPageScrollbar.vue'
import { syncTheme } from '@/runtime/androidShell'
import NavPane from './NavPane.vue'
import {
  desktopCaps,
  desktopReady,
  desktopWindowCommand,
  loadDesktopWindowState,
  onDesktopWindowState,
  openDesktopMobileAccess
} from '@/runtime/desktopShell'

useJavdbCookieWatch()

const searchRef = ref(null)
// 标题栏用原来的彩色应用图标（public/app-icon-192.png）
const appIconUrl = `${import.meta.env.BASE_URL || '/'}app-icon-192.png`
const searchText = ref('')
const searchFocused = ref(false)

const {
  route,
  router,
  modeStore,
  cachedViewNames,
  viewKey,
  visibleNavItems,
  activeNavPath,
  isRandomFeedRoute,
  isReaderRoute,
  onNavClick,
  themeMeta,
  cycleTheme
} = useAppNav({
  // Ctrl+K：页面自己有搜索框（如本地库的实时搜索）就用它，否则用标题栏的全网搜索
  onSearch() {
    const pageInput = document.querySelector(
      '.f-content .toolbar-search input, .f-content .toolbar input[type="search"], .f-content .toolbar input[type="text"]'
    )
    const input = pageInput || searchRef.value
    input?.focus()
    input?.select?.()
    return true
  }
})

// 阅读器：收起导航窗格，只留标题栏
const immersive = computed(() => isReaderRoute.value)

// ---------- 导航侧栏：宽屏展开（可手动收成窄栏，记住选择）；窗口窄时固定是窄栏，
// 菜单键改成临时浮层展开，不挤内容
const PANE_KEY = 'ulw.desktop.paneCompact'
const NARROW_WIDTH = 1100
const paneCompactChoice = ref(readPaneChoice())
const narrow = ref(window.innerWidth < NARROW_WIDTH)
const overlayOpen = ref(false)
// 收起时先滑走再换回窄栏，所以「还在显示」比「打开着」晚一点结束
const overlayShown = ref(false)
const paneRef = ref(null)
const paneRail = computed(() => paneCompactChoice.value || narrow.value)
const paneExpanded = computed(() => overlayOpen.value || !paneRail.value)

function readPaneChoice() {
  try {
    return window.localStorage.getItem(PANE_KEY) === '1'
  } catch (_) {
    return false
  }
}

function togglePane() {
  if (narrow.value) {
    overlayOpen.value = !overlayOpen.value
    return
  }
  setPaneCompact(!paneCompactChoice.value)
}

// 宽屏展开 / 收起：排版一次到位，内容区再用 transform 从旧位置滑过来
async function setPaneCompact(compact) {
  if (paneCompactChoice.value === compact) return
  const main = mainRef.value
  const widthBefore = paneRef.value?.$el?.offsetWidth || 0
  paneCompactChoice.value = compact
  try {
    window.localStorage.setItem(PANE_KEY, paneCompactChoice.value ? '1' : '0')
  } catch (_) {
    // 写不进去就只在本次生效
  }
  await nextTick()
  const widthAfter = paneRef.value?.$el?.offsetWidth || 0
  paneRef.value?.playResize(widthBefore, widthAfter)
  const shift = widthBefore - widthAfter
  if (!main || !shift) return
  if (window.matchMedia?.('(prefers-reduced-motion: reduce)').matches) return
  // 页内有固定在底部的操作栏时不平移：transform 会让它脱离窗口底部
  if (main.querySelector('.f-cmdbar, .cr-cmd')) return
  main.animate(
    [{ transform: `translateX(${shift}px)` }, { transform: 'none' }],
    { duration: 240, easing: 'cubic-bezier(0.1, 0.9, 0.2, 1)' }
  )
}

function closeOverlay() {
  overlayOpen.value = false
}

// 手势：窄屏拉出 / 推回浮层，宽屏直接展开 / 收起
function onSwipeOpen() {
  if (narrow.value) overlayOpen.value = true
  else setPaneCompact(false)
}
function onSwipeClose() {
  if (narrow.value) closeOverlay()
  else setPaneCompact(true)
}

watch(overlayOpen, async (open) => {
  if (open) {
    // 收回到一半又打开：侧栏还在，直接滑回来
    if (overlayShown.value) paneRef.value?.slideIn?.()
    overlayShown.value = true
    return
  }
  // 变宽时侧栏直接换成展开的样子，不用滑
  if (narrow.value) await paneRef.value?.slideOut?.()
  if (!overlayOpen.value) overlayShown.value = false
})

watch(() => route.fullPath, closeOverlay)
watch(narrow, (value) => { if (!value) closeOverlay() })

// 页面滚动后标题栏换成更实的底色（窗口材质下标题栏半透明，内容滚到它下面会透出来）
const scrolled = ref(false)
function onScroll() {
  scrolled.value = window.scrollY > 4
}
// 安卓状态栏跟着标题栏的底色走：等过渡动画放完再取色
let barTimer = 0
watch(scrolled, () => {
  clearTimeout(barTimer)
  barTimer = setTimeout(syncTheme, 300)
})

function onResize() {
  narrow.value = window.innerWidth < NARROW_WIDTH
}

// ---------- 返回
const canGoBack = ref(false)
watch(() => route.fullPath, () => {
  canGoBack.value = Boolean(window.history.state?.back)
}, { immediate: true })

// 全网搜索页没有自己的搜索框：标题栏显示当前关键词，空着进来就把光标放进标题栏
watch(() => [route.name, route.query.q], async ([name, q], previous) => {
  if (name !== 'GlobalSearch') {
    // 离开搜索页时清掉标题栏里留着的关键词
    if (previous?.[0] === 'GlobalSearch') searchText.value = ''
    return
  }
  searchText.value = String(q || '')
  if (!q) {
    await nextTick()
    searchRef.value?.focus()
  }
}, { immediate: true })

function goBack() {
  if (canGoBack.value) router.back()
}

function onMouseBack(event) {
  // 鼠标侧键「后退」
  if (event.button === 3) {
    event.preventDefault()
    goBack()
  }
}

// ---------- 全网搜索
function submitSearch() {
  const text = String(searchText.value || '').trim()
  const query = text ? { q: text } : {}
  // 在搜索页对同一个关键词再按回车：带个计数让搜索页重新搜一次
  if (text && route.name === 'GlobalSearch' && String(route.query.q || '') === text) {
    query.again = String(Number(route.query.again || 0) + 1)
  }
  router.push({ name: 'GlobalSearch', query })
  searchRef.value?.blur()
}

// ---------- 自绘标题栏的窗口按钮（只在桌面窗口里出现）
const customTitlebar = computed(() => desktopReady.value && Boolean(desktopCaps.value?.custom_titlebar))
const maximized = ref(false)
const inShell = desktopReady

function windowCommand(command) {
  desktopWindowCommand(command)
}

let stopWindowState = () => {}

// ---------- 快捷键：Ctrl+1 / Ctrl+2 切漫画 / 视频，Alt+← 返回
function onKeydown(event) {
  if (event.key === 'Escape' && overlayOpen.value) {
    // 浮层侧栏开着：Esc（安卓返回键也会走到这里）先关它
    event.preventDefault()
    closeOverlay()
    return
  }
  if (event.ctrlKey && !event.shiftKey && !event.altKey && (event.key === '1' || event.key === '2')) {
    event.preventDefault()
    modeStore.setMode(event.key === '1' ? 'comic' : 'video')
  } else if (event.altKey && event.key === 'ArrowLeft') {
    event.preventDefault()
    goBack()
  }
}

const mainRef = ref(null)
watch(() => modeStore.currentMode, () => {
  if (window.matchMedia?.('(prefers-reduced-motion: reduce)').matches) return
  mainRef.value?.animate?.([{ opacity: 0.5 }, { opacity: 1 }], { duration: 167, easing: 'ease-out' })
}, { flush: 'post' })

watch(customTitlebar, async (on) => {
  if (!on) return
  const state = await loadDesktopWindowState()
  maximized.value = Boolean(state?.maximized)
}, { immediate: true })

onMounted(() => {
  window.addEventListener('resize', onResize, { passive: true })
  window.addEventListener('scroll', onScroll, { passive: true })
  onScroll()
  window.addEventListener('keydown', onKeydown)
  window.addEventListener('mouseup', onMouseBack)
  stopWindowState = onDesktopWindowState((state) => { maximized.value = Boolean(state.maximized) })
})

onUnmounted(() => {
  window.removeEventListener('resize', onResize)
  window.removeEventListener('scroll', onScroll)
  window.removeEventListener('keydown', onKeydown)
  window.removeEventListener('mouseup', onMouseBack)
  stopWindowState()
  clearTimeout(barTimer)
})
</script>

<style scoped>
/* 侧栏宽度不放进自定义属性再往下传：自定义属性会继承，一变整页（几百张卡片）都要重算样式。
   用到宽度的元素各自按 .pane-compact 写一条规则 */
.f-shell {
  min-height: 100vh;
  color: var(--f-text-1);
}
/* 侧栏伸缩时内容区从旁边滑过来，别让页面冒出横向滚动 */
.f-shell { overflow-x: clip; }

/* ============================== 外框底色 ==============================
   标题栏、导航窗格、内容区是同一块底色（不再是系统设置那种灰框 + 白色内嵌面板），
   标题栏下面一条细线分开 */
.f-shell {
  --f-shell-bg: var(--f-layer-solid);
  --f-shell-line: var(--f-divider);
  --f-shell-field: rgba(0, 0, 0, 0.05);
  --f-shell-field-hover: rgba(0, 0, 0, 0.07);
  --f-shell-raised: #ffffff;
  --f-shell-solid: #f9f9f9;
}
:root[data-theme='dark'] .f-shell {
  --f-shell-field: rgba(255, 255, 255, 0.07);
  --f-shell-field-hover: rgba(255, 255, 255, 0.1);
  --f-shell-raised: rgba(255, 255, 255, 0.14);
  --f-shell-solid: #141414;
}
:root[data-theme='sepia'] .f-shell {
  --f-shell-field: rgba(80, 50, 20, 0.07);
  --f-shell-field-hover: rgba(80, 50, 20, 0.1);
  --f-shell-raised: #fbf6ec;
  --f-shell-solid: #f4eddf;
}

/* ============================== 标题栏 ============================== */
.f-titlebar {
  position: fixed;
  inset: 0 0 auto 0;
  z-index: 300;
  display: grid;
  grid-template-columns: minmax(0, 1fr) minmax(240px, 520px) minmax(0, 1fr);
  align-items: center;
  height: var(--f-titlebar-h);
  border-bottom: 1px solid var(--f-shell-line);
  background: var(--f-shell-bg);
  app-region: drag;
  user-select: none;
}
/* 窗口材质下标题栏是半透明的：页面在顶部时和下面连成一片；一滚动，内容会滚到标题栏下面，
   标题栏就换成接近不透明的底色（WebView2 在透明背景下不支持 backdrop-filter 模糊，只能靠底色挡住） */
.f-titlebar { transition: background var(--f-normal) var(--f-ease); }
:root.has-backdrop .f-shell.is-scrolled .f-titlebar {
  background: color-mix(in srgb, var(--f-shell-solid) 94%, transparent);
}
.f-titlebar button,
.f-titlebar input,
.f-titlebar label,
.f-titlebar a {
  app-region: no-drag;
}

.tb-left {
  display: flex;
  align-items: center;
  gap: 2px;
  padding-left: 6px;
  min-width: 0;
}
.tb-btn {
  display: grid;
  place-items: center;
  width: 40px;
  height: 36px;
  border: 0;
  border-radius: var(--f-radius-control);
  background: transparent;
  color: var(--f-text-1);
  font-size: 16px;
  cursor: default;
  transition: background var(--f-fast) var(--f-ease);
}
.tb-btn:hover:not(:disabled) { background: var(--f-subtle-hover); }
.tb-btn:active:not(:disabled) { background: var(--f-subtle-pressed); color: var(--f-text-2); }
.tb-btn:disabled { color: var(--f-text-disabled); }
.tb-btn .f-glyph { font-size: 16px; }

.tb-app {
  display: flex;
  align-items: center;
  gap: 12px;
  padding-left: 10px;
  min-width: 0;
}
.tb-logo {
  flex: none;
  width: 22px;
  height: 22px;
  border-radius: 6px;
  box-shadow: 0 1px 3px rgb(0 0 0 / 0.18);
  pointer-events: none;
}
.tb-title {
  font: 600 14px/20px var(--f-font-display);
  letter-spacing: 0.2px;
  color: var(--f-text-1);
  white-space: nowrap;
}
/* 窄屏（竖着拿的平板、窄窗口）：三列等分放不下，左右按内容收紧，搜索框占剩下的，应用名不显示 */
@media (max-width: 820px) {
  .f-titlebar { grid-template-columns: auto minmax(0, 1fr) auto; }
  .tb-title { display: none; }
  .tb-center { padding: 0 8px; }
}

.tb-center {
  display: flex;
  justify-content: center;
  padding: 0 12px;
}
.tb-search {
  position: relative;
  display: flex;
  align-items: center;
  width: 100%;
  height: 34px;
  padding-left: 14px;
  border: 1px solid transparent;
  border-radius: 17px;
  background: var(--f-shell-field);
  box-shadow: none;
  transition:
    border-color var(--f-fast) var(--f-ease),
    background var(--f-fast) var(--f-ease),
    box-shadow var(--f-fast) var(--f-ease);
}
.tb-search:hover {
  border-color: var(--f-shell-line);
  background: var(--f-shell-field-hover);
}
.tb-search.focused {
  border-color: var(--f-accent);
  background: var(--f-search-bg-focus);
  box-shadow: 0 0 0 3px var(--f-search-ring);
}
.tb-search-icon {
  flex: none;
  color: var(--f-search-icon);
  font-size: 13px;
}
.tb-search.focused .tb-search-icon { color: var(--f-text-2); }
.tb-search input {
  flex: 1;
  min-width: 0;
  height: 100%;
  padding: 0 8px;
  border: 0;
  background: transparent;
  color: var(--f-text-1);
  font: inherit;
  outline: none;
}
.tb-search input::placeholder { color: var(--f-text-3); }
.tb-search input::-webkit-search-cancel-button { display: none; }
.tb-kbd {
  margin-right: 10px;
  padding: 1px 5px;
  border: 1px solid var(--f-control-stroke);
  border-radius: 3px;
  color: var(--f-text-3);
  font: 400 11px/14px var(--f-font-small);
}
.tb-search-go {
  display: grid;
  place-items: center;
  width: 28px;
  height: 28px;
  margin-right: 2px;
  border: 0;
  border-radius: 14px;
  background: transparent;
  color: var(--f-text-2);
  cursor: default;
}
.tb-search-go:hover { background: var(--f-subtle-hover); }
.tb-search-go .f-glyph { font-size: 13px; }

.tb-right {
  display: flex;
  align-items: center;
  justify-content: flex-end;
  gap: 8px;
  height: 100%;
  min-width: 0;
}
.f-shell:not(.has-caption) .tb-right { padding-right: 12px; }

/* 右上角的小操作：手机访问、主题 */
.tb-actions {
  display: flex;
  align-items: center;
  gap: 2px;
}
.tb-actions .tb-btn .f-glyph { font-size: 15px; }

/* 窗口按钮：46 宽，铺满标题栏高度 */
.tb-caption {
  display: flex;
  align-self: stretch;
}
.cap-btn {
  display: grid;
  place-items: center;
  width: 46px;
  height: 100%;
  border: 0;
  background: transparent;
  color: var(--f-text-1);
  cursor: default;
  transition: background var(--f-fast) linear;
}
.cap-btn .f-glyph { font-size: 10px; }
.cap-btn:hover { background: var(--f-caption-hover); }
.cap-btn:active { background: var(--f-subtle-pressed); }
.cap-close:hover { background: var(--f-caption-close); color: #fff; }
.cap-close:active { background: #c84031; color: rgba(255, 255, 255, 0.7); }

/* ============================== 导航侧栏 ==============================
   样式在 NavPane.vue；这里只有窄屏浮层展开时盖住内容的半透明遮罩 */
.f-pane-scrim {
  position: fixed;
  inset: var(--f-titlebar-h) 0 0 0;
  z-index: 310;
  background: rgb(0 0 0 / 0.28);
  /* 在遮罩上滑是推回侧栏：不让浏览器拿去滚后面的页面（还会吞掉紧接着的一次点击） */
  touch-action: none;
}
.f-scrim-enter-active,
.f-scrim-leave-active { transition: opacity 200ms var(--f-ease); }
.f-scrim-enter-from,
.f-scrim-leave-to { opacity: 0; }

/* ============================== 内容层 ============================== */
.f-layer {
  position: fixed;
  top: var(--f-titlebar-h);
  right: 0;
  bottom: 0;
  left: var(--f-pane-w);
  z-index: 0;
  background: var(--f-shell-bg);
  pointer-events: none;
}
.pane-compact > .f-layer { left: var(--f-pane-compact-w); }
.f-shell.is-immersive > .f-layer {
  left: 0;
  border-left: 0;
  border-top-left-radius: 0;
}

.f-content {
  --layout-pad: clamp(16px, 2vw, 32px);
  position: relative;
  z-index: 1;
  min-height: 100vh;
  padding: calc(var(--f-titlebar-h) + var(--layout-pad)) var(--layout-pad) 0 calc(var(--f-pane-w) + var(--layout-pad));
}
.pane-compact > .f-content { padding-left: calc(var(--f-pane-compact-w) + var(--layout-pad)); }
/* 随机流自己铺满一屏、自己滚动 */
.f-content.is-feed {
  height: 100vh;
  min-height: 0;
  padding: var(--f-titlebar-h) 0 0 var(--f-pane-w);
  overflow: hidden;
}
.pane-compact > .f-content.is-feed { padding-left: var(--f-pane-compact-w); }
.f-shell > .f-content.is-reader {
  padding: var(--f-titlebar-h) 0 0;
}

/* 换页：新页淡入。只动透明度——位移会让页内固定定位的底栏跟着跳 */
.f-page-enter-active {
  transition: opacity var(--f-normal) var(--f-ease);
}
.f-page-enter-from {
  opacity: 0;
}
@media (prefers-reduced-motion: reduce) {
  .f-page-enter-active { transition: none; }
}
</style>
