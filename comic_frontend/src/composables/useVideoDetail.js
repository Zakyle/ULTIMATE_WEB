import { ref, computed, watch, onMounted, onUnmounted } from 'vue'
import { useRouter } from 'vue-router'
import { showToast, showSuccessToast, showFailToast, showConfirmDialog, showImagePreview } from '@/composables/vantFeedback'
import { useListStore, useActorStore, useConfigStore } from '@/stores'
import { historyApi } from '@/api/history'
import { videoApi } from '@/api/video'
import { getCompositeScore, mergeActivityScore } from '@/components/video/videoStats'
import { useSegmentedList } from '@/composables/useSegmentedList'
import { useForeground } from '@/composables/useForeground'
import { applyListMembershipChanges, buildListChangeMessage, getCoverUrl } from '@/utils'

/**
 * 视频详情（本地库 / 预览库）共用的部分：选集、演员订阅、清单与收藏、评分、跳转筛选、观看记录、删除。
 *
 * - media / mediaId       当前视频及其 ID（ref）
 * - store                 videoStore 或 videoRecommendationStore
 * - source                观看记录的来源：local / preview
 * - listSource()          清单、收藏、跳转筛选用的来源
 * - isRecordable()        是否记录观看（第三方站点的详情不记）
 * - storagePrefix         断点续播键的前缀
 * - episodeLabel(ep)      选集面板里一集的名字
 * - canPlay() / unavailableHint() / loadPlayUrls / playEpisode / detailEpisodeList / currentEpisodeIndex
 * - reload() / fetchAllTags()
 */
export function useVideoDetail({
  media,
  mediaId,
  store,
  source,
  listSource = () => source,
  isRecordable = () => true,
  storagePrefix,
  episodeLabel = (ep) => `第${ep.index}集`,
  canPlay,
  unavailableHint,
  loadPlayUrls,
  playEpisode,
  detailEpisodeList,
  currentEpisodeIndex,
  reload,
  fetchAllTags
}) {
  const router = useRouter()
  const listStore = useListStore()
  const actorStore = useActorStore()

  const showListPopup = ref(false)
  const selectedListIds = ref([])
  const subscribingActors = ref([])
  const showAddTag = ref(false)
  const allTags = ref([])
  let assetRefreshTimer = null

  // 上次看到的那一集（还没开始放、而且不是第一集时才有）
  const resumeEpisode = computed(() => {
    const unit = Number(media.value?.current_unit) || 1
    if (currentEpisodeIndex.value || unit < 2 || detailEpisodeList.value.length < 2) return null
    return detailEpisodeList.value.find((episode) => episode.index === unit) || null
  })
  const shownEpisodeIndex = computed(() => currentEpisodeIndex.value || resumeEpisode.value?.index || 0)
  const playText = computed(() => (resumeEpisode.value ? `继续播放 ${episodeLabel(resumeEpisode.value)}` : '点击播放'))

  /** 开始放某一集：记到电脑上，各设备都从这一集接着看 */
  function rememberEpisode(index) {
    const target = media.value
    if (!target?.id || !isRecordable()) return
    target.current_unit = index
    videoApi.updateProgress(target.id, index, source).catch((error) => {
      console.warn('记录看到第几集失败:', error)
    })
  }

  // 回到这一页：别的设备可能看到了后面几集
  useForeground(async () => {
    const target = media.value
    if (!target?.id || !isRecordable() || currentEpisodeIndex.value || detailEpisodeList.value.length < 2) return
    try {
      const response = await (source === 'preview' ? videoApi.getVideoRecommendationDetail(target.id) : videoApi.getDetail(target.id))
      if (!currentEpisodeIndex.value && response?.data?.current_unit) target.current_unit = response.data.current_unit
    } catch (_) {
      // 连不上就保持原样，点播放时还会再问一次
    }
  })

  // 分P / 选集太多时分页（每页几个在系统设置里改），默认停在正在播放（或上次看到）的那一段
  const {
    segments: episodeSegments,
    activeSegment: episodeSegment,
    pagedItems: pagedEpisodeList
  } = useSegmentedList(detailEpisodeList, {
    pageSize: computed(() => useConfigStore().episodePageSize),
    activeIndex: () => detailEpisodeList.value.findIndex(episode => episode.index === shownEpisodeIndex.value)
  })

  // 断点续播的键（视频 + 集数）
  const playerStorageKey = computed(() => `${storagePrefix}:${mediaId.value}:${currentEpisodeIndex.value || 1}`)

  function adjacentEpisode(step) {
    const list = detailEpisodeList.value
    if (list.length < 2) return null
    const index = list.findIndex(episode => episode.index === currentEpisodeIndex.value)
    if (index < 0) return null
    return list[index + step] || null
  }

  // 播放器「选集」面板
  const playerEpisodes = computed(() => detailEpisodeList.value.map((ep) => ({ index: ep.index, name: ep.name || '', label: episodeLabel(ep) })))

  function playAdjacentEpisode(step) {
    const episode = adjacentEpisode(step)
    if (episode) playEpisode(episode)
  }

  function handleCoverPlayClick() {
    if (canPlay()) {
      loadPlayUrls()
      return
    }
    const magnets = document.querySelector('.magnets-section')
    if (magnets) {
      magnets.scrollIntoView({ behavior: 'smooth', block: 'center' })
    } else {
      showToast(unavailableHint())
    }
  }

  const customLists = computed(() => listStore.lists || [])

  const isFavoritedVideo = computed(() => {
    return listStore.isFavoritedVideo(media.value)
  })

  const preferredCoverPath = computed(() => {
    const localPath = String(media.value?.cover_path_local || '').trim()
    const remotePath = String(media.value?.cover_path || '').trim()
    return localPath || remotePath
  })

  const preferredThumbnailImages = computed(() => {
    const local = Array.isArray(media.value?.thumbnail_images_local) ? media.value.thumbnail_images_local : []
    const remote = Array.isArray(media.value?.thumbnail_images) ? media.value.thumbnail_images : []
    if (!local.length) {
      return remote
    }

    const maxLen = Math.max(local.length, remote.length)
    const merged = []
    for (let index = 0; index < maxLen; index += 1) {
      const localUrl = String(local[index] || '').trim()
      const remoteUrl = String(remote[index] || '').trim()
      if (localUrl) {
        merged.push(localUrl)
      } else if (remoteUrl) {
        merged.push(remoteUrl)
      }
    }
    return merged
  })

  function clearAssetRefreshTimer() {
    clearTimeout(assetRefreshTimer)
    assetRefreshTimer = null
  }

  function setAssetRefreshTimer(callback, delay) {
    clearAssetRefreshTimer()
    assetRefreshTimer = setTimeout(callback, delay)
  }

  // 首页综合评分用：每个视频每次进入详情页只记一次「点开」，播放器攒够的观看秒数随时上报
  let lastOpenedActivityId = ''

  const compositeScore = computed(() => (isRecordable() ? getCompositeScore(media.value) : null))

  function recordReadingHistory(detail) {
    const contentId = detail?.id || mediaId.value
    if (!contentId || !isRecordable()) return
    historyApi.recordVisit({
      contentType: 'video',
      contentId,
      source
    }).catch((error) => {
      console.warn('写入视频阅读记录失败:', error)
    })
    recordOpenActivity(contentId)
  }

  function recordOpenActivity(contentId) {
    if (!contentId || lastOpenedActivityId === contentId) return
    lastOpenedActivityId = contentId
    // 原生详情页已经记过一次
    if (new URLSearchParams(window.location.search).get('native') === '1') return
    videoApi.recordActivity({ videoId: contentId, source, opened: true }).then((response) => {
      if (media.value?.id === contentId) mergeActivityScore(media.value, response)
    }).catch((error) => {
      console.warn('记录点开次数失败:', error)
    })
  }

  function recordWatchSeconds(seconds) {
    const contentId = lastOpenedActivityId
    if (!contentId || !(seconds > 0)) return
    videoApi.recordActivity({ videoId: contentId, source, watchSeconds: seconds }).then((response) => {
      if (media.value?.id === contentId) mergeActivityScore(media.value, response)
    }).catch((error) => {
      console.warn('记录观看时长失败:', error)
    })
  }

  function isActorSubscribed(actorName) {
    return actorStore.actors.some(actor => actor.name.toLowerCase() === actorName.toLowerCase())
  }

  function normalizeActorName(actorName) {
    return String(actorName || '').trim().toLocaleLowerCase()
  }

  function getActorRefForName(actorName) {
    const targetName = normalizeActorName(actorName)
    const actorRefs = Array.isArray(media.value?.actor_refs) ? media.value.actor_refs : []
    return actorRefs.find((ref) => {
      const refName = normalizeActorName(ref?.actor_name || ref?.name)
      return refName && refName === targetName
    })
  }

  function buildActorSubscribeOptions(actorName) {
    const actorRef = getActorRefForName(actorName)
    return actorRef ? { actorRefs: [actorRef] } : {}
  }

  async function subscribeActor(actorName) {
    if (subscribingActors.value.includes(actorName)) return

    subscribingActors.value.push(actorName)
    try {
      const result = await actorStore.subscribe(actorName, buildActorSubscribeOptions(actorName))
      if (result.success) {
        showSuccessToast(`订阅 ${actorName} 成功`)
      } else {
        showFailToast(result.message || '订阅失败')
      }
    } catch (error) {
      console.error('订阅演员失败:', error)
      showFailToast('订阅失败')
    } finally {
      const index = subscribingActors.value.indexOf(actorName)
      if (index > -1) {
        subscribingActors.value.splice(index, 1)
      }
    }
  }

  async function toggleFavorite() {
    const result = await listStore.toggleFavoriteVideo(mediaId.value, listSource())
    if (result !== null) {
      const FAVORITES_LIST_ID = 'list_favorites_video'
      if (result) {
        media.value.list_ids = media.value.list_ids || []
        if (!media.value.list_ids.includes(FAVORITES_LIST_ID)) {
          media.value.list_ids.push(FAVORITES_LIST_ID)
        }
      } else {
        media.value.list_ids = (media.value.list_ids || []).filter(id => id !== FAVORITES_LIST_ID)
      }
    }
  }

  function toggleListItem(listId) {
    const index = selectedListIds.value.indexOf(listId)
    if (index > -1) {
      selectedListIds.value.splice(index, 1)
    } else {
      selectedListIds.value.push(listId)
    }
  }

  function openListManager() {
    selectedListIds.value = [...(media.value?.list_ids || [])]
    showListPopup.value = true
  }

  async function addToLists() {
    if (selectedListIds.value.length === 0 && (!media.value.list_ids || media.value.list_ids.length === 0)) {
      showFailToast('请选择清单')
      return
    }

    try {
      const { addCount, removeCount, unchanged } = await applyListMembershipChanges({
        listStore,
        contentType: 'video',
        selectedListIds: selectedListIds.value,
        currentListIds: media.value.list_ids || [],
        itemId: mediaId.value,
        source: listSource()
      })

      if (addCount > 0 || removeCount > 0) {
        showListPopup.value = false
        selectedListIds.value = []
        await reload()
        await listStore.fetchLists('video')

        showSuccessToast(buildListChangeMessage(addCount, removeCount))
      } else if (unchanged) {
        showSuccessToast('清单无变化')
      }
    } catch (error) {
      console.error('addToLists error:', error)
      showFailToast('操作失败')
    }
  }

  async function updateScore(value) {
    const response = await store.updateScore(mediaId.value, value)
    if (response) {
      // 清掉唯一的评分后可能就没有综合评分了，这里要能变回空
      if (media.value) media.value.composite_score = response.data?.composite_score ?? null
      showSuccessToast('评分已更新')
    } else {
      showFailToast('评分失败')
    }
  }

  function goToFiltered(query) {
    router.push({ name: listSource() === 'preview' ? 'Preview' : 'Library', query })
  }

  function goToActor(actorName) {
    goToFiltered({ author: actorName })
  }

  function goToMaker(makerName) {
    const maker = String(makerName || '').trim()
    if (maker) goToFiltered({ maker })
  }

  function goToSeries(seriesName) {
    const series = String(seriesName || '').trim()
    if (series) goToFiltered({ series })
  }

  function filterByTag(tagId) {
    goToFiltered({ tagId })
  }

  function previewImages(index) {
    showImagePreview({
      images: preferredThumbnailImages.value.map(img => getCoverUrl(img)),
      startPosition: index,
      closeable: true,
      closeIcon: 'close'
    })
  }

  async function handleMoveToTrash() {
    try {
      await showConfirmDialog({
        title: '移入回收站',
        message: '确定将此视频移入回收站吗？'
      })

      const success = await store.moveToTrash(mediaId.value)
      if (success) {
        showSuccessToast('已移入回收站')
        router.back()
      } else {
        showFailToast('操作失败')
      }
    } catch (e) {
      // 取消操作
    }
  }

  async function openAddTagPopup() {
    if (allTags.value.length === 0) {
      await fetchAllTags()
    }
    showAddTag.value = true
  }

  function goBack() {
    router.back()
  }

  async function handleDeletePermanently() {
    try {
      await showConfirmDialog({
        title: '永久删除',
        message: '确定永久删除此视频吗？此操作不可恢复！'
      })
    } catch {
      return
    }
    if (await store.deletePermanently(mediaId.value)) {
      showSuccessToast('已永久删除')
      router.back()
    } else {
      showFailToast('删除失败')
    }
  }

  watch(showListPopup, async (val) => {
    if (!val) return
    await listStore.fetchLists('video')
    if (media.value) selectedListIds.value = [...(media.value.list_ids || [])]
  })

  onMounted(() => {
    reload()
  })

  onUnmounted(clearAssetRefreshTimer)

  return {
    showListPopup,
    selectedListIds,
    subscribingActors,
    showAddTag,
    allTags,
    episodeSegments,
    episodeSegment,
    pagedEpisodeList,
    shownEpisodeIndex,
    playText,
    rememberEpisode,
    playerStorageKey,
    playerEpisodes,
    adjacentEpisode,
    playAdjacentEpisode,
    handleCoverPlayClick,
    customLists,
    isFavoritedVideo,
    preferredCoverPath,
    preferredThumbnailImages,
    clearAssetRefreshTimer,
    setAssetRefreshTimer,
    compositeScore,
    recordReadingHistory,
    recordWatchSeconds,
    isActorSubscribed,
    subscribeActor,
    toggleFavorite,
    toggleListItem,
    openListManager,
    addToLists,
    updateScore,
    goToActor,
    goToMaker,
    goToSeries,
    filterByTag,
    previewImages,
    handleMoveToTrash,
    handleDeletePermanently,
    openAddTagPopup,
    goBack
  }
}
