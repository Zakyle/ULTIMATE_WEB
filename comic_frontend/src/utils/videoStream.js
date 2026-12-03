/**
 * 视频播放地址处理与 HLS 挂载。
 *
 * 视频详情 / 推荐视频详情共用；hls.js 体积较大（~500KB），
 * 只在真的遇到 m3u8 时按需加载。
 */
import { toBackendUrl } from '@/utils/url'

let hlsModulePromise = null

export function loadHls() {
  if (!hlsModulePromise) {
    hlsModulePromise = import('hls.js').then((mod) => mod.default || mod)
  }
  return hlsModulePromise
}

function getAuthToken() {
  return typeof window !== 'undefined' ? window.__ULTIMATE_NORMAL_AUTH_TOKEN : ''
}

/** 创建带登录凭据的 HLS 实例（请求需要带上 cookie 与普通模式 token）。 */
export function createAuthedHls(Hls) {
  return new Hls({
    debug: false,
    enableWorker: true,
    xhrSetup: (xhr) => {
      xhr.withCredentials = true
      const token = getAuthToken()
      if (token) xhr.setRequestHeader('X-Ultimate-Normal-Token', token)
    },
    fetchSetup: (context, initParams) => {
      const token = getAuthToken()
      return {
        ...(initParams || {}),
        credentials: 'include',
        headers: {
          ...((initParams || {}).headers || {}),
          ...(token ? { 'X-Ultimate-Normal-Token': token } : {})
        }
      }
    }
  })
}

export function isM3u8Url(url) {
  if (!url || typeof url !== 'string') {
    return false
  }
  return /\.m3u8(?:$|[?#])/i.test(url) || url.toLowerCase().includes('m3u8')
}

export function normalizePlayableUrl(rawUrl) {
  const url = String(rawUrl || '').trim()
  if (!url || url.startsWith('blob:')) {
    return ''
  }

  if (url.startsWith('//')) {
    return `https:${url}`
  }

  if (/^https?:\/\//i.test(url)) {
    return url
  }

  if (url.startsWith('/proxy2?') || url.startsWith('/proxy/')) {
    return `/api/v1/video${url}`
  }

  if (url.startsWith('/v1/')) {
    return `/api${url}`
  }

  if (url.startsWith('/api/')) {
    return url
  }

  if (url.startsWith('/')) {
    return url
  }

  if (/^[^\\/:?#]+\.[^\\/:?#]+\/.+/.test(url)) {
    return `/api/v1/video/proxy2?url=${encodeURIComponent(`https://${url}`)}`
  }

  return ''
}

export function resolvePlayableStreamUrl(stream) {
  if (!stream || typeof stream !== 'object') {
    return ''
  }

  let url = String(stream.url || '').trim()
  const proxyUrl = String(stream.proxy_url || '').trim()
  if (proxyUrl) {
    url = proxyUrl.startsWith('/proxy2') || proxyUrl.startsWith('/proxy/')
      ? `/v1/video${proxyUrl}`
      : proxyUrl
  }
  return normalizePlayableUrl(url)
}

export function isLikelyPreviewMediaUrl(url) {
  if (!url || typeof url !== 'string') {
    return false
  }

  const lower = url.toLowerCase()
  if (
    lower.startsWith('/api/v1/video/proxy2') ||
    lower.startsWith('/v1/video/proxy2') ||
    lower.startsWith('/proxy2?') ||
    lower.startsWith('/proxy/')
  ) {
    return true
  }

  return /\.(mp4|m3u8|webm|mov|m4v)(?:$|[?#])/i.test(lower)
}

export function resolvePreviewVideoUrl(rawUrl) {
  if (!rawUrl || typeof rawUrl !== 'string') {
    return ''
  }

  let url = rawUrl.trim()
  if (!url || url.startsWith('blob:')) {
    return ''
  }

  if (url.startsWith('//')) {
    url = `https:${url}`
  }

  if (url.startsWith('/api/v1/video/proxy2')) {
    return url
  }

  if (url.startsWith('/v1/video/proxy2')) {
    return `/api${url}`
  }

  if (url.startsWith('/proxy2?') || url.startsWith('/proxy/')) {
    return `/api/v1/video${url}`
  }

  if (/^https?:\/\//i.test(url)) {
    if (!isLikelyPreviewMediaUrl(url)) {
      return ''
    }
    return `/api/v1/video/proxy2?url=${encodeURIComponent(url)}`
  }

  if (url.startsWith('/')) {
    if (!isLikelyPreviewMediaUrl(url)) {
      return ''
    }
    return toBackendUrl(url)
  }

  if (!isLikelyPreviewMediaUrl(url)) {
    return ''
  }

  return `/api/v1/video/proxy2?url=${encodeURIComponent(`https://${url}`)}`
}

export function isLocalPreviewAssetPath(path) {
  if (!path || typeof path !== 'string') {
    return false
  }
  return path.startsWith('/media/')
}
