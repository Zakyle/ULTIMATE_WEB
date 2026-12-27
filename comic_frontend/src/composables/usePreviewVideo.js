/**
 * 详情页里的「预览视频」小播放器：多个预览素材之间切换，m3u8 走 HLS。
 *
 * media:   当前条目（ref）
 * loading: 详情是否仍在加载（ref）；加载完成后才挂载视频源
 */
import { computed, nextTick, onUnmounted, ref, watch } from 'vue'
import { showFailToast } from '@/composables/vantFeedback'
import { toBackendUrl } from '@/utils/url'
import { resolveVideoPlaybackModel } from '@/utils/videoPlaybackModel'
import {
  createAuthedHls,
  isLocalPreviewAssetPath,
  isM3u8Url,
  loadHls,
  resolvePreviewVideoUrl
} from '@/utils/videoStream'

/** 预览素材只有远程版本、本地副本还没下载好 */
export function hasPendingPreviewAssetDownload(detail) {
  const model = resolveVideoPlaybackModel(detail)
  const assets = Array.isArray(model?.preview?.assets) ? model.preview.assets : []
  const hasAssetFrom = (origin, extra = () => true) => assets.some((asset) => {
    const url = String(asset?.url || '').trim()
    return Boolean(url) && String(asset?.origin || '').trim().toLowerCase() === origin && extra(url)
  })
  return hasAssetFrom('remote') && !hasAssetFrom('local', isLocalPreviewAssetPath)
}

export function usePreviewVideo({ media, loading }) {
  const previewVideoPlayer = ref(null)
  const activePreviewAssetKey = ref('')
  // 播放失败的本地预览地址（文件被删等），此时才放出远端预览
  const brokenLocalUrl = ref('')
  let previewHls = null
  let mountToken = 0

  const previewAssetList = computed(() => {
    const preview = resolveVideoPlaybackModel(media.value).preview || {}
    const assets = Array.isArray(preview.assets) ? preview.assets : []
    const usable = assets.filter((asset) => String(asset?.url || '').trim())
    // 已有本地预览就不再显示远端预览
    const hasLocal = usable.some((asset) => asset.origin === 'local'
      && isLocalPreviewAssetPath(asset.url)
      && asset.url !== brokenLocalUrl.value)
    return hasLocal ? usable.filter((asset) => asset.origin === 'local') : usable
  })

  const activePreviewAsset = computed(() => {
    const assets = previewAssetList.value
    if (!assets.length) {
      return null
    }
    return assets.find((asset) => asset.key === activePreviewAssetKey.value) || assets[0]
  })

  const previewVideoPlayerUrl = computed(() => resolvePreviewVideoUrl(activePreviewAsset.value?.url || ''))
  const hasPreviewVideo = computed(() => Boolean(previewVideoPlayerUrl.value))

  function syncPreviewAssetSelection(detail = media.value) {
    const model = resolveVideoPlaybackModel(detail)
    const assets = Array.isArray(model?.preview?.assets) ? model.preview.assets : []
    if (!assets.length) {
      activePreviewAssetKey.value = ''
      return
    }

    if (assets.some((asset) => asset.key === activePreviewAssetKey.value)) {
      return
    }

    activePreviewAssetKey.value = String(model?.preview?.default_asset_key || assets[0]?.key || '').trim()
  }

  function selectPreviewAsset(assetKey) {
    const normalizedKey = String(assetKey || '').trim()
    if (normalizedKey && normalizedKey !== activePreviewAssetKey.value) {
      activePreviewAssetKey.value = normalizedKey
    }
  }

  /** 本地预览播不了时改用远端；返回是否已切换 */
  function fallbackToRemote() {
    const current = activePreviewAsset.value
    if (current?.origin !== 'local') return false
    brokenLocalUrl.value = current.url
    const remote = previewAssetList.value.find((asset) => asset.origin === 'remote')
    if (!remote) return false
    activePreviewAssetKey.value = remote.key
    return true
  }

  function handlePreviewVideoError(event) {
    console.warn('预览视频加载失败', {
      url: previewVideoPlayerUrl.value,
      mediaErrorCode: event?.target?.error?.code
    })
    fallbackToRemote()
  }

  function destroyPreviewHls() {
    if (previewHls) {
      previewHls.destroy()
      previewHls = null
    }
  }

  async function mountPreviewVideoSource() {
    const token = ++mountToken
    await nextTick()

    const videoEl = previewVideoPlayer.value
    const src = previewVideoPlayerUrl.value
    if (!videoEl || token !== mountToken) {
      return
    }

    destroyPreviewHls()
    videoEl.pause()
    videoEl.removeAttribute('src')
    videoEl.load()

    if (!src) {
      return
    }

    // 打包 App 的 WebView 里相对地址会解析到 https://localhost，而不是内嵌后端
    const playableSrc = toBackendUrl(src) || src

    if (!isM3u8Url(playableSrc)) {
      videoEl.src = playableSrc
      return
    }

    const Hls = await loadHls()
    if (token !== mountToken || previewVideoPlayer.value !== videoEl) {
      return
    }

    if (Hls.isSupported()) {
      const instance = createAuthedHls(Hls)
      previewHls = instance
      instance.attachMedia(videoEl)
      // 点了播放才开始下，光打开详情页不下视频
      videoEl.addEventListener('play', () => {
        if (previewHls === instance) instance.loadSource(playableSrc)
      }, { once: true })
      instance.on(Hls.Events.ERROR, (event, data) => {
        console.error('预览视频 HLS 错误:', event, data)
        if (data?.fatal) {
          destroyPreviewHls()
          if (!fallbackToRemote()) {
            showFailToast('预览视频播放失败，请稍后重试')
          }
        }
      })
      return
    }

    if (videoEl.canPlayType('application/vnd.apple.mpegurl')) {
      videoEl.src = playableSrc
      return
    }

    showFailToast('当前浏览器不支持 m3u8 预览播放')
  }

  watch(
    [previewVideoPlayerUrl, loading],
    ([, isLoading]) => {
      if (!isLoading) {
        mountPreviewVideoSource()
      }
    },
    { immediate: true, flush: 'post' }
  )

  onUnmounted(() => {
    mountToken += 1
    destroyPreviewHls()
  })

  return {
    previewVideoPlayer,
    activePreviewAssetKey,
    previewAssetList,
    hasPreviewVideo,
    syncPreviewAssetSelection,
    selectPreviewAsset,
    handlePreviewVideoError,
    mountPreviewVideoSource
  }
}
