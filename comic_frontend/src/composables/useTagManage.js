// 标签管理页（标签列表、增删改、批量给内容打标签）的数据和操作。
// 由 components/base/BaseTagManage.vue 的页面逻辑原样搬来，手机版和桌面版共用。
// notify(message, kind)、confirm({ title, message, confirmButtonText, danger }) → Promise<boolean> 由页面传入；props 传组件的 props（或同名字段的对象）。
import { ref, computed, onMounted, watch } from 'vue'
import { onPageReturn } from '@/composables/useKeptPage'
import { useRouter } from 'vue-router'
import { useImportTaskStore, useListStore, useModeStore, useRuntimeStore } from '@/stores'
import {
  buildBatchTaskActions,
  clearBrowseState,
  extractAuthors,
  extractItemAuthors,
  getCoverUrl,
  isAllSelected,
  isUnreadByProgress,
  keepSelectionWithinItems,
  loadBrowseState,
  saveBrowseState,
  toggleSelection
} from '@/utils'
import { useClientPagination } from '@/composables/useClientPagination'
import { useDevice } from '@/composables/useDevice'

export function useTagManage({ props, emit = () => {}, notify, confirm }) {
  // 原代码直接用 Vant 的提示和确认框，这里换成页面传入的实现，调用方式不变
  const showConfirmDialog = (options) => confirm(options).then((ok) => { if (!ok) throw 'cancel' })
  const toastText = (message) => (message && typeof message === 'object' ? message.message : message)
  const showSuccessToast = (message) => notify(toastText(message), 'success')
  const showFailToast = (message) => notify(toastText(message), 'error')
  const showToast = (message) => notify(toastText(message), 'info')
  void showConfirmDialog; void showSuccessToast; void showFailToast; void showToast

  const router = useRouter()
  const importTaskStore = useImportTaskStore()
  const listStore = useListStore()
  const modeStore = useModeStore()
  const runtimeStore = useRuntimeStore()
  const { isDesktop } = useDevice()

  const activeTab = ref(0)
  const loading = ref(true)
  const contentList = ref([])
  const showAddPopup = ref(false)
  const showEditPopup = ref(false)
  const newTagName = ref('')
  const editTagName = ref('')
  const editingTag = ref(null)
  const tagListKeyword = ref('')
  const batchTagKeyword = ref('')
  const selectedContentIds = ref([])
  const selectedTagIds = ref([])
  const showBatchTaskSheet = ref(false)
  const showBatchFilterPanel = ref(false)
  const batchMinScore = ref(null)
  const batchIncludeTags = ref([])
  const batchExcludeTags = ref([])
  const batchSelectedAuthors = ref([])
  const batchSelectedListIds = ref([])
  const batchUnreadOnly = ref(false)
  const tempBatchMinScore = ref(0)
  const tempBatchIncludeTags = ref([])
  const tempBatchExcludeTags = ref([])
  const tempBatchSelectedAuthors = ref([])
  const tempBatchSelectedListIds = ref([])
  const tempBatchUnreadOnly = ref(false)

  const currentContentType = computed(() => (modeStore.isVideoMode ? 'video' : 'comic'))
  const isVideo = computed(() => currentContentType.value === 'video')

  const pageTitle = computed(() => isVideo.value ? '视频标签管理' : '标签管理')

  const contentLabel = computed(() => isVideo.value ? '选择视频' : '选择漫画')

  const coverFit = computed(() => isVideo.value ? 'cover' : 'contain')

  const tabs = computed(() => {
    return isVideo.value
      ? [{ key: 'video', title: '视频标签' }]
      : [{ key: 'comic', title: '漫画标签' }]
  })

  const allTags = computed(() => {
    // 批量操作标签始终按当前页面内容类型展示，避免切到「批量操作」页时无标签可选
    return isVideo.value
      ? sortTags(props.tagStore.videoTags || [], 'video_count')
      : sortTags(props.tagStore.tags || [], 'comic_count')
  })

  const filteredBatchTags = computed(() => filterTagsByKeyword(allTags.value, batchTagKeyword.value))
  const availableBatchAuthors = computed(() => extractAuthors(contentList.value))
  const availableBatchLists = computed(() => listStore.lists
    .filter((list) => list.content_type === currentContentType.value)
    .map((list) => ({ ...list, item_count: list.item_ids?.length || 0 })))

  const hasBatchFilter = computed(() => (
    (batchMinScore.value !== null && batchMinScore.value > 0)
    || batchIncludeTags.value.length > 0
    || batchExcludeTags.value.length > 0
    || batchSelectedAuthors.value.length > 0
    || batchSelectedListIds.value.length > 0
    || (isVideo.value === false && batchUnreadOnly.value)
  ))

  function itemMatchesBatchAuthors(item) {
    if (batchSelectedAuthors.value.length === 0) return true
    const authors = extractItemAuthors(item)
    return batchSelectedAuthors.value.some((author) => authors.includes(author))
  }

  function itemMatchesBatchLists(item) {
    if (batchSelectedListIds.value.length === 0) return true
    const ids = new Set((item?.list_ids || []).map((id) => String(id)))
    return batchSelectedListIds.value.some((id) => ids.has(String(id)))
  }

  const filteredContentList = computed(() => contentList.value.filter((item) => {
    if (batchMinScore.value !== null && batchMinScore.value > 0 && Number(item.score || 0) < batchMinScore.value) {
      return false
    }
    const tagIds = Array.isArray(item.tag_ids) ? item.tag_ids : []
    if (batchIncludeTags.value.length > 0 && !batchIncludeTags.value.every((id) => tagIds.includes(id))) {
      return false
    }
    if (batchExcludeTags.value.length > 0 && batchExcludeTags.value.some((id) => tagIds.includes(id))) {
      return false
    }
    if (!isVideo.value && batchUnreadOnly.value && !isUnreadByProgress(item)) {
      return false
    }
    return itemMatchesBatchAuthors(item) && itemMatchesBatchLists(item)
  }))

  const paginationStorageKey = computed(() => `tag_manage_batch_${currentContentType.value}`)
  const {
    pageSize,
    currentPage,
    totalItems,
    pagedItems,
    goFirst
  } = useClientPagination(filteredContentList, paginationStorageKey)
  const pagedContentList = computed(() => pagedItems.value)

  function getBrowseStateKey() {
    return `tag_manage_state_${currentContentType.value}`
  }

  function persistBrowseState() {
    const payload = {}
    if (activeTab.value > 0) {
      payload.activeTab = activeTab.value
    }
    if (currentPage.value > 1) {
      payload.currentPage = currentPage.value
    }
    if (String(tagListKeyword.value || '').trim()) {
      payload.tagListKeyword = String(tagListKeyword.value || '').trim()
    }
    if (String(batchTagKeyword.value || '').trim()) {
      payload.batchTagKeyword = String(batchTagKeyword.value || '').trim()
    }
    if (batchMinScore.value !== null && batchMinScore.value > 0) payload.batchMinScore = batchMinScore.value
    if (batchIncludeTags.value.length > 0) payload.batchIncludeTags = [...batchIncludeTags.value]
    if (batchExcludeTags.value.length > 0) payload.batchExcludeTags = [...batchExcludeTags.value]
    if (batchSelectedAuthors.value.length > 0) payload.batchSelectedAuthors = [...batchSelectedAuthors.value]
    if (batchSelectedListIds.value.length > 0) payload.batchSelectedListIds = [...batchSelectedListIds.value]
    if (batchUnreadOnly.value) payload.batchUnreadOnly = true

    if (Object.keys(payload).length === 0) {
      clearBrowseState(getBrowseStateKey())
      return
    }

    saveBrowseState(getBrowseStateKey(), payload)
  }

  function restoreBrowseState() {
    const parsed = loadBrowseState(getBrowseStateKey(), null)
    if (!parsed) {
      return
    }
    if (Number(parsed.activeTab) >= 0) {
      activeTab.value = Math.max(0, Math.floor(Number(parsed.activeTab)))
    }
    if (Number(parsed.currentPage) >= 1) {
      currentPage.value = Math.max(1, Math.floor(Number(parsed.currentPage)))
    }
    tagListKeyword.value = String(parsed.tagListKeyword || '').trim()
    batchTagKeyword.value = String(parsed.batchTagKeyword || '').trim()
    batchMinScore.value = parsed.batchMinScore ?? null
    batchIncludeTags.value = Array.isArray(parsed.batchIncludeTags) ? [...parsed.batchIncludeTags] : []
    batchExcludeTags.value = Array.isArray(parsed.batchExcludeTags) ? [...parsed.batchExcludeTags] : []
    batchSelectedAuthors.value = Array.isArray(parsed.batchSelectedAuthors) ? [...parsed.batchSelectedAuthors] : []
    batchSelectedListIds.value = Array.isArray(parsed.batchSelectedListIds) ? [...parsed.batchSelectedListIds] : []
    batchUnreadOnly.value = Boolean(parsed.batchUnreadOnly)
    tempBatchMinScore.value = batchMinScore.value || 0
    tempBatchIncludeTags.value = [...batchIncludeTags.value]
    tempBatchExcludeTags.value = [...batchExcludeTags.value]
    tempBatchSelectedAuthors.value = [...batchSelectedAuthors.value]
    tempBatchSelectedListIds.value = [...batchSelectedListIds.value]
    tempBatchUnreadOnly.value = batchUnreadOnly.value
  }

  const canBatchAdd = computed(() => {
    return selectedContentIds.value.length > 0 && selectedTagIds.value.length > 0
  })

  const canBatchRemove = computed(() => {
    return selectedContentIds.value.length > 0 && selectedTagIds.value.length > 0
  })

  const selectedContentItems = computed(() => {
    const selectedIdSet = new Set(selectedContentIds.value)
    return contentList.value.filter((item) => selectedIdSet.has(item.id))
  })

  const isAllContentSelected = computed(() => {
    return isAllSelected(selectedContentIds.value, filteredContentList.value, (item) => item.id)
  })

  const batchTaskActions = computed(() => {
    return buildBatchTaskActions({
      contentType: currentContentType.value,
      selectedItems: selectedContentItems.value,
      thirdPartyEnabled: runtimeStore.thirdPartyEnabled,
      supportsVideoThumbnailBatch: runtimeStore.supportsLocalVideoThumbnailBatch,
    }).map((action) => ({
      ...action,
      subname: action.reason || '',
    }))
  })

  function getTagList(tabKey) {
    if (tabKey === 'video') {
      return sortTags(props.tagStore.videoTags || [], 'video_count')
    }
    return sortTags(props.tagStore.tags || [], 'comic_count')
  }

  function getFilteredTagList(tabKey) {
    return filterTagsByKeyword(getTagList(tabKey), tagListKeyword.value)
  }

  function sortTags(tags, countField) {
    return [...tags].sort((a, b) => (b[countField] || 0) - (a[countField] || 0))
  }

  function filterTagsByKeyword(tags, keyword) {
    const normalizedKeyword = String(keyword || '').trim().toLowerCase()
    if (!normalizedKeyword) {
      return Array.isArray(tags) ? tags : []
    }
    return (Array.isArray(tags) ? tags : []).filter((tag) => {
      const name = String(tag?.name || '').toLowerCase()
      const id = String(tag?.id || '').toLowerCase()
      return name.includes(normalizedKeyword) || id.includes(normalizedKeyword)
    })
  }

  function getTagLabel(tag, tabKey) {
    const count = tabKey === 'video' ? (tag.video_count || 0) : (tag.comic_count || 0)
    const unit = tabKey === 'video' ? '个视频' : '个漫画'
    return `${count} ${unit}`
  }

  async function fetchTagList(silent = false) {
    if (!silent) loading.value = true
    try {
      if (isVideo.value) {
        await props.tagStore.fetchTags('video')
      } else {
        await Promise.all([
          props.tagStore.fetchTags('comic'),
          props.tagStore.fetchTags('video')
        ])
      }
    } catch (error) {
      console.error('获取标签列表失败:', error)
      showFailToast('获取标签列表失败')
    } finally {
      loading.value = false
    }
  }

  async function fetchContentList() {
    try {
      const response = isVideo.value 
        ? await props.tagApi.getAllVideos()
        : await props.tagApi.getAllComics()

      if (response.code === 200) {
        if (isVideo.value) {
          const homeVideos = response.data.home_videos || []
          const recVideos = response.data.recommendation_videos || []
          contentList.value = [
            ...homeVideos.map(v => ({ ...v, source: 'home' })),
            ...recVideos.map(v => ({ ...v, source: 'recommendation' }))
          ]
        } else {
          const homeComics = response.data.home_comics || []
          const recComics = response.data.recommendation_comics || []
          contentList.value = [...homeComics, ...recComics]
        }
      }
    } catch (error) {
      console.error('获取内容列表失败:', error)
    }
  }

  async function addTag() {
    if (!newTagName.value.trim()) {
      showFailToast('请输入标签名称')
      return
    }

    const contentType = currentContentType.value

    try {
      const response = await props.tagStore.addTag(newTagName.value.trim(), contentType)
      if (response.success) {
        showAddPopup.value = false
        newTagName.value = ''
        showSuccessToast('已添加')
        await fetchTagList()
      } else {
        showFailToast(response.message || '添加失败')
      }
    } catch (error) {
      console.error('添加标签失败:', error)
      showFailToast('添加失败')
    }
  }

  function openEditPopup(tag) {
    editingTag.value = tag
    editTagName.value = tag.name
    showEditPopup.value = true
  }

  async function editTag() {
    if (!editTagName.value.trim()) {
      showFailToast('请输入标签名称')
      return
    }

    try {
      const response = await props.tagStore.editTag(editingTag.value.id, editTagName.value.trim())
      if (response.success) {
        showEditPopup.value = false
        showSuccessToast(response.message || '已保存')
        await fetchTagList()
      } else {
        showFailToast(response.message || '修改失败')
      }
    } catch (error) {
      console.error('修改标签失败:', error)
      showFailToast('修改失败')
    }
  }

  async function confirmDelete(tag) {
    try {
      const unit = isVideo.value ? '视频' : '漫画'
      await showConfirmDialog({
        title: '删除标签',
        message: `确定删除标签「${tag.name}」吗？删除后将从所有${unit}中移除。`,
      })

      await deleteTag(tag.id)
    } catch {
    }
  }

  async function deleteTag(tagId) {
    try {
      const response = await props.tagStore.deleteTag(tagId)
      if (response.success) {
        showSuccessToast('已删除')
        await fetchTagList()
      } else {
        showFailToast(response.message || '删除失败')
      }
    } catch (error) {
      console.error('删除标签失败:', error)
      showFailToast('删除失败')
    }
  }

  function goToTagDetail(tagId, tabKey) {
    const route = tabKey === 'video' ? `/video-tag/${tagId}` : `/tag/${tagId}`
    router.push(route)
  }

  function toggleContentSelection(id) {
    toggleSelection(selectedContentIds, id)
  }

  function toggleSelectAllContent() {
    if (isAllContentSelected.value) {
      selectedContentIds.value = []
      return
    }
    const selected = new Set(selectedContentIds.value)
    filteredContentList.value.forEach((item) => selected.add(item.id))
    selectedContentIds.value = [...selected]
  }

  function applyBatchFilterAndClose() {
    batchMinScore.value = tempBatchMinScore.value > 0 ? tempBatchMinScore.value : null
    batchIncludeTags.value = [...tempBatchIncludeTags.value]
    batchExcludeTags.value = [...tempBatchExcludeTags.value]
    batchSelectedAuthors.value = [...tempBatchSelectedAuthors.value]
    batchSelectedListIds.value = [...tempBatchSelectedListIds.value]
    batchUnreadOnly.value = Boolean(tempBatchUnreadOnly.value)
    goFirst()
    persistBrowseState()
    showBatchFilterPanel.value = false
  }

  function clearBatchFilters() {
    batchMinScore.value = null
    batchIncludeTags.value = []
    batchExcludeTags.value = []
    batchSelectedAuthors.value = []
    batchSelectedListIds.value = []
    batchUnreadOnly.value = false
    tempBatchMinScore.value = 0
    tempBatchIncludeTags.value = []
    tempBatchExcludeTags.value = []
    tempBatchSelectedAuthors.value = []
    tempBatchSelectedListIds.value = []
    tempBatchUnreadOnly.value = false
    selectedContentIds.value = []
    goFirst()
    persistBrowseState()
  }

  function toggleTagSelection(id) {
    toggleSelection(selectedTagIds, id)
  }

  async function openBatchTaskSheet() {
    if (selectedContentIds.value.length === 0) {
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
      itemIds: eligibleIds,
    })
    if (created) {
      showBatchTaskSheet.value = false
      selectedContentIds.value = []
    }
  }

  async function batchAddTags() {
    try {
      const unit = isVideo.value ? '视频' : '漫画'
      await showConfirmDialog({
        title: '添加标签',
        message: `确定为 ${selectedContentIds.value.length} 个${unit}添加 ${selectedTagIds.value.length} 个标签吗？`,
      })

      const contentData = contentList.value
        .filter(c => selectedContentIds.value.includes(c.id))
        .map(c => ({ id: c.id, source: c.source }))

      const response = isVideo.value
        ? await props.tagApi.batchAddTagsToVideos(contentData, selectedTagIds.value)
        : await props.tagApi.batchAddTags(contentData, selectedTagIds.value)

      if (response.code === 200) {
        showSuccessToast(response.msg || '操作成功')
        selectedContentIds.value = []
        selectedTagIds.value = []
        await fetchTagList()
        await fetchContentList()
      } else {
        showFailToast(response.msg || '操作失败')
      }
    } catch {
    }
  }

  async function batchRemoveTags() {
    try {
      const unit = isVideo.value ? '视频' : '漫画'
      await showConfirmDialog({
        title: '移除标签',
        message: `确定从 ${selectedContentIds.value.length} 个${unit}移除 ${selectedTagIds.value.length} 个标签吗？`,
      })

      const contentData = contentList.value
        .filter(c => selectedContentIds.value.includes(c.id))
        .map(c => ({ id: c.id, source: c.source }))

      const response = isVideo.value
        ? await props.tagApi.batchRemoveTagsFromVideos(contentData, selectedTagIds.value)
        : await props.tagApi.batchRemoveTags(contentData, selectedTagIds.value)

      if (response.code === 200) {
        showSuccessToast(response.msg || '操作成功')
        selectedContentIds.value = []
        selectedTagIds.value = []
        await fetchTagList()
        await fetchContentList()
      } else {
        showFailToast(response.msg || '操作失败')
      }
    } catch {
    }
  }

  onPageReturn(() => fetchTagList(true))

  onMounted(async () => {
    restoreBrowseState()
    await fetchTagList()
    await fetchContentList()
    await listStore.fetchLists()
  })

  watch(contentList, (nextItems) => {
    selectedContentIds.value = keepSelectionWithinItems(
      selectedContentIds.value,
      nextItems,
      (item) => item.id
    )
  })

  watch(filteredContentList, (nextItems) => {
    selectedContentIds.value = keepSelectionWithinItems(
      selectedContentIds.value,
      contentList.value,
      (item) => item.id
    )
    if (nextItems.length === 0) {
      goFirst()
    }
  })

  watch(showBatchFilterPanel, (visible) => {
    if (!visible) return
    tempBatchMinScore.value = batchMinScore.value || 0
    tempBatchIncludeTags.value = [...batchIncludeTags.value]
    tempBatchExcludeTags.value = [...batchExcludeTags.value]
    tempBatchSelectedAuthors.value = [...batchSelectedAuthors.value]
    tempBatchSelectedListIds.value = [...batchSelectedListIds.value]
    tempBatchUnreadOnly.value = batchUnreadOnly.value
  })

  watch(() => modeStore.currentMode, async () => {
    activeTab.value = 0
    currentPage.value = 1
    tagListKeyword.value = ''
    batchTagKeyword.value = ''
    batchMinScore.value = null
    batchIncludeTags.value = []
    batchExcludeTags.value = []
    batchSelectedAuthors.value = []
    batchSelectedListIds.value = []
    batchUnreadOnly.value = false
    selectedContentIds.value = []
    selectedTagIds.value = []
    contentList.value = []
    await fetchTagList()
    await fetchContentList()
  })

  watch([
    activeTab,
    currentPage,
    tagListKeyword,
    batchTagKeyword,
    batchMinScore,
    batchIncludeTags,
    batchExcludeTags,
    batchSelectedAuthors,
    batchSelectedListIds,
    batchUnreadOnly
  ], () => {
    persistBrowseState()
  }, { deep: true })

  return {
    router, importTaskStore, listStore, modeStore, runtimeStore, activeTab,
    loading, contentList, showAddPopup, showEditPopup, newTagName, editTagName,
    editingTag, tagListKeyword, batchTagKeyword, selectedContentIds, selectedTagIds, showBatchTaskSheet,
    showBatchFilterPanel, batchMinScore, batchIncludeTags, batchExcludeTags, batchSelectedAuthors, batchSelectedListIds,
    batchUnreadOnly, tempBatchMinScore, tempBatchIncludeTags, tempBatchExcludeTags, tempBatchSelectedAuthors, tempBatchSelectedListIds,
    tempBatchUnreadOnly, currentContentType, isVideo, pageTitle, contentLabel, coverFit,
    tabs, allTags, filteredBatchTags, availableBatchAuthors, availableBatchLists, hasBatchFilter,
    itemMatchesBatchAuthors, itemMatchesBatchLists, filteredContentList, paginationStorageKey, pagedContentList, getBrowseStateKey,
    persistBrowseState, restoreBrowseState, canBatchAdd, canBatchRemove, selectedContentItems, isAllContentSelected,
    batchTaskActions, getTagList, getFilteredTagList, sortTags, filterTagsByKeyword, getTagLabel,
    fetchTagList, fetchContentList, addTag, openEditPopup, editTag, confirmDelete,
    deleteTag, goToTagDetail, toggleContentSelection, toggleSelectAllContent, applyBatchFilterAndClose, clearBatchFilters,
    toggleTagSelection, openBatchTaskSheet, handleBatchTaskAction, batchAddTags, batchRemoveTags, isDesktop,
    pageSize, currentPage, totalItems, pagedItems, goFirst
  }
}
