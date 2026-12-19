// 返回（浏览器后退 / iPhone 侧滑 / 安卓返回键）时先关掉打开的弹层，没有弹层才离开页面。

// 桌面布局（安卓平板也用）的弹层：下拉菜单、对话框、看图层、随机流大图。它们都按 Esc 关，返回键就当按了一次 Esc。
const FLUENT_OVERLAYS = '.f-pane-scrim, .f-menu-catcher, .f-dialog-smoke, .ui-preview, .rf-viewer'

function isShown(el) {
  if (el.__ulwClosing || /leave-(active|to)/.test(el.className)) return false
  const style = getComputedStyle(el)
  return style.display !== 'none' && style.visibility !== 'hidden' && el.getClientRects().length > 0
}

function closeFluentOverlay() {
  const shown = Array.from(document.querySelectorAll(FLUENT_OVERLAYS)).filter(isShown)
  if (!shown.length) return false
  // 层级高的在上面；一样高的，DOM 里靠后的盖在上面（排序是稳定的）
  const level = (el) => Number(getComputedStyle(el).zIndex) || 0
  const top = shown.sort((a, b) => level(a) - level(b))[shown.length - 1]
  top.__ulwClosing = true
  setTimeout(() => { top.__ulwClosing = false }, 800)
  if (top.classList.contains('f-menu-catcher')) {
    // 菜单的遮挡层：点一下就关
    top.dispatchEvent(new PointerEvent('pointerdown', { bubbles: true }))
    return true
  }
  const target = top.querySelector('.f-dialog, .ui-modal') || top
  target.dispatchEvent(new KeyboardEvent('keydown', { key: 'Escape', code: 'Escape', bubbles: true }))
  return true
}

/** 关掉最上面的弹层，返回 true 表示这次返回已经处理。 */
export function closeTopOverlay() {
  // iPhone 的播放器页内全屏
  const exitFullscreen = document.querySelector('.vp[popover] [title^="退出全屏"]')
  if (exitFullscreen) {
    exitFullscreen.click()
    return true
  }
  if (closeFluentOverlay()) return true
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
  // 确认框默认点遮罩不关，按「取消」处理；只有一个按钮的提示框按「知道了」处理
  const dialog = top.nextElementSibling?.matches?.('.van-dialog') ? top.nextElementSibling : null
  const button = dialog?.querySelector('.van-dialog__cancel') || dialog?.querySelector('.van-dialog__confirm')
  ;(button || top).click()
  return true
}

let userPopAt = -Infinity
let programmatic = false
let ignorePop = false

// 必须比 vue-router 的 popstate 监听更早注册（本模块在 createWebHistory 之前加载）
if (typeof window !== 'undefined') {
  window.addEventListener('popstate', () => {
    if (ignorePop || programmatic) {
      ignorePop = false
      programmatic = false
      return
    }
    userPopAt = performance.now()
  }, true)
}

export function setupOverlayBack(router) {
  // 页面代码里自己调用的返回照常执行，只拦用户按的返回
  for (const name of ['back', 'forward', 'go']) {
    const original = router[name].bind(router)
    router[name] = (...args) => {
      programmatic = true
      setTimeout(() => { programmatic = false }, 500)
      return original(...args)
    }
  }
  router.beforeEach(() => {
    const fromUser = performance.now() - userPopAt < 100
    userPopAt = -Infinity
    if (!fromUser || !closeTopOverlay()) return true
    // 取消导航后 vue-router 会再走一次 history.go() 还原地址，那次不算用户操作
    ignorePop = true
    setTimeout(() => { ignorePop = false }, 500)
    return false
  })
}
