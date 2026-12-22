// 当前页前面没有浏览记录时的「返回」。
// App 换到电脑的另一个地址后，网页是直接在原来那一页打开的，前面没有记录，点返回会没反应。
// 这时回到换地址之前的上一页（App 写在 sessionStorage 里），没有就回首页。
import { TAB_ROOTS } from './iosPages'

const KEY = 'ulw.switch.back'

function takeParent() {
  try {
    const path = window.sessionStorage.getItem(KEY) || ''
    window.sessionStorage.removeItem(KEY)
    return /^\/(?!\/)/.test(path) ? path : ''
  } catch (_) {
    return ''
  }
}

export function setupFallbackBack(router, homePath) {
  const goUp = () => {
    const current = router.currentRoute.value
    if (window.history.state?.back || !current.matched.length || TAB_ROOTS.has(String(current.name)) || current.name === 'Login') return false
    const parent = takeParent()
    const target = parent && router.resolve(parent).path !== current.path ? parent : homePath()
    router.replace(target).catch(() => {})
    return true
  }
  const back = router.back.bind(router)
  router.back = () => { if (!goUp()) back() }
  // 安卓的返回键：网页没有上一页时先问这里，返回 true 表示已经处理
  window.__ulwGoUp = goUp
}
