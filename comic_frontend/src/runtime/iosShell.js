// 运行在 iOS App（ios_app/，连接电脑的 WKWebView 外壳）里时和外壳通信：
// 视频交给原生播放器、底部导航换成系统的 Liquid Glass、主题跟随、切换电脑。
// 切页动画和手势见 iosPages.js、iosFeel.js。
// 其他环境里 isIosApp 为 false，所有函数都是空操作。

const handler = typeof window !== 'undefined' ? window.webkit?.messageHandlers?.ultimate || null : null

export const isIosApp = Boolean(handler)

/** App 支持的功能；旧版 App 没有这个列表 */
export const iosFeatures = new Set((isIosApp && window.__ulwFeatures) || [])

const listeners = new Set()

if (isIosApp) {
  document.documentElement.classList.add('ulw-app')
  // App 那边通过 window.__ulwApp.emit 通知网页
  window.__ulwApp = { emit: (type, data) => listeners.forEach((fn) => fn(type, data || {})) }
  // 接口连不上电脑：App 看要不要换到备用地址（App 那边自己会限频）
  window.addEventListener('ultimate:network-down', () => iosPost('net.down'))
}

export function iosPost(type, data = {}) {
  // 转一遍 JSON，去掉 Vue 的响应式代理（消息只能传普通对象）
  handler?.postMessage(JSON.parse(JSON.stringify({ ...data, type })))
}

/** 发消息并等 App 处理完。 */
export async function iosCall(type, data = {}) {
  const target = typeof window !== 'undefined' ? window.webkit?.messageHandlers?.ultimateCall : null
  return target ? target.postMessage({ ...data, type }) : undefined
}

/** 监听 App 的通知：fn(type, data)，返回取消监听的函数。 */
export function onIosEvent(fn) {
  listeners.add(fn)
  return () => listeners.delete(fn)
}

/** followSystem：主题跟随系统时不指定深浅，否则系统换了深浅色网页收不到。 */
export function notifyIosTheme(theme, followSystem) {
  if (!isIosApp) return
  // data-theme 切换后等样式生效再取色
  requestAnimationFrame(() => requestAnimationFrame(() => {
    const parts = getComputedStyle(document.body).backgroundColor.match(/[\d.]+/g)?.map(Number) || []
    // 开着 App 的壁纸时底色是透明的，不报，不然 App 会当成黑色
    const color = parts.length === 4 && parts[3] === 0 ? null : parts.slice(0, 3)
    const brand = getComputedStyle(document.documentElement).getPropertyValue('--brand-rgb').match(/[\d.]+/g)?.map(Number)
    iosPost('theme', {
      dark: followSystem ? null : theme === 'dark',
      color: color?.length === 3 ? color : null,
      brand: brand?.length === 3 ? brand : null
    })
  }))
}
