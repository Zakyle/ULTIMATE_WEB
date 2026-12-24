import { setupOverlayBack } from '@/runtime/overlayBack'
import { trackPageHistory } from '@/runtime/pageHistory'
import { isFolderMove, pageReady } from '@/runtime/pageReady'
import { setupIosPages } from '@/runtime/iosPages'
import { nativeHome, nativeTabs, setupIosNative } from '@/runtime/iosNative'
import { setupAndroidNative } from '@/runtime/androidNative'
import { createRouter, createWebHistory } from 'vue-router'
import { setupFallbackBack } from '@/runtime/fallbackBack'
import { showFailToast } from '@/composables/vantFeedback'
import { setDocumentTitle } from '@/runtime/browser'
import AppLayout from '@/layouts/AppLayout.vue'
import { useModeStore } from '@/stores/mode'
import { useAuthStore } from '@/stores/auth'
import { desktopView } from '@/desktop/desktopView'
import { desktopUi } from '@/desktop/desktopUi'

function desktopLocalImportRedirect(to, mode) {
  if (!desktopUi.value) return true
  const modeStore = useModeStore()
  if (modeStore.currentMode !== mode) modeStore.setMode(mode)
  return { name: 'ImportCenter', query: { ...to.query, tab: 'local' }, replace: true }
}

// iOS App 里预览库、随机流、订阅是原生的，网页这几页换成空页面，不再取数据
const nativeTab = (loader) => (nativeTabs ? () => import('@/views/NativeBlank.vue') : loader)

const homePath = () => (desktopUi.value || nativeHome ? '/home' : '/library')

const routes = [
  {
    path: '/login',
    name: 'Login',
    component: () => import('@/views/Login.vue'),
    meta: { title: '登录', requiresAuth: false }
  },
  {
    // 桌面端置顶小窗：不带侧边栏 / 顶栏的纯播放器
    path: '/mini-player',
    name: 'MiniPlayer',
    component: () => import('@/views/MiniPlayer.vue'),
    meta: { title: '小窗播放' }
  },
  {
    path: '/',
    component: AppLayout,
    // 桌面版和 iOS App 先到首页，手机版没有首页，直接进本地库
    redirect: () => homePath(),
    children: [
      {
        path: 'home',
        name: 'Home',
        component: nativeHome
          ? () => import('@/views/NativeBlank.vue')
          : desktopView('Home', () => import('@/views/library/Library.vue'), () => import('@/desktop/pages/HomeDesktop.vue')),
        meta: { title: '首页' }
      },
      {
        path: 'library',
        name: 'Library',
        component: () => import('@/views/library/Library.vue'),
        meta: { title: '本地库' }
      },
      {
        path: 'preview',
        name: 'Preview',
        component: nativeTab(() => import('@/views/preview/Preview.vue')),
        meta: { title: '预览库' }
      },
      {
        path: 'random-feed',
        name: 'RandomFeed',
        component: nativeTabs
          ? () => import('@/views/NativeBlank.vue')
          : desktopView('RandomFeed', () => import('@/views/RandomFeed.vue'), () => import('@/desktop/pages/RandomFeedDesktop.vue')),
        meta: { title: '随机流' }
      },
      {
        path: 'teledrive-import',
        name: 'TeleDriveImport',
        component: () => import('@/views/TeleDriveImport.vue'),
        meta: { title: 'TeleDrive' }
      },
      {
        path: 'subscribe',
        name: 'Subscribe',
        component: nativeTabs
          ? () => import('@/views/NativeBlank.vue')
          : desktopView('SubscriptionList', () => import('@/views/subscribe/SubscriptionList.vue'), () => import('@/desktop/pages/SubscriptionListDesktop.vue')),
        meta: { title: '订阅' }
      },
      {
        path: 'mine',
        name: 'Mine',
        component: desktopView('Mine', () => import('@/views/Mine.vue'), () => import('@/desktop/pages/MineDesktop.vue')),
        meta: { title: '管理' }
      },
      // 管理二级页面 —— 保持在主布局内，保持侧边栏 / tabbar
      {
        path: 'tags',
        name: 'TagManage',
        component: desktopView('TagManage', () => import('@/views/TagManage.vue'), () => import('@/desktop/pages/TagManageDesktop.vue')),
        meta: { title: '标签管理' }
      },
      {
        path: 'video-tags',
        name: 'VideoTagManage',
        component: desktopView('VideoTagManage', () => import('@/views/VideoTagManage.vue'), () => import('@/desktop/pages/TagManageDesktop.vue')),
        meta: { title: '视频标签管理' }
      },
      {
        path: 'tag/:id',
        name: 'TagDetail',
        component: desktopView('TagDetail', () => import('@/views/TagDetail.vue'), () => import('@/desktop/pages/TagDetailDesktop.vue')),
        meta: { title: '标签详情' }
      },
      {
        path: 'video-tag/:id',
        name: 'VideoTagDetail',
        component: desktopView('VideoTagDetail', () => import('@/views/VideoTagDetail.vue'), () => import('@/desktop/pages/TagDetailDesktop.vue')),
        meta: { title: '视频标签详情' }
      },
      {
        path: 'lists',
        name: 'ListManage',
        component: desktopView('ListManage', () => import('@/views/ListManage.vue'), () => import('@/desktop/pages/ListManageDesktop.vue')),
        meta: { title: '清单管理' }
      },
      {
        path: 'history',
        name: 'ReadingHistory',
        component: desktopView('ReadingHistory', () => import('@/views/ReadingHistory.vue'), () => import('@/desktop/pages/ReadingHistoryDesktop.vue')),
        meta: { title: '浏览历史' }
      },
      {
        path: 'list/:id',
        name: 'ListDetail',
        component: desktopView('ListDetail', () => import('@/views/ListDetail.vue'), () => import('@/desktop/pages/ListDetailDesktop.vue')),
        meta: { title: '清单详情' }
      },
      {
        path: 'config',
        name: 'SystemConfig',
        component: desktopView('SystemConfig', () => import('@/views/SystemConfig.vue'), () => import('@/desktop/pages/SystemConfigDesktop.vue')),
        meta: { title: '系统设置' }
      },
      {
        path: 'config/third-party',
        name: 'ThirdPartyConfig',
        component: desktopView('ThirdPartyConfig', () => import('@/views/ThirdPartyConfig.vue'), () => import('@/desktop/pages/ThirdPartyConfigDesktop.vue')),
        meta: { title: '第三方平台配置', requiresNormalSpace: true }
      },
      {
        path: 'config/third-party/:pluginKey',
        name: 'ThirdPartyPluginConfig',
        component: desktopView('ThirdPartyPluginConfig', () => import('@/views/ThirdPartyPluginConfig.vue'), () => import('@/desktop/pages/ThirdPartyPluginConfigDesktop.vue')),
        meta: { title: '插件配置', requiresNormalSpace: true }
      },
      {
        path: 'trash',
        name: 'Trash',
        component: desktopView('Trash', () => import('@/views/Trash.vue'), () => import('@/desktop/pages/TrashDesktop.vue')),
        meta: { title: '回收站' }
      },
      {
        path: 'import-tasks',
        name: 'ImportTasks',
        component: desktopView('ImportTasks', () => import('@/views/ImportTasks.vue'), () => import('@/desktop/pages/ImportTasksDesktop.vue')),
        meta: { title: '任务中心' }
      },
      {
        path: 'import',
        name: 'ImportCenter',
        component: desktopView('ImportCenter', () => import('@/views/ImportCenter.vue'), () => import('@/desktop/pages/ImportCenterDesktop.vue')),
        meta: { title: '导入' }
      },
      {
        path: 'download-tasks',
        name: 'DownloadTasks',
        // 下载任务已并入任务中心，旧入口/深链统一跳过去
        redirect: { name: 'ImportTasks' },
        meta: { title: '任务中心', requiresNormalSpace: true }
      },
      {
        path: 'comic-local-import',
        name: 'ComicLocalImport',
        component: () => import('@/views/ComicLocalImport.vue'),
        // 桌面版本地导入在「导入」页的选项卡里，独立页面（手机版布局）不再单独打开
        beforeEnter: (to) => desktopLocalImportRedirect(to, 'comic'),
        meta: { title: '一次性导入漫画' }
      },
      {
        path: 'video-local-import',
        name: 'VideoLocalImport',
        component: () => import('@/views/VideoLocalImport.vue'),
        beforeEnter: (to) => desktopLocalImportRedirect(to, 'video'),
        meta: { title: '一次性导入视频' }
      },
      {
        path: 'local-sync',
        name: 'LocalLibrarySync',
        // 文件夹同步已并入「导入」页的选项卡，旧入口/深链统一跳过去
        redirect: { name: 'ImportCenter', query: { tab: 'sync' } },
        meta: { title: '导入' }
      },
      {
        path: 'service-settings',
        name: 'ServiceSettings',
        component: () => import('@/views/ServiceSettings.vue'),
        meta: { title: '服务设置' }
      },
      {
        path: 'storage',
        name: 'StorageManage',
        component: desktopView('StorageManage', () => import('@/views/StorageManage.vue'), () => import('@/desktop/pages/StorageManageDesktop.vue')),
        meta: { title: '存储管理' }
      },
      {
        path: 'organize',
        name: 'OrganizePage',
        component: desktopView('OrganizePage', () => import('@/views/OrganizePage.vue'), () => import('@/desktop/pages/OrganizePageDesktop.vue')),
        meta: { title: '数据库整理' }
      },
      {
        path: 'backup',
        name: 'BackupPage',
        component: desktopView('BackupPage', () => import('@/views/BackupPage.vue'), () => import('@/desktop/pages/BackupPageDesktop.vue')),
        meta: { title: '备份与恢复' }
      },
      {
        path: 'search',
        name: 'GlobalSearch',
        component: () => import('@/views/search/GlobalSearch.vue'),
        meta: { title: '全网搜索' }
      },
      // 详情 / 阅读器 —— 保持在主布局内
      {
        path: 'comic/:id',
        name: 'ComicDetail',
        component: () => import('@/views/ComicDetail.vue'),
        meta: { title: '漫画详情' }
      },
      {
        path: 'video/:id',
        name: 'VideoDetail',
        component: () => import('@/views/VideoDetail.vue'),
        meta: { title: '视频详情' }
      },
      {
        path: 'reader/:id',
        name: 'ComicReader',
        component: () => import('@/views/ComicReader.vue'),
        meta: { title: '漫画阅读' }
      },
      {
        path: 'recommendation/:id',
        name: 'RecommendationDetail',
        component: () => import('@/views/RecommendationDetail.vue'),
        meta: { title: '预览漫画详情' }
      },
      {
        path: 'recommendation-reader/:id',
        name: 'RecommendationReader',
        component: () => import('@/views/RecommendationReader.vue'),
        meta: { title: '漫画阅读' }
      },
      {
        path: 'video-recommendation/:id',
        name: 'VideoRecommendationDetail',
        component: () => import('@/views/VideoRecommendationDetail.vue'),
        meta: { title: '预览视频详情' }
      },
      {
        path: 'creator/:name',
        name: 'CreatorDetail',
        component: desktopView('CreatorDetail', () => import('@/views/subscribe/CreatorDetail.vue'), () => import('@/desktop/pages/CreatorDetailDesktop.vue')),
        meta: { title: '创作者详情' }
      },
      {
        path: 'video-tag-search',
        name: 'VideoTagSearch',
        component: () => import('@/views/search/VideoTagSearch.vue'),
        meta: { title: '平台标签搜索' }
      }
    ]
  }
]

// 在几个主页面之间来回切时，各自停在原来滚到的位置（漫画 / 视频分开记）
const KEEP_SCROLL = new Set(['Library', 'Preview', 'Subscribe', 'Mine'])
const keptScroll = new Map()

function keptScrollKey(route) {
  return KEEP_SCROLL.has(route.name) ? `${useModeStore().currentMode}:${route.fullPath}` : ''
}

const router = createRouter({
  history: createWebHistory(),
  routes,
  // 切页时滚动位置原本没人管，浏览器会把旧位置夹到新页面高度内，安卓上就是
  // 「切换时上下跳一下」。统一处理：后退/前进恢复原位置，其余一律回顶部。
  scrollBehavior(to, from, savedPosition) {
    // 进出文件夹：等新内容换上再滚，旧内容先别动
    if (isFolderMove(to, from) && (savedPosition || !window.history.state?.replaced)) {
      return pageReady().then(() => savedPosition || { top: 0, left: 0 })
    }
    if (savedPosition) {
      return savedPosition
    }
    // 只换了查询参数或换了播放列表里的下一个，人还在这一页，不动
    if (to.name === from.name && window.history.state?.replaced) return false
    const kept = keptScroll.get(keptScrollKey(to))
    if (kept) return { top: kept, left: 0 }
    if (to.hash) {
      return { el: to.hash, behavior: 'smooth' }
    }
    return { top: 0, left: 0 }
  }
})

setupOverlayBack(router)
trackPageHistory(router)

// 路由守卫：更新页面标题 + 认证检查
let authChecked = false

router.beforeEach(async (to, from, next) => {

  const authStore = useAuthStore()

  // 首次进入时检查认证状态
  if (!authChecked) {
    try {
      await authStore.checkStatus()
      authChecked = true
    } catch (e) {
      // 未确认认证状态前禁止进入业务页，避免启动慢时绕过登录。
      authChecked = true
      // 就绪门等待超时后只保留这一条明确提示，替代启动期连续的连接失败弹窗。
      showFailToast('后端服务暂不可用，请稍后重试')
    }
  }

  if (authStore.authStatusError) {
    if (to.name !== 'Login') {
      next({
        name: 'Login',
        query: { redirect: to.fullPath }
      })
    } else {
      next()
    }
    return
  }

  // 未启用认证 → 直接通过
  if (!authStore.enabled) {
    next()
    return
  }

  // 登录页：如果已经登录过（无论成功失败），跳转到首页
  if (to.name === 'Login') {
    if (authStore.hasAttemptedLogin) {
      next('/library')
      return
    }
    next()
    return
  }

  // 其他页面：如果还没登录过，跳转到登录页
  if (!authStore.hasAttemptedLogin) {
    next({
      name: 'Login',
      query: { redirect: to.fullPath }
    })
    return
  }

  if (to.meta.requiresNormalSpace && authStore.enabled && authStore.mode !== 'normal') {
    next('/library')
    return
  }

  // 已经登录过（无论成功失败）→ 允许访问
  // 成功 → normal 模式，失败 → private 模式（隐私保护）
  next()
})

router.beforeResolve((to, from) => {
  const key = keptScrollKey(from)
  if (key && to.path !== from.path) keptScroll.set(key, window.scrollY || 0)
})

setupFallbackBack(router, homePath)
setupIosPages(router)
setupIosNative(router)
setupAndroidNative(router)

// 标题在导航真正完成后再更新，避免导航失败时标题与页面不一致
router.afterEach((to, from, failure) => {
  if (!failure && to.meta.title) {
    setDocumentTitle(`${to.meta.title} - Ultimate`)
  }
})

// 升级后旧页面引用的分块已被删除：动态 import 失败时整页刷新一次到目标地址
const CHUNK_RELOAD_KEY = 'ULTIMATE_CHUNK_RELOAD_AT'
const CHUNK_ERROR_PATTERN = /Failed to fetch dynamically imported module|Importing a module script failed|error loading dynamically imported module|Loading chunk .* failed|Unable to preload CSS/i

router.onError((error, to) => {
  if (!CHUNK_ERROR_PATTERN.test(String(error?.message || ''))) return
  try {
    const lastReload = Number(window.sessionStorage.getItem(CHUNK_RELOAD_KEY) || 0)
    if (Date.now() - lastReload < 10000) return
    window.sessionStorage.setItem(CHUNK_RELOAD_KEY, String(Date.now()))
  } catch (_) {
    // sessionStorage 不可用时仍然尝试刷新一次
  }
  window.location.assign(to?.fullPath || window.location.href)
})

export default router
