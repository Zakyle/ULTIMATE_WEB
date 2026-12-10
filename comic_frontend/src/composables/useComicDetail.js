import { ref, computed, watch } from 'vue'
import { useRoute, useRouter } from 'vue-router'
import { showSuccessToast, showFailToast, showConfirmDialog } from '@/composables/vantFeedback'
import { useListStore, useTagStore } from '@/stores'
import { authorApi } from '@/api'
import { historyApi } from '@/api/history'
import { tagApi } from '@/api/tag'
import { applyListMembershipChanges, buildListChangeMessage } from '@/utils'

/**
 * 漫画详情（本地库 / 预览库）共用的部分：清单与收藏、标签、作者订阅、修复封面、跳转筛选、阅读记录、移入回收站。
 *
 * - media                当前漫画（ref）
 * - store                comicStore 或 recommendationStore
 * - source()             清单、收藏、标签、跳转筛选用的来源：local / preview
 * - recordSource         阅读记录的来源
 * - isRecordable()       是否记录（第三方站点的详情不记）
 * - repairCoverMessage   修复封面前的确认文字
 * - reload() / invalidate()   重新加载、清掉缓存
 */
export function useComicDetail({
  media,
  store,
  source,
  recordSource,
  isRecordable = () => true,
  repairCoverMessage,
  reload,
  invalidate
}) {
  const route = useRoute()
  const router = useRouter()
  const listStore = useListStore()
  const tagStore = useTagStore()

  const showListPopup = ref(false)
  const showAddTag = ref(false)
  const allTags = ref([])
  const selectedListIds = ref([])
  const favoriteLoading = ref(false)
  const subscribing = ref(false)
  const isSubscribed = ref(false)
  const repairCoverLoading = ref(false)

  const customLists = computed(() => listStore.lists || [])

  const isFavorited = computed(() => {
    return listStore.isFavorited(media.value)
  })

  const progressPercent = computed(() => {
    if (!media.value || !media.value.total_page || media.value.total_page === 0) return 0
    return Math.round((media.value.current_page / media.value.total_page) * 100)
  })

  async function fetchAllTags() {
    try {
      const tags = await tagStore.fetchTags()
      if (tags) {
        allTags.value = tags
      }
    } catch (error) {
      console.error('获取标签列表失败:', error)
    }
  }

  function recordReadingHistory(detail) {
    const contentId = detail?.id || route.params.id
    if (!contentId || !isRecordable()) return
    historyApi.recordVisit({
      contentType: 'comic',
      contentId,
      source: recordSource
    }).catch((error) => {
      console.warn('写入漫画阅读记录失败:', error)
    })
  }

  async function checkSubscriptionStatus() {
    if (!media.value?.author) return

    try {
      const response = await authorApi.getList()
      if (response.code === 200) {
        isSubscribed.value = response.data.some(
          author => author.name.toLowerCase() === media.value.author.toLowerCase()
        )
      }
    } catch (error) {
      console.error('检查订阅状态失败:', error)
    }
  }

  async function subscribeAuthor() {
    if (!media.value?.author || subscribing.value) return

    subscribing.value = true
    try {
      const response = await authorApi.subscribe(media.value.author)
      if (response.code === 200) {
        isSubscribed.value = true
        showSuccessToast('已订阅')
      } else {
        showFailToast(response.msg || '订阅失败')
      }
    } catch (error) {
      console.error('订阅作者失败:', error)
      showFailToast('订阅失败')
    } finally {
      subscribing.value = false
    }
  }

  function goToFiltered(query) {
    router.push({ name: source() === 'preview' ? 'Preview' : 'Library', query })
  }

  function filterByTag(tagId) {
    goToFiltered({ tagId })
  }

  function filterByAuthor(author) {
    goToFiltered({ author })
  }

  async function handleRepairCover() {
    if (!media.value?.id || repairCoverLoading.value) return

    try {
      await showConfirmDialog({
        title: '修复封面',
        message: repairCoverMessage
      })
    } catch (error) {
      if (error === 'cancel') return
      showFailToast(error?.message || '修复封面失败')
      return
    }

    repairCoverLoading.value = true
    try {
      const response = await store.repairCover(media.value.id)
      if (response.code !== 200) {
        showFailToast(response.msg || '修复封面失败')
        return
      }
      await reload()
      showSuccessToast(response.msg || '封面修复完成')
    } catch (error) {
      console.error('修复封面失败:', error)
      showFailToast(error?.message || '修复封面失败')
    } finally {
      repairCoverLoading.value = false
    }
  }

  async function openAddTagPopup() {
    if (allTags.value.length === 0) {
      await fetchAllTags()
    }
    showAddTag.value = true
  }

  async function bindTagToCurrent(tagId, { created }) {
    const response = await tagApi.batchAddTags([{ id: media.value.id, source: source() }], [tagId])
    if (response?.code !== 200) {
      throw new Error(response?.msg || '绑定标签失败')
    }
    invalidate()
    await reload()
    if (created) await fetchAllTags()
  }

  async function handleRemoveTag(tag) {
    try {
      await showConfirmDialog({ title: '移除标签', message: `确定移除「${tag.name}」吗？` })
    } catch { return }
    try {
      const comicData = [{ id: media.value.id, source: source() }]
      await tagApi.batchRemoveTags(comicData, [tag.id])
      invalidate()
      await reload()
      showSuccessToast('标签已移除')
    } catch (e) {
      showFailToast('移除失败')
    }
  }

  async function handleMoveToTrash() {
    if (!media.value) return

    try {
      await showConfirmDialog({
        title: '移入回收站',
        message: '确定将此漫画移入回收站吗？'
      })

      const res = await store.moveToTrash(media.value.id)
      if (res.code === 200) {
        showSuccessToast('已移入回收站')
        router.back()
      } else {
        showFailToast(res.msg || '操作失败')
      }
    } catch (e) {
      if (e !== 'cancel') {
        showFailToast('操作失败')
      }
    }
  }

  async function handleToggleFavorite() {
    favoriteLoading.value = true
    try {
      const result = await listStore.toggleFavorite(media.value.id, source())
      if (result !== null) {
        const FAVORITES_LIST_ID = 'list_favorites_comic'
        if (result) {
          if (!media.value.list_ids) {
            media.value.list_ids = []
          }
          if (!media.value.list_ids.includes(FAVORITES_LIST_ID)) {
            media.value.list_ids.push(FAVORITES_LIST_ID)
          }
        } else {
          if (media.value.list_ids) {
            media.value.list_ids = media.value.list_ids.filter(id => id !== FAVORITES_LIST_ID)
          }
        }
        invalidate()
      }
    } finally {
      favoriteLoading.value = false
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
        contentType: 'comic',
        selectedListIds: selectedListIds.value,
        currentListIds: media.value.list_ids || [],
        itemId: media.value.id,
        source: source()
      })

      if (addCount > 0 || removeCount > 0) {
        showListPopup.value = false
        selectedListIds.value = []
        invalidate()
        await reload()
        await listStore.fetchLists('comic')

        showSuccessToast(buildListChangeMessage(addCount, removeCount))
      } else if (unchanged) {
        showSuccessToast('清单无变化')
        showListPopup.value = false
      }
    } catch (error) {
      console.error('addToLists error:', error)
      showFailToast('操作失败')
    }
  }

  watch(showListPopup, async (val) => {
    if (!val) return
    await listStore.fetchLists('comic')
    if (media.value) selectedListIds.value = [...(media.value.list_ids || [])]
  })

  return {
    showListPopup,
    showAddTag,
    allTags,
    selectedListIds,
    favoriteLoading,
    subscribing,
    isSubscribed,
    repairCoverLoading,
    customLists,
    isFavorited,
    progressPercent,
    fetchAllTags,
    recordReadingHistory,
    checkSubscriptionStatus,
    subscribeAuthor,
    filterByTag,
    filterByAuthor,
    handleRepairCover,
    openAddTagPopup,
    bindTagToCurrent,
    handleRemoveTag,
    handleMoveToTrash,
    handleToggleFavorite,
    toggleListItem,
    openListManager,
    addToLists
  }
}
