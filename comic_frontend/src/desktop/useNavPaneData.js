// 左侧导航要显示的数据：本地库总数、收藏和清单。窄栏和展开的侧栏共用一份，不重复请求。
import { computed, onMounted, ref, watch } from 'vue'
import { useRoute } from 'vue-router'
import { comicApi, videoApi, listApi } from '@/api'
import { useListStore, useModeStore } from '@/stores'

const MAX_LISTS = 6
const PIN_KEY = 'ulw.nav.pinnedLists'

export function useNavPaneData() {
  const route = useRoute()
  const modeStore = useModeStore()
  const listStore = useListStore()
  const isVideo = computed(() => modeStore.currentMode === 'video')

  // ---------- 数量：本地库总数
  const libraryTotal = ref(null)
  let totalLoadedAt = 0

  async function loadTotal(force = false) {
    if (!force && Date.now() - totalLoadedAt < 30000) return
    totalLoadedAt = Date.now()
    const video = isVideo.value
    try {
      const response = await (video ? videoApi : comicApi).getList({ paginate: true, page: 1, page_size: 1 })
      if (video !== isVideo.value) return
      const data = response?.data
      const total = Array.isArray(data) ? data.length : Number(data?.total)
      libraryTotal.value = Number.isFinite(total) ? total : null
    } catch (_) {
      libraryTotal.value = null
    }
  }

  function countOf(item) {
    if (item.path === '/library' && libraryTotal.value) return formatCount(libraryTotal.value)
    return ''
  }

  function formatCount(value) {
    if (value >= 10000) return `${Math.floor(value / 1000) / 10} 万`
    return String(value)
  }

  // ---------- 我的：收藏（默认清单）和自建清单
  const allLists = ref([])

  async function loadLists() {
    try {
      const response = await listApi.getListAll()
      if (response?.code === 200) allLists.value = response.data || []
    } catch (_) {
      // 读不到就先不显示，下次再试
    }
  }

  const modeLists = computed(() => {
    const type = isVideo.value ? 'video' : 'comic'
    return allLists.value.filter((list) => (list.content_type || 'comic') === type)
  })
  const favorites = computed(() => modeLists.value.find((list) => list.is_default))

  const pinned = ref(readPinned())
  function readPinned() {
    try {
      const value = JSON.parse(window.localStorage.getItem(PIN_KEY) || '[]')
      return Array.isArray(value) ? value : []
    } catch (_) {
      return []
    }
  }
  function savePinned() {
    try {
      window.localStorage.setItem(PIN_KEY, JSON.stringify(pinned.value))
    } catch (_) {
      // 写不进去就只在本次生效
    }
  }
  function togglePin(list) {
    pinned.value = pinned.value.includes(list.id)
      ? pinned.value.filter((id) => id !== list.id)
      : [...pinned.value, list.id]
    savePinned()
  }

  // 固定的排最前（按固定顺序），其余按内容多少，一共最多 6 个；空清单不占位置
  const shownLists = computed(() => {
    const custom = modeLists.value.filter((list) => !list.is_default)
    const pinnedLists = pinned.value.map((id) => custom.find((list) => list.id === id)).filter(Boolean)
    const rest = custom
      .filter((list) => !pinned.value.includes(list.id) && listCount(list) > 0)
      .sort((a, b) => listCount(b) - listCount(a))
    return [...pinnedLists, ...rest].slice(0, Math.max(MAX_LISTS, pinnedLists.length))
  })

  function listCount(list) {
    return Number(isVideo.value ? list.video_count : list.comic_count) || 0
  }

  // ---------- 刷新时机：切换漫画 / 视频、别的页面改了清单、离开导入和清单相关页面
  watch(isVideo, () => {
    libraryTotal.value = null
    loadTotal(true)
  })
  watch(() => listStore.lists, () => loadLists(), { deep: false })
  watch(() => route.name, (name, previous) => {
    const touched = ['ListManage', 'ListDetail', 'ImportCenter', 'ComicLocalImport', 'VideoLocalImport', 'ImportTasks', 'Trash']
    if (touched.includes(String(previous || ''))) {
      loadLists()
      loadTotal(true)
    } else {
      loadTotal()
    }
  })

  onMounted(() => {
    loadTotal(true)
    loadLists()
  })

  return { countOf, favorites, pinned, shownLists, listCount, togglePin }
}
