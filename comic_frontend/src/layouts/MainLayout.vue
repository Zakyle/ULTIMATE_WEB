<template>
  <div
    class="main-layout"
    :class="{
      'mobile-chrome-hidden': mobileChromeHidden,
      'mobile-chrome-disabled': !mobileChromeEnabled,
      'mobile-header-off': isMobile && !mobileHeaderVisible,
      'is-rail': isDesktop && railOnly
    }"
  >
    <!-- 桌面侧边栏 -->
    <aside
      v-if="isDesktop"
      class="sidebar"
      :class="{ collapsed: railOnly }"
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

        <div class="mode-switch-wrap">
          <ModeSwitch class="sidebar-mode-switch" :compact="railOnly" />
        </div>

        <nav ref="sidebarNavRef" class="sidebar-nav" aria-label="主导航">
          <div
            class="nav-indicator"
            :class="{ visible: sidebarIndicator.visible, snap: sidebarIndicator.snap }"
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
              :class="{ active: activeNavPath === item.path, 'nav-item-bottom': item.pinBottom }"
              :title="railOnly ? item.label : undefined"
              :aria-current="activeNavPath === item.path ? 'page' : undefined"
              @click="onNavClick(item.path, navigate, $event)"
            >
              <AppIcon :name="item.icon" :size="19" />
              <span class="nav-label">{{ item.label }}</span>
            </a>
          </router-link>
        </nav>

        <div class="sidebar-footer">
          <button
            v-if="inDesktopShell"
            type="button"
            class="footer-btn"
            title="手机 / 平板访问：显示局域网地址和二维码，在同一 Wi-Fi 下用手机浏览器打开"
            @click="openDesktopMobileAccess"
          >
            <AppIcon name="phone" :size="17" />
            <span class="footer-label">手机访问</span>
          </button>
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
        </div>
      </div>

      <button
        v-if="!isTablet"
        class="sidebar-toggle"
        type="button"
        :title="sidebarCollapsed ? '展开菜单' : '收起菜单（只显示图标）'"
        :aria-label="sidebarCollapsed ? '展开菜单' : '收起菜单'"
        :aria-expanded="!sidebarCollapsed"
        @click="toggleSidebar"
      >
        <van-icon :name="sidebarCollapsed ? 'arrow' : 'arrow-left'" />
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
      ref="mainRef"
      class="main-content"
      :class="{
        'with-sidebar': isDesktop,
        'with-header': mobileHeaderVisible,
        'with-tabbar': isMobile && mobileChromeEnabled,
        'with-floating-switch': isMobile && mobileChromeEnabled && configStore.showFloatingModeSwitch,
        'mobile-safe-content': isMobile && !mobileHeaderVisible && !isReaderRoute,
        'reader-immersive': isReaderRoute,
        'random-feed-immersive': isRandomFeedRoute
      }"
    >
      <router-view v-slot="{ Component, route: viewRoute }">
        <transition name="page" @leave="(_el, done) => done()">
          <keep-alive :include="cachedViewNames" :max="16">
            <component :is="Component" :key="viewKey(viewRoute)" />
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
              @click="onNavClick(item.path, navigate, $event)"
            >
              <AppIcon :name="item.icon" :size="21" :stroke-width="activeNavPath === item.path ? 2.1 : 1.8" />
              <span class="tab-label">{{ item.shortLabel || item.label }}</span>
            </a>
          </router-link>
        </div>
      </nav>
    </transition>

    <!-- 移动端内容类型切换：悬浮、可拖拽、四边吸附 -->
    <FloatingModeSwitch v-if="isMobile && mobileChromeEnabled && configStore.showFloatingModeSwitch && !nativeModeSwitch" />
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
import { isDesktopShell, onDesktopNavigate, openDesktopMobileAccess } from '@/runtime/desktopShell'
import { iosFeatures, iosPost, isIosApp, onIosEvent } from '@/runtime/iosShell'
import { overlayOpen } from '@/runtime/iosPages'
import { comicApi } from '@/api/comic'
import { useConfigStore, useModeStore, useRuntimeStore } from '@/stores'
import { APP_THEME } from '@/utils/constants'
import { getHistoryEntryId } from '@/runtime/pageHistory'

const { isDesktop, isMobile, isTablet } = useDevice()
useJavdbCookieWatch()
const route = useRoute()
const router = useRouter()
const runtimeStore = useRuntimeStore()
const configStore = useConfigStore()

// keep-alive 缓存的视图：从详情页返回时不重新请求数据
// （这里写的是组件名，即 .vue 文件名）
const cachedViewNames = [
  'Library', 'Preview', 'RandomFeed', 'SubscriptionList', 'Mine',
  'ReadingHistory', 'ListManage', 'ListDetail', 'TagManage', 'VideoTagManage', 'TagDetail', 'VideoTagDetail',
  'GlobalSearch', 'VideoTagSearch', 'CreatorDetail'
]
// 二级页面按历史记录里的位置各留一份：返回时原样恢复，重新点进来则是新的一页
const KEPT_BY_HISTORY = new Set([
  'ReadingHistory', 'ListManage', 'ListDetail', 'TagManage', 'VideoTagManage', 'TagDetail', 'VideoTagDetail',
  'GlobalSearch', 'VideoTagSearch', 'CreatorDetail'
])

function viewKey(viewRoute) {
  if (!KEPT_BY_HISTORY.has(String(viewRoute?.name || ''))) return undefined
  return `${viewRoute.path}#${getHistoryEntryId()}`
}

const mainRef = ref(null)

const showTeleDriveNav = ref(false)

const NAV_ITEMS = [
  { path: '/library', label: '本地库', icon: 'library' },
  { path: '/preview', label: '预览库', icon: 'eye' },
  { path: '/random-feed', label: '随机流', icon: 'shuffle' },
  { path: '/teledrive-import', label: 'TeleDrive', shortLabel: '云盘', icon: 'cloud', teledrive: true },
  { path: '/subscribe', label: '订阅', icon: 'bell' },
  { path: '/mine', label: '管理', icon: 'sliders', pinBottom: true }
]

const visibleNavItems = computed(() => NAV_ITEMS.filter((item) => !item.teledrive || showTeleDriveNav.value))

// 「管理」下的二级页面：导航高亮仍停在「管理」
const MINE_CHILD_ROUTES = new Set([
  'TagManage', 'VideoTagManage', 'TagDetail', 'VideoTagDetail', 'ListManage', 'ReadingHistory', 'ListDetail',
  'SystemConfig', 'ThirdPartyConfig', 'ThirdPartyPluginConfig', 'SyncCenter', 'Trash', 'ImportTasks',
  'ImportCenter', 'ComicLocalImport', 'VideoLocalImport', 'StorageManage', 'OrganizePage', 'ServiceSettings'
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
const sidebarIndicator = reactive({ visible: false, snap: false, style: {} })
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

// 侧栏收放、转屏会改变导航区高度，贴底的「管理」跟着移动：高亮直接跟上，不做滑动
const sidebarNavRef = ref(null)
const sidebarNavObserver = typeof ResizeObserver === 'undefined' ? null : new ResizeObserver(() => {
  sidebarIndicator.snap = true
  updateIndicators()
  requestAnimationFrame(() => requestAnimationFrame(() => { sidebarIndicator.snap = false }))
})
watch(sidebarNavRef, (el) => {
  sidebarNavObserver?.disconnect()
  if (el) sidebarNavObserver?.observe(el)
}, { flush: 'post' })

// ---------- 侧边栏：点箭头在「展开」和「只显示图标」之间切换，记住上次的选择 ----------
const SIDEBAR_STORAGE_KEY = 'ulw.sidebar.collapsed'

function readSidebarCollapsed() {
  try {
    return window.localStorage.getItem(SIDEBAR_STORAGE_KEY) === '1'
  } catch (_) {
    return false
  }
}

const sidebarCollapsed = ref(readSidebarCollapsed())
// 平板竖屏 / 手机横屏 / 小窗口空间不够，固定只显示图标
const railOnly = computed(() => isTablet.value || sidebarCollapsed.value)

function toggleSidebar() {
  sidebarCollapsed.value = !sidebarCollapsed.value
  try {
    window.localStorage.setItem(SIDEBAR_STORAGE_KEY, sidebarCollapsed.value ? '1' : '0')
  } catch (_) {
    // 隐私模式等写不进去就算了
  }
}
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

// 桌面端外壳的接口在页面加载后才注入，所以既看当下也监听注入完成
const inDesktopShell = ref(isDesktopShell())
if (typeof window !== 'undefined') {
  window.addEventListener('pywebviewready', () => { inDesktopShell.value = true })
}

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

let stopDesktopNavigate = () => {}

// ---------- iOS App：底部导航由系统的 Liquid Glass 画，网页自己那条透明留在原处占位
const nativeModeSwitch = iosFeatures.has('modeSwitch')
let stopIosEvents = () => {}
let iosTabbarTimer = 0
let iosNavSent = ''

/** 弹层盖住底部导航时，系统画的那条也要收起来。 */
function tabbarCovered() {
  const bar = document.querySelector('.app-tabbar')
  if (!bar) return true
  const box = bar.getBoundingClientRect()
  const top = document.elementFromPoint(box.left + box.width / 2, box.top + box.height / 2)
  return !top || !bar.contains(top)
}

function syncIosNav() {
  const nav = {
    items: visibleNavItems.value.map((item) => ({ path: item.path, label: item.shortLabel || item.label, icon: item.icon })),
    active: activeNavPath.value,
    visible: isMobile.value && mobileChromeEnabled.value && !mobileChromeHidden.value && !tabbarCovered(),
    // 漫画 / 视频悬浮按钮也由系统画
    mode: modeStore.currentMode,
    modeSwitch: isMobile.value && mobileChromeEnabled.value && configStore.showFloatingModeSwitch && !overlayOpen(),
    // 原生「设置」里要显示的本机设置
    prefs: { appTheme: configStore.appTheme, floatingSwitch: configStore.showFloatingModeSwitch }
  }
  const text = JSON.stringify(nav)
  if (text === iosNavSent) return
  iosNavSent = text
  iosPost('nav', nav)
}

function bindIosNav() {
  if (!isIosApp) return
  stopIosEvents = onIosEvent((type, data) => {
    if (type === 'mode.toggle') modeStore.toggleMode()
    if (type === 'mode.set' && (data.mode === 'comic' || data.mode === 'video')) modeStore.setMode(data.mode)
    // 原生「设置」改了本机设置
    if (type === 'prefs.set') {
      if (typeof data.appTheme === 'string') configStore.setAppTheme(data.appTheme)
      if (typeof data.floatingSwitch === 'boolean') configStore.setShowFloatingModeSwitch(data.floatingSwitch)
    }
    if (type !== 'navigate') return
    onNavClick(data.path, () => router.push(data.path), { preventDefault() {} })
  })
  iosTabbarTimer = setInterval(syncIosNav, 200)
}

onMounted(() => {
  loadTeleDriveNavState()
  prefetchPages()
  window.addEventListener('scroll', onMobileScroll, { passive: true })
  window.addEventListener('resize', scheduleIndicatorUpdate, { passive: true })
  window.addEventListener('keydown', onGlobalKeydown)
  stopDesktopNavigate = onDesktopNavigate((path) => router.push(path))
  bindIosNav()
  scheduleIndicatorUpdate()
})

// 只属于某一种内容类型的页面：进入时把「漫画/视频」开关同步成页面类型；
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
watch(() => route.path, (path, previous) => {
  // 只有改完设置离开时才需要重新读取，不必每次切页都请求
  if (String(previous || '').startsWith('/config') && !path.startsWith('/config')) loadTeleDriveNavState()
  resetMobileChrome()
})

// 切换漫画 / 视频、收放侧栏：内容轻轻淡入，不硬切
watch([() => modeStore.currentMode, railOnly], () => {
  if (window.matchMedia?.('(prefers-reduced-motion: reduce)').matches) return
  mainRef.value?.animate?.([{ opacity: 0.45 }, { opacity: 1 }], { duration: 200, easing: 'ease-out' })
}, { flush: 'post' })

// 空闲时把其它页面的代码先下好，第一次点进去不用等
function prefetchPages() {
  const run = () => {
    const pages = router.getRoutes().map((item) => item.components?.default).filter((load) => typeof load === 'function')
    const next = () => {
      const load = pages.shift()
      if (load) Promise.resolve().then(load).catch(() => {}).then(() => setTimeout(next, 60))
    }
    next()
  }
  setTimeout(() => (window.requestIdleCallback ? window.requestIdleCallback(run, { timeout: 4000 }) : run()), 1500)
}

// 点当前所在的导航项：回到顶部
function onNavClick(path, navigate, event) {
  if (route.path === path && !Object.keys(route.query).length && !event.ctrlKey && !event.metaKey) {
    event.preventDefault()
    window.scrollTo({ top: 0, behavior: 'smooth' })
    return
  }
  navigate(event)
}
watch([activeNavPath, visibleNavItems, isMobile, isDesktop, mobileChromeEnabled], scheduleIndicatorUpdate)
watch(isMobile, () => resetMobileChrome())

onUnmounted(() => {
  window.removeEventListener('scroll', onMobileScroll)
  window.removeEventListener('resize', scheduleIndicatorUpdate)
  sidebarNavObserver?.disconnect()
  window.removeEventListener('keydown', onGlobalKeydown)
  stopDesktopNavigate()
  stopIosEvents()
  clearInterval(iosTabbarTimer)
  if (isIosApp) iosPost('nav', { items: [], active: '', visible: false, modeSwitch: false })
})

let chromeHoldUntil = 0

function getScrollTop() {
  return window.scrollY || document.documentElement.scrollTop || document.body.scrollTop || 0
}

function resetMobileChrome() {
  mobileChromeHidden.value = false
  lastScrollTop.value = getScrollTop()
  // 切页时恢复滚动位置不是用户在滑，别因此收起底部栏
  chromeHoldUntil = performance.now() + 400
}

function onMobileScroll() {
  if (!mobileChromeEnabled.value) {
    mobileChromeHidden.value = false
    return
  }
  const currentTop = getScrollTop()
  if (performance.now() < chromeHoldUntil) {
    lastScrollTop.value = currentTop
    return
  }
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
  --sidebar-total: calc(232px + env(safe-area-inset-left, 0px));
  width: var(--sidebar-total);
  height: 100vh;
}

/* 侧栏底板。收放时布局一步到位，只有这块底板滑动：
   逐帧改宽度会让整个封面网格跟着逐帧重排，平板上明显卡顿 */
.sidebar::before {
  content: '';
  position: absolute;
  inset: 0 auto 0 0;
  z-index: -1;
  width: calc(232px + env(safe-area-inset-left, 0px));
  background: var(--layout-sidebar-bg);
  border-right: 1px solid var(--border-soft);
  transition: transform 260ms var(--ease-out);
}

.sidebar.collapsed {
  --sidebar-total: calc(68px + env(safe-area-inset-left, 0px));
}

.sidebar.collapsed::before {
  transform: translateX(-164px);
}

.sidebar-inner {
  display: flex;
  flex-direction: column;
  gap: 6px;
  height: 100%;
  padding: calc(18px + env(safe-area-inset-top, 0px)) 12px calc(14px + env(safe-area-inset-bottom, 0px)) calc(12px + env(safe-area-inset-left, 0px));
  overflow: hidden;
}

/* 手机横屏高度只有三四百像素，收紧侧栏，保证每个入口都露出来 */
@media (max-height: 520px) {
  .sidebar .sidebar-inner {
    padding-top: 8px;
    padding-bottom: calc(6px + env(safe-area-inset-bottom, 0px));
    overflow-y: auto;
    scrollbar-width: none;
  }

  .sidebar .sidebar-brand,
  .sidebar .command-btn {
    display: none;
  }

  .sidebar .mode-switch-wrap {
    flex-shrink: 0;
    padding: 0;
  }

  .sidebar .sidebar-nav {
    flex: 1 0 auto;
    padding-top: 4px;
  }

  .sidebar-inner .nav-item {
    flex-shrink: 0;
    height: 36px;
  }

  .sidebar .sidebar-footer {
    padding-top: 4px;
  }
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
  border-radius: var(--radius-md);
  background:
    radial-gradient(circle at 30% 20%, rgba(255, 255, 255, 0.45), transparent 55%),
    linear-gradient(135deg, #ff9a3c 0%, #ff4f6d 45%, var(--brand-600) 100%);
  box-shadow: 0 4px 14px rgb(var(--brand-rgb) / 0.35), inset 0 1px 0 rgba(255, 255, 255, 0.35);
  color: #fff;
  font-family: var(--font-display);
  font-size: 18px;
  font-weight: 800;
  letter-spacing: -0.02em;
}

.brand-name {
  font-family: var(--font-display);
  font-size: 18px;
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
  border-radius: var(--radius-md);
  background: var(--surface-3);
  color: var(--text-tertiary);
  font: inherit;
  font-size: 13px;
  cursor: pointer;
  box-shadow: var(--shadow-xs);
  transition:
    border-color var(--motion-fast) var(--ease-standard),
    color var(--motion-fast) var(--ease-standard),
    box-shadow var(--motion-fast) var(--ease-standard);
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
  border-radius: var(--radius-xs);
  background: var(--surface-1);
  color: var(--text-tertiary);
  font-family: var(--font-sans);
  font-size: 11px;
  font-weight: 600;
  white-space: nowrap;
}

.mode-switch-wrap {
  display: flex;
  justify-content: center;
  flex-shrink: 0;
  padding: 8px 0 4px;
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
  border-radius: var(--radius-md);
  background: var(--layout-nav-active-bg);
  box-shadow: var(--shadow-sm), inset 0 0 0 1px var(--layout-nav-active-border);
  opacity: 0;
  pointer-events: none;
  transition:
    transform 420ms var(--ease-out),
    height 420ms var(--ease-out),
    opacity 200ms var(--ease-standard);
}

.nav-indicator.snap {
  transition: opacity 200ms var(--ease-standard);
}

.nav-indicator.visible {
  opacity: 1;
}

/* 「管理」固定在导航最下面，紧挨底部的手机访问 / 主题按钮 */
.nav-item.nav-item-bottom {
  margin-top: auto;
}

.nav-item {
  position: relative;
  z-index: 1;
  display: flex;
  align-items: center;
  gap: 11px;
  height: 38px;
  padding: 0 11px;
  border-radius: var(--radius-md);
  color: var(--text-secondary);
  font-size: 14px;
  font-weight: 550;
  text-decoration: none;
  transition:
    color var(--motion-fast) var(--ease-standard),
    background-color var(--motion-fast) var(--ease-standard);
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
.command-label,
.command-kbd {
  white-space: nowrap;
  transition: opacity 180ms var(--ease-standard);
}

.sidebar.collapsed .nav-label,
.sidebar.collapsed .footer-label,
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
  border-radius: var(--radius-md);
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

.sidebar-toggle {
  position: absolute;
  top: 50%;
  left: -12px;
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
  cursor: pointer;
  opacity: 0;
  transform: translate(var(--sidebar-total), -50%) scale(0.85);
  user-select: none;
  transition:
    opacity var(--motion-base) var(--ease-standard),
    transform 260ms var(--ease-out),
    color var(--motion-fast) var(--ease-standard);
}

.sidebar:hover .sidebar-toggle,
.sidebar-toggle:focus-visible {
  opacity: 1;
  transform: translate(var(--sidebar-total), -50%) scale(1);
}

/* 触屏没有悬停，收放按钮一直显示 */
@media (hover: none) {
  .sidebar .sidebar-toggle {
    opacity: 1;
    transform: translate(var(--sidebar-total), -50%) scale(1);
  }
}

.sidebar-toggle:hover {
  color: var(--brand-600);
}

.sidebar-toggle .van-icon {
  font-size: 12px;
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
  -webkit-backdrop-filter: saturate(1.6) blur(20px);
  backdrop-filter: saturate(1.6) blur(20px);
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
  margin-left: calc(232px + env(safe-area-inset-left, 0px));
  width: calc(100% - 232px - env(safe-area-inset-left, 0px));
  --layout-pad: clamp(14px, 1.8vw, 28px);
  padding: calc(var(--layout-pad) + env(safe-area-inset-top, 0px)) calc(var(--layout-pad) + env(safe-area-inset-right, 0px)) 0 var(--layout-pad);
}

/* 宽度直接写在用到的地方，不用会被整页继承的 CSS 变量：变量一变，整页每个元素都要重算样式 */
.is-rail .with-sidebar {
  margin-left: calc(68px + env(safe-area-inset-left, 0px));
  width: calc(100% - 68px - env(safe-area-inset-left, 0px));
}

.is-rail :deep(.manage-bar),
.is-rail :deep(.floating-import-bar) {
  left: calc(90px + env(safe-area-inset-left, 0px));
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

/* 悬浮切换按钮停在右下角，滚到底时给它让出位置 */
.with-tabbar.with-floating-switch:not(.random-feed-immersive) {
  padding-bottom: calc(var(--mobile-tabbar-offset) + 56px);
}

.mobile-safe-content {
  padding-top: var(--mobile-safe-top);
}

/* 切页：旧页立刻让位，新页快速淡入，不用等旧页退场。
   只动透明度：位移会让页内固定定位的底栏跟着跳。 */
.main-content .page-enter-active {
  transition: opacity 180ms var(--ease-out);
}

.main-content .page-leave-active {
  display: none;
}

.main-content .page-enter-from {
  opacity: 0.25;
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

/* iOS App：系统的 Liquid Glass 导航盖在上面，这条只占位 */
:global(html.ulw-app .app-tabbar) {
  opacity: 0;
  transform: none !important;
  transition: none;
}

.tabbar-track {
  position: relative;
  display: flex;
  height: 62px;
  padding: 5px;
  border: 1px solid var(--border-soft);
  border-radius: var(--radius-xl);
  background: var(--layout-tabbar-bg);
  box-shadow: var(--shadow-lg);
  -webkit-backdrop-filter: saturate(1.8) blur(24px);
  backdrop-filter: saturate(1.8) blur(24px);
}

.tabbar-indicator {
  position: absolute;
  top: 5px;
  bottom: 5px;
  left: 0;
  border-radius: var(--radius-lg);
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
  border-radius: var(--radius-lg);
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
  font-size: 11px;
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

@media (max-width: 767px) {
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

  .main-content:not(.reader-immersive):not(.random-feed-immersive) {
    padding-left: env(safe-area-inset-left, 0px);
    padding-right: env(safe-area-inset-right, 0px);
  }

  /* 竖排布局里 flex: 1 会让高度随内容撑开，随机流的卡片跟着变成几万像素高；这里必须固定为一屏 */
  .main-content.random-feed-immersive {
    flex: none;
    height: 100vh;
    height: 100dvh;
    min-height: 0;
  }
}

/* 顶栏不渲染时（悬浮按钮模式），把「顶栏偏移」收回到安全区 */
.main-layout.mobile-header-off {
  --mobile-header-offset: var(--mobile-safe-top);
}

@media (min-width: 1024px) and (max-width: 1400px) {
  .with-sidebar {
    --layout-pad: 18px;
  }
}
</style>
