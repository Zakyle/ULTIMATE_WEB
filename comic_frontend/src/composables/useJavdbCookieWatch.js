import { onBeforeUnmount, onMounted } from 'vue'
import { useRouter } from 'vue-router'
import { showConfirmDialog } from 'vant'
import request from '@/api/request'

/**
 * JavDB 登录 Cookie 失效提醒。
 *
 * 插件在请求被跳到登录页时会把当前会话记为失效（只在后端内存里，见 javdb_ultimate_provider）。
 * 这里读插件的本地状态接口（不会访问 JavDB），发现失效就弹窗提醒去更新 Cookie。
 * 检查时机：进入页面、每分钟一次、窗口重新获得焦点、以及任何接口报出 JavDB Cookie 相关错误时。
 * 同一个 Cookie 在一个标签页里只提醒一次；点「不再提醒」后直到换了新 Cookie 才会再提醒。
 */

export const JAVDB_COOKIE_CHECK_EVENT = 'ultimate:javdb-cookie-check'

const CHECK_INTERVAL_MS = 60 * 1000
const MUTE_STORAGE_KEY = 'ultimate.javdb.cookie-expired.muted'
const SESSION_SHOWN_KEY = 'ultimate.javdb.cookie-expired.shown'
const PLUGIN_CONFIG_KEY = 'javdb'

let dialogOpen = false
let checking = false

function readStorage(storage, key) {
  try {
    return storage.getItem(key) || ''
  } catch (_) {
    return ''
  }
}

function writeStorage(storage, key, value) {
  try {
    storage.setItem(key, value)
  } catch (_) {
    // 存不下就每次都提醒，不影响功能
  }
}

export function useJavdbCookieWatch() {
  const router = useRouter()
  let timer = null

  async function check() {
    if (checking || dialogOpen) return
    checking = true
    let status = null
    try {
      const res = await request.get('/v1/video/third-party/javdb/health-status', { silentToast: true })
      status = res?.data || null
    } catch (_) {
      // 第三方集成未启用、插件未安装等情况都不提醒
    } finally {
      checking = false
    }
    if (!status?.session_cookie_expired) return

    const fingerprint = String(status.session_fingerprint || 'unknown')
    if (readStorage(localStorage, MUTE_STORAGE_KEY) === fingerprint) return
    if (readStorage(sessionStorage, SESSION_SHOWN_KEY) === fingerprint) return
    writeStorage(sessionStorage, SESSION_SHOWN_KEY, fingerprint)

    dialogOpen = true
    try {
      await showConfirmDialog({
        title: 'JavDB 登录 Cookie 已失效',
        message:
          '带着当前 Cookie 访问 JavDB 会被跳到登录页。普通影片已自动改为不登录查询，' +
          '但无码、FC2 等需要登录的影片查不到。\n\n' +
          '请在浏览器登录 javdb.com，按 F12 →「应用 / Application」→ Cookies，' +
          '复制 _jdb_session 的值，填到 JavDB 插件配置的「登录 Cookie」里。',
        messageAlign: 'left',
        confirmButtonText: '去更新 Cookie',
        cancelButtonText: '不再提醒'
        // 不开 closeOnClickOverlay：Vant 点遮罩关闭时不会结束这个 Promise，提醒会卡住再也不弹
      })
      router.push({ name: 'ThirdPartyPluginConfig', params: { pluginKey: PLUGIN_CONFIG_KEY } })
    } catch (action) {
      // 点「不再提醒」：这个 Cookie 以后都不提醒（换了新 Cookie 才会再提醒）
      if (action === 'cancel') writeStorage(localStorage, MUTE_STORAGE_KEY, fingerprint)
    } finally {
      dialogOpen = false
    }
  }

  function onFocus() {
    check()
  }

  onMounted(() => {
    check()
    timer = window.setInterval(check, CHECK_INTERVAL_MS)
    window.addEventListener('focus', onFocus)
    window.addEventListener(JAVDB_COOKIE_CHECK_EVENT, check)
  })

  onBeforeUnmount(() => {
    window.clearInterval(timer)
    window.removeEventListener('focus', onFocus)
    window.removeEventListener(JAVDB_COOKIE_CHECK_EVENT, check)
  })

  return { check }
}
