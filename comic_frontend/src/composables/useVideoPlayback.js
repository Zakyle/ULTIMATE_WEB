/**
 * 视频主播放器：播放源分组 → 平台分组 → 剧集 → 画质 → <video>/HLS。
 *
 * 视频详情与推荐视频详情共用，页面只需提供：
 * - media:          当前条目（ref），用于解析播放模型
 * - fetchPlayUrls:  (params) => Promise<response>，取播放地址
 * - canLoad:        () => boolean，可选；返回 false 时提示「视频没有番号信息」
 * - onEpisode:      (index) => void，可选；开始放某一集时调用（只有分集的才调）
 * - logContext:     () => object，可选；播放失败时附加到日志
 */
import { computed, nextTick, onUnmounted, ref } from 'vue'
import { closeToast, showFailToast, showLoadingToast } from '@/composables/vantFeedback'
import { isIosApp } from '@/runtime/iosShell'
import { toBackendUrl } from '@/utils/url'
import {
  buildEpisodeListFromPlayableSources,
  resolvePlayProviderGroups,
  resolveVideoPlaybackModel
} from '@/utils/videoPlaybackModel'
import { createAuthedHls, isM3u8Url, loadHls, resolvePlayableStreamUrl } from '@/utils/videoStream'

const MEDIA_ERROR_LABELS = {
  1: 'MEDIA_ERR_ABORTED',
  2: 'MEDIA_ERR_NETWORK',
  3: 'MEDIA_ERR_DECODE',
  4: 'MEDIA_ERR_SRC_NOT_SUPPORTED'
}

export function sourceKey(source) {
  return String(source?.key || source?.source || source?.name || source?.url || '')
}

export function useVideoPlayback({ media, fetchPlayUrls, canLoad = () => true, onEpisode = () => {}, logContext = () => ({}) }) {
  const showPlayer = ref(false)
  const showQualityPicker = ref(false)
  const videoPlayer = ref(null)
  const playSources = ref([])
  const playerProviderGroups = ref([])
  const loadedPlaybackSourceKey = ref('')
  const currentSource = ref('')
  const currentStreams = ref([])
  const currentQuality = ref(0)
  const activePrimarySourceKey = ref('')
  const activeProviderKey = ref('')
  let hls = null
  // 每次 playStream 递增；异步加载 hls.js 期间若又切换了流，旧的那次直接放弃
  let playToken = 0

  const playbackModel = computed(() => resolveVideoPlaybackModel(media.value))
  const primaryPlayback = computed(() => playbackModel.value.primary || {})

  const primarySourceGroups = computed(() => {
    const groups = Array.isArray(primaryPlayback.value.source_groups) ? primaryPlayback.value.source_groups : []
    return groups.filter((group) => group && group.available)
  })

  const activePrimarySourceGroup = computed(() => {
    const groups = primarySourceGroups.value
    if (!groups.length) {
      return null
    }
    return groups.find((group) => group.key === activePrimarySourceKey.value) || groups[0]
  })

  const activePrimarySourceLabel = computed(() => {
    return String(activePrimarySourceGroup.value?.label || '当前').trim() || '当前'
  })

  const currentProviderGroups = computed(() => playerProviderGroups.value.filter((group) => group))

  const activeProviderGroup = computed(() => {
    const groups = currentProviderGroups.value
    if (!groups.length) {
      return null
    }
    return groups.find((group) => group.key === activeProviderKey.value) || groups[0]
  })

  const detailEpisodeList = computed(() => {
    if (showPlayer.value && loadedPlaybackSourceKey.value === activePrimarySourceKey.value) {
      const providerGroup = activeProviderGroup.value
      if (providerGroup?.selection_mode === 'episodes') {
        return buildEpisodeListFromPlayableSources(providerGroup.sources)
      }
      return []
    }

    const episodes = Array.isArray(activePrimarySourceGroup.value?.episodes) ? activePrimarySourceGroup.value.episodes : []
    return episodes
      .map((episode, index) => {
        const normalizedIndex = Number(episode?.index) || index + 1
        const name = String(episode?.name || `第 ${normalizedIndex} 集`).trim()
        return {
          index: normalizedIndex,
          name: name || `第 ${normalizedIndex} 集`
        }
      })
      .filter((episode) => episode.index > 0)
  })

  const availableSources = computed(() => playSources.value.filter((s) => s.available))

  const qualityOptions = computed(() => {
    return currentStreams.value.map((stream, index) => ({
      name: stream.resolution || '未知画质',
      value: index
    }))
  })

  const currentEpisodeIndex = computed(() => {
    const matchedSource = availableSources.value.find((source) => sourceKey(source) === currentSource.value)
    if (matchedSource) {
      return Number(matchedSource.episode_index) || 0
    }
    const matched = String(currentSource.value || '').match(/_episode_(\d+)$/)
    return matched ? Number(matched[1]) || 0 : 0
  })

  function syncPrimarySourceSelection(detail = media.value) {
    const model = resolveVideoPlaybackModel(detail)
    const groups = Array.isArray(model?.primary?.source_groups) ? model.primary.source_groups : []
    if (!groups.length) {
      activePrimarySourceKey.value = ''
      return
    }

    const defaultSourceKey = String(model?.primary?.default_source_key || groups[0]?.key || '').trim()
    const matchedGroup = groups.find((group) => group.key === activePrimarySourceKey.value)
    const activeGroup = matchedGroup || groups.find((group) => group.key === defaultSourceKey) || groups[0]
    activePrimarySourceKey.value = String(activeGroup?.key || '').trim()
  }

  function findSourceByEpisodeIndex(index, sources = availableSources.value) {
    const normalizedIndex = Number(index) || 0
    if (normalizedIndex <= 0) {
      return null
    }
    return sources.find((source) => {
      return Number(source?.episode_index) === normalizedIndex || String(sourceKey(source)).endsWith(`_episode_${normalizedIndex}`)
    }) || sources[normalizedIndex - 1] || null
  }

  function resolveInitialPlaybackSourceKey() {
    if (activePrimarySourceKey.value) {
      return activePrimarySourceKey.value
    }
    return String(primaryPlayback.value?.default_source_key || primarySourceGroups.value[0]?.key || '').trim()
  }

  async function playEpisode(episode) {
    const episodeIndex = Number(episode?.index) || 1
    const source = playSources.value.length ? findSourceByEpisodeIndex(episodeIndex) : null
    if (!source) {
      await loadPlayUrls({
        playbackSource: resolveInitialPlaybackSourceKey(),
        episodeIndex
      })
      return
    }

    showPlayer.value = true
    await switchSource(source)
  }

  async function loadPlayUrls(options = {}) {
    const playbackSource = String(options.playbackSource || resolveInitialPlaybackSourceKey()).trim()
    if (!canLoad()) {
      showFailToast('暂无可播放的正片')
      return
    }

    // 取播放地址的同时预热 hls.js，拿到 m3u8 时无需再等分包下载
    void loadHls()

    if (!options.silentLoading) {
      showLoadingToast({
        message: playbackSource === 'remote' ? '加载远程播放源…' : '加载播放链接…',
        forbidClick: true
      })
    }

    try {
      const params = {}
      if (playbackSource) {
        params.playback_source = playbackSource
      }
      if (playbackSource === 'remote' && options.providerKey) {
        params.remote_provider = options.providerKey
      }
      const response = await fetchPlayUrls(params)
      if (!options.silentLoading) {
        closeToast()
      }

      if (response.code === 200 && response.data) {
        const { providerGroups, defaultProviderKey } = resolvePlayProviderGroups(response.data)
        if (!providerGroups.length) {
          playSources.value = []
          playerProviderGroups.value = []
          activeProviderKey.value = ''
          showFailToast('暂无可用播放平台')
          return
        }

        playerProviderGroups.value = providerGroups
        loadedPlaybackSourceKey.value = playbackSource || resolveInitialPlaybackSourceKey()
        activePrimarySourceKey.value = loadedPlaybackSourceKey.value
        activeProviderKey.value = String(options.providerKey || defaultProviderKey || providerGroups[0]?.key || '').trim()

        showPlayer.value = true
        const providerGroup = providerGroups.find((group) => group.key === activeProviderKey.value) || providerGroups[0]
        await switchProviderGroup(providerGroup, {
          // 没指定就接着正在放的那集，再不然是上次看的那集（以电脑上最新的为准）
          episodeIndex: Number(options.episodeIndex) || currentEpisodeIndex.value
            || Number(response.data.current_unit) || Number(media.value?.current_unit) || 0,
          force: true
        })
      } else {
        showFailToast(response.msg || '加载失败')
      }
    } catch (error) {
      if (!options.silentLoading) {
        closeToast()
      }
      // 后端给了原因（如「还没有可播放的正片」）就直接显示，别吞成笼统的失败
      const serverMsg = String(error?.response?.data?.msg || '').trim()
      const plainMsg = error?.response ? '' : String(error?.message || '').trim()
      const reason = serverMsg || (plainMsg && plainMsg !== 'Network Error' ? plainMsg : '')
      showFailToast(reason || '加载播放链接失败')
      console.error(error)
      throw error
    }
  }

  async function switchProviderGroup(group, options = {}) {
    const normalizedGroup = group && typeof group === 'object' ? group : null
    if (!normalizedGroup) {
      return
    }

    const providerSources = Array.isArray(normalizedGroup.available_sources)
      ? normalizedGroup.available_sources
      : []
    if (!providerSources.length) {
      showFailToast(normalizedGroup.error || '当前平台暂不可用')
      return
    }

    activeProviderKey.value = String(normalizedGroup.key || '').trim()
    playSources.value = providerSources

    const preferredEpisodeIndex = Number(options.episodeIndex) || currentEpisodeIndex.value || 0
    const selectedSource = normalizedGroup.selection_mode === 'episodes'
      ? (findSourceByEpisodeIndex(preferredEpisodeIndex, providerSources) || providerSources[0])
      : providerSources[0]

    if (!selectedSource) {
      showFailToast('当前平台暂无可播放内容')
      return
    }

    showPlayer.value = true
    await switchSource(selectedSource)
  }

  async function switchSource(source) {
    currentSource.value = sourceKey(source)
    if (detailEpisodeList.value.length > 1 && currentEpisodeIndex.value > 0) onEpisode(currentEpisodeIndex.value)
    currentStreams.value = Array.isArray(source.streams) && source.streams.length
      ? source.streams
      : (source.url ? [{ url: source.url, resolution: source.currentResolution || '原始', type: source.type || 'direct' }] : [])

    if (currentStreams.value.length > 0) {
      // 默认选择最高画质，等 DOM 更新出 <video> 后再播放
      currentQuality.value = 0
      await nextTick()
      await playStream(currentStreams.value[0])
    }
  }

  async function switchPrimarySourceGroup(group) {
    const sourceKeyValue = String(group?.key || '').trim()
    if (!sourceKeyValue) {
      return
    }

    const preferredEpisodeIndex = currentEpisodeIndex.value || Number(group?.default_episode_index || 1) || 1
    activePrimarySourceKey.value = sourceKeyValue

    if (!showPlayer.value) {
      return
    }

    await loadPlayUrls({
      playbackSource: sourceKeyValue,
      episodeIndex: preferredEpisodeIndex
    })
  }

  async function changeQuality(index) {
    const stream = currentStreams.value[index]
    if (stream) {
      currentQuality.value = index
      await playStream(stream)
    }
  }

  function onQualitySelect(action) {
    showQualityPicker.value = false
    changeQuality(action.value)
  }

  function destroyHls() {
    if (hls) {
      hls.destroy()
      hls = null
    }
  }

  async function playStream(stream) {
    const el = videoPlayer.value
    if (!el) {
      console.error('视频元素未找到')
      return
    }

    const url = resolvePlayableStreamUrl(stream)
    if (!url) {
      showFailToast('播放地址不可用')
      console.warn('播放地址不可用', stream)
      return
    }

    // <video> 的 src 不经过 axios，相对地址要换成后端绝对地址（打包 App 的 WebView 源不同）
    const absoluteUrl = toBackendUrl(url) || url
    const token = ++playToken

    destroyHls()
    el.src = ''
    el.load()

    // iOS App 的原生播放器自己会放 m3u8
    if (isIosApp || !isM3u8Url(absoluteUrl)) {
      el.src = absoluteUrl
      el.play().catch((e) => console.warn('播放启动失败:', e))
      return
    }

    const Hls = await loadHls()
    if (token !== playToken || videoPlayer.value !== el) {
      return
    }

    if (Hls.isSupported()) {
      const instance = createAuthedHls(Hls)
      hls = instance
      instance.loadSource(absoluteUrl)
      instance.attachMedia(el)
      instance.on(Hls.Events.MANIFEST_PARSED, () => {
        el.play().catch((e) => console.log('自动播放被阻止:', e))
      })
      instance.on(Hls.Events.ERROR, (event, data) => {
        console.error('HLS 错误:', event, data)
        if (data.fatal) {
          showFailToast('当前平台播放失败，请手动切换播放平台或清晰度')
        }
      })
    } else if (el.canPlayType('application/vnd.apple.mpegurl')) {
      el.src = absoluteUrl
      el.play().catch((e) => console.warn('播放启动失败:', e))
    } else {
      showFailToast('当前浏览器不支持播放此格式')
    }
  }

  function handlePlayerElementError(event) {
    const mediaError = event?.target?.error
    const mediaErrorCode = mediaError?.code
    const mediaErrorMessage = mediaError?.message || ''
    const errorLabel = MEDIA_ERROR_LABELS[mediaErrorCode] || `UNKNOWN(${mediaErrorCode})`
    const videoSrc = event?.target?.src || event?.target?.currentSrc || ''

    console.error('主播放器加载失败', {
      ...logContext(),
      activeSource: activePrimarySourceKey.value,
      providerKey: activeProviderKey.value,
      currentSource: currentSource.value,
      mediaErrorCode,
      mediaErrorMessage,
      errorLabel,
      videoSrc: videoSrc.substring(0, 120)
    })

    const msgParts = ['当前平台播放失败']
    if (errorLabel) msgParts.push(`[${errorLabel}]`)
    if (mediaErrorMessage) msgParts.push(mediaErrorMessage)
    showFailToast(msgParts.join(' '))
  }

  onUnmounted(() => {
    playToken += 1
    destroyHls()
  })

  return {
    showPlayer,
    showQualityPicker,
    videoPlayer,
    playSources,
    loadedPlaybackSourceKey,
    currentSource,
    currentStreams,
    currentQuality,
    activePrimarySourceKey,
    activeProviderKey,
    primarySourceGroups,
    activePrimarySourceLabel,
    currentProviderGroups,
    detailEpisodeList,
    qualityOptions,
    currentEpisodeIndex,
    syncPrimarySourceSelection,
    playEpisode,
    loadPlayUrls,
    switchProviderGroup,
    switchPrimarySourceGroup,
    changeQuality,
    onQualitySelect,
    handlePlayerElementError
  }
}
