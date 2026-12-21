// 存储管理页的数据和操作，手机版和桌面版共用。
// notify(message, kind)、confirm({ title, message, confirmButtonText }) → Promise<boolean>；
// showBusy / hideBusy 可选，清理期间的全屏等待提示（手机版用，桌面版看按钮上的进度圈）
import { computed, onMounted, ref } from 'vue'
import { useRouter } from 'vue-router'
import { configApi } from '@/api'
import { useModeStore } from '@/stores'

export function useStorageManage({ notify, confirm, showBusy = () => {}, hideBusy = () => {} }) {
  const router = useRouter()
  const modeStore = useModeStore()

  const loading = ref(false)
  const rankingLoading = ref(false)
  const overview = ref(null)
  const rankingData = ref({})
  const rankingTotals = ref({})
  const rankingLoadedKeys = ref(new Set())
  const activeRanking = ref('local_comics')
  const clearingType = ref('')

  const total = computed(() => overview.value?.total || { size_bytes: 0, size_label: '0 B', file_count: 0 })
  const disk = computed(() => overview.value?.disk || {})
  const modules = computed(() => Array.isArray(overview.value?.modules) ? overview.value.modules : [])
  const rankings = computed(() => rankingData.value || {})
  const notes = computed(() => Array.isArray(overview.value?.notes) ? overview.value.notes : [])
  const moduleCount = computed(() => modules.value.filter((item) => Number(item.size_bytes || 0) > 0).length)

  function rankingTotalLabel(key) {
    return Object.prototype.hasOwnProperty.call(rankingTotals.value, key) ? rankingTotals.value[key] : '按需'
  }

  const rankingTabs = computed(() => [
    { key: 'local_comics', label: '本地漫画', count: rankingTotalLabel('local_comics') },
    { key: 'local_videos', label: '本地视频', count: rankingTotalLabel('local_videos') },
    { key: 'preview_comics', label: '预览漫画', count: rankingTotalLabel('preview_comics') },
    { key: 'preview_videos', label: '预览视频', count: rankingTotalLabel('preview_videos') },
    { key: 'other', label: '其他文件', count: rankingTotalLabel('other') },
  ])

  const activeRankingItems = computed(() => {
    const items = rankings.value?.[activeRanking.value]
    return Array.isArray(items) ? items : []
  })

  const isActiveRankingLoaded = computed(() => rankingLoadedKeys.value.has(activeRanking.value))

  const donutStyle = computed(() => {
    const totalSize = Number(total.value.size_bytes || 0)
    const visibleModules = modules.value.filter((item) => Number(item.size_bytes || 0) > 0)
    if (totalSize <= 0 || visibleModules.length === 0) {
      return { background: 'conic-gradient(rgba(139, 152, 173, 0.26) 0deg 360deg)' }
    }

    let cursor = 0
    const segments = visibleModules.map((module, index) => {
      const size = Number(module.size_bytes || 0)
      const start = cursor
      const width = index === visibleModules.length - 1 ? Math.max(0, 360 - cursor) : Math.max(1, (size / totalSize) * 360)
      cursor = Math.min(360, cursor + width)
      return `${module.color || '#8b98ad'} ${start.toFixed(2)}deg ${cursor.toFixed(2)}deg`
    })
    return { background: `conic-gradient(${segments.join(', ')})` }
  })

  const localContentSizeLabel = computed(() => {
    const size = modules.value
      .filter((item) => ['local_comics', 'local_videos'].includes(item.key))
      .reduce((sum, item) => sum + Number(item.size_bytes || 0), 0)
    return formatBytes(size)
  })

  const clearableSizeLabel = computed(() => {
    const size = modules.value
      .filter((item) => item.clearable)
      .reduce((sum, item) => sum + Number(item.size_bytes || 0), 0)
    return formatBytes(size)
  })

  function formatBytes(bytes) {
    const value = Number(bytes || 0)
    if (!Number.isFinite(value) || value <= 0) {
      return '0 B'
    }
    const units = ['B', 'KB', 'MB', 'GB', 'TB']
    let size = value
    let index = 0
    while (size >= 1024 && index < units.length - 1) {
      size /= 1024
      index += 1
    }
    if (index === 0) {
      return `${Math.round(size)} B`
    }
    return `${size >= 10 ? size.toFixed(1) : size.toFixed(2)} ${units[index]}`
  }

  function breakdownPercent(module, part) {
    const totalSize = Number(module?.size_bytes || 0)
    const size = Number(part?.size_bytes || 0)
    if (totalSize <= 0 || size <= 0) return '0%'
    return `${Math.max(2, (size / totalSize) * 100)}%`
  }

  function modulePercent(module) {
    const totalSize = Number(total.value.size_bytes || 0)
    const size = Number(module?.size_bytes || 0)
    if (totalSize <= 0 || size <= 0) {
      return '0%'
    }
    return `${Math.max(1, Math.round((size / totalSize) * 100))}%`
  }

  function moduleRoute(module) {
    const routes = {
      local_comics: { name: 'Library', mode: 'comic' },
      local_videos: { name: 'Library', mode: 'video' },
      comic_preview_cache: { name: 'Preview', mode: 'comic' },
      video_images: { name: 'Library', mode: 'video' },
      local_video_previews: { name: 'Library', mode: 'video' },
      video_preview_page_cache: { name: 'Preview', mode: 'video' },
    }
    return routes[module?.key] || null
  }

  function goModule(module) {
    const target = moduleRoute(module)
    if (!target) {
      return
    }
    modeStore.setMode(target.mode)
    router.push({ name: target.name })
  }

  function goRankingItem(item) {
    const contentType = String(item?.content_type || '').toLowerCase()
    if (!['comic', 'video'].includes(contentType)) {
      return
    }
    const source = String(item?.source || '').toLowerCase()
    const id = String(item?.id || '').trim()
    if (!id) {
      return
    }
    if (contentType === 'video') {
      router.push({ name: source === 'preview' ? 'VideoRecommendationDetail' : 'VideoDetail', params: { id } })
      return
    }
    router.push({ name: source === 'preview' ? 'RecommendationDetail' : 'ComicDetail', params: { id } })
  }

  async function loadOverview() {
    loading.value = true
    try {
      const response = await configApi.getStorageOverview()
      if (response?.code === 200) {
        overview.value = response.data || {}
        return
      }
      notify(response?.msg || '加载存储信息失败', 'error')
    } catch (error) {
      console.error('load storage overview failed:', error)
      notify('加载存储信息失败', 'error')
    } finally {
      loading.value = false
    }
  }

  async function loadActiveRanking() {
    const category = activeRanking.value
    rankingLoading.value = true
    try {
      const response = await configApi.getStorageRanking({ category, limit: 12 })
      if (response?.code === 200) {
        const items = Array.isArray(response.data?.items) ? response.data.items : []
        rankingData.value = {
          ...rankingData.value,
          [category]: items,
        }
        rankingTotals.value = {
          ...rankingTotals.value,
          [category]: Number(response.data?.total ?? items.length),
        }
        rankingLoadedKeys.value = new Set([...rankingLoadedKeys.value, category])
        return
      }
      notify(response?.msg || '查询排行失败', 'error')
    } catch (error) {
      console.error('load storage ranking failed:', error)
      notify('查询排行失败', 'error')
    } finally {
      rankingLoading.value = false
    }
  }

  const CLEAR_CONFIRM_MESSAGES = {
    local_video_preview: '将删除本地库视频已下载的预览片段（只删 hls 目录和 preview.* 文件，不动视频源文件、封面和截图），之后可在视频详情页点「更新预览视频」重新下载。确定继续吗？',
    video_preview_page_cache: '将清理预览库视频的本地封面、截图和预览视频缓存，并重置对应本地缓存字段。确定继续吗？',
    comic_preview_cache: '将清理预览库已缓存的漫画页面，下次打开时会重新缓存。确定继续吗？',
    video_cache: '将删除进度条截图和提取的内嵌字幕，之后播放时会重新生成，不动视频文件和封面。确定继续吗？',
    comic_anim_cache: '将删除漫画动图转成的 WebP，之后看到动图时会重新转（转好前先显示原图，会慢一些）。确定继续吗？',
    cache: '将清理订阅封面、缩略图等临时缓存；进行中的本地导入会话会保留。确定继续吗？',
  }

  async function confirmClearModule(module) {
    if (!module?.cache_type) {
      return
    }
    confirm({
      title: `清理${module.label}`,
      message: CLEAR_CONFIRM_MESSAGES[module.cache_type] || '只会清理缓存目录，不会删除本地库真实内容。确定继续吗？',
      confirmButtonText: '清理',
    }).then((ok) => { if (ok) clearModule(module) })
  }

  async function clearModule(module) {
    clearingType.value = module.cache_type
    showBusy('正在清理…')
    try {
      const response = await configApi.clearSpecificCache(module.cache_type)
      hideBusy()
      if (response?.code === 200) {
        const freed = response?.data?.freed_size_mb ?? 0
        notify(`已释放 ${freed} MB`, 'success')
        rankingData.value = {}
        rankingTotals.value = {}
        rankingLoadedKeys.value = new Set()
        await loadOverview()
        return
      }
      notify(response?.msg || '清理失败', 'error')
    } catch (error) {
      hideBusy()
      console.error('clear storage cache failed:', error)
      notify('清理失败', 'error')
    } finally {
      clearingType.value = ''
    }
  }

  onMounted(loadOverview)

  return {
    loading, rankingLoading, activeRanking, clearingType,
    total, disk, modules, notes, moduleCount, rankingTabs, activeRankingItems, isActiveRankingLoaded,
    donutStyle, localContentSizeLabel, clearableSizeLabel,
    breakdownPercent, modulePercent, moduleRoute, goModule, goRankingItem,
    loadOverview, loadActiveRanking, confirmClearModule
  }
}
