// 运行在「Ultimate 安卓版」（连接电脑的 WebView 外壳）里时和外壳通信：
// 状态栏颜色跟随主题、播放视频时保持亮屏、返回键先关弹层、blob 下载交给系统保存、切换电脑。
// 普通浏览器里 window.UltimateAndroid 不存在，所有函数都是空操作。

import { closeTopOverlay } from './overlayBack'
import { setupAndroidKeyboard } from './androidKeyboard'

const bridge = typeof window !== 'undefined' ? window.UltimateAndroid || null : null

export const isAndroidShell = Boolean(bridge)

let lastTheme = 'light'

function rgbToHex(value) {
  const match = String(value || '').match(/rgba?\(\s*(\d+)[,\s]+(\d+)[,\s]+(\d+)(?:[,\s/]+([\d.]+))?/)
  if (!match) return ''
  if (match[4] !== undefined && Number(match[4]) === 0) return ''
  return '#' + match.slice(1, 4).map((n) => Number(n).toString(16).padStart(2, '0')).join('')
}

/** 铺了壁纸时网页底色是透明的：用标题栏的半透明底色叠在壁纸顶部的颜色上，和标题栏接得上。 */
function wallpaperBarColor() {
  const top = getComputedStyle(document.documentElement).getPropertyValue('--f-wallpaper-top').trim().split(/\s+/).map(Number)
  const bar = document.querySelector('.f-titlebar')
  if (top.length !== 3 || !bar) return ''
  const value = getComputedStyle(bar).backgroundColor
  const parts = value.match(/-?[\d.]+(?:e-?\d+)?/g)?.map(Number) || []
  if (parts.length < 3) return ''
  // color-mix 算出来的是 color(srgb 0.97 0.97 0.97 / 0.7)，数值是 0–1
  const scale = value.startsWith('color(') ? 255 : 1
  const alpha = parts[3] ?? 1
  return '#' + top.map((back, i) => {
    const mixed = Math.round(parts[i] * scale * alpha + back * (1 - alpha))
    return Math.min(255, Math.max(0, mixed)).toString(16).padStart(2, '0')
  }).join('')
}

/** 状态栏 / 导航栏区域的颜色取页面背景色。 */
export function syncTheme() {
  if (!bridge) return
  const color = wallpaperBarColor()
    || rgbToHex(getComputedStyle(document.body).backgroundColor)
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
  setupAndroidKeyboard(bridge)
  // 接口连不上电脑：外壳看要不要换到备用地址（旧版外壳没有这个接口）
  window.addEventListener('ultimate:network-down', () => {
    if (typeof bridge.netDown === 'function') bridge.netDown()
  })
}
