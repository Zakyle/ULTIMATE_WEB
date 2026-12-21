import axios from 'axios'
import { resolveApiBaseUrl } from '@/runtime/endpoint'
import { showFailToast } from '@/composables/vantFeedback'

let _authStore = null
function _getAuthStore() {
  if (!_authStore) {
    try {
      const { useAuthStore } = require('@/stores/auth')
      _authStore = useAuthStore()
    } catch (_) {
      // ignore
    }
  }
  return _authStore
}

const request = axios.create({
  baseURL: resolveApiBaseUrl(),
  timeout: 30000,
  withCredentials: true,
  // 数组参数按 key=a&key=b 发送（Flask getlist 读取的就是这种格式；
  // axios 默认的 key[]=a 会让后端读不到，导致演员/标签等筛选失效）
  paramsSerializer: { indexes: null }
})

request.interceptors.request.use(
  config => {
    // Runtime space switching changes the endpoint after this module loads.
    config.baseURL = resolveApiBaseUrl()

    console.log('[request]', config.method?.toUpperCase(), {
      baseURL: config.baseURL,
      url: config.url
    })

    const authStore = _getAuthStore()
    if (authStore?.mode) {
      config.headers['X-Space-Mode'] = authStore.mode
    }
    const normalAuthToken = authStore?.normalAuthToken
      || (typeof window !== 'undefined' ? window.__ULTIMATE_NORMAL_AUTH_TOKEN : '')
    if (authStore?.mode === 'normal' && normalAuthToken) {
      config.headers['X-Ultimate-Normal-Token'] = normalAuthToken
    }

    return config
  },
  error => Promise.reject(error)
)

// 接口报出 JavDB / E-Hentai Cookie 相关错误时，通知 useJavdbCookieWatch 立刻检查并弹出失效提醒
// （这里不直接 import 那个 composable，避免和 request 循环引用）
function notifyIfJavdbCookieError(message) {
  const text = String(message || '')
  if (typeof window === 'undefined' || !/(JavDB|ExHentai|E-Hentai)/i.test(text) || !/(Cookie|登录)/i.test(text)) return
  window.dispatchEvent(new CustomEvent('ultimate:javdb-cookie-check'))
}

request.interceptors.response.use(
  response => {
    console.log('[response]', response.config.url, response.status)

    if (response.config.responseType === 'blob' || response.config.responseType === 'arraybuffer') {
      return response
    }

    const res = response.data
    if (res.code === 200) {
      return res
    }
    notifyIfJavdbCookieError(res.msg)
    return Promise.reject(new Error(res.msg || '请求失败'))
  },
  error => {
    const status = error.response?.status
    const url = error.config?.url || ''
    const diagnostics = {
      at: new Date().toISOString(),
      method: error.config?.method?.toUpperCase() || '',
      baseURL: error.config?.baseURL || '',
      url,
      status: status ?? null,
      code: error.code || '',
      message: error.message || ''
    }
    console.error('[request error]', diagnostics)
    try {
      window.localStorage.setItem('ULTIMATE_LAST_NETWORK_ERROR', JSON.stringify(diagnostics))
    } catch (_) {
      // Diagnostics must never replace the original request error.
    }

    // 启动期探测（以及调用方显式标记的请求）只记录诊断，不弹提示：
    // 内嵌后端尚未就绪时的连接失败属于预期内的瞬态，由就绪门统一处理。
    const silentToast = Boolean(error.config?.silentToast)
    const canceled = error.code === 'ERR_CANCELED'
    // 根本没连上电脑（不是电脑返回了错误）：告诉 App，有备用地址的话换过去
    if (!canceled && !error.response && typeof window !== 'undefined') {
      window.dispatchEvent(new CustomEvent('ultimate:network-down'))
    }
    if (silentToast || canceled) {
      return Promise.reject(error)
    }

    if (status === 401) {
      console.warn('[request] 401 Unauthorized - 未认证或 session 已过期')
      // 不自动跳转，让页面自己处理
    } else if (status >= 500) {
      showFailToast(`服务器错误 (${status})`)
    } else if (error.message === 'Network Error') {
      showFailToast('网络连接失败，请检查服务是否启动')
    }

    return Promise.reject(error)
  }
)

export default request
