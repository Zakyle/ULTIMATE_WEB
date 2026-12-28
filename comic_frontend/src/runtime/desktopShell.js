// 运行在 Ultimate 桌面端（pywebview 窗口）里时，和外壳通信：标题栏主题、手机访问、
// 本机文件（外部播放器、在资源管理器中显示、选文件夹、拖入文件夹）、磁力链接交给本机下载工具。
// 普通浏览器里 window.pywebview 不存在，所有函数都是空操作 / 返回 null。
import { ref } from 'vue'
import { resolveApiBaseUrl } from '@/runtime/endpoint'

let pendingTheme = ''
let capabilitiesPromise = null

// pywebview 的接口在页面加载后才注入；组件里用这个 ref 决定是否显示桌面端专属按钮
export const desktopReady = ref(typeof window !== 'undefined' && Boolean(window.pywebview?.api))
export const desktopCaps = ref(null)

function desktopApi() {
  if (typeof window === 'undefined') return null
  return window.pywebview?.api || null
}

function call(name, ...args) {
  const api = desktopApi()
  if (!api || typeof api[name] !== 'function') return null
  try {
    return Promise.resolve(api[name](...args)).catch(() => null)
  } catch (_) {
    return null
  }
}

export function isDesktopShell() {
  return typeof window !== 'undefined' && Boolean(window.pywebview)
}

// 网页主题变化时同步标题栏颜色（sepia 等浅色主题按浅色处理）
export function notifyDesktopTheme(theme) {
  pendingTheme = theme === 'dark' ? 'dark' : 'light'
  call('set_theme', pendingTheme)
}

export function openDesktopMobileAccess() {
  return call('open_mobile_access')
}

export function loadDesktopCapabilities(force = false) {
  if (!desktopApi()) return Promise.resolve(null)
  if (!capabilitiesPromise || force) {
    capabilitiesPromise = (call('capabilities') || Promise.resolve(null)).then((caps) => {
      desktopCaps.value = caps || null
      return desktopCaps.value
    })
  }
  return capabilitiesPromise
}

// ---------- 本机文件

/** 向后端查本地文件真实路径（需要桌面端口令；服务不是桌面端启动的就没有）。 */
async function resolveLocalPath(type, id, episode = 0) {
  const caps = await loadDesktopCapabilities()
  if (!caps?.local_files || !caps.token) {
    throw new Error('需要由桌面端启动服务才能访问本机文件（当前服务不是桌面端启动的）')
  }
  const query = new URLSearchParams({ type, id: String(id), episode: String(episode || 0) })
  const resp = await fetch(`${resolveApiBaseUrl()}/v1/desktop/local-path?${query}`, {
    credentials: 'include',
    headers: { 'X-Ultimate-Desktop-Token': caps.token }
  })
  const body = await resp.json().catch(() => null)
  if (!resp.ok || !body?.data?.path) throw new Error(body?.msg || '没有找到本地文件')
  return body.data.path
}

/** action: play（外部播放器播放）/ reveal（在资源管理器中显示）。返回 { ok, message }。 */
export async function openLocalItem(type, id, { episode = 0, action = 'reveal' } = {}) {
  try {
    const path = await resolveLocalPath(type, id, episode)
    const result = await call('open_local', path, action)
    return result || { ok: false, message: '桌面端未响应' }
  } catch (error) {
    return { ok: false, message: error?.message || String(error) }
  }
}

/** RTX 超分 / HDR 的开关在 NVIDIA App 和 Windows 显示设置里。返回 { ok, message }。 */
export function openNvidiaApp() {
  return call('open_nvidia_app')
}

/** NVIDIA App 里的视频超分开着没有；不知道返回 null。 */
export async function readRtxSuperResolution() {
  return (await call('rtx_super_resolution')) ?? null
}

export function openWindowsDisplaySettings() {
  return call('open_display_settings')
}

export async function chooseExternalPlayer() {
  const name = await call('choose_external_player')
  await loadDesktopCapabilities(true)
  return name || ''
}

export async function resetExternalPlayer() {
  await call('reset_external_player')
  await loadDesktopCapabilities(true)
}

/** 系统的「选择文件夹」对话框；取消返回空串。 */
export async function pickDesktopFolder() {
  return (await call('pick_folder')) || ''
}

/** 从资源管理器拖进窗口的文件 / 文件夹路径。返回取消订阅函数。 */
export function onDesktopDrop(callback) {
  if (typeof window === 'undefined') return () => {}
  const handler = (event) => {
    const paths = Array.isArray(event?.detail) ? event.detail.filter(Boolean) : []
    if (paths.length) callback(paths)
  }
  window.addEventListener('ulw-desktop-drop', handler)
  return () => window.removeEventListener('ulw-desktop-drop', handler)
}

/** 磁力链接交给系统关联的下载工具（qBittorrent、迅雷等）。 */
export async function openDesktopMagnet(uri) {
  return (await call('open_magnet', uri)) || { ok: false, message: '桌面端未响应' }
}

// ---------- 服务设置（端口、局域网、HTTPS、数据目录）

export function loadServiceSettings() {
  return call('service_settings_state') || Promise.resolve(null)
}

/** 返回 { ok, message }；restart 为 true 时保存后桌面端会重启服务（页面随之重新加载）。 */
export async function saveServiceSettings(form, restart = false) {
  return (await call('service_settings_save', form, restart)) || { ok: false, message: '桌面端未响应' }
}

/** kind: folder / file；取消返回空串。 */
export async function pickServiceSettingsPath(kind, current = '') {
  return (await call('service_settings_pick', kind, current)) || ''
}

export function openDesktopConfigFolder() {
  return call('open_config_folder')
}

export function openDesktopLogs() {
  return call('open_logs')
}

/** 托盘菜单等外壳入口要求网页跳到某个站内页面。返回取消订阅函数。 */
export function onDesktopNavigate(callback) {
  if (typeof window === 'undefined') return () => {}
  const handler = (event) => {
    const path = typeof event?.detail === 'string' ? event.detail : ''
    if (path.startsWith('/')) callback(path)
  }
  window.addEventListener('ulw-desktop-navigate', handler)
  return () => window.removeEventListener('ulw-desktop-navigate', handler)
}

/** 在单独的置顶小窗里打开站内页面（目前只有 /mini-player）。 */
export function openDesktopMiniPlayer(path, title = '') {
  return call('open_mini_player', path, title || '')
}

/** 锁屏时收起小窗；force 为假（自动锁的）时正在放的不打断 */
export function lockDesktopMiniPlayer(force) {
  return call('lock_mini_player', Boolean(force))
}

export function unlockDesktopMiniPlayer() {
  return call('unlock_mini_player')
}

// 网页全屏（视频播放器、阅读器）在 pywebview 里只会铺满窗口内容区，标题栏和任务栏还在；
// 进入 / 退出时通知桌面端把窗口本身也切成全屏。小窗里的全屏只作用于小窗。
function syncDesktopFullscreen() {
  const mini = window.location.pathname.startsWith('/mini-player')
  call('set_fullscreen', Boolean(document.fullscreenElement), mini)
}

if (typeof window !== 'undefined') {
  document.addEventListener('fullscreenchange', syncDesktopFullscreen)
  window.addEventListener('pywebviewready', () => {
    desktopReady.value = true
    // 补发一次当前主题
    if (pendingTheme) call('set_theme', pendingTheme)
    loadDesktopCapabilities()
  })
  if (desktopReady.value) loadDesktopCapabilities()
}

// ---------- 自绘标题栏：窗口按钮和最大化状态

/** command: minimize / toggle_maximize / close */
export function desktopWindowCommand(command) {
  return call('window_command', command)
}

/** 窗口材质：acrylic / mica / none（只在 Windows 11 的桌面窗口里有效） */
export function desktopSetBackdrop(kind) {
  return call('set_backdrop', kind) || Promise.resolve(null)
}

export function loadDesktopWindowState() {
  return call('window_state') || Promise.resolve(null)
}

/** 外壳在最大化 / 还原时派发 ultimate:window 事件；返回取消监听的函数 */
export function onDesktopWindowState(handler) {
  if (typeof window === 'undefined') return () => {}
  const listener = (event) => handler(event.detail || {})
  window.addEventListener('ultimate:window', listener)
  return () => window.removeEventListener('ultimate:window', listener)
}
