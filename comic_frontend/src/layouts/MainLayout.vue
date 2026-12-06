<template>
  <div
    class="main-layout"
    :class="{
      dragging: isDragging,
      'mobile-chrome-hidden': mobileChromeHidden,
      'mobile-chrome-disabled': !mobileChromeEnabled,
      'mobile-header-off': isMobile && !mobileHeaderVisible
    }"
  >
    <!-- 桌面侧边栏 -->
    <aside
      v-if="isDesktop"
      class="sidebar"
      :class="{ collapsed: sidebarCollapsed, hidden: sidebarHidden, dragging: isDragging }"
      :style="{ width: sidebarWidthPx }"
    >
      <div class="sidebar-inner">
        <div class="sidebar-brand">
          <div class="brand-mark" aria-hidden="true">U</div>
          <div class="brand-name">Ultimate</div>
        </div>

        <button type="button" class="command-btn" title="搜索（Ctrl K）" @click="focusSearch">
          <AppIcon name="search" :size="16" />
          <span class="command-label">搜索</span>
          <kbd class="command-kbd">Ctrl K</kbd>
        </button>

        <div class="mode-switch-wrap" :class="{ hidden: sidebarCollapsed }">
          <ModeSwitch class="sidebar-mode-switch" />
        </div>

        <nav class="sidebar-nav" aria-label="主导航">
          <div
            class="nav-indicator"
            :class="{ visible: sidebarIndicator.visible }"
            :style="sidebarIndicator.style"
            aria-hidden="true"
          />
          <router-link
            v-for="item in visibleNavItems"
            :key="item.path"
            v-slot="{ href, navigate }"
            :to="item.path"
            custom
          >
            <a
              :ref="(el) => setNavEl('sidebar', item.path, el)"
              :href="href"
              class="nav-item"
              :class="{ active: activeNavPath === item.path }"
              :title="sidebarCollapsed ? item.label : undefined"
              :aria-current="activeNavPath === item.path ? 'page' : undefined"
              @click="navigate"
            >
              <AppIcon :name="item.icon" :size="19" />
              <span class="nav-label">{{ item.label }}</span>
            </a>
          </router-link>
        </nav>

        <div class="sidebar-footer">
          <button
            type="button"
            class="footer-btn theme-btn"
            :title="`界面主题：${themeMeta.label}（点击切换）`"
            @click="cycleTheme"
          >
            <transition name="icon-swap" mode="out-in">
              <AppIcon :key="themeMeta.icon" :name="themeMeta.icon" :size="17" />
            </transition>
            <span class="footer-label">{{ themeMeta.label }}</span>
          </button>
          <a
            class="footer-credit"
            href="https://github.com/Mmmtttt/ULTIMATE_WEB"
            target="_blank"
            rel="noopener noreferrer"
          >github@Mmmtttt</a>
        </div>
      </div>

      <button
        class="sidebar-toggle"
        type="button"
        :title="sidebarHidden ? '展开菜单（可拖拽）' : '收起菜单（可拖拽）'"
        @mousedown.prevent="startDrag"
        @click.prevent
      >
        <van-icon :name="sidebarHidden ? 'arrow' : 'arrow-left'" />
      </button>
    </aside>

    <!-- 移动端顶栏（悬浮切换按钮开启时不渲染，把空间让给内容） -->
    <header v-if="mobileHeaderVisible" class="mobile-header">
      <div class="header-content">
        <transition name="title-swap" mode="out-in">
          <div :key="pageTitle" class="page-title">{{ pageTitle }}</div>
        </transition>
        <ModeSwitch class="header-mode-switch" />
      </div>
    </header>

    <!-- 主内容 -->
    <main
      class="main-content"
      :class="{
        'with-sidebar': isDesktop,
        'sidebar-collapsed-layout': isDesktop && sidebarCollapsed,
        'sidebar-hidden-layout': isDesktop && sidebarHidden,
        'with-header': mobileHeaderVisible,
        'with-tabbar': isMobile && mobileChromeEnabled,
        'mobile-safe-content': isMobile && !mobileHeaderVisible && !isReaderRoute,
        'reader-immersive': isReaderRoute,
        'random-feed-immersive': isRandomFeedRoute
      }"
      :style="isDesktop ? { marginLeft: sidebarWidthPx, width: 'calc(100% - ' + sidebarWidthPx + ')' } : {}"
    >
      <router-view v-slot="{ Component }">
        <transition name="page" mode="out-in">
          <keep-alive :include="cachedViewNames">
            <component :is="Component" />
          </keep-alive>
        </transition>
      </router-view>
    </main>

    <!-- 移动端底部导航：悬浮岛 -->
    <transition name="tabbar-slide">
      <nav v-if="isMobile && mobileChromeEnabled" class="app-tabbar" aria-label="主导航">
        <div class="tabbar-track">
          <div
            class="tabbar-indicator"
            :class="{ visible: tabbarIndicator.visible }"
            :style="tabbarIndicator.style"
            aria-hidden="true"
          />
          <router-link
            v-for="item in visibleNavItems"
            :key="item.path"
            v-slot="{ href, navigate }"
            :to="item.path"
            custom
          >
            <a
              :ref="(el) => setNavEl('tabbar', item.path, el)"
              :href="href"
              class="tab-item"
              :class="{ active: activeNavPath === item.path }"
              :aria-current="activeNavPath === item.path ? 'page' : undefined"
              @click="navigate"
            >
              <AppIcon :name="item.icon" :size="21" :stroke-width="activeNavPath === item.path ? 2.1 : 1.8" />
              <span class="tab-label">{{ item.shortLabel || item.label }}</span>
            </a>
          </router-link>
        </div>
      </nav>
    </transition>

    <!-- 移动端内容类型切换：悬浮、可拖拽、四边吸附 -->
    <FloatingModeSwitch v-if="isMobile && mobileChromeEnabled && configStore.showFloatingModeSwitch" />
  </div>
</template>

<script setup>
import { computed, nextTick, onMounted, onUnmounted, reactive, ref, watch } from 'vue'
import { useRoute, useRouter } from 'vue-router'
import { useDevice } from '@/composables/useDevice'
import { useJavdbCookieWatch } from '@/composables/useJavdbCookieWatch'
import ModeSwitch from '@/components/common/ModeSwitch.vue'
import FloatingModeSwitch from '@/components/common/FloatingModeSwitch.vue'
import AppIcon from '@/components/common/AppIcon.vue'
import { comicApi } from '@/api/comic'
import { useConfigStore, useModeStore, useRuntimeStore } from '@/stores'
import { APP_THEME } from '@/utils/constants'

const { isDesktop, isMobile } = useDevice()
useJavdbCookieWatch()
const route = useRoute()
const router = useRouter()
const runtimeStore = useRuntimeStore()
const configStore = useConfigStore()

// keep-alive 缓存的视图：从详情页返回时不重新请求数据
const cachedViewNames = ['Library', 'Preview', 'RandomFeed', 'Subscribe', 'Mine']

const showTeleDriveNav = ref(false)

const NAV_ITEMS = [
  { path: '/library', label: '本地库', icon: 'library' },
  { path: '/preview', label: '预览库', icon: 'eye' },
  { path: '/random-feed', label: '随机流', icon: 'shuffle' },
  { path: '/teledrive-import', label: 'TeleDrive', shortLabel: '云盘', icon: 'cloud', teledrive: true },
  { path: '/subscribe', label: '订阅', icon: 'bell' },
  { path: '/mine', label: '管理', icon: 'sliders' }
]

const visibleNavItems = computed(() => NAV_ITEMS.filter((item) => !item.teledrive || showTeleDriveNav.value))

// 「管理」下的二级页面：导航高亮仍停在「管理」
const MINE_CHILD_ROUTES = new Set([
  'TagManage', 'VideoTagManage', 'TagDetail', 'VideoTagDetail', 'ListManage', 'ReadingHistory', 'ListDetail',
  'SystemConfig', 'ThirdPartyConfig', 'ThirdPartyPluginConfig', 'SyncCenter', 'Trash', 'ImportTasks',
  'ImportCenter', 'ComicLocalImport', 'VideoLocalImport', 'StorageManage', 'OrganizePage'
])

const lastNavPath = ref('/library')

function matchNavPath(path, name) {
  const direct = NAV_ITEMS.find((item) => path === item.path || path.startsWith(`${item.path}/`))
  if (direct) return direct.path
  if (MINE_CHILD_ROUTES.has(String(name || ''))) return '/mine'
  return ''
}

// 详情页 / 阅读器等不属于任何一级导航的页面，沿用进入前所在的分区
const activeNavPath = computed(() => matchNavPath(route.path, route.name) || lastNavPath.value)

watch(
  () => [route.path, route.name],
  ([path, name]) => {
    const matched = matchNavPath(path, name)
    if (matched) lastNavPath.value = matched
  },
  { immediate: true }
)

// ---------- 滑动高亮指示条 ----------
const navEls = { sidebar: new Map(), tabbar: new Map() }
const sidebarIndicator = reactive({ visible: false, style: {} })
const tabbarIndicator = reactive({ visible: false, style: {} })

function setNavEl(group, path, el) {
  if (el) navEls[group].set(path, el)
  else navEls[group].delete(path)
}

function updateIndicators() {
  const sidebarEl = navEls.sidebar.get(activeNavPath.value)
  if (sidebarEl && sidebarEl.isConnected) {
    sidebarIndicator.visible = true
    sidebarIndicator.style = {
      transform: `translate3d(0, ${sidebarEl.offsetTop}px, 0)`,
      height: `${sidebarEl.offsetHeight}px`
    }
  } else {
    sidebarIndicator.visible = false
  }

  const tabEl = navEls.tabbar.get(activeNavPath.value)
  if (tabEl && tabEl.isConnected) {
    tabbarIndicator.visible = true
    tabbarIndicator.style = {
      transform: `translate3d(${tabEl.offsetLeft}px, 0, 0)`,
      width: `${tabEl.offsetWidth}px`
    }
  } else {
    tabbarIndicator.visible = false
  }
}

function scheduleIndicatorUpdate() {
  nextTick(() => requestAnimationFrame(updateIndicators))
}

// ---------- 侧边栏宽度（拖拽 / 点击切换） ----------
const sidebarState = ref(0) // 0=展开, 1=仅图标, 2=隐藏
const SIDEBAR_WIDTHS = [232, 68, 0]

const dragWidth = ref(null)
const isDragging = ref(false)
const dragStartX = ref(0)
const dragStartWidth = ref(0)
const dragMoved = ref(false)

const sidebarWidthPx = computed(() => {
  if (dragWidth.value !== null) return dragWidth.value + 'px'
  return SIDEBAR_WIDTHS[sidebarState.value] + 'px'
})

const sidebarCurrentWidth = computed(() =>
  dragWidth.value !== null ? dragWidth.value : SIDEBAR_WIDTHS[sidebarState.value]
)

const sidebarCollapsed = computed(() => sidebarCurrentWidth.value <= SIDEBAR_WIDTHS[0] * 0.7)
const sidebarHidden = computed(() => sidebarCurrentWidth.value <= SIDEBAR_WIDTHS[1] * 0.35)
const isRandomFeedRoute = computed(() => route.path === '/random-feed')
const isReaderRoute = computed(() => ['ComicReader', 'RecommendationReader'].includes(String(route.name || '')))
const mobileChromeHidden = ref(false)
const lastScrollTop = ref(0)
const mobileChromeRoutes = new Set(['Library', 'Preview', 'RandomFeed', 'TeleDriveImport', 'Subscribe', 'Mine'])
const mobileChromeEnabled = computed(() => isMobile.value && mobileChromeRoutes.has(String(route.name || '')))

// 悬浮切换按钮在场时顶栏只剩标题，干脆让位给内容；关掉悬浮窗才恢复顶栏。
const mobileHeaderVisible = computed(() => mobileChromeEnabled.value && !configStore.showFloatingModeSwitch)

const pageTitle = computed(() => route.meta?.title || 'Ultimate')

// ---------- 主题快捷切换 ----------
const THEME_CYCLE = [APP_THEME.SYSTEM, APP_THEME.LIGHT, APP_THEME.DARK, APP_THEME.SEPIA]
const THEME_META = {
  [APP_THEME.SYSTEM]: { icon: 'monitor', label: '跟随系统' },
  [APP_THEME.LIGHT]: { icon: 'sun', label: '浅色' },
  [APP_THEME.DARK]: { icon: 'moon', label: '深色' },
  [APP_THEME.SEPIA]: { icon: 'leaf', label: '护眼' }
}
const themeMeta = computed(() => THEME_META[configStore.appTheme] || THEME_META[APP_THEME.SYSTEM])

function cycleTheme() {
  const index = THEME_CYCLE.indexOf(configStore.appTheme)
  configStore.setAppTheme(THEME_CYCLE[(index + 1) % THEME_CYCLE.length])
}

// ---------- 全局快捷键：Ctrl/⌘+K 或 / 聚焦搜索 ----------
function isTypingTarget(target) {
  if (!target) return false
  const tag = String(target.tagName || '').toLowerCase()
  return tag === 'input' || tag === 'textarea' || tag === 'select' || target.isContentEditable
}

function focusSearch() {
  const input = document.querySelector(
    '.main-content .toolbar-search input, .main-content .toolbar input[type="search"], .main-content .toolbar input[type="text"]'
  )
  if (input) {
    input.focus()
    input.select?.()
    return
  }
  if (route.name !== 'GlobalSearch') router.push('/search')
}

function onGlobalKeydown(event) {
  if (isReaderRoute.value) return
  const isCommandK = (event.ctrlKey || event.metaKey) && String(event.key).toLowerCase() === 'k'
  const isSlash = event.key === '/' && !event.ctrlKey && !event.metaKey && !event.altKey && !isTypingTarget(event.target)
  if (isCommandK || isSlash) {
    event.preventDefault()
    focusSearch()
  } else if (event.key === 'Escape' && isTypingTarget(event.target) && event.target.closest?.('.toolbar')) {
    event.target.blur()
  }
}

onMounted(() => {
  loadTeleDriveNavState()
  window.addEventListener('mousemove', onDragMove)
  window.addEventListener('mouseup', onDragEnd)
  window.addEventListener('scroll', onMobileScroll, { passive: true })
  window.addEventListener('resize', scheduleIndicatorUpdate, { passive: true })
  window.addEventListener('keydown', onGlobalKeydown)
  scheduleIndicatorUpdate()
})

// 只属于某一种内容类型的页面：进入时把“漫画/视频”开关同步成页面类型；
// 在这些页面上切换开关时，跳到另一种类型对应的页面，而不是停在原页面没反应。
const MODE_BOUND_ROUTES = {
  ComicDetail: { type: 'comic', target: { video: 'Library' } },
  RecommendationDetail: { type: 'comic', target: { video: 'Preview' } },
  TagDetail: { type: 'comic', target: { video: 'VideoTagManage' } },
  VideoDetail: { type: 'video', target: { comic: 'Library' } },
  VideoRecommendationDetail: { type: 'video', target: { comic: 'Preview' } },
  VideoTagDetail: { type: 'video', target: { comic: 'TagManage' } },
  // 清单详情的类型取决于清单本身，不同步开关，切换时回到清单管理页
  ListDetail: { type: '', target: { comic: 'ListManage', video: 'ListManage' } },
}
const modeStore = useModeStore()
let syncingModeFromRoute = false

watch(
  () => route.name,
  (name) => {
    const binding = MODE_BOUND_ROUTES[name]
    if (!binding?.type || modeStore.currentMode === binding.type) return
    syncingModeFromRoute = true
    modeStore.setMode(binding.type)
    nextTick(() => { syncingModeFromRoute = false })
  },
  { immediate: true }
)

watch(
  () => modeStore.currentMode,
  (mode) => {
    if (syncingModeFromRoute) return
    const binding = MODE_BOUND_ROUTES[route.name]
    if (!binding || binding.type === mode) return
    const targetName = binding.target?.[mode]
    if (targetName) router.push({ name: targetName })
  }
)

watch(() => runtimeStore.loaded, (loaded) => { if (loaded) loadTeleDriveNavState() })
watch(() => route.path, () => {
  loadTeleDriveNavState()
  resetMobileChrome()
})
watch([activeNavPath, visibleNavItems, isMobile, isDesktop, mobileChromeEnabled, sidebarCollapsed], scheduleIndicatorUpdate)
watch(isMobile, () => resetMobileChrome())

onUnmounted(() => {
  window.removeEventListener('mousemove', onDragMove)
  window.removeEventListener('mouseup', onDragEnd)
  window.removeEventListener('scroll', onMobileScroll)
  window.removeEventListener('resize', scheduleIndicatorUpdate)
  window.removeEventListener('keydown', onGlobalKeydown)
})

function snapToNearest(width) {
  let best = 0
  let bestDist = Infinity
  for (let i = 0; i < SIDEBAR_WIDTHS.length; i++) {
    const dist = Math.abs(width - SIDEBAR_WIDTHS[i])
    if (dist < bestDist) {
      bestDist = dist
      best = i
    }
  }
  sidebarState.value = best
}

function startDrag(e) {
  isDragging.value = true
  dragMoved.value = false
  dragStartX.value = e.clientX
  dragStartWidth.value = SIDEBAR_WIDTHS[sidebarState.value]
  dragWidth.value = dragStartWidth.value
}

function onDragMove(e) {
  if (!isDragging.value) return
  const delta = e.clientX - dragStartX.value
  dragWidth.value = Math.max(0, Math.min(SIDEBAR_WIDTHS[0], dragStartWidth.value + delta))
  if (Math.abs(delta) > 4) dragMoved.value = true
}

function onDragEnd() {
  if (!isDragging.value) return
  isDragging.value = false
  if (!dragMoved.value) {
    // 点击：展开 ↔ 隐藏
    sidebarState.value = sidebarState.value === 0 ? 2 : 0
  } else {
    snapToNearest(dragWidth.value)
  }
  dragWidth.value = null
  scheduleIndicatorUpdate()
}

function getScrollTop() {
  return window.scrollY || document.documentElement.scrollTop || document.body.scrollTop || 0
}

function resetMobileChrome() {
  mobileChromeHidden.value = false
  lastScrollTop.value = getScrollTop()
}

function onMobileScroll() {
  if (!mobileChromeEnabled.value) {
    mobileChromeHidden.value = false
    return
  }
  const currentTop = getScrollTop()
  const delta = currentTop - lastScrollTop.value
  if (currentTop < 24) {
    mobileChromeHidden.value = false
  } else if (delta > 14) {
    mobileChromeHidden.value = true
  } else if (delta < -8) {
    mobileChromeHidden.value = false
  }
  lastScrollTop.value = currentTop
}

async function loadTeleDriveNavState() {
  try {
    await runtimeStore.fetchRuntime()
    if (!runtimeStore.thirdPartyEnabled) {
      showTeleDriveNav.value = false
      return
    }
    const response = await comicApi.getThirdPartyConfig()
    if (response.code !== 200) {
      showTeleDriveNav.value = false
      return
    }
    const data = response.data || {}
    const adapters = data.adapters || {}
    const schema = data.schema || {}
    const order = Array.isArray(data.adapter_order) ? data.adapter_order : []
    const hasTeleDrive = Boolean(adapters.teledrive || schema.teledrive || order.includes('teledrive'))
    showTeleDriveNav.value = hasTeleDrive && adapters.teledrive?.enabled !== false
  } catch (_error) {
    // 加载失败时保持当前状态，避免闪烁
  }
}
</script>

<style scoped>
.main-layout {
  --sidebar-width: 232px;
  --sidebar-collapsed-width: 68px;
  --mobile-safe-top: 0px;
  --mobile-header-height: 0px;
  --mobile-header-offset: 0px;
  --mobile-tabbar-offset: 0px;
  min-height: 100vh;
  display: flex;
  color: var(--text-primary);
}

/* ============================== 侧边栏 ============================== */
.sidebar {
  position: fixed;
  inset: 0 auto 0 0;
  z-index: 100;
  display: flex;
  flex-direction: column;
  width: var(--sidebar-width);
  height: 100vh;
  background: var(--layout-sidebar-bg);
  border-right: 1px solid var(--border-soft);
  backdrop-filter: saturate(1.5) blur(20px);
  -webkit-backdrop-filter: saturate(1.5) blur(20px);
  transition: width 320ms var(--ease-out);
}

.sidebar.dragging {
  transition: none;
}

.sidebar-inner {
  display: flex;
  flex-direction: column;
  gap: 6px;
  height: 100%;
  padding: 18px 12px 14px;
  overflow: hidden;
}

.sidebar-brand {
  display: flex;
  align-items: center;
  gap: 10px;
  height: 36px;
  padding: 0 6px;
  margin-bottom: 10px;
}

.brand-mark {
  display: grid;
  place-items: center;
  flex-shrink: 0;
  width: 32px;
  height: 32px;
  border-radius: 10px;
  background:
    radial-gradient(circle at 30% 20%, rgba(255, 255, 255, 0.45), transparent 55%),
    linear-gradient(135deg, #ff9a3c 0%, #ff4f6d 45%, var(--brand-600) 100%);
  box-shadow: 0 4px 14px rgb(var(--brand-rgb) / 0.35), inset 0 1px 0 rgba(255, 255, 255, 0.35);
  color: #fff;
  font-family: var(--font-display);
  font-size: 17px;
  font-weight: 800;
  letter-spacing: -0.02em;
}

.brand-name {
  font-family: var(--font-display);
  font-size: 19px;
  font-weight: 750;
  letter-spacing: -0.03em;
  color: var(--text-strong);
  white-space: nowrap;
  transition: opacity 200ms var(--ease-standard);
}

.command-btn {
  display: flex;
  align-items: center;
  gap: 8px;
  height: 36px;
  padding: 0 10px;
  border: 1px solid var(--border-soft);
  border-radius: 10px;
  background: var(--surface-3);
  color: var(--text-tertiary);
  font: inherit;
  font-size: 13px;
  cursor: pointer;
  box-shadow: var(--shadow-xs);
  transition:
    border-color var(--motion-fast) var(--ease-standard),
    color var(--motion-fast) var(--ease-standard),
    box-shadow var(--motion-fast) var(--ease-standard),
    padding 320ms var(--ease-out);
}

.command-btn:hover {
  border-color: var(--border-strong);
  color: var(--text-secondary);
  box-shadow: var(--shadow-sm);
}

.command-label {
  flex: 1;
  text-align: left;
  white-space: nowrap;
}

.command-kbd {
  padding: 1px 6px;
  border: 1px solid var(--border-soft);
  border-radius: 6px;
  background: var(--surface-1);
  color: var(--text-tertiary);
  font-family: var(--font-sans);
  font-size: 10.5px;
  font-weight: 600;
  white-space: nowrap;
}

.mode-switch-wrap {
  display: flex;
  justify-content: center;
  max-height: 60px;
  padding: 8px 0 4px;
  overflow: hidden;
  opacity: 1;
  transition: max-height 220ms var(--ease-standard), opacity 180ms var(--ease-standard), padding 220ms var(--ease-standard);
}

.mode-switch-wrap.hidden {
  max-height: 0;
  padding: 0;
  opacity: 0;
}

.sidebar-nav {
  position: relative;
  display: flex;
  flex: 1;
  flex-direction: column;
  gap: 2px;
  padding-top: 8px;
}

.nav-indicator {
  position: absolute;
  top: 0;
  left: 0;
  right: 0;
  border-radius: 10px;
  background: var(--layout-nav-active-bg);
  box-shadow: var(--shadow-sm), inset 0 0 0 1px var(--layout-nav-active-border);
  opacity: 0;
  pointer-events: none;
  transition:
    transform 420ms var(--ease-out),
    height 420ms var(--ease-out),
    opacity 200ms var(--ease-standard);
}

.nav-indicator.visible {
  opacity: 1;
}

.nav-item {
  position: relative;
  z-index: 1;
  display: flex;
  align-items: center;
  gap: 11px;
  height: 38px;
  padding: 0 11px;
  border-radius: 10px;
  color: var(--text-secondary);
  font-size: 14px;
  font-weight: 550;
  text-decoration: none;
  transition:
    color var(--motion-fast) var(--ease-standard),
    background-color var(--motion-fast) var(--ease-standard),
    padding 320ms var(--ease-out);
}

.nav-item:hover {
  color: var(--text-strong);
  background: var(--surface-hover);
}

.nav-item.active,
.nav-item.active:hover {
  color: var(--text-strong);
  background: transparent;
  font-weight: 650;
}

.nav-item.active :deep(.app-icon) {
  color: var(--brand-600);
}

.nav-label,
.footer-label,
.footer-credit,
.command-label,
.command-kbd {
  white-space: nowrap;
  transition: opacity 180ms var(--ease-standard);
}

.sidebar.collapsed .nav-label,
.sidebar.collapsed .footer-label,
.sidebar.collapsed .footer-credit,
.sidebar.collapsed .brand-name,
.sidebar.collapsed .command-label,
.sidebar.collapsed .command-kbd {
  opacity: 0;
  pointer-events: none;
}

.sidebar.collapsed .nav-item,
.sidebar.collapsed .command-btn,
.sidebar.collapsed .footer-btn {
  padding: 0 12px;
}

.sidebar.collapsed .sidebar-brand {
  padding: 0 5px;
}

.sidebar-footer {
  display: flex;
  flex-direction: column;
  gap: 6px;
  padding-top: 10px;
  border-top: 1px solid var(--border-soft);
}

.footer-btn {
  display: flex;
  align-items: center;
  gap: 10px;
  height: 36px;
  padding: 0 11px;
  border: 0;
  border-radius: 10px;
  background: transparent;
  color: var(--text-secondary);
  font: inherit;
  font-size: 13px;
  font-weight: 550;
  cursor: pointer;
  transition: background-color var(--motion-fast) var(--ease-standard), color var(--motion-fast) var(--ease-standard);
}

.footer-btn:hover {
  background: var(--surface-hover);
  color: var(--text-strong);
}

.footer-credit {
  padding: 0 11px;
  color: var(--text-tertiary);
  font-size: 11px;
  letter-spacing: 0.01em;
}

.footer-credit:hover {
  color: var(--text-secondary);
}

.sidebar-toggle {
  position: absolute;
  top: 50%;
  right: -12px;
  z-index: 101;
  display: flex;
  align-items: center;
  justify-content: center;
  width: 24px;
  height: 24px;
  border: 1px solid var(--border-soft);
  border-radius: 50%;
  background: var(--surface-3);
  color: var(--text-tertiary);
  box-shadow: var(--shadow-sm);
  cursor: ew-resize;
  opacity: 0;
  transform: translateY(-50%) scale(0.85);
  user-select: none;
  transition:
    opacity var(--motion-base) var(--ease-standard),
    transform var(--motion-base) var(--ease-out),
    color var(--motion-fast) var(--ease-standard);
}

.sidebar:hover .sidebar-toggle,
.sidebar.hidden .sidebar-toggle,
.sidebar.dragging .sidebar-toggle {
  opacity: 1;
  transform: translateY(-50%) scale(1);
}

.sidebar.hidden .sidebar-toggle {
  right: -30px;
}

.sidebar-toggle:hover {
  color: var(--brand-600);
}

.sidebar-toggle .van-icon {
  font-size: 12px;
}

.main-layout.dragging {
  user-select: none;
  cursor: ew-resize;
}

/* ============================== 移动端顶栏 ============================== */
.mobile-header {
  position: fixed;
  top: 0;
  left: 0;
  right: 0;
  z-index: 99;
  min-height: var(--mobile-header-offset);
  padding-top: var(--mobile-safe-top);
  background: var(--layout-header-bg);
  border-bottom: 1px solid var(--border-soft);
  backdrop-filter: saturate(1.6) blur(20px);
  -webkit-backdrop-filter: saturate(1.6) blur(20px);
  transition: transform 320ms var(--ease-out), opacity 220ms var(--ease-standard);
  will-change: transform;
}

.header-content {
  display: flex;
  align-items: center;
  justify-content: space-between;
  min-height: var(--mobile-header-height);
  padding: 0 calc(16px + env(safe-area-inset-right, 0px)) 0 calc(16px + env(safe-area-inset-left, 0px));
}

.page-title {
  color: var(--text-strong);
  font-family: var(--font-display);
  font-size: 22px;
  font-weight: 750;
  letter-spacing: -0.03em;
}

.header-mode-switch {
  transform: scale(0.84);
  transform-origin: right center;
}

/* ============================== 内容区 ============================== */
.main-content {
  flex: 1;
  width: 100%;
  min-width: 0;
  /* 切页动画的位移会把内容撑出视口，移动端浏览器会据此扩大布局视口；横向用 clip 裁掉 */
  overflow-x: hidden;
  overflow-x: clip;
}

.main-content.random-feed-immersive {
  height: 100vh;
  min-height: 100vh;
  overflow: hidden;
}

.with-sidebar {
  margin-left: var(--sidebar-width);
  width: calc(100% - var(--sidebar-width));
  padding: clamp(14px, 1.8vw, 28px);
  padding-bottom: 0;
  transition: margin-left 320ms var(--ease-out), width 320ms var(--ease-out);
}

.main-layout.dragging .with-sidebar {
  transition: none;
}

.sidebar-collapsed-layout {
  margin-left: var(--sidebar-collapsed-width);
  width: calc(100% - var(--sidebar-collapsed-width));
}

.sidebar-hidden-layout {
  margin-left: 0;
  width: 100%;
}

.with-sidebar .desktop-page-shell {
  width: 100%;
  min-width: 0;
}

.with-sidebar.random-feed-immersive {
  padding: 0;
}

.with-header {
  padding-top: var(--mobile-header-offset);
}

.with-tabbar {
  padding-bottom: var(--mobile-tabbar-offset);
}

.mobile-safe-content {
  padding-top: var(--mobile-safe-top);
}

/* 切页：淡入 + 轻微上浮；离场更快，避免两页同时可见。
   用 .main-content 前缀提高权重，避免被页面根节点自带的 transition 覆盖。 */
.main-content .page-enter-active {
  transition: opacity 260ms var(--ease-out), transform 360ms var(--ease-out);
}

.main-content .page-leave-active {
  transition: opacity 120ms var(--ease-in), transform 120ms var(--ease-in);
}

.page-enter-from {
  opacity: 0;
  transform: translate3d(0, 10px, 0);
}

.page-leave-to {
  opacity: 0;
  transform: translate3d(0, -4px, 0);
}

.title-swap-enter-active,
.title-swap-leave-active,
.icon-swap-enter-active,
.icon-swap-leave-active {
  transition: opacity 160ms var(--ease-standard), transform 220ms var(--ease-out);
}

.title-swap-enter-from {
  opacity: 0;
  transform: translateY(6px);
}

.title-swap-leave-to {
  opacity: 0;
  transform: translateY(-6px);
}

.icon-swap-enter-from {
  opacity: 0;
  transform: rotate(-60deg) scale(0.6);
}

.icon-swap-leave-to {
  opacity: 0;
  transform: rotate(60deg) scale(0.6);
}

/* ============================== 底部悬浮导航 ============================== */
.app-tabbar {
  position: fixed;
  left: calc(12px + env(safe-area-inset-left, 0px));
  right: calc(12px + env(safe-area-inset-right, 0px));
  bottom: calc(10px + env(safe-area-inset-bottom, 0px));
  z-index: 100;
  transition: transform 360ms var(--ease-out), opacity 240ms var(--ease-standard);
  will-change: transform;
}

.tabbar-track {
  position: relative;
  display: flex;
  height: 62px;
  padding: 5px;
  border: 1px solid var(--border-soft);
  border-radius: 22px;
  background: var(--layout-tabbar-bg);
  box-shadow: var(--shadow-lg);
  backdrop-filter: saturate(1.8) blur(24px);
  -webkit-backdrop-filter: saturate(1.8) blur(24px);
}

.tabbar-indicator {
  position: absolute;
  top: 5px;
  bottom: 5px;
  left: 0;
  border-radius: 17px;
  background: var(--brand-soft);
  opacity: 0;
  pointer-events: none;
  transition:
    transform 460ms var(--ease-spring),
    width 460ms var(--ease-out),
    opacity 200ms var(--ease-standard);
}

.tabbar-indicator.visible {
  opacity: 1;
}

.tab-item {
  position: relative;
  z-index: 1;
  display: flex;
  flex: 1;
  flex-direction: column;
  align-items: center;
  justify-content: center;
  gap: 3px;
  min-width: 0;
  border-radius: 17px;
  color: var(--text-tertiary);
  text-decoration: none;
  transition: color var(--motion-base) var(--ease-standard), transform var(--motion-fast) var(--ease-standard);
}

.tab-item:active {
  transform: scale(0.92);
}

.tab-item.active {
  color: var(--brand-600);
}

.tab-label {
  overflow: hidden;
  max-width: 100%;
  font-size: 10.5px;
  font-weight: 600;
  letter-spacing: 0.01em;
  text-overflow: ellipsis;
  white-space: nowrap;
}

.tabbar-slide-enter-active,
.tabbar-slide-leave-active {
  transition: transform 360ms var(--ease-out), opacity 240ms var(--ease-standard);
}

.tabbar-slide-enter-from,
.tabbar-slide-leave-to {
  transform: translateY(calc(100% + 24px + env(safe-area-inset-bottom, 0px)));
  opacity: 0;
}

.mobile-chrome-hidden .mobile-header {
  transform: translateY(-105%);
}

.mobile-chrome-hidden .app-tabbar {
  transform: translateY(calc(100% + 24px + env(safe-area-inset-bottom, 0px)));
}

.mobile-chrome-hidden :deep(.library-page .toolbar),
.mobile-chrome-hidden :deep(.preview-page .toolbar) {
  transform: translateY(calc(-1 * var(--mobile-header-offset) - 18px));
  opacity: 0;
  pointer-events: none;
}

:deep(.library-page .toolbar),
:deep(.preview-page .toolbar) {
  transition:
    transform 320ms var(--ease-out),
    opacity 220ms var(--ease-standard),
    box-shadow var(--motion-base) var(--ease-standard);
  will-change: transform;
}

@media (max-width: 1023px) {
  .main-layout {
    --mobile-safe-top: max(env(safe-area-inset-top, 0px), 24px);
    --mobile-header-height: 56px;
    --mobile-header-offset: calc(var(--mobile-header-height) + var(--mobile-safe-top));
    --mobile-tabbar-offset: calc(86px + env(safe-area-inset-bottom, 0px));
    display: flex;
    flex-direction: column;
    min-height: 100vh;
    min-height: 100dvh;
  }

  .main-content {
    flex: 1;
  }

  .with-sidebar {
    margin-left: 0;
    width: 100%;
    padding: 0;
  }
}

/* 顶栏不渲染时（悬浮按钮模式），把「顶栏偏移」收回到安全区 */
.main-layout.mobile-header-off {
  --mobile-header-offset: var(--mobile-safe-top);
}

@media (min-width: 1024px) and (max-width: 1400px) {
  .with-sidebar {
    padding: 18px;
  }
}
</style>
