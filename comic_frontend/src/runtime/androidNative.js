// 安卓外壳的原生漫画查看器：点「开始阅读 / 第 N 页」时不进网页阅读器，交给外壳打开原生的。
// 视频不在这里拦：详情页的网页播放器一开始播放就把视频交给原生播放器（VideoPlayer.vue 的 openNative）。
import { androidNativeReader, nativePost, onHostEvent } from './nativeHost'

export function setupAndroidNative(router) {
  if (!androidNativeReader) return

  router.beforeEach((to, from) => {
    // 打开 App 时的第一页、明确要网页版的（原生打不开时会跳回来）都不拦
    if (!from.matched.length || to.query.web === '1') return
    const page = Number(to.query.page) || 0
    if (to.name === 'ComicReader' && to.query.mode !== 'third_party') {
      nativePost('native.reader', { id: String(to.params.id), page })
      return false
    }
    if (to.name === 'RecommendationReader') {
      nativePost('native.reader', { id: String(to.params.id), page, preview: true })
      return false
    }
  })

  onHostEvent((type, data) => {
    if (type === 'native.readerClosed') {
      // 详情页据此刷新读到第几页
      window.dispatchEvent(new CustomEvent('ulw-reader-closed', { detail: data }))
    } else if (type === 'native.open' && data.path) {
      // 原生查看器打不开（比如压缩包要密码）：改用网页阅读器
      router.push(data.path)
    }
  })
}
