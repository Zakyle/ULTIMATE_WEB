// 原生播放器 / 阅读器的宿主：iOS App（WKWebView 外壳）或安卓外壳（WebView）。
// 两边说同一套消息：网页发 { type: 'player.open' | 'native.reader' | … }，外壳回 window.__ulwApp.emit(type, data)。
// 消息内容见 components/video/VideoPlayer.vue 的 openNative / onNativeEvent，以及 runtime/iosNative.js。
import { iosPost, isIosApp, onIosEvent } from './iosShell'

const android = typeof window !== 'undefined' ? window.UltimateAndroid || null : null

function readAndroidFeatures() {
  try {
    return String(android?.features?.() || '').split(',').map((s) => s.trim()).filter(Boolean)
  } catch (_) {
    return []
  }
}

/** 安卓外壳支持的原生功能；旧版外壳没有 features()，为空 */
export const androidFeatures = new Set(isIosApp ? [] : readAndroidFeatures())
/** 安卓外壳带原生播放器（Media3 / mpv） */
export const androidNativePlayer = androidFeatures.has('player')
/** 安卓外壳带原生漫画查看器 */
export const androidNativeReader = androidFeatures.has('reader')

/** 视频交给原生播放器放 */
export const hasNativePlayer = isIosApp || androidNativePlayer

const listeners = new Set()

if (androidFeatures.size && typeof window !== 'undefined') {
  // 外壳用 evaluateJavascript 调这里通知网页
  window.__ulwApp = { emit: (type, data) => listeners.forEach((fn) => fn(type, data || {})) }
}

/** 发给外壳。转一遍 JSON，去掉 Vue 的响应式代理。 */
export function nativePost(type, data = {}) {
  if (isIosApp) {
    iosPost(type, data)
    return
  }
  if (!androidFeatures.size) return
  try {
    android.post(JSON.stringify({ ...JSON.parse(JSON.stringify(data)), type }))
  } catch (error) {
    console.warn('[nativeHost] post failed', type, error)
  }
}

/** 监听外壳的通知：fn(type, data)，返回取消监听的函数。 */
export function onHostEvent(fn) {
  if (isIosApp) return onIosEvent(fn)
  listeners.add(fn)
  return () => listeners.delete(fn)
}
