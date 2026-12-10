// 回收站的数据和操作（本地库 / 预览库两个分栏，各自分页和多选），手机版和桌面版共用。
// contentType 可以是 ref / getter；notify(message, kind)、confirm({ title, message, confirmButtonText, danger }) → Promise<boolean>
import { ref, computed, onMounted, watch, toValue } from 'vue'
import { useConfigStore } from '@/stores'
import {
  clearBrowseState,
  isAllSelected,
  loadBrowseState,
  saveBrowseState,
  STORAGE_KEYS,
  toggleSelection
} from '@/utils'
import { getItem, setItem } from '@/utils/storage'

export function useTrash({ contentType, stores, apis, notify, confirm }) {
  const configStore = useConfigStore()

  const activeTab = ref(0)
  const trashLists = ref({
    home: [],
    recommendation: [],
    video: [],
    videoRecommendation: []
  })
  const selectedIds = ref({
    home: [],
    recommendation: [],
    video: [],
    videoRecommendation: []
  })
  const currentPages = ref({
    home: 1,
    recommendation: 1,
    video: 1,
    videoRecommendation: 1
  })
  const loading = ref({
    home: false,
    recommendation: false,
    video: false,
    videoRecommendation: false
  })

  const isVideo = computed(() => toValue(contentType) === 'video')
  const pageSize = computed(() => {
    const value = Number(configStore.listPageSize)
    return Number.isFinite(value) && value > 0 ? value : 20
  })

  const pageTitle = computed(() => isVideo.value ? '视频回收站' : '漫画回收站')

  const coverFit = computed(() => isVideo.value ? 'cover' : 'contain')

  const tabs = computed(() => {
    if (isVideo.value) {
      return [
        { key: 'video', title: '本地库回收站', label: '视频' },
        { key: 'videoRecommendation', title: '预览库回收站', label: '视频' }
      ]
    }
    return [
      { key: 'home', title: '本地库回收站', label: '漫画' },
      { key: 'recommendation', title: '预览库回收站', label: '漫画' }
    ]
  })

  function getTrashList(key) {
    return trashLists.value[key] || []
  }

  function getSelectedIds(key) {
    return selectedIds.value[key] || []
  }

  function getPaginationStorageKey(tabKey) {
    return `${STORAGE_KEYS.PAGINATION_STATE}:trash_${toValue(contentType)}_${tabKey}`
  }

  function getBrowseStateKey() {
    return `trash_state_${toValue(contentType)}`
  }

  function normalizePageValue(page) {
    const value = Number(page)
    if (!Number.isFinite(value) || value < 1) {
      return 1
    }
    return Math.floor(value)
  }

  function getTotalPages(tabKey) {
    const totalItems = getTrashList(tabKey).length
    return Math.max(1, Math.ceil(totalItems / pageSize.value))
  }

  function restorePageState(tabKey) {
    const saved = getItem(getPaginationStorageKey(tabKey), 1)
    currentPages.value[tabKey] = normalizePageValue(saved)
  }

  function getCurrentPage(tabKey) {
    return normalizePageValue(currentPages.value[tabKey] || 1)
  }

  function onTabPageChange(tabKey, page) {
    currentPages.value[tabKey] = normalizePageValue(page)
    setItem(getPaginationStorageKey(tabKey), currentPages.value[tabKey])
    normalizeTabPage(tabKey)
  }

  function persistBrowseState() {
    if (activeTab.value <= 0) {
      clearBrowseState(getBrowseStateKey())
      return
    }
    saveBrowseState(getBrowseStateKey(), {
      activeTab: activeTab.value
    })
  }

  function restoreBrowseState() {
    const parsed = loadBrowseState(getBrowseStateKey(), null)
    if (!parsed) {
      return
    }
    if (Number(parsed.activeTab) >= 0) {
      activeTab.value = Math.max(0, Math.floor(Number(parsed.activeTab)))
    }
  }

  function normalizeTabPage(tabKey) {
    const maxPage = getTotalPages(tabKey)
    if (getCurrentPage(tabKey) > maxPage) {
      currentPages.value[tabKey] = maxPage
      setItem(getPaginationStorageKey(tabKey), maxPage)
    }
  }

  function getPagedTrashList(tabKey) {
    const list = getTrashList(tabKey)
    const page = getCurrentPage(tabKey)
    const start = (page - 1) * pageSize.value
    const end = start + pageSize.value
    return list.slice(start, end)
  }

  function toggleItemSelection(tabKey, id) {
    if (!selectedIds.value[tabKey]) {
      selectedIds.value[tabKey] = []
    }
    toggleSelection(
      { value: selectedIds.value[tabKey] },
      id
    )
  }

  function isAllTabSelected(tabKey) {
    return isAllSelected(getSelectedIds(tabKey), getTrashList(tabKey), (item) => item.id)
  }

  function toggleTabSelectAll(tabKey) {
    const list = getTrashList(tabKey)
    if (isAllTabSelected(tabKey)) {
      selectedIds.value[tabKey] = []
      return
    }
    selectedIds.value[tabKey] = list.map(item => item.id)
  }

  async function fetchTrashList(key) {
    loading.value[key] = true
    try {
      if (key === 'home') {
        const res = await apis.comic.getTrashList()
        if (res.code === 200) {
          trashLists.value.home = res.data || []
        }
      } else if (key === 'recommendation') {
        const res = await apis.recommendation.getTrashList()
        if (res.code === 200) {
          trashLists.value.recommendation = res.data || []
        }
      } else if (key === 'video') {
        await stores.video.fetchTrashList()
        trashLists.value.video = stores.video.trashList || []
      } else if (key === 'videoRecommendation') {
        await stores.videoRecommendation.fetchTrashList()
        trashLists.value.videoRecommendation = stores.videoRecommendation.trashList || []
      }
      normalizeTabPage(key)
    } catch (e) {
      notify('获取回收站失败', 'error')
    } finally {
      loading.value[key] = false
    }
  }

  async function restoreItem(key, id) {
    try {
      let success = false

      if (key === 'video') {
        success = await stores.video.restoreFromTrash(id)
      } else if (key === 'videoRecommendation') {
        success = await stores.videoRecommendation.restoreFromTrash(id)
      } else {
        const api = key === 'home' ? apis.comic : apis.recommendation
        const res = await api.restoreFromTrash(id)
        success = res.code === 200
      }

      if (success) {
        notify('已恢复', 'success')
        trashLists.value[key] = trashLists.value[key].filter(i => i.id !== id)
        selectedIds.value[key] = selectedIds.value[key].filter(i => i !== id)
        normalizeTabPage(key)
      } else {
        notify('恢复失败', 'error')
      }
    } catch (e) {
      notify('恢复失败', 'error')
    }
  }

  async function deleteItem(key, id) {
    try {
      const ok = await confirm({
        title: '永久删除',
        message: '确定永久删除此内容吗？此操作不可恢复！',
        confirmButtonText: '永久删除',
        danger: true
      })
      if (!ok) return

      let success = false

      if (key === 'video') {
        success = await stores.video.deletePermanently(id)
      } else if (key === 'videoRecommendation') {
        success = await stores.videoRecommendation.deletePermanently(id)
      } else {
        const api = key === 'home' ? apis.comic : apis.recommendation
        const res = await api.deletePermanently(id)
        success = res.code === 200
      }

      if (success) {
        notify('已永久删除', 'success')
        trashLists.value[key] = trashLists.value[key].filter(i => i.id !== id)
        selectedIds.value[key] = selectedIds.value[key].filter(i => i !== id)
        normalizeTabPage(key)
      } else {
        notify('删除失败', 'error')
      }
    } catch (e) {
      notify('删除失败', 'error')
    }
  }

  async function batchRestore(key) {
    const ids = selectedIds.value[key] || []
    if (ids.length === 0) return

    let success = false

    if (key === 'video') {
      const results = await Promise.all(ids.map(id => stores.video.restoreFromTrash(id)))
      success = results.some(Boolean)
    } else if (key === 'videoRecommendation') {
      success = await stores.videoRecommendation.batchRestoreFromTrash(ids)
    } else {
      const api = key === 'home' ? apis.comic : apis.recommendation
      const res = await api.batchRestoreFromTrash(ids)
      success = res.code === 200
    }

    if (success) {
      notify(`已恢复 ${ids.length} 个内容`, 'success')
      trashLists.value[key] = trashLists.value[key].filter(i => !ids.includes(i.id))
      selectedIds.value[key] = []
      normalizeTabPage(key)
    } else {
      notify('恢复失败', 'error')
    }
  }

  async function batchDelete(key) {
    const ids = selectedIds.value[key] || []
    if (ids.length === 0) return

    try {
      const ok = await confirm({
        title: '永久删除',
        message: `确定永久删除 ${ids.length} 个内容吗？此操作不可恢复！`,
        confirmButtonText: '永久删除',
        danger: true
      })
      if (!ok) return

      let success = false

      if (key === 'video') {
        const results = await Promise.all(ids.map(id => stores.video.deletePermanently(id)))
        success = results.some(Boolean)
      } else if (key === 'videoRecommendation') {
        success = await stores.videoRecommendation.batchDeletePermanently(ids)
      } else {
        const api = key === 'home' ? apis.comic : apis.recommendation
        const res = await api.batchDeletePermanently(ids)
        success = res.code === 200
      }

      if (success) {
        notify(`已永久删除 ${ids.length} 个内容`, 'success')
        trashLists.value[key] = trashLists.value[key].filter(i => !ids.includes(i.id))
        selectedIds.value[key] = []
        normalizeTabPage(key)
      } else {
        notify('删除失败', 'error')
      }
    } catch (e) {
      notify('删除失败', 'error')
    }
  }

  watch(pageSize, () => {
    tabs.value.forEach(tab => normalizeTabPage(tab.key))
  })

  onMounted(async () => {
    restoreBrowseState()
    tabs.value.forEach(tab => restorePageState(tab.key))
    for (const tab of tabs.value) {
      await fetchTrashList(tab.key)
    }
  })

  watch(activeTab, () => {
    persistBrowseState()
  })

  return {
    activeTab, tabs, loading, pageSize, pageTitle, coverFit, isVideo,
    getTrashList, getSelectedIds, getPagedTrashList, getCurrentPage, onTabPageChange,
    toggleItemSelection, isAllTabSelected, toggleTabSelectAll,
    fetchTrashList, restoreItem, deleteItem, batchRestore, batchDelete
  }
}
