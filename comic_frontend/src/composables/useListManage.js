// 清单管理页的数据和操作（新建 / 编辑 / 删除 / 同步、从平台导入清单），手机版和桌面版共用。
// notify(message, kind)、confirm({ title, message, confirmButtonText, danger }) → Promise<boolean>
import { ref, onMounted, computed, watch } from 'vue'
import { onPageReturn } from '@/composables/useKeptPage'
import { useRouter } from 'vue-router'
import { useListStore, useModeStore, useImportTaskStore } from '@/stores'
import listApi from '@/api/list'
import { fetchProtocolPlatformOptions } from '@/utils'

export function useListManage({ notify, confirm }) {
  const router = useRouter()
  const listStore = useListStore()
  const modeStore = useModeStore()
  const importTaskStore = useImportTaskStore()

  const loading = ref(false)
  const creating = ref(false)
  const updating = ref(false)
  const showCreateDialog = ref(false)
  const showEditDialog = ref(false)
  const newListName = ref('')
  const newListDesc = ref('')
  const editListName = ref('')
  const editListDesc = ref('')
  const editingListId = ref('')

  const lists = ref([])

  const currentContentType = computed(() => modeStore.isVideoMode ? 'video' : 'comic')

  const showImportDialog = ref(false)
  const currentStep = ref(1)
  const selectedPlatform = ref('')
  const importMethod = ref('')
  const listIdInput = ref('')
  const platformLists = ref([])
  const loadingPlatformLists = ref(false)
  const selectedPlatformList = ref(null)
  const importing = ref(false)
  const syncing = ref(false)
  const availablePlatforms = ref([])

  const canGoStep3 = computed(() => {
    if (importMethod.value === 'id') {
      return listIdInput.value.trim() !== ''
    } else if (importMethod.value === 'mylist') {
      return selectedPlatformList.value !== null
    }
    return false
  })

  async function loadAvailablePlatforms() {
    try {
      const options = await fetchProtocolPlatformOptions({
        mediaType: currentContentType.value
      })
      availablePlatforms.value = options
        .filter((item) => {
          const capabilities = new Set(item.capabilities || [])
          const virtualLists = Array.isArray(item.plugin?.collections?.virtual_lists)
            ? item.plugin.collections.virtual_lists
            : []
          return (
            capabilities.has('collection.list') ||
            capabilities.has('collection.detail') ||
            capabilities.has('collection.favorites') ||
            capabilities.has('collection.favorites_basic') ||
            virtualLists.length > 0
          )
        })
        .map((item) => ({
          label: item.label,
          value: String(item.platform || '').trim().toUpperCase()
        }))
    } catch (error) {
      availablePlatforms.value = []
      console.error('加载平台列表失败', error)
    }

    if (!availablePlatforms.value.some(item => item.value === selectedPlatform.value)) {
      selectedPlatform.value = availablePlatforms.value[0]?.value || ''
    }
  }

  async function loadLists({ silent = false } = {}) {
    if (!silent) loading.value = true
    await listStore.fetchLists(currentContentType.value)
    lists.value = listStore.lists
    loading.value = false
  }

  function goToDetail(listId) {
    router.push(`/list/${listId}`)
  }

  function openEditDialog(list) {
    editingListId.value = list.id
    editListName.value = list.name
    editListDesc.value = list.desc || ''
    showEditDialog.value = true
  }

  async function createList() {
    if (!newListName.value.trim()) {
      notify('请输入清单名称', 'error')
      return
    }

    creating.value = true
    const result = await listStore.createList(newListName.value.trim(), newListDesc.value.trim(), currentContentType.value)
    creating.value = false

    if (result) {
      showCreateDialog.value = false
      newListName.value = ''
      newListDesc.value = ''
      await loadLists()
    }
  }

  async function updateList() {
    if (!editListName.value.trim()) {
      notify('请输入清单名称', 'error')
      return
    }

    updating.value = true
    const result = await listStore.updateList(
      editingListId.value,
      editListName.value.trim(),
      editListDesc.value.trim(),
      currentContentType.value
    )
    updating.value = false

    if (result) {
      showEditDialog.value = false
      await loadLists()
    }
  }

  async function confirmDelete(list) {
    const ok = await confirm({
      title: '删除清单',
      message: `确定删除清单「${list.name}」吗？清单内的内容不会被删除。`,
      confirmButtonText: '删除',
      danger: true
    })
    if (!ok) return
    const result = await listStore.deleteList(list.id, currentContentType.value)
    if (result) {
      await loadLists()
    }
  }

  function getPlatformLabel(platform) {
    const p = availablePlatforms.value.find(p => p.value === platform)
    return p ? p.label : platform
  }

  function getTargetListName() {
    const baseName = selectedPlatformList.value?.list_name || listIdInput.value
    if (currentContentType.value === 'comic' && selectedPlatform.value) {
      return `远程跟踪：${selectedPlatform.value}${baseName}`
    }
    return `远程跟踪：${baseName}`
  }

  watch(showImportDialog, (val) => {
    if (val) {
      resetImportDialog()
    }
  })

  watch(importMethod, async (val) => {
    if (val === 'mylist') {
      await loadPlatformLists()
    }
  })

  function resetImportDialog() {
    currentStep.value = 1
    selectedPlatform.value = availablePlatforms.value[0]?.value || ''
    importMethod.value = ''
    listIdInput.value = ''
    platformLists.value = []
    selectedPlatformList.value = null
  }

  async function loadPlatformLists() {
    if (!selectedPlatform.value) return

    loadingPlatformLists.value = true
    try {
      const res = await listApi.getPlatformUserLists(selectedPlatform.value)
      if (res.code === 200) {
        platformLists.value = res.data.lists || []
      } else {
        notify(res.msg || '获取清单失败', 'error')
      }
    } catch (e) {
      notify('获取清单失败', 'error')
    } finally {
      loadingPlatformLists.value = false
    }
  }

  function selectPlatformList(list) {
    selectedPlatformList.value = list
  }

  function goToStep2() {
    if (!selectedPlatform.value) return
    currentStep.value = 2
  }

  function goToStep3() {
    if (!canGoStep3.value) return

    if (importMethod.value === 'id' && !selectedPlatformList.value) {
      selectedPlatformList.value = {
        list_id: listIdInput.value.trim(),
        list_name: listIdInput.value.trim()
      }
    }

    currentStep.value = 3
  }

  async function doImport() {
    if (!selectedPlatformList.value) {
      notify('请选择清单', 'error')
      return
    }

    importing.value = true
    try {
      const created = await importTaskStore.createImportTask({
        import_type: 'by_platform_list',
        target: 'recommendation',
        content_type: currentContentType.value,
        platform: selectedPlatform.value,
        platform_list_id: selectedPlatformList.value.list_id,
        platform_list_name: selectedPlatformList.value.list_name,
        source: 'preview'
      })

      if (created) {
        notify('任务已创建', 'success')
        showImportDialog.value = false
      } else {
        notify('创建导入任务失败', 'error')
      }
    } catch (e) {
      notify('导入失败', 'error')
    } finally {
      importing.value = false
    }
  }

  async function syncList(list) {
    const ok = await confirm({
      title: '同步清单',
      message: `确定同步清单「${list.name}」吗？\n\n将从网络侧获取最新内容，新增的内容将被导入到本地。`,
      confirmButtonText: '同步'
    })
    if (!ok) return

    syncing.value = true
    try {
      const res = await listApi.syncPlatformList(list.id)

      if (res.code === 200) {
        const data = res.data
        let message = res.msg || '同步成功'
        if (data && data.imported_count !== undefined) {
          message = `同步成功，新增 ${data.imported_count} 个，跳过 ${data.skipped_count} 个`
        }
        notify(message, 'success')
        await loadLists()
      } else {
        notify(res.msg || '同步失败', 'error')
      }
    } catch (e) {
      console.error(e)
      notify('同步失败', 'error')
    } finally {
      syncing.value = false
    }
  }

  onPageReturn(() => loadLists({ silent: true }))

  onMounted(() => {
    loadLists()
    loadAvailablePlatforms()
  })

  watch(currentContentType, () => {
    loadAvailablePlatforms()
  })

  return {
    loading, creating, updating, showCreateDialog, showEditDialog,
    newListName, newListDesc, editListName, editListDesc, lists, currentContentType,
    showImportDialog, currentStep, selectedPlatform, importMethod, listIdInput, platformLists,
    loadingPlatformLists, selectedPlatformList, importing, syncing, availablePlatforms, canGoStep3,
    loadLists, goToDetail, openEditDialog, createList, updateList, confirmDelete,
    getPlatformLabel, getTargetListName, selectPlatformList, loadPlatformLists, goToStep2, goToStep3, doImport, syncList
  }
}
