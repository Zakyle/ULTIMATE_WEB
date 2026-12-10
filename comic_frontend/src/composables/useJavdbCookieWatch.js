import { onBeforeUnmount, onMounted } from 'vue'
import { useRouter } from 'vue-router'
import { showConfirmDialog } from '@/composables/vantFeedback'
import request from '@/api/request'

/**
 * 第三方登录 Cookie 失效提醒（JavDB、E-Hentai / ExHentai）。
 *
 * 插件在请求被跳到登录页（JavDB）或拿到空白页（ExHentai）时会把当前会话记为失效（只在后端内存里）。
 * 这里读插件的本地状态接口（不会访问第三方网站），发现失效就弹窗提醒去更新 Cookie。
 * 检查时机：进入页面、每分钟一次、窗口重新获得焦点、以及任何接口报出 Cookie 相关错误时。
 * 同一个 Cookie 在一个标签页里只提醒一次；点「不再提醒」后直到换了新 Cookie 才会再提醒。
 * 插件没装 / 第三方集成关闭时状态接口报错，安静跳过。
 */

export const JAVDB_COOKIE_CHECK_EVENT = 'ultimate:javdb-cookie-check'

const CHECK_INTERVAL_MS = 60 * 1000

const COOKIE_SOURCES = [
  {
    key: 'javdb',
    statusUrl: '/v1/video/third-party/javdb/health-status',
    pluginConfigKey: 'javdb',
    title: 'JavDB 登录 Cookie 已失效',
    message:
      '带着当前 Cookie 访问 JavDB 会被跳到登录页。普通影片已自动改为不登录查询，' +
      '但无码、FC2 等需要登录的影片查不到。\n\n' +
      '请在浏览器登录 javdb.com，按 F12 →「应用 / Application」→ Cookies，' +
      '复制 _jdb_session 的值，填到 JavDB 插件配置的「登录 Cookie」里。'
  },
  {
    key: 'ehentai',
    statusUrl: '/v1/comic/third-party/EH/health-status',
    pluginConfigKey: 'ehentai',
    title: 'ExHentai 登录 Cookie 已失效',
    message:
      '带着当前 Cookie 访问 exhentai.org 只拿到空白页。漫画信息已自动改用 e-hentai.org 匿名查询，' +
      '只在 ExHentai 上的作品会查不到。\n\n' +
      '请在浏览器重新登录 e-hentai.org，按 F12 →「应用 / Application」→ Cookies，' +
      '把 ipb_member_id、ipb_pass_hash、igneous 的值填到 E-Hentai 插件配置的「登录 Cookie」里。'
  }
]

const muteKey = (source) => `ultimate.${source.key}.cookie-expired.muted`
const shownKey = (source) => `ultimate.${source.key}.cookie-expired.shown`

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

async function readExpiredFingerprint(source) {
  try {
    const res = await request.get(source.statusUrl, { silentToast: true })
    const status = res?.data || null
    if (!status?.session_cookie_expired) return ''
    return String(status.session_fingerprint || 'unknown')
  } catch (_) {
    return ''
  }
}

export function useJavdbCookieWatch() {
  const router = useRouter()
  let timer = null

  async function remind(source, fingerprint) {
    writeStorage(sessionStorage, shownKey(source), fingerprint)
    dialogOpen = true
    try {
      await showConfirmDialog({
        title: source.title,
        message: source.message,
        messageAlign: 'left',
        confirmButtonText: '去更新 Cookie',
        cancelButtonText: '不再提醒'
        // 不开 closeOnClickOverlay：Vant 点遮罩关闭时不会结束这个 Promise，提醒会卡住再也不弹
      })
      router.push({ name: 'ThirdPartyPluginConfig', params: { pluginKey: source.pluginConfigKey } })
    } catch (action) {
      // 点「不再提醒」：这个 Cookie 以后都不提醒（换了新 Cookie 才会再提醒）
      if (action === 'cancel') writeStorage(localStorage, muteKey(source), fingerprint)
    } finally {
      dialogOpen = false
    }
  }

  async function check() {
    if (checking || dialogOpen) return
    checking = true
    let pending = null
    try {
      for (const source of COOKIE_SOURCES) {
        const fingerprint = await readExpiredFingerprint(source)
        if (!fingerprint) continue
        if (readStorage(localStorage, muteKey(source)) === fingerprint) continue
        if (readStorage(sessionStorage, shownKey(source)) === fingerprint) continue
        pending = { source, fingerprint }
        break
      }
    } finally {
      checking = false
    }
    // 一次只弹一个；另一个等下次检查
    if (pending) await remind(pending.source, pending.fingerprint)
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
