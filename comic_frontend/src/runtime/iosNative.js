// iOS App 里换成原生界面的部分：视频本地库、视频详情、漫画阅读器（ios_app/Sources/Native/）。
// 网页留在底下：原生详情页点播放时，网页静默打开这个视频（?native=1），沿用这里的字幕、续播、连播，再拉起原生播放器。
import { readPosition, syncPositions } from './playbackPositions'
import { iosFeatures, iosPost, isIosApp, onIosEvent } from './iosShell'
import { readPlayerPrefs, resetPlayerPrefs, writePlayerPrefs } from '@/components/video/player/playerPrefs'

/** 这个版本的 App 有原生页面 */
export const nativeUi = isIosApp && iosFeatures.has('native')
/** 漫画本地库、漫画详情也是原生的 */
export const nativeComics = isIosApp && iosFeatures.has('nativeComic')
/** 「我的」和里面的页面是原生的 */
export const nativeMine = isIosApp && iosFeatures.has('nativeMine')
/** 预览库、随机流、订阅（含作者 / 演员页）也是原生的 */
export const nativeTabs = isIosApp && iosFeatures.has('nativeTabs')
/** 有原生首页：打开 App 先到首页，预览库从首页进，不占底部导航 */
export const nativeHome = isIosApp && iosFeatures.has('nativeHome')

/** 给原生页面放视频用的路由，不算一页 */
export const isNativeRoute = (route) => route?.query?.native === '1'

/**
 * 网址里记着正在放哪一集。系统内存紧张时会收走网页的进程，App 重新打开这个网址，
 * 网页要认得出放的还是同一集，才能接上正在放的，而不是从头打开。
 */
export function keepPlayingInAddress(route, episode) {
  if (!nativeUi || !isNativeRoute(route)) return
  const url = new URL(window.location.href)
  url.searchParams.set('autoplay', '1')
  if (episode > 0) url.searchParams.set('ep', String(episode))
  else url.searchParams.delete('ep')
  if (url.href !== window.location.href) window.history.replaceState(window.history.state, '', url)
}

export function setupIosNative(router) {
  if (!nativeUi) return
  let releasing = false

  router.beforeEach((to, from) => {
    // 打开 App 时的第一页、明确要网页版的、原生页面自己用的，都不拦
    if (!from.matched.length || to.query.web === '1' || isNativeRoute(to)) return
    if (to.name === 'VideoDetail' && !to.query.platform) {
      iosPost('native.video', { id: String(to.params.id) })
      return false
    }
    if (nativeComics && to.name === 'ComicDetail' && !to.query.platform) {
      iosPost('native.comic', { id: String(to.params.id) })
      return false
    }
    if (nativeTabs && to.name === 'RecommendationDetail') {
      iosPost('native.preview', { id: String(to.params.id), content: 'comic' })
      return false
    }
    if (nativeTabs && to.name === 'VideoRecommendationDetail') {
      iosPost('native.preview', { id: String(to.params.id), content: 'video' })
      return false
    }
    if (nativeTabs && to.name === 'CreatorDetail') {
      iosPost('native.creator', { name: String(to.params.name) })
      return false
    }
    if (to.name === 'ComicReader' && to.query.mode !== 'third_party') {
      iosPost('native.reader', { id: String(to.params.id), page: Number(to.query.page) || 0 })
      return false
    }
    // 从放视频用的那页离开：直接换掉它，返回时不会再回到那里
    if (isNativeRoute(from) && !releasing && !to.redirectedFrom) {
      return { path: to.path, query: to.query, hash: to.hash, replace: true }
    }
  })

  router.afterEach((to, _from, failure) => {
    releasing = false
    if (failure) return
    iosPost('route', { path: to.path, name: String(to.name || ''), native: isNativeRoute(to), web: to.query.web === '1' })
  })

  onIosEvent((type, data) => {
    const current = router.currentRoute.value
    if (type === 'native.play') {
      const id = String(data.id || '')
      if (!id) return
      const query = { native: '1', autoplay: '1' }
      if (Number(data.episode) > 0) query.ep = String(data.episode)
      if (isNativeRoute(current) && current.name === 'VideoDetail' && String(current.params.id) === id && String(current.query.ep || '') === String(query.ep || '')) {
        window.dispatchEvent(new CustomEvent('ulw-native-replay'))
        return
      }
      // 预览库的视频在另一个详情页里放
      const name = data.preview ? 'VideoRecommendationDetail' : 'VideoDetail'
      if (isNativeRoute(current) && current.name === name && String(current.params.id) === id && String(current.query.ep || '') === String(query.ep || '')) {
        window.dispatchEvent(new CustomEvent('ulw-native-replay'))
        return
      }
      const target = { name, params: { id }, query }
      if (isNativeRoute(current)) router.replace(target)
      else router.push(target)
    } else if (type === 'native.release') {
      if (!isNativeRoute(current)) return
      releasing = true
      router.back()
    } else if (type === 'native.open') {
      // 原生页面里点「网页版」
      if (isNativeRoute(current)) {
        releasing = true
        router.replace(data.path)
      } else {
        router.push(data.path)
      }
    } else if (String(type).startsWith('native.playerPrefs.')) {
      // 原生系统设置页读写播放器偏好：和网页播放器同一份
      const prefs = type === 'native.playerPrefs.set'
        ? writePlayerPrefs(data.patch || {})
        : type === 'native.playerPrefs.reset' ? resetPlayerPrefs() : readPlayerPrefs()
      iosPost('native.playerPrefs', { prefs })
    } else if (type === 'native.progress') {
      // 原生首页的「继续看」：看到哪里由网页管（playbackPositions.js）
      const keys = Array.isArray(data.keys) ? data.keys : []
      const send = () => {
        const positions = {}
        for (const key of keys) {
          const seconds = readPosition(`video:${key}`)
          if (seconds > 0) positions[key] = seconds
        }
        iosPost('native.progress', { positions })
      }
      // 先给本机的，取到别的设备的再更新
      send()
      syncPositions(keys.map((key) => `video:${key}`)).then(send)
    } else if (type === 'native.wallpaper') {
      document.documentElement.classList.toggle('ios-wallpaper', Boolean(data.on))
    } else if (type === 'native.readerClosed') {
      window.dispatchEvent(new CustomEvent('ulw-reader-closed', { detail: data }))
    }
  })
}
