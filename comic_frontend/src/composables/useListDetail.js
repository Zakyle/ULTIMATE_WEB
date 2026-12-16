// 清单详情页的数据和操作（排序、筛选、多选批量处理、下载、移出清单 / 回收站），手机版和桌面版共用。
// notify(message, kind)、confirm({ title, message, confirmButtonText, danger }) → Promise<boolean> 由页面传入。
import { ref, computed, onMounted, watch } from 'vue'
import { onPageReturn, useOwnRoute } from '@/composables/useKeptPage'
import {  useRouter } from 'vue-router'
import { useListStore, useTagStore, useImportTaskStore, useRuntimeStore } from '@/stores'
import { buildCoverUrl } from '@/api/image'
import { comicApi } from '@/api/comic'
import { recommendationApi, videoApi } from '@/api'
import { useClientPagination } from '@/composables/useClientPagination'
import {
  buildBatchTaskActions,
  clearBrowseState,
  extractAuthors,
  extractItemAuthors,
  isReadByProgress,
  isUnreadByProgress,
  loadBrowseState,
  saveBrowseState
} from '@/utils'

export function useListDetail({ notify, confirm }) {
  // 页面逻辑原来直接用 Vant 的提示和确认框，这里换成页面传入的实现，调用方式不变
  const showConfirmDialog = (options) => confirm(options).then((ok) => { if (!ok) throw 'cancel' })
  const toastText = (message) => (message && typeof message === 'object' ? message.message : message)
  const showSuccessToast = (message) => notify(toastText(message), 'success')
  const showFailToast = (message) => notify(toastText(message), 'error')

  const route = useOwnRoute()
  const router = useRouter()
  const listStore = useListStore()
  const tagStore = useTagStore()
  const importTaskStore = useImportTaskStore()
  const runtimeStore = useRuntimeStore()

  const loading = ref(false)
  const listInfo = ref(null)
  const listId = computed(() => route.params.id)
  const activeContentType = computed(() => listInfo.value?.content_type || 'comic')

  const showSortPanel = ref(false)
  const showFilterPanel = ref(false)
  const showBatchTaskSheet = ref(false)
  const currentSortType = ref('')
  const minScore = ref(null)
  const includeTags = ref([])
  const excludeTags = ref([])
  const selectedAuthors = ref([])
  const selectedListIds = ref([])
  const unreadOnly = ref(false)

  const tempMinScore = ref(0)
  const tempIncludeTags = ref([])
  const tempExcludeTags = ref([])
  const tempSelectedAuthors = ref([])
  const tempSelectedListIds = ref([])
  const tempUnreadOnly = ref(false)
  const downloadLoading = ref(false)
  const manageMode = ref(false)
  const selectedItemKeys = ref([])
  const batchRemoveLoading = ref(false)
  const batchTrashLoading = ref(false)
  const moveToLocalLoading = ref(false)

  function getFilterStorageKey() {
    return `list_detail_filters_${listId.value}`
  }

  function saveFilterState() {
    const payload = {
      currentSortType: currentSortType.value,
      minScore: minScore.value,
      includeTags: includeTags.value,
      excludeTags: excludeTags.value,
      selectedAuthors: selectedAuthors.value,
      selectedListIds: selectedListIds.value,
      unreadOnly: unreadOnly.value
    }
    if (currentPage.value > 1) {
      payload.currentPage = currentPage.value
    }
    const hasFilterState = Boolean(payload.currentSortType)
      || (payload.minScore !== null && Number(payload.minScore) > 0)
      || payload.includeTags.length > 0
      || payload.excludeTags.length > 0
      || payload.selectedAuthors.length > 0
      || payload.selectedListIds.length > 0
      || payload.unreadOnly
      || Number(payload.currentPage) > 1

    if (!hasFilterState) {
      clearBrowseState(getFilterStorageKey())
      return
    }
    saveBrowseState(getFilterStorageKey(), payload)
  }

  function restoreFilterState() {
    const parsed = loadBrowseState(getFilterStorageKey(), null)
    if (!parsed) {
      return
    }
    currentSortType.value = parsed.currentSortType || ''
    minScore.value = parsed.minScore ?? null
    includeTags.value = parsed.includeTags || []
    excludeTags.value = parsed.excludeTags || []
    selectedAuthors.value = parsed.selectedAuthors || []
    selectedListIds.value = parsed.selectedListIds || []
    unreadOnly.value = Boolean(parsed.unreadOnly)
    if (Number(parsed.currentPage) >= 1) {
      currentPage.value = Math.max(1, Math.floor(Number(parsed.currentPage)))
    }
    tempMinScore.value = minScore.value || 0
    tempIncludeTags.value = [...includeTags.value]
    tempExcludeTags.value = [...excludeTags.value]
    tempSelectedAuthors.value = [...selectedAuthors.value]
    tempSelectedListIds.value = [...selectedListIds.value]
    tempUnreadOnly.value = unreadOnly.value
  }

  const comics = computed(() => listInfo.value?.comics || [])
  const videos = computed(() => listInfo.value?.videos || [])
  const allTags = computed(() => {
    if (activeContentType.value === 'video') {
      return tagStore.videoTags
    }
    return tagStore.tags
  })
  const currentItems = computed(() => activeContentType.value === 'video' ? videos.value : comics.value)
  const availableAuthors = computed(() => extractAuthors(currentItems.value))
  const availableLists = computed(() => {
    return listStore.lists
      .filter(list => list.content_type === activeContentType.value)
      .map(list => ({
        ...list,
        item_count: list.item_ids?.length || 0
      }))
  })

  function getItemSelectionKey(item) {
    if (!item?.id) {
      return ''
    }
    return `${item.source || 'local'}:${item.id}`
  }

  function normalizeSelectedItemKeys(keys) {
    const validKeys = new Set(currentItems.value.map(getItemSelectionKey))
    return [...new Set((keys || []).filter(key => key && validKeys.has(key)))]
  }

  const selectedItems = computed(() => {
    const keySet = new Set(selectedItemKeys.value)
    return currentItems.value.filter(item => keySet.has(getItemSelectionKey(item)))
  })

  const sortLabel = computed(() => {
    const labels = {
      'create_time': '按添加时间',
      'composite': '按综合评分',
      'score': '按我的评分',
      'read_time': '按阅读时间',
      'read_status': '已读/未读'
    }
    return labels[currentSortType.value] || ''
  })

  const selectedIncludeTags = computed(() => {
    return includeTags.value
      .map(id => allTags.value.find(tag => tag.id === id))
      .filter(Boolean)
  })

  const selectedExcludeTags = computed(() => {
    return excludeTags.value
      .map(id => allTags.value.find(tag => tag.id === id))
      .filter(Boolean)
  })

  const selectedAuthorsDisplay = computed(() => selectedAuthors.value)

  const selectedLists = computed(() => {
    return selectedListIds.value
      .map(id => availableLists.value.find(list => list.id === id))
      .filter(Boolean)
  })

  const hasActiveFilter = computed(() => {
    return currentSortType.value || 
           (minScore.value !== null && minScore.value > 0) || 
           includeTags.value.length > 0 || 
           excludeTags.value.length > 0 ||
           selectedAuthors.value.length > 0 ||
           selectedListIds.value.length > 0 ||
           (activeContentType.value === 'comic' && unreadOnly.value)
  })

  function hasAnySelectedAuthor(item) {
    if (selectedAuthors.value.length === 0) {
      return true
    }
    const itemAuthors = extractItemAuthors(item)
    return selectedAuthors.value.some(author => itemAuthors.includes(author))
  }

  function belongsToSelectedLists(item) {
    if (selectedListIds.value.length === 0) {
      return true
    }
    const listIds = Array.isArray(item?.list_ids) ? item.list_ids : []
    return selectedListIds.value.some(listId => listIds.includes(listId))
  }

  const filteredComics = computed(() => {
    let result = [...comics.value]

    if (minScore.value !== null && minScore.value > 0) {
      result = result.filter(c => {
        const score = c.score ?? 0
        return score >= minScore.value
      })
    }

    if (includeTags.value.length > 0) {
      result = result.filter(c => {
        const comicTags = c.tag_ids || []
        return includeTags.value.every(tagId => comicTags.includes(tagId))
      })
    }

    if (excludeTags.value.length > 0) {
      result = result.filter(c => {
        const comicTags = c.tag_ids || []
        return !excludeTags.value.some(tagId => comicTags.includes(tagId))
      })
    }

    if (unreadOnly.value) {
      result = result.filter(c => isUnreadByProgress(c))
    }

    result = result.filter(c => hasAnySelectedAuthor(c) && belongsToSelectedLists(c))

    if (currentSortType.value) {
      switch (currentSortType.value) {
        case 'create_time':
          result.sort((a, b) => (b.create_time || '').localeCompare(a.create_time || ''))
          break
        case 'composite':
          result.sort((a, b) => (b.composite_score?.score || 0) - (a.composite_score?.score || 0))
          break
        case 'score':
          result.sort((a, b) => (b.score || 0) - (a.score || 0))
          break
        case 'read_time':
          result.sort((a, b) => (b.last_read_time || '').localeCompare(a.last_read_time || ''))
          break
        case 'read_status':
          result.sort((a, b) => {
            const aRead = isReadByProgress(a)
            const bRead = isReadByProgress(b)
            if (aRead !== bRead) return aRead ? 1 : -1
            return (b.score || 0) - (a.score || 0)
          })
          break
      }
    }

    return result
  })

  const filteredVideos = computed(() => {
    let result = [...videos.value]

    if (minScore.value !== null && minScore.value > 0) {
      result = result.filter(v => {
        const score = v.score ?? 0
        return score >= minScore.value
      })
    }

    if (includeTags.value.length > 0) {
      result = result.filter(v => {
        const videoTags = v.tag_ids || []
        return includeTags.value.every(tagId => videoTags.includes(tagId))
      })
    }

    if (excludeTags.value.length > 0) {
      result = result.filter(v => {
        const videoTags = v.tag_ids || []
        return !excludeTags.value.some(tagId => videoTags.includes(tagId))
      })
    }

    result = result.filter(v => hasAnySelectedAuthor(v) && belongsToSelectedLists(v))

    if (currentSortType.value) {
      switch (currentSortType.value) {
        case 'create_time':
          result.sort((a, b) => (b.create_time || '').localeCompare(a.create_time || ''))
          break
        case 'composite':
          result.sort((a, b) => (b.composite_score?.score || 0) - (a.composite_score?.score || 0))
          break
        case 'score':
          result.sort((a, b) => (b.score || 0) - (a.score || 0))
          break
      }
    }

    return result
  })

  const currentFilteredItems = computed(() => activeContentType.value === 'video' ? filteredVideos.value : filteredComics.value)
  const paginationStorageKey = computed(() => `list_detail_${listId.value}_${activeContentType.value}`)
  const {
    pageSize,
    currentPage,
    totalItems,
    pagedItems,
    goFirst
  } = useClientPagination(currentFilteredItems, paginationStorageKey)
  const pagedComics = computed(() => activeContentType.value === 'comic' ? pagedItems.value : [])
  const pagedVideos = computed(() => activeContentType.value === 'video' ? pagedItems.value : [])
  const selectedCount = computed(() => selectedItems.value.length)
  const allCurrentSelected = computed(() => {
    if (currentFilteredItems.value.length === 0) {
      return false
    }
    const keySet = new Set(selectedItemKeys.value)
    return currentFilteredItems.value.every(item => keySet.has(getItemSelectionKey(item)))
  })
  const canMoveToLocal = computed(() => selectedItems.value.some(item => item.source === 'preview'))
  const batchTaskActions = computed(() => {
    return buildBatchTaskActions({
      contentType: activeContentType.value,
      selectedItems: selectedItems.value,
      thirdPartyEnabled: runtimeStore.thirdPartyEnabled,
      supportsVideoThumbnailBatch: runtimeStore.supportsLocalVideoThumbnailBatch,
    }).map((action) => ({
      ...action,
      subname: action.reason || '',
    }))
  })

  function getCoverUrl(coverSource) {
    return buildCoverUrl(coverSource)
  }

  async function loadDetail() {
    loading.value = true
    const result = await listStore.fetchListDetail(listId.value)
    if (result || !listInfo.value) listInfo.value = result
    selectedItemKeys.value = normalizeSelectedItemKeys(selectedItemKeys.value)
    loading.value = false
  }

  function goToComic(comic) {
    if (!comic?.id) return
    if (comic.source === 'preview') {
      router.push(`/recommendation/${comic.id}`)
      return
    }
    router.push(`/comic/${comic.id}`)
  }

  function goToVideo(video) {
    if (!video?.id) return
    if (video.source === 'preview') {
      router.push(`/video-recommendation/${video.id}`)
      return
    }
    router.push(`/video/${video.id}`)
  }

  async function removeComic(comicId, source = 'local') {
    showConfirmDialog({
      title: '移出漫画',
      message: '确定将该漫画从清单中移出吗？',
    })
      .then(async () => {
        const result = await listStore.removeComics(listId.value, [comicId], source)
        if (result) {
          await loadDetail()
        }
      })
      .catch(() => {})
  }

  async function removeVideo(videoId, source = 'local') {
    showConfirmDialog({
      title: '移出视频',
      message: '确定将该视频从清单中移出吗？',
    })
      .then(async () => {
        const result = await listStore.removeVideos(listId.value, [videoId], source)
        if (result) {
          await loadDetail()
        }
      })
      .catch(() => {})
  }

  async function confirmDelete() {
    showConfirmDialog({
      title: '删除清单',
      message: `确定删除清单「${listInfo.value.name}」吗？`,
    })
      .then(async () => {
        const result = await listStore.deleteList(listId.value)
        if (result) {
          router.back()
        }
      })
      .catch(() => {})
  }

  function setSortType(sortType) {
    currentSortType.value = sortType
    goFirst()
    saveFilterState()
    showSortPanel.value = false
  }

  function clearSort() {
    currentSortType.value = ''
    goFirst()
    saveFilterState()
  }

  function removeIncludeTag(tagId) {
    includeTags.value = includeTags.value.filter(id => id !== tagId)
    goFirst()
    saveFilterState()
  }

  function removeExcludeTag(tagId) {
    excludeTags.value = excludeTags.value.filter(id => id !== tagId)
    goFirst()
    saveFilterState()
  }

  function removeAuthor(author) {
    selectedAuthors.value = selectedAuthors.value.filter(item => item !== author)
    goFirst()
    saveFilterState()
  }

  function removeList(listId) {
    selectedListIds.value = selectedListIds.value.filter(id => id !== listId)
    goFirst()
    saveFilterState()
  }

  function removeUnreadOnly() {
    unreadOnly.value = false
    tempUnreadOnly.value = false
    goFirst()
    saveFilterState()
  }

  function clearScoreFilter() {
    minScore.value = null
    tempMinScore.value = 0
    goFirst()
    saveFilterState()
  }

  function clearAllFilters() {
    currentSortType.value = ''
    minScore.value = null
    tempMinScore.value = 0
    includeTags.value = []
    excludeTags.value = []
    selectedAuthors.value = []
    selectedListIds.value = []
    unreadOnly.value = false
    tempIncludeTags.value = []
    tempExcludeTags.value = []
    tempSelectedAuthors.value = []
    tempSelectedListIds.value = []
    tempUnreadOnly.value = false
    goFirst()
    saveFilterState()
  }

  function toggleManageMode() {
    manageMode.value = !manageMode.value
    if (!manageMode.value) {
      selectedItemKeys.value = []
    }
  }

  function isItemSelected(item) {
    const key = getItemSelectionKey(item)
    if (!key) {
      return false
    }
    return selectedItemKeys.value.includes(key)
  }

  function toggleItemSelection(item) {
    const key = getItemSelectionKey(item)
    if (!key) {
      return
    }
    if (selectedItemKeys.value.includes(key)) {
      selectedItemKeys.value = selectedItemKeys.value.filter(existingKey => existingKey !== key)
      return
    }
    selectedItemKeys.value = [...selectedItemKeys.value, key]
  }

  function toggleSelectAllItems() {
    const currentKeys = currentFilteredItems.value.map(getItemSelectionKey).filter(Boolean)
    if (currentKeys.length === 0) {
      return
    }

    if (allCurrentSelected.value) {
      const currentKeySet = new Set(currentKeys)
      selectedItemKeys.value = selectedItemKeys.value.filter(key => !currentKeySet.has(key))
      return
    }

    selectedItemKeys.value = [...new Set([...selectedItemKeys.value, ...currentKeys])]
  }

  async function openBatchTaskSheet() {
    if (selectedCount.value === 0) {
      return
    }
    await runtimeStore.fetchRuntime(true)
    showBatchTaskSheet.value = true
  }

  async function handleBatchTaskAction(action) {
    if (!action || action.disabled) {
      if (action?.reason) {
        showFailToast(action.reason)
      }
      return
    }

    const eligibleIds = Array.isArray(action.eligibleIds) ? action.eligibleIds : []
    if (eligibleIds.length === 0) {
      showFailToast('当前没有可执行的内容')
      return
    }

    try {
      await showConfirmDialog({
        title: action.name,
        message: `确定对 ${eligibleIds.length} 项内容执行「${action.name}」吗？`
      })
    } catch {
      return
    }

    const created = await importTaskStore.createContentTask({
      taskType: action.taskType,
      itemIds: eligibleIds
    })
    if (created) {
      showBatchTaskSheet.value = false
      selectedItemKeys.value = []
      manageMode.value = false
    }
  }

  function handleComicCardClick(comic) {
    if (manageMode.value) {
      toggleItemSelection(comic)
      return
    }
    goToComic(comic)
  }

  function handleVideoCardClick(video) {
    if (manageMode.value) {
      toggleItemSelection(video)
      return
    }
    goToVideo(video)
  }

  function buildSourceIdGroups(items) {
    return items.reduce((groups, item) => {
      if (!item?.id) {
        return groups
      }
      const source = item.source === 'preview' ? 'preview' : 'local'
      groups[source].push(item.id)
      return groups
    }, { local: [], preview: [] })
  }

  function getDownloadableComics(items) {
    const groups = buildSourceIdGroups(items)
    return {
      localIds: groups.local,
      skippedPreviewCount: groups.preview.length
    }
  }

  function applyFilterAndClose() {
    minScore.value = tempMinScore.value > 0 ? tempMinScore.value : null
    includeTags.value = [...tempIncludeTags.value]
    excludeTags.value = [...tempExcludeTags.value]
    selectedAuthors.value = [...tempSelectedAuthors.value]
    selectedListIds.value = [...tempSelectedListIds.value]
    unreadOnly.value = Boolean(tempUnreadOnly.value)
    goFirst()
    saveFilterState()
    showFilterPanel.value = false
  }

  async function handleBatchDownload() {
    if (filteredComics.value.length === 0) {
      showFailToast('没有可下载的漫画')
      return
    }

    const { localIds, skippedPreviewCount } = getDownloadableComics(filteredComics.value)
    if (localIds.length === 0) {
      showFailToast('当前列表中没有可下载的本地漫画')
      return
    }

    downloadLoading.value = true
    try {
      await comicApi.batchDownload(localIds)
      if (skippedPreviewCount > 0) {
        showSuccessToast(`成功下载 ${localIds.length} 部，跳过预览项 ${skippedPreviewCount} 部`)
      } else {
        showSuccessToast(`成功下载 ${localIds.length} 部漫画`)
      }
    } catch (error) {
      console.error('批量下载失败:', error)
      showFailToast('批量下载失败')
    } finally {
      downloadLoading.value = false
    }
  }

  async function handleManageBatchDownload() {
    if (selectedItems.value.length === 0) {
      showFailToast('请先选择内容')
      return
    }
    if (activeContentType.value !== 'comic') {
      showFailToast('视频暂不支持批量下载')
      return
    }

    const { localIds, skippedPreviewCount } = getDownloadableComics(selectedItems.value)
    if (localIds.length === 0) {
      showFailToast('所选内容中没有可下载的本地漫画')
      return
    }

    downloadLoading.value = true
    try {
      await comicApi.batchDownload(localIds)
      if (skippedPreviewCount > 0) {
        showSuccessToast(`成功下载 ${localIds.length} 部，跳过预览项 ${skippedPreviewCount} 部`)
      } else {
        showSuccessToast(`成功下载 ${localIds.length} 部漫画`)
      }
    } catch (error) {
      console.error('批量下载失败:', error)
      showFailToast('批量下载失败')
    } finally {
      downloadLoading.value = false
    }
  }

  async function handleBatchRemoveFromList() {
    if (selectedItems.value.length === 0) {
      showFailToast('请先选择内容')
      return
    }

    try {
      await showConfirmDialog({
        title: '移出清单',
        message: `确定从清单移出已选 ${selectedItems.value.length} 项内容吗？`
      })
    } catch {
      return
    }

    const groups = buildSourceIdGroups(selectedItems.value)
    batchRemoveLoading.value = true
    try {
      const operations = []
      if (activeContentType.value === 'video') {
        if (groups.local.length > 0) {
          operations.push(listStore.removeVideos(listId.value, groups.local, 'local'))
        }
        if (groups.preview.length > 0) {
          operations.push(listStore.removeVideos(listId.value, groups.preview, 'preview'))
        }
      } else {
        if (groups.local.length > 0) {
          operations.push(listStore.removeComics(listId.value, groups.local, 'local'))
        }
        if (groups.preview.length > 0) {
          operations.push(listStore.removeComics(listId.value, groups.preview, 'preview'))
        }
      }

      const results = await Promise.all(operations)
      if (!results.every(Boolean)) {
        showFailToast('移出清单失败，请重试')
        return
      }

      selectedItemKeys.value = []
      await loadDetail()
    } finally {
      batchRemoveLoading.value = false
    }
  }

  async function handleBatchMoveToTrashFromList() {
    if (selectedItems.value.length === 0) {
      showFailToast('请先选择内容')
      return
    }

    try {
      await showConfirmDialog({
        title: '移入回收站',
        message: `确定将已选 ${selectedItems.value.length} 项内容移入回收站吗？内容也会从当前清单中消失。`
      })
    } catch {
      return
    }

    const groups = buildSourceIdGroups(selectedItems.value)
    batchTrashLoading.value = true
    try {
      const operations = []
      if (activeContentType.value === 'video') {
        if (groups.local.length > 0) {
          operations.push(videoApi.batchMoveToTrash(groups.local))
        }
        if (groups.preview.length > 0) {
          operations.push(videoApi.batchMoveVideoRecommendationToTrash(groups.preview))
        }
      } else {
        if (groups.local.length > 0) {
          operations.push(comicApi.batchMoveToTrash(groups.local))
        }
        if (groups.preview.length > 0) {
          operations.push(recommendationApi.batchMoveToTrash(groups.preview))
        }
      }

      const results = await Promise.all(operations)
      const failed = results.some((response) => {
        if (typeof response === 'boolean') {
          return !response
        }
        return response?.code !== 200
      })
      if (failed) {
        showFailToast('移入回收站失败，请重试')
        return
      }

      showSuccessToast('已移入回收站')
      selectedItemKeys.value = []
      manageMode.value = false
      await loadDetail()
    } catch (error) {
      console.error('清单内容移入回收站失败:', error)
      showFailToast('移入回收站失败')
    } finally {
      batchTrashLoading.value = false
    }
  }

  async function handleBatchMoveToLocal() {
    if (selectedItems.value.length === 0) {
      showFailToast('请先选择内容')
      return
    }

    const groups = buildSourceIdGroups(selectedItems.value)
    const localSkipped = groups.local.length
    const previewIds = groups.preview

    if (previewIds.length === 0) {
      showFailToast(localSkipped > 0 ? '所选内容已在本地库，无需移动' : '没有可移动的内容')
      return
    }

    moveToLocalLoading.value = true
    try {
      let response
      if (activeContentType.value === 'video') {
        response = await videoApi.migrateRecommendationToLocal(previewIds)
      } else {
        response = await recommendationApi.migrateToLocal(previewIds)
      }

      if (!response || response.code !== 200) {
        showFailToast(response?.msg || '移动到本地库失败')
        return
      }

      const taskId = String(response?.data?.task_id || '').trim()
      if (!taskId) {
        showFailToast('移动任务创建失败')
        return
      }

      await importTaskStore.fetchTasks()
      importTaskStore.startPolling()
      if (localSkipped > 0) {
        showSuccessToast(`已创建移动任务，本地已存在 ${localSkipped} 项已跳过`)
      } else {
        showSuccessToast('已创建移动任务，请到「任务中心」查看进度')
      }

      selectedItemKeys.value = []
    } catch (error) {
      console.error('移动到本地库失败:', error)
      showFailToast('移动到本地库失败')
    } finally {
      moveToLocalLoading.value = false
    }
  }

  watch(showFilterPanel, (val) => {
    if (val) {
      tempMinScore.value = minScore.value || 0
      tempIncludeTags.value = [...includeTags.value]
      tempExcludeTags.value = [...excludeTags.value]
      tempSelectedAuthors.value = [...selectedAuthors.value]
      tempSelectedListIds.value = [...selectedListIds.value]
      tempUnreadOnly.value = unreadOnly.value
    }
  })

  watch(activeContentType, async (newContentType) => {
    selectedItemKeys.value = []
    manageMode.value = false
    if (newContentType === 'video' && tagStore.videoTags.length === 0) {
      await tagStore.fetchTags('video')
    }
  })

  watch(currentItems, () => {
    selectedItemKeys.value = normalizeSelectedItemKeys(selectedItemKeys.value)
  })

  watch(
    () => currentFilteredItems.value.map((item) => getItemSelectionKey(item)),
    () => {
      selectedItemKeys.value = []
    }
  )

  watch(currentPage, () => {
    saveFilterState()
  })

  onPageReturn(loadDetail)

  onMounted(async () => {
    if (listStore.lists.length === 0) {
      await listStore.fetchLists()
    }
    if (tagStore.tags.length === 0) {
      await tagStore.fetchTags()
    }
    await loadDetail()
    if (activeContentType.value === 'video' && tagStore.videoTags.length === 0) {
      await tagStore.fetchTags('video')
    }
    restoreFilterState()
  })

  return {
    route, router, listStore, tagStore, importTaskStore, runtimeStore,
    loading, listInfo, listId, activeContentType, showSortPanel, showFilterPanel,
    showBatchTaskSheet, currentSortType, minScore, includeTags, excludeTags, selectedAuthors,
    selectedListIds, unreadOnly, tempMinScore, tempIncludeTags, tempExcludeTags, tempSelectedAuthors,
    tempSelectedListIds, tempUnreadOnly, downloadLoading, manageMode, selectedItemKeys, batchRemoveLoading,
    batchTrashLoading, moveToLocalLoading, getFilterStorageKey, saveFilterState, restoreFilterState, comics,
    videos, allTags, currentItems, availableAuthors, availableLists, getItemSelectionKey,
    normalizeSelectedItemKeys, selectedItems, sortLabel, selectedIncludeTags, selectedExcludeTags, selectedAuthorsDisplay,
    selectedLists, hasActiveFilter, hasAnySelectedAuthor, belongsToSelectedLists, filteredComics, filteredVideos,
    currentFilteredItems, paginationStorageKey, pagedComics, pagedVideos, selectedCount, allCurrentSelected,
    canMoveToLocal, batchTaskActions, getCoverUrl, loadDetail, goToComic, goToVideo,
    removeComic, removeVideo, confirmDelete, setSortType, clearSort, removeIncludeTag,
    removeExcludeTag, removeAuthor, removeList, removeUnreadOnly, clearScoreFilter, clearAllFilters,
    toggleManageMode, isItemSelected, toggleItemSelection, toggleSelectAllItems, openBatchTaskSheet, handleBatchTaskAction,
    handleComicCardClick, handleVideoCardClick, buildSourceIdGroups, getDownloadableComics, applyFilterAndClose, handleBatchDownload,
    handleManageBatchDownload, handleBatchRemoveFromList, handleBatchMoveToTrashFromList, handleBatchMoveToLocal, pageSize, currentPage,
    totalItems, pagedItems, goFirst
  }
}
