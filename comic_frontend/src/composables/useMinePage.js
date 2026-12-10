// 「管理」页（库统计、各入口、退出登录）的数据和操作，手机版和桌面版共用。
// notify(message, kind)、confirm({ title, message, confirmButtonText }) → Promise<boolean> 由页面传入
import { ref, computed, onMounted, watch } from 'vue'
import { onPageReturn } from '@/composables/useKeptPage'
import { useRouter } from 'vue-router'
import { useTagStore, useListStore, useModeStore, useImportTaskStore } from '@/stores'
import { useAuthStore } from '@/stores/auth'
import { useDevice } from '@/composables/useDevice'
import { comicApi, videoApi, historyApi } from '@/api'
import { desktopReady } from '@/runtime/desktopShell'
import { androidShellInfo, isAndroidShell, openAndroidConnect } from '@/runtime/androidShell'
import { iosPost, isIosApp } from '@/runtime/iosShell'
import { nativeMine } from '@/runtime/iosNative'

export function useMinePage({ notify, confirm }) {
  const connectedServer = isAndroidShell
    ? String(androidShellInfo().server || '').replace(/^https?:\/\//, '')
    : window.location.host

  function switchServer() {
    if (isIosApp) iosPost('connect')
    else openAndroidConnect()
  }
  const router = useRouter()
  const modeStore = useModeStore()
  const authStore = useAuthStore()
  const tagStore = useTagStore()
  const listStore = useListStore()
  const importTaskStore = useImportTaskStore()
  const { isMobile } = useDevice()

  const isVideoMode = computed(() => modeStore.isVideoMode)
  const authEnabled = computed(() => authStore.enabled)
  const currentModeText = computed(() => authStore.mode === 'normal' ? '正常空间' : '隐私空间')

  // State

  // Stats：全部是整个库的总数，不跟本地库当前页 / 筛选走。
  // 内容数、历史数单独向后端要总数，不去读也不去改本地库的列表 store（那里只有当前页）。
  const contentTotal = ref(null)
  const historyTotal = ref(null)

  const stats = computed(() => ({
    count: contentTotal.value === null ? '—' : contentTotal.value,
    read: historyTotal.value === null ? '—' : historyTotal.value,
    tags: isVideoMode.value ? tagStore.videoTags.length : tagStore.tags.length,
    lists: listStore.lists.length
  }))

  async function loadContentTotal() {
    const api = isVideoMode.value ? videoApi : comicApi
    try {
      const response = await api.getList({ paginate: true, page: 1, page_size: 1 })
      const data = response?.data
      const total = Array.isArray(data) ? data.length : Number(data?.total)
      contentTotal.value = Number.isFinite(total) ? total : null
    } catch (_) {
      contentTotal.value = null
    }
  }

  async function loadHistoryTotal() {
    try {
      const response = await historyApi.list(isVideoMode.value ? 'video' : 'comic')
      const data = response?.data
      const total = Number(data?.total ?? (Array.isArray(data?.items) ? data.items.length : NaN))
      historyTotal.value = Number.isFinite(total) ? total : null
    } catch (_) {
      historyTotal.value = null
    }
  }

  function loadGlobalStats() {
    loadContentTotal()
    loadHistoryTotal()
    loadTrashCount()
    tagStore.fetchTags(isVideoMode.value ? 'video' : 'comic')
  }

  const tagManagePath = '/tags'

  const favoritesPath = computed(() => (
    isVideoMode.value ? '/list/list_favorites_video' : '/list/list_favorites_comic'
  ))

  const favoritesCount = computed(() => {
    const list = listStore.favoritesList
    if (!list) return '—'
    return Number(isVideoMode.value ? (list.video_count || 0) : (list.comic_count || 0))
  })

  const trashCount = ref(null)

  const statCards = computed(() => [
    { key: 'count', icon: 'photo-o', value: stats.value.count, label: '内容', to: '/library', hint: '进入本地库' },
    { key: 'read', icon: 'bookmark-o', value: stats.value.read, label: '历史', to: '/history', hint: '进入浏览历史' },
    { key: 'tags', icon: 'label-o', value: stats.value.tags, label: '标签', to: tagManagePath, hint: '进入标签管理' },
    { key: 'lists', icon: 'orders-o', value: stats.value.lists, label: '清单', to: '/lists', hint: '进入清单管理' },
    { key: 'favorites', icon: 'star-o', value: favoritesCount.value, label: '收藏', to: favoritesPath.value, hint: '进入收藏' },
    { key: 'trash', icon: 'delete-o', value: trashCount.value === null ? '—' : trashCount.value, label: '回收站', to: '/trash', hint: '进入回收站' }
  ])

  async function loadTrashCount() {
    try {
      const api = isVideoMode.value ? videoApi : comicApi
      const response = await api.getTrashList()
      const data = response?.data
      const items = Array.isArray(data) ? data : (Array.isArray(data?.list) ? data.list : [])
      trashCount.value = items.length
    } catch (_) {
      trashCount.value = null
    }
  }

  function openStat(item) {
    if (!item?.to) return
    router.push(item.to)
  }

  const activeTaskCount = computed(() => importTaskStore.activeTaskCount)
  const appVersionLabel = computed(() => String(import.meta.env.VITE_APP_VERSION || '0.0.0').trim() || '0.0.0')

  async function handleLogout() {
    const ok = await confirm({
      title: '退出登录',
      message: '确定退出登录吗？退出后将进入隐私空间。',
      confirmButtonText: '退出',
      cancelButtonText: '取消'
    })
    if (!ok) return

    try {
      await authStore.logout()
      notify('已退出登录', 'success')
    } catch (e) {
      notify('退出失败', 'error')
      return
    }

    // 跳转到登录页
    router.replace('/login')
  }

  // 从二级页面回来时更新数量
  onPageReturn(() => {
    loadGlobalStats()
    listStore.fetchLists()
  })

  // Init
  onMounted(() => {
    if (nativeMine) return
    loadGlobalStats()
    listStore.fetchLists()
    importTaskStore.fetchTasks()
  })

  watch(() => modeStore.currentMode, () => {
    loadGlobalStats()
  })

  return {
    nativeMine, desktopReady, isAndroidShell, isIosApp, isMobile,
    connectedServer, switchServer,
    isVideoMode, authEnabled, currentModeText,
    statCards, openStat, activeTaskCount, appVersionLabel, handleLogout
  }
}
