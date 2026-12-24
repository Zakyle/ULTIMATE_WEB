// 桌面版和移动版两套布局共用的导航逻辑：导航项、当前高亮、页面缓存、
// 「漫画/视频」开关和页面类型的联动、空闲预取、TeleDrive 入口、全局搜索快捷键。
import { computed, nextTick, onMounted, onUnmounted, ref, watch } from 'vue'
import { useRoute, useRouter } from 'vue-router'
import { onDesktopNavigate } from '@/runtime/desktopShell'
import { comicApi } from '@/api/comic'
import { useConfigStore, useModeStore, useRuntimeStore } from '@/stores'
import { APP_THEME } from '@/utils/constants'
import { getHistoryEntryId } from '@/runtime/pageHistory'
import { desktopUi } from '@/desktop/desktopUi'
import { nativeHome } from '@/runtime/iosNative'

// keep-alive 缓存的视图：从详情页返回时不重新请求数据（组件名，即 .vue 文件名）
export const CACHED_VIEW_NAMES = [
  'Home', 'Library', 'Preview', 'RandomFeed', 'SubscriptionList', 'Mine',
  'ReadingHistory', 'ListManage', 'ListDetail', 'TagManage', 'VideoTagManage', 'TagDetail', 'VideoTagDetail',
  'GlobalSearch', 'VideoTagSearch', 'CreatorDetail'
]
// 二级页面按历史记录里的位置各留一份：返回时原样恢复，重新点进来则是新的一页
const KEPT_BY_HISTORY = new Set([
  'ReadingHistory', 'ListManage', 'ListDetail', 'TagManage', 'VideoTagManage', 'TagDetail', 'VideoTagDetail',
  'GlobalSearch', 'VideoTagSearch', 'CreatorDetail'
])

export function viewKey(viewRoute) {
  if (!KEPT_BY_HISTORY.has(String(viewRoute?.name || ''))) return undefined
  return `${viewRoute.path}#${getHistoryEntryId()}`
}

export const NAV_ITEMS = [
  // 首页只有桌面版和 iOS App 有
  { path: '/home', label: '首页', icon: 'home', glyph: '\uE80F', homeOnly: true },
  { path: '/library', label: '本地库', icon: 'library', glyph: '' },
  { path: '/preview', label: '预览库', icon: 'eye', glyph: '' },
  { path: '/random-feed', label: '随机流', icon: 'shuffle', glyph: '' },
  { path: '/teledrive-import', label: 'TeleDrive', shortLabel: '云盘', icon: 'cloud', glyph: '', teledrive: true },
  { path: '/subscribe', label: '订阅', icon: 'bell', glyph: '' },
  { path: '/mine', label: '管理', icon: 'sliders', glyph: '', pinBottom: true }
]

// 「管理」下的二级页面：导航高亮仍停在「管理」
const MINE_CHILD_ROUTES = new Set([
  'TagManage', 'VideoTagManage', 'TagDetail', 'VideoTagDetail', 'ListManage', 'ReadingHistory', 'ListDetail',
  'SystemConfig', 'ThirdPartyConfig', 'ThirdPartyPluginConfig', 'Trash', 'ImportTasks',
  'ImportCenter', 'ComicLocalImport', 'VideoLocalImport', 'StorageManage', 'OrganizePage', 'BackupPage', 'ServiceSettings'
])

// 只属于某一种内容类型的页面：进入时把「漫画/视频」开关同步成页面类型；
// 在这些页面上切换开关时，跳到另一种类型对应的页面，而不是停在原页面没反应。
const MODE_BOUND_ROUTES = {
  ComicDetail: { type: 'comic', target: { video: 'Library' } },
  RecommendationDetail: { type: 'comic', target: { video: 'Preview' } },
  ComicReader: { type: 'comic', target: { video: 'Library' } },
  RecommendationReader: { type: 'comic', target: { video: 'Preview' } },
  TagDetail: { type: 'comic', target: { video: 'VideoTagManage' } },
  VideoDetail: { type: 'video', target: { comic: 'Library' } },
  VideoRecommendationDetail: { type: 'video', target: { comic: 'Preview' } },
  VideoTagDetail: { type: 'video', target: { comic: 'TagManage' } },
  // 清单详情的类型取决于清单本身，不同步开关，切换时回到清单管理页
  ListDetail: { type: '', target: { comic: 'ListManage', video: 'ListManage' } }
}

const THEME_CYCLE = [APP_THEME.SYSTEM, APP_THEME.LIGHT, APP_THEME.DARK, APP_THEME.SEPIA]
export const THEME_META = {
  [APP_THEME.SYSTEM]: { icon: 'monitor', glyph: '', label: '跟随系统' },
  [APP_THEME.LIGHT]: { icon: 'sun', glyph: '', label: '浅色' },
  [APP_THEME.DARK]: { icon: 'moon', glyph: '', label: '深色' },
  [APP_THEME.SEPIA]: { icon: 'leaf', glyph: '', label: '护眼' }
}

export function isTypingTarget(target) {
  if (!target) return false
  const tag = String(target.tagName || '').toLowerCase()
  return tag === 'input' || tag === 'textarea' || tag === 'select' || target.isContentEditable
}

/**
 * options.searchSelector：Ctrl+K 时优先聚焦的输入框；找不到就去全局搜索页。
 * options.onSearch：自定义 Ctrl+K 行为（返回 true 表示已处理）。
 */
export function useAppNav(options = {}) {
  const route = useRoute()
  const router = useRouter()
  const runtimeStore = useRuntimeStore()
  const configStore = useConfigStore()
  const modeStore = useModeStore()

  // ---------- 导航项与高亮
  const showTeleDriveNav = ref(false)
  const visibleNavItems = computed(() => NAV_ITEMS.filter((item) => (
    (!item.teledrive || showTeleDriveNav.value)
    && (!item.homeOnly || desktopUi.value || nativeHome)
    // iOS App 的预览库在首页里
    && !(nativeHome && item.path === '/preview')
  )))
  const lastNavPath = ref(desktopUi.value || nativeHome ? '/home' : '/library')

  function matchNavPath(path, name) {
    const direct = NAV_ITEMS.find((item) => path === item.path || path.startsWith(`${item.path}/`))
    if (direct) return nativeHome && direct.path === '/preview' ? '/home' : direct.path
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

  const isRandomFeedRoute = computed(() => route.path === '/random-feed')
  const isReaderRoute = computed(() => ['ComicReader', 'RecommendationReader'].includes(String(route.name || '')))

  // 点当前所在的导航项：回到顶部
  function onNavClick(path, navigate, event) {
    if (route.path === path && !Object.keys(route.query).length && !event.ctrlKey && !event.metaKey) {
      event.preventDefault()
      window.scrollTo({ top: 0, behavior: 'smooth' })
      return
    }
    navigate(event)
  }

  // ---------- 主题快捷切换
  const themeMeta = computed(() => THEME_META[configStore.appTheme] || THEME_META[APP_THEME.SYSTEM])
  function cycleTheme() {
    const index = THEME_CYCLE.indexOf(configStore.appTheme)
    configStore.setAppTheme(THEME_CYCLE[(index + 1) % THEME_CYCLE.length])
  }

  // ---------- 全局快捷键：Ctrl/⌘+K 或 / 聚焦搜索
  const searchSelector = options.searchSelector
    || '.main-content .toolbar-search input, .main-content .toolbar input[type="search"], .main-content .toolbar input[type="text"]'

  function focusSearch() {
    if (options.onSearch?.()) return
    const input = document.querySelector(searchSelector)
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

  // ---------- 页面类型和「漫画/视频」开关联动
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

  // ---------- TeleDrive 入口：插件启用时才显示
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
  watch(() => runtimeStore.loaded, (loaded) => { if (loaded) loadTeleDriveNavState() })
  watch(() => route.path, (path, previous) => {
    // 只有改完设置离开时才需要重新读取，不必每次切页都请求
    if (String(previous || '').startsWith('/config') && !path.startsWith('/config')) loadTeleDriveNavState()
  })

  // ---------- 空闲时把其它页面的代码先下好，第一次点进去不用等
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

  let stopDesktopNavigate = () => {}
  onMounted(() => {
    loadTeleDriveNavState()
    prefetchPages()
    window.addEventListener('keydown', onGlobalKeydown)
    // 托盘菜单等外壳里的跳转
    stopDesktopNavigate = onDesktopNavigate((path) => router.push(path))
  })
  onUnmounted(() => {
    window.removeEventListener('keydown', onGlobalKeydown)
    stopDesktopNavigate()
  })

  return {
    route,
    router,
    configStore,
    modeStore,
    cachedViewNames: CACHED_VIEW_NAMES,
    viewKey,
    visibleNavItems,
    activeNavPath,
    isRandomFeedRoute,
    isReaderRoute,
    onNavClick,
    themeMeta,
    cycleTheme,
    focusSearch
  }
}
