import { createApp } from 'vue'
import App from './App.vue'
import router from './router'
import { createPinia } from 'pinia'
import piniaPluginPersistedstate from 'pinia-plugin-persistedstate'
import { useConfigStore } from '@/stores'
// Vant 组件由 unplugin-vue-components 按需注册（见 vite.config.js），这里只保留懒加载指令
import { Lazyload } from 'vant'
// 样式整体引入，放在 style.css 之前，保持原有的覆盖顺序
import 'vant/lib/index.css'
import './style.css'
// 桌面版（Fluent）令牌和强调色：只在 html.ui-desktop 下生效
import './desktop/fluent.css'
import './desktop/library.css'
import './desktop/dialog-forms.css'
import './desktop/import.css'
import './desktop/detail.css'
import './desktop/search.css'
import './desktop/touch.css'
import './desktop/accent'
import './desktop/backdrop'
import { vTip } from './desktop/ui/overlays'
import { installTouchPress } from './desktop/touchPress'
import { vCoverCrop } from '@/utils/coverCrop'
import '@/runtime/androidShell'
import { appLock, whenUnlocked } from '@/runtime/appLock'
import AppLock from '@/components/AppLock.vue'
import { setupAndroidUpdate } from '@/runtime/androidUpdate'
import { setupIosFeel } from '@/runtime/iosFeel'
import { setupHomeScreen } from '@/runtime/homeScreen'

const ARCHIVE_INTENT_SESSION_KEY = 'ultimate_android_open_archive_path'

function normalizeIncomingArchivePath(raw) {
  const text = String(raw || '').trim()
  return text || ''
}

function routeToLocalImportWithArchivePath(rawPath) {
  const sourcePath = normalizeIncomingArchivePath(rawPath)
  if (!sourcePath || typeof window === 'undefined') return

  try {
    window.sessionStorage.setItem(ARCHIVE_INTENT_SESSION_KEY, sourcePath)
  } catch (_error) {
    // ignore storage errors
  }

  const query = {
    source_path: sourcePath,
    source_mode: 'path',
    _intent_ts: String(Date.now())
  }
  const current = router.currentRoute.value
  if (current?.path === '/comic-local-import') {
    void router.replace({
      path: '/comic-local-import',
      query: {
        ...(current.query || {}),
        ...query
      }
    }).catch(() => {})
    return
  }
  void router.push({ path: '/comic-local-import', query }).catch(() => {})
}

if (typeof window !== 'undefined') {
  window.addEventListener('ultimateArchiveOpen', (event) => {
    const archivePath = normalizeIncomingArchivePath(event?.detail?.path)
    if (!archivePath) return
    routeToLocalImportWithArchivePath(archivePath)
  })

  try {
    const bootPath = normalizeIncomingArchivePath(window.sessionStorage.getItem(ARCHIVE_INTENT_SESSION_KEY))
    if (bootPath) {
      routeToLocalImportWithArchivePath(bootPath)
    }
  } catch (_error) {
    // ignore storage errors
  }
}

const pinia = createPinia()
pinia.use(piniaPluginPersistedstate)

const app = createApp(App)
setupHomeScreen(router)
setupIosFeel()
installTouchPress()
app.use(pinia)
const configStore = useConfigStore(pinia)
configStore.applyAppTheme()
app.use(Lazyload)
// 封面显示区域（详情页「调整封面显示区域」里框选的部分）
app.directive('cover-crop', vCoverCrop)
app.directive('tip', vTip)
// 锁屏单独挂在最外层，盖住弹层和对话框；没解锁前主界面不加载
if (appLock.available && !appLock.native) {
  const lockRoot = document.createElement('div')
  lockRoot.className = 'app-lock-root'
  document.body.appendChild(lockRoot)
  createApp(AppLock).mount(lockRoot)
}
whenUnlocked(() => {
  app.use(router)
  app.mount('#app')
  setupAndroidUpdate()
})

// 启动时不访问 GitHub 检查更新；安卓 App 只向自己连接的电脑查询配套的安装包（androidUpdate.js）。
