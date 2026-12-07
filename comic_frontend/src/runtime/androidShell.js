// 运行在「Ultimate 安卓版」（连接电脑的 WebView 外壳）里时和外壳通信：
// 状态栏颜色跟随主题、播放视频时保持亮屏、返回键先关弹层、blob 下载交给系统保存、切换电脑。
// 普通浏览器里 window.UltimateAndroid 不存在，所有函数都是空操作。

const bridge = typeof window !== 'undefined' ? window.UltimateAndroid || null : null

export const isAndroidShell = Boolean(bridge)

let lastTheme = 'light'

function rgbToHex(value) {
  const match = String(value || '').match(/rgba?\(\s*(\d+)[,\s]+(\d+)[,\s]+(\d+)(?:[,\s/]+([\d.]+))?/)
  if (!match) return ''
  if (match[4] !== undefined && Number(match[4]) === 0) return ''
  return '#' + match.slice(1, 4).map((n) => Number(n).toString(16).padStart(2, '0')).join('')
}

/** 状态栏 / 导航栏区域的颜色取页面背景色。 */
function syncTheme() {
  if (!bridge) return
  const color = rgbToHex(getComputedStyle(document.body).backgroundColor)
    || rgbToHex(getComputedStyle(document.documentElement).backgroundColor)
  try {
    bridge.setTheme(lastTheme, color)
  } catch (_) {
    // 外壳版本不支持时忽略
  }
}

export function notifyAndroidTheme(theme) {
  if (!bridge) return
  lastTheme = theme === 'dark' ? 'dark' : 'light'
  // data-theme 切换后等样式生效再取色
  requestAnimationFrame(() => requestAnimationFrame(syncTheme))
}

export function openAndroidConnect() {
  bridge?.openConnect?.()
}

export function androidShellInfo() {
  try {
    return JSON.parse(bridge?.info?.() || '{}')
  } catch (_) {
    return {}
  }
}

// ---------- 播放器：亮度 / 系统音量 / 屏幕方向 / 画中画（外壳版本太旧时返回 null，播放器退回网页实现）

function callNative(name, ...args) {
  if (!bridge || typeof bridge[name] !== 'function') return null
  try {
    return bridge[name](...args)
  } catch (_) {
    return null
  }
}

export const androidPlayer = {
  available: Boolean(bridge && typeof bridge.setBrightness === 'function'),
  getBrightness: () => callNative('getBrightness'),
  setBrightness: (value) => callNative('setBrightness', value),
  getVolume: () => callNative('getVolume'),
  setVolume: (value) => callNative('setVolume', value),
  setOrientation: (mode) => callNative('setOrientation', mode),
  getOrientation: () => callNative('getOrientation'),
  setVideoSize: (w, h) => callNative('setVideoSize', w, h),
  pipSupported: () => Boolean(callNative('pipSupported')),
  enterPip: () => callNative('enterPip'),
  getRxBytes: () => callNative('getRxBytes')
}

/** 阅读器：保持亮屏 / 音量键翻页 */
export const androidKeepScreenOn = (on) => callNative('keepScreenOn', Boolean(on))
export const androidSetVolumeKeys = (on) => callNative('setVolumeKeys', Boolean(on))

function blobToBase64(blob) {
  return new Promise((resolve, reject) => {
    const reader = new FileReader()
    reader.onload = () => resolve(String(reader.result).split(',')[1] || '')
    reader.onerror = () => reject(reader.error)
    reader.readAsDataURL(blob)
  })
}

async function saveBlobUrl(url, filename) {
  try {
    const blob = await fetch(url).then((resp) => resp.blob())
    bridge.saveFile(filename || 'download', blob.type || 'application/octet-stream', await blobToBase64(blob))
  } catch (error) {
    console.warn('[androidShell] save failed', error)
  }
}

/** 有打开的弹层（Vant popup / dialog / action sheet 等）就点遮罩关掉它，返回 true 表示返回键已处理。 */
function closeTopOverlay() {
  const overlays = Array.from(document.querySelectorAll('.van-overlay, .reader-panel-mask')).filter((el) => {
    // 正在淡出（已经在关）的不算，连按返回时直接交给下一层
    if (el.__ulwClosing || el.className.includes('leave-active')) return false
    const style = getComputedStyle(el)
    return style.display !== 'none' && style.visibility !== 'hidden' && el.getClientRects().length
  })
  const top = overlays.sort((a, b) => (Number(getComputedStyle(b).zIndex) || 0) - (Number(getComputedStyle(a).zIndex) || 0))[0]
  if (!top) return false
  top.__ulwClosing = true
  setTimeout(() => { top.__ulwClosing = false }, 800)
  top.click()
  return true
}

function initAndroidShell() {
  document.documentElement.classList.add('ulw-android')
  window.__ulwSyncTheme = syncTheme
  window.__ulwBack = () => {
    if (document.fullscreenElement) {
      document.exitFullscreen?.()
      return true
    }
    return closeTopOverlay()
  }

  // <a download href="blob:..."> 在 WebView 里不会触发保存：拦下来读出内容交给外壳。
  // 页面里常在 click() 之后立刻 revokeObjectURL，这里把回收推迟，保证能读到内容。
  const nativeRevoke = URL.revokeObjectURL.bind(URL)
  URL.revokeObjectURL = (url) => setTimeout(() => nativeRevoke(url), 60_000)
  const nativeClick = HTMLAnchorElement.prototype.click
  HTMLAnchorElement.prototype.click = function click() {
    if (this.hasAttribute('download') && /^(blob|data):/.test(this.href)) {
      saveBlobUrl(this.href, this.getAttribute('download'))
      return
    }
    nativeClick.call(this)
  }
  document.addEventListener('click', (event) => {
    const anchor = event.target?.closest?.('a[download]')
    if (anchor && /^(blob|data):/.test(anchor.href)) {
      event.preventDefault()
      saveBlobUrl(anchor.href, anchor.getAttribute('download'))
    }
  }, true)

  // 播放视频时保持亮屏，全部暂停后恢复
  const updateWake = () => {
    const playing = Array.from(document.querySelectorAll('video')).some((v) => !v.paused && !v.ended && v.readyState > 2)
    bridge.keepScreenOn?.(playing)
  }
  for (const type of ['play', 'playing', 'pause', 'ended', 'emptied']) {
    document.addEventListener(type, updateWake, true)
  }
  document.addEventListener('visibilitychange', () => {
    if (!document.hidden) syncTheme()
  })
}

if (bridge && typeof document !== 'undefined') {
  initAndroidShell()
}
