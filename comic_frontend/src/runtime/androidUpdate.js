// 平板 / 手机 App 的更新提醒：电脑程序目录里放着配套的安装包，版本比 App 新就提示。
// 新版外壳自己下载并调起系统安装（installUpdate）；旧版外壳没有这个接口，退回普通下载，到「下载」里点开安装。
import { computed, reactive } from 'vue'
import request from '@/api/request'
import { closeToast, showConfirmDialog, showFailToast, showLoadingToast, showToast } from '@/composables/vantFeedback'
import { androidShellInfo, isAndroidShell } from './androidShell'
import { onHostEvent } from './nativeHost'

const DISMISS_KEY = 'ulw.apkUpdate.dismissed'
const DOWNLOAD_PATH = '/api/v1/android-app/download'
const RECHECK_MS = 6 * 3600 * 1000

export const androidUpdate = reactive({
  current: isAndroidShell ? String(androidShellInfo().version || '') : '',
  latest: '',
  size: 0,
  downloading: false
})

/** a 比 b 新 */
export function isNewerVersion(a, b) {
  const left = String(a || '').split('.').map((n) => parseInt(n, 10) || 0)
  const right = String(b || '').split('.').map((n) => parseInt(n, 10) || 0)
  for (let i = 0; i < Math.max(left.length, right.length); i++) {
    const diff = (left[i] || 0) - (right[i] || 0)
    if (diff) return diff > 0
  }
  return false
}

export const androidUpdateReady = computed(() =>
  Boolean(androidUpdate.current && androidUpdate.latest) && isNewerVersion(androidUpdate.latest, androidUpdate.current))

const sizeText = () => (androidUpdate.size > 0 ? `，约 ${Math.round(androidUpdate.size / 1024 / 1024)} MB` : '')

let lastCheckAt = 0

async function checkLatest() {
  lastCheckAt = Date.now()
  const res = await request.get('/v1/android-app/latest', { silentToast: true })
  const data = res?.data || {}
  androidUpdate.latest = data.available ? String(data.version || '') : ''
  androidUpdate.size = Number(data.size) || 0
}

export function installAndroidUpdate() {
  if (androidUpdate.downloading) return
  const bridge = window.UltimateAndroid
  if (typeof bridge?.installUpdate !== 'function') {
    // 旧外壳：链接交给它的下载功能，存到「下载/Ultimate」
    const link = document.createElement('a')
    link.href = DOWNLOAD_PATH
    link.click()
    return
  }
  androidUpdate.downloading = true
  showLoadingToast('正在下载更新…')
  bridge.installUpdate(DOWNLOAD_PATH)
}

async function ask() {
  const canInstall = typeof window.UltimateAndroid?.installUpdate === 'function'
  try {
    await showConfirmDialog({
      title: `App 有新版本 ${androidUpdate.latest}`,
      message: `现在是 ${androidUpdate.current}${sizeText()}，从电脑直接下载。`
        + (canInstall ? '下载完会弹出系统的安装界面，设置和进度都会保留。' : '下载完请打开「下载/Ultimate」里的安装包，设置和进度都会保留。'),
      confirmButtonText: '更新',
      cancelButtonText: '以后再说'
    })
  } catch (_) {
    // 这一版不再主动提示，设置里仍然可以更新
    try { localStorage.setItem(DISMISS_KEY, androidUpdate.latest) } catch (_e) { /* 存不了就下次再问 */ }
    return
  }
  installAndroidUpdate()
}

async function checkAndAsk() {
  try {
    await checkLatest()
  } catch (_) {
    return // 电脑还是旧版本没有这个接口，或者暂时连不上
  }
  let dismissed = ''
  try { dismissed = localStorage.getItem(DISMISS_KEY) || '' } catch (_) { /* 当作没点过 */ }
  if (androidUpdateReady.value && dismissed !== androidUpdate.latest && !androidUpdate.downloading) await ask()
}

/** 设置页的按钮：有新版直接更新，没有就查一次 */
export async function checkAndroidUpdateNow() {
  if (androidUpdateReady.value) {
    installAndroidUpdate()
    return
  }
  try {
    await checkLatest()
  } catch (_) {
    showFailToast('查不到更新')
    return
  }
  if (androidUpdateReady.value) await ask()
  else showToast(androidUpdate.latest ? '已经是最新版' : '电脑上没有安装包')
}

export function setupAndroidUpdate() {
  if (!isAndroidShell) return
  onHostEvent((type, data) => {
    if (type !== 'app.update') return
    if (data.state === 'progress') {
      showLoadingToast(`正在下载更新… ${data.percent}%`)
      return
    }
    androidUpdate.downloading = false
    closeToast()
    if (data.state === 'error') showFailToast(data.message || '更新失败')
  })
  // 等首页先加载完
  setTimeout(checkAndAsk, 4000)
  document.addEventListener('visibilitychange', () => {
    if (!document.hidden && Date.now() - lastCheckAt > RECHECK_MS) void checkAndAsk()
  })
}
