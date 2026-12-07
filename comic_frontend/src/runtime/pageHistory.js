// 给每一条浏览记录一个编号：后退 / 前进拿回原来的编号，新打开的页面得到新编号。
import { ref } from 'vue'

const ids = new Map()
const current = ref(0)
let counter = 0
let lastPosition = -1
let poppedAt = -Infinity

function currentPosition() {
  return Number(window.history.state?.position) || 0
}

// 必须比 vue-router 的 popstate 监听更早注册（本模块在 createWebHistory 之前加载）
if (typeof window !== 'undefined') {
  window.addEventListener('popstate', () => { poppedAt = performance.now() }, true)
}

export function getHistoryEntryId() {
  return current.value
}

export function trackPageHistory(router) {
  let popping = false
  router.beforeEach(() => {
    popping = performance.now() - poppedAt < 100
    poppedAt = -Infinity
  })
  // 排在 history 更新之后、页面渲染之前
  router.afterEach((to, from, failure) => {
    if (failure) return
    const position = currentPosition()
    const opened = !popping && position !== lastPosition
    if (opened || !ids.has(position)) ids.set(position, ++counter)
    lastPosition = position
    current.value = ids.get(position)
  })
}
