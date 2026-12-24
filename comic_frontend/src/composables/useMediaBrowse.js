import { ref, computed, watch, onActivated, onDeactivated, onMounted, onUnmounted, nextTick } from 'vue'
import { useRouter, useRoute } from 'vue-router'
import { notify } from '@/composables/uiFeedback'
import { askConfirm } from '@/utils/askConfirm'
import { useModeStore, useTagStore, useListStore, useConfigStore } from '@/stores'
import { uiStateApi } from '@/api'
import { stepsBackTo } from '@/runtime/pageHistory'
import { holdPage } from '@/runtime/pageReady'
import { useDevice } from '@/composables/useDevice'
import { useForeground } from '@/composables/useForeground'
import { usePersistentPage } from '@/composables/useClientPagination'
import { toBackendUrl } from '@/utils/url'
import { getItem, setItem } from '@/utils/storage'
import { videoApi } from '@/api/video'
import { MEDIA_FILTERS, VIDEO_KINDS, emptyMediaFilters } from '@/utils/videoKind'
import {
  clearBrowseState,
  buildSortOptions,
  buildUiStateScope,
  DEFAULT_CONFIG,
  debounce,
  decodeSortSelection,
  encodeSortSelection,
  getOrCreateUiStateClientId,
  isAllSelected,
  isDefaultSortState,
  loadBrowseState,
  normalizeSortOrder,
  saveBrowseState,
  toggleSelectAll
} from '@/utils'

/**
 * 本地库 / 预览库共用的浏览逻辑：搜索、筛选、排序、分页、批量选择、加入清单、状态记忆。
 * 界面在 components/library/MediaBrowsePage.vue。
 *
 * config：
 * - scope             状态记忆用的名字（library / preview）
 * - source            加清单、收藏时的来源（local / preview）
 * - videoKinds        视频分成影片 / 普通视频，普通视频按文件夹浏览
 * - enhancedFilters   后端是否支持阅读状态三态、版本标签、未评分
 * - getStore(isVideo) / getItems(isVideo) / fetchList(isVideo, force, params)
 * - detailRoutes      { comic, video } 详情页路由名
 * - texts             { searchPlaceholder(isVideo), emptyTitle(isVideo), emptyHint }
 * - onReady()         首次加载完成后
 */
export function useMediaBrowse(config) {
  const router = useRouter()
  const route = useRoute()
  const modeStore = useModeStore()
  const tagStore = useTagStore()
  const listStore = useListStore()
  const configStore = useConfigStore()

  const { isDesktop } = useDevice()

  const showSortPanel = ref(false)
  const showFilterPanel = ref(false)
  const showBatchListPopup = ref(false)
  const showCustomOrderEditor = ref(false)
  const isManageMode = ref(false)
  const selectedIds = ref([])
  const selectedItemMap = ref({})
  const batchSelectedListIds = ref([])
  const searchKeyword = ref('')
  const includeTags = ref([])
  const excludeTags = ref([])
  const selectedAuthors = ref([])

  // 片商筛选（仅视频，来自详情页点击片商跳转）
  const selectedMakers = ref([])

  // 系列筛选（漫画 / 视频，筛选里选，或从详情页点击系列跳转）
  const selectedSeries = ref([])
  const selectedListIds = ref([])
  const minScore = ref(0)

  // 阅读状态（仅漫画）：unread / reading / read，多选；旧版的「仅未读」恢复成 ['unread']
  const readingStatus = ref([])

  // 版本标签：漫画 汉化 / 无修正，视频 LTX去码 / 普通去码 / 无码；'__none__' = 无标记
  const selectedBadges = ref([])
  const unratedOnly = ref(false)

  const READING_STATUS_TEXT = { unread: '未读', reading: '在读', read: '已读' }

  // 视频分类（空 = 全部）；普通视频独有的：平铺 / 按文件夹、时长等筛选
  const videoKind = ref('')
  const flatFolders = ref(false)
  const mediaFilters = ref(emptyMediaFilters())
  // 列表取回来以后才换成新的版式和文件夹，免得旧内容先用新版式闪一下
  const shownKind = ref('')
  const shownFolder = ref('')
  const folders = ref([])
  // 当前文件夹里的视频上次看到第几集
  const folderLastWatched = ref(null)
  // 每一类各记一份：条件（filters / page / folder）和列表
  let kindStates = {}
  const kindLists = {}

  const currentSortField = ref('')
  const currentSortOrder = ref('desc')
  const suppressSearchStateWatch = ref(false)
  const customOrderItems = ref([])
  const pageWatchReady = ref(false)
  const skipNextPageFetch = ref(false)
  const selectionScopeItems = ref([])

  const mediaViewMode = computed(() => modeStore.mediaViewMode)
  const initVersion = ref(0)

  const uiStateClientId = getOrCreateUiStateClientId()

  const viewModeOptions = [
    { value: 'large', label: '大图', tip: '大图：封面最大，每行最少' },
    { value: 'medium', label: '中图', tip: '中图：封面和信息兼顾' },
    { value: 'small', label: '小图', tip: '小图：一屏看更多封面' },
    { value: 'list', label: '列表', tip: '列表：小封面 + 完整信息，按行排列' }
  ]

  function getUiStateScope() {
    return buildUiStateScope(`${config.scope}_state`, isVideoMode.value)
  }

  // 不支持阅读状态三态的页面只有「仅未读」
  const unreadOnly = computed({
    get: () => readingStatus.value.includes('unread'),
    set: (value) => { readingStatus.value = value ? ['unread'] : [] }
  })

  function setStoreSort(field, order) {
    const store = currentStore.value
    const setter = store.setSortState || store.setSortType
    setter?.(field, order)
  }

  function isSortFieldSupported(sortField) {
    const normalized = String(sortField || '').trim()
    if (!normalized) {
      return true
    }
    if (normalized === 'name' || normalized === 'random' || normalized === 'custom') {
      return true
    }
    if (normalized === 'date') {
      return isVideoMode.value
    }
    if (normalized === 'duration' || normalized === 'resolution') {
      return isGeneral.value
    }
    return normalized === 'create_time' || normalized === 'score' || normalized === 'composite'
  }

  /** 当前这一类的搜索、筛选和排序 */
  function currentFilterState() {
    const state = {
      searchKeyword: String(searchKeyword.value || '').trim(),
      includeTags: includeTags.value,
      excludeTags: excludeTags.value,
      selectedAuthors: selectedAuthors.value,
      selectedMakers: selectedMakers.value,
      selectedSeries: selectedSeries.value,
      selectedListIds: selectedListIds.value,
      minScore: minScore.value,
      readingStatus: readingStatus.value,
      badges: selectedBadges.value,
      unratedOnly: unratedOnly.value
    }
    if (!isDefaultSortState(currentSortField.value, currentSortOrder.value)) {
      state.sortField = currentSortField.value
      state.sortOrder = currentSortOrder.value
    }
    if (showKinds.value && flatFolders.value) state.flatFolders = true
    if (isGeneral.value) state.mediaFilters = mediaFilters.value
    return state
  }

  function isEmptyFilterState(state) {
    const { searchKeyword: keyword, mediaFilters: media, minScore: score, ...rest } = state
    return !keyword && !(Number(score) > 0) &&
      Object.values(media || {}).every((value) => value.length === 0) &&
      Object.values(rest).every((value) => (Array.isArray(value) ? value.length === 0 : !value))
  }

  function buildPersistedStatePayload() {
    const payload = currentFilterState()
    let empty = isEmptyFilterState(payload)
    if (showKinds.value) {
      if (videoKind.value) {
        payload.videoKind = videoKind.value
        empty = false
      }
      const others = {}
      Object.entries(kindStates).forEach(([kind, state]) => {
        if (kind !== videoKind.value && !isEmptyFilterState(state.filters)) others[kind] = { filters: state.filters }
      })
      if (Object.keys(others).length > 0) {
        payload.kindStates = others
        empty = false
      }
    }
    return empty ? null : payload
  }

  function applyFilterState(state) {
    searchKeyword.value = String(state.searchKeyword || '').trim()
    includeTags.value = state.includeTags || []
    excludeTags.value = state.excludeTags || []
    selectedAuthors.value = state.selectedAuthors || []
    selectedMakers.value = Array.isArray(state.selectedMakers) ? state.selectedMakers : []
    selectedSeries.value = Array.isArray(state.selectedSeries) ? state.selectedSeries : []
    selectedListIds.value = state.selectedListIds || []
    minScore.value = Number(state.minScore) > 0 ? Number(state.minScore) : 0
    readingStatus.value = Array.isArray(state.readingStatus)
      ? state.readingStatus
      : (state.unreadOnly ? ['unread'] : [])
    selectedBadges.value = Array.isArray(state.badges) ? state.badges : []
    unratedOnly.value = Boolean(state.unratedOnly)
    flatFolders.value = Boolean(state.flatFolders)
    mediaFilters.value = { ...emptyMediaFilters(), ...state.mediaFilters }
    currentSortField.value = isSortFieldSupported(state.sortField) ? String(state.sortField || '').trim() : ''
    currentSortOrder.value = normalizeSortOrder(state.sortOrder)
    setStoreSort(currentSortField.value || null, currentSortOrder.value)
  }

  function buildLocalBrowseStatePayload() {
    const payload = buildPersistedStatePayload() || {}
    if (currentPage.value > 1) {
      payload.currentPage = currentPage.value
    }
    return Object.keys(payload).length > 0 ? payload : null
  }

  function persistLocalBrowseState() {
    const payload = buildLocalBrowseStatePayload()
    if (!payload) {
      clearBrowseState(getUiStateScope())
      return
    }
    saveBrowseState(getUiStateScope(), payload)
  }

  async function persistViewState() {
    const payload = buildPersistedStatePayload()
    persistLocalBrowseState()
    if (!payload) {
      await uiStateApi.clear(getUiStateScope(), uiStateClientId)
      return
    }
    await uiStateApi.save(getUiStateScope(), payload, uiStateClientId)
  }

  async function restoreViewState() {
    suppressSearchStateWatch.value = true
    let parsed = loadBrowseState(getUiStateScope(), null)
    if (!parsed) {
      const response = await uiStateApi.get(getUiStateScope(), uiStateClientId)
      parsed = response?.data?.state
    }
    const state = parsed || {}
    if (showKinds.value) {
      videoKind.value = VIDEO_KINDS.some((kind) => kind.value === state.videoKind) ? state.videoKind : ''
      kindStates = { ...state.kindStates, ...kindStates }
    } else {
      videoKind.value = ''
    }
    applyFilterState(state)
    if (Number(state.currentPage) >= 1) {
      currentPage.value = Math.max(1, Math.floor(Number(state.currentPage)))
    }
    suppressSearchStateWatch.value = false
    return Boolean(parsed)
  }

  function sanitizeFilterStateForCurrentMode() {
    const availableTagIds = new Set(availableTags.value.map((item) => item.id))
    includeTags.value = includeTags.value.filter((tagId) => availableTagIds.has(tagId))
    excludeTags.value = excludeTags.value.filter((tagId) => availableTagIds.has(tagId))
  }

  function buildListQueryParams(options = {}) {
    const params = {
      paginate: 1,
      summary: 1,
      page: currentPage.value,
      page_size: pageSize.value,
    }
    if (options.includeAvailableAuthors) {
      params.include_available_authors = 1
    }

    if (currentSortField.value) {
      params.sort_type = currentSortField.value
      params.sort_order = currentSortOrder.value
    }
    if (String(searchKeyword.value || '').trim()) {
      params.keyword = String(searchKeyword.value || '').trim()
    }
    if (includeTags.value.length > 0) {
      params.include_tag_ids = [...includeTags.value]
    }
    if (excludeTags.value.length > 0) {
      params.exclude_tag_ids = [...excludeTags.value]
    }
    if (selectedAuthors.value.length > 0) {
      params.authors = [...selectedAuthors.value]
    }
    if (isVideoMode.value && selectedMakers.value.length > 0) {
      params.makers = [...selectedMakers.value]
    }
    if (selectedSeries.value.length > 0 && (config.enhancedFilters || isVideoMode.value)) {
      params.series = [...selectedSeries.value]
    }
    if (selectedListIds.value.length > 0) {
      params.list_ids = [...selectedListIds.value]
    }
    if (Number(minScore.value) > 0) {
      params.min_score = Number(minScore.value)
    }
    if (readingStatus.value.length > 0 && !isVideoMode.value) {
      if (config.enhancedFilters) params.reading_status = [...readingStatus.value]
      else if (readingStatus.value.includes('unread')) params.unread_only = 1
    }
    if (selectedBadges.value.length > 0) {
      params.badges = [...selectedBadges.value]
    }
    if (unratedOnly.value) {
      params.unrated_only = 1
    }
    if (showKinds.value && videoKind.value) {
      params.video_kind = videoKind.value
    }
    if (isGeneral.value) {
      if (folder.value) params.folder = folder.value
      if (folderView.value) params.folder_direct = 1
      MEDIA_FILTERS.forEach(({ key }) => {
        if (mediaFilters.value[key].length > 0) params[key] = [...mediaFilters.value[key]]
      })
    }
    return params
  }

  function buildCustomOrderQueryParams() {
    return {
      sort_type: 'custom',
      sort_order: currentSortOrder.value,
    }
  }

  function buildSelectionScopeQueryParams() {
    const params = buildListQueryParams()
    delete params.paginate
    delete params.page
    delete params.page_size
    delete params.include_available_authors
    return params
  }

  const isVideoMode = computed(() => modeStore.isVideoMode)

  const showKinds = computed(() => Boolean(config.videoKinds) && isVideoMode.value)
  const isGeneral = computed(() => showKinds.value && videoKind.value === 'general')
  // 当前文件夹放在地址栏里，系统的返回键就能退回上一级
  const folder = computed(() => (isGeneral.value ? String(route.query.folder || '') : ''))
  // 一级一级看文件夹；搜索、筛选时改成把当前文件夹里的（含子文件夹）全列出来
  const folderView = computed(() => (
    isGeneral.value && !flatFolders.value && !String(searchKeyword.value || '').trim() && activeFilters.value.length === 0
  ))
  const kindOptions = computed(() => {
    const counts = filterFacets.value.video_kinds
    return VIDEO_KINDS.map((kind) => ({
      ...kind,
      count: counts ? (kind.value ? counts[kind.value] : counts.movie + counts.general) : undefined
    }))
  })
  const folderCrumbs = computed(() => {
    const parts = shownFolder.value.split('/').filter(Boolean)
    return [
      { name: '全部文件夹', path: '' },
      ...parts.map((name, index) => ({ name, path: parts.slice(0, index + 1).join('/') }))
    ]
  })

  const currentStore = computed(() => config.getStore(isVideoMode.value))

  const items = computed(() => config.getItems(isVideoMode.value))

  const displayItems = computed(() => {
    return items.value
  })

  const showCustomSortBanner = computed(() => {
    return currentSortField.value === 'custom' && totalItems.value > 1
  })

  const orderEditorItems = computed(() => {
    return customOrderItems.value.map((item) => ({
      id: item.id,
      title: item.title || item.name || item.id,
      cover: resolveOrderCover(item),
      platformLabel: item.plugin_name || item.platform || item.plugin_id || '',
    }))
  })

  const paginationStorageKey = computed(() => `${config.scope}_${isVideoMode.value ? 'video' : 'comic'}`)

  const pageSize = computed(() => {
    const size = Number(configStore.listPageSize)
    if (Number.isFinite(size) && size > 0) {
      return size
    }
    return DEFAULT_CONFIG.LIST_PAGE_SIZE
  })

  const {
    currentPage,
    goFirst,
    ensureWithinRange,
  } = usePersistentPage(paginationStorageKey)

  const totalItems = computed(() => Number(currentStore.value.queryTotalCount) || 0)

  const pagedItems = computed(() => {
    if (items.value.length > pageSize.value && totalItems.value === items.value.length) {
      const start = (currentPage.value - 1) * pageSize.value
      return items.value.slice(start, start + pageSize.value)
    }
    return items.value
  })

  async function applyFilters(options = {}) {
    const shouldResetPage = options.resetPage !== false
    const shouldClosePanel = options.closePanel !== false
    const shouldPersistState = options.persist !== false
    if (shouldResetPage) {
      clearSelection()
      skipNextPageFetch.value = currentPage.value !== 1
      goFirst()
    }
    await loadData()
    if (shouldPersistState) {
      await persistViewState()
    }
    if (shouldClosePanel) {
      showFilterPanel.value = false
    }
  }

  // 骨架屏只在没内容时显示（从开始初始化就显示，不先闪「暂无内容」）；
  // 有内容时搜索、翻页、刷新都留着旧内容，等得久了才变淡；切换漫画 / 视频时连变淡都不用
  const initializing = ref(true)
  const keepContent = ref(false)
  const isLoading = computed(() => items.value.length === 0 && !(isVideoMode.value && folders.value.length) && (currentStore.value.loading || initializing.value))
  const isRefreshing = computed(() => items.value.length > 0 && currentStore.value.loading && !keepContent.value)

  const searchPlaceholder = computed(() => config.texts.searchPlaceholder(isVideoMode.value))

  const emptyTitle = computed(() => (isGeneral.value ? '暂无普通视频' : config.texts.emptyTitle(isVideoMode.value)))

  const emptyDescription = computed(() => (
    String(searchKeyword.value || '').trim() || activeFilters.value.length > 0
      ? '没有找到匹配的内容'
      : (isGeneral.value ? '在「导入 → 文件夹同步」里添加文件夹时，类型选「普通视频」' : config.texts.emptyHint)
  ))

  const sortOptions = computed(() => buildSortOptions(isVideoMode.value, isGeneral.value))

  async function onSortConfirm({ selectedOptions }) {
    showSortPanel.value = false
    try {
      const selectedValue = selectedOptions?.[0]?.value || 'default'
      const nextSort = decodeSortSelection(selectedValue)
      currentSortField.value = isSortFieldSupported(nextSort.sortField) ? nextSort.sortField : ''
      currentSortOrder.value = nextSort.sortOrder
      setStoreSort(currentSortField.value || null, currentSortOrder.value)
      clearSelection()
      skipNextPageFetch.value = currentPage.value !== 1
      goFirst()

      const customSortSelected = currentSortField.value === 'custom'
      await loadData(true)
      await persistViewState()
      if (customSortSelected) {
        await openCustomOrderEditor()
      }
    } catch (e) {
      console.error('排序失败:', e)
      notify('排序失败', 'error')
    }
  }

  function resolveOrderCover(item) {
    const candidate = String(item?.cover_path_local || item?.cover_path || '').trim()
    return candidate ? toBackendUrl(candidate) : ''
  }

  async function openCustomOrderEditor() {
    if (!showCustomSortBanner.value) {
      return
    }
    try {
      const result = await currentStore.value.fetchCustomOrderItems?.(buildCustomOrderQueryParams())
      customOrderItems.value = Array.isArray(result) ? result : []
      showCustomOrderEditor.value = true
    } catch (error) {
      console.error('加载自定义顺序失败:', error)
      notify('加载自定义顺序失败', 'error')
    }
  }

  async function saveCustomOrder(itemIds) {
    try {
      const response = await currentStore.value.saveCustomOrder?.(itemIds)
      if (!response || response.code !== 200) {
        notify(response?.msg || response?.message || '保存自定义顺序失败', 'error')
        return
      }

      showCustomOrderEditor.value = false
      customOrderItems.value = []
      await loadData(true)
      goFirst()
      await persistViewState()
      notify('自定义顺序已保存', 'success')
    } catch (error) {
      console.error('保存自定义顺序失败:', error)
      notify('保存自定义顺序失败', 'error')
    }
  }

  const availableTags = computed(() => {
    return isVideoMode.value ? tagStore.videoTags : tagStore.tags
  })

  // 筛选面板里的标签：影片、普通视频各自只列用到的
  const filterTags = computed(() => {
    const counts = showKinds.value && videoKind.value ? filterFacets.value.video_kind_tags?.[videoKind.value] : null
    if (!counts) return availableTags.value
    return availableTags.value
      .filter(({ id }) => counts[id] || includeTags.value.includes(id) || excludeTags.value.includes(id))
      .map((tag) => ({ ...tag, video_count: counts[tag.id] || 0 }))
  })

  const availableMakers = computed(() => (isVideoMode.value ? (currentStore.value.availableMakers || []) : []))

  const filterFacets = computed(() => currentStore.value.filterFacets || {})

  const availableAuthors = computed(() => currentStore.value.availableAuthors || [])

  const availableLists = computed(() => {
    const contentType = isVideoMode.value ? 'video' : 'comic'
    return listStore.lists
      .filter(list => list.content_type === contentType)
      .map(list => ({
        ...list,
        item_count: list.item_ids?.length || 0
      }))
  })

  const activeFilters = computed(() => {
    const filters = []

    includeTags.value.forEach(tagId => {
      const tag = availableTags.value.find(item => item.id === tagId)
      filters.push({
        id: `include-${tagId}`,
        type: 'includeTag',
        value: tagId,
        label: `包含: ${tag?.name || tagId}`
      })
    })

    excludeTags.value.forEach(tagId => {
      const tag = availableTags.value.find(item => item.id === tagId)
      filters.push({
        id: `exclude-${tagId}`,
        type: 'excludeTag',
        value: tagId,
        label: `排除: ${tag?.name || tagId}`
      })
    })

    selectedAuthors.value.forEach(author => {
      filters.push({
        id: `author-${author}`,
        type: 'author',
        value: author,
        label: `${isVideoMode.value ? '演员' : '作者'}: ${author}`
      })
    })

    if (isVideoMode.value) {
      selectedMakers.value.forEach(maker => {
        filters.push({
          id: `maker-${maker}`,
          type: 'maker',
          value: maker,
          label: `片商: ${maker}`
        })
      })
    }
    selectedSeries.value.forEach(series => {
      filters.push({
        id: `series-${series}`,
        type: 'series',
        value: series,
        label: `系列: ${series}`
      })
    })

    selectedListIds.value.forEach(listId => {
      const list = availableLists.value.find(item => item.id === listId)
      filters.push({
        id: `list-${listId}`,
        type: 'list',
        value: listId,
        label: `清单: ${list?.name || listId}`
      })
    })

    if (minScore.value > 0) {
      filters.push({
        id: 'min-score',
        type: 'minScore',
        value: minScore.value,
        label: `评分 ≥ ${minScore.value}`
      })
    }

    if (!isVideoMode.value) {
      readingStatus.value.forEach(status => {
        filters.push({
          id: `reading-${status}`,
          type: 'readingStatus',
          value: status,
          label: `阅读: ${READING_STATUS_TEXT[status] || status}`
        })
      })
    }

    selectedBadges.value.forEach(badge => {
      filters.push({
        id: `badge-${badge}`,
        type: 'badge',
        value: badge,
        label: `版本: ${badge === '__none__' ? '无标记' : badge}`
      })
    })

    if (isGeneral.value) {
      MEDIA_FILTERS.forEach(({ key, label, options }) => {
        options.filter((option) => mediaFilters.value[key].includes(option.value)).forEach((option) => {
          filters.push({ id: `${key}-${option.value}`, type: 'media', key, value: option.value, label: `${label}: ${option.label}` })
        })
      })
    }

    if (unratedOnly.value) {
      filters.push({
        id: 'unrated-only',
        type: 'unratedOnly',
        value: true,
        label: '未评分'
      })
    }

    return filters
  })

  const isAllItemsSelected = computed(() => {
    if (selectionScopeItems.value.length === 0) {
      return false
    }
    return isAllSelected(selectedIds.value, selectionScopeItems.value, (item) => item.id)
  })

  function goToSearch() {
    router.push('/search')
  }

  function toggleManageMode() {
    if (isManageMode.value) {
      exitManageMode()
    } else {
      isManageMode.value = true
    }
  }

  const sortTip = computed(() => {
    const current = sortOptions.value.find((option) => option.value === encodeSortSelection(currentSortField.value, currentSortOrder.value))
    return current ? `排序：当前「${current.text || current.label}」，点击更换` : '排序：按导入时间、评分、阅读进度等重新排列'
  })

  const filterTip = computed(() => {
    if (isGeneral.value) {
      return activeFilters.value.length ? `筛选（已生效 ${activeFilters.value.length} 项）` : '筛选：按时长、清晰度、横竖屏、标签、评分、清单组合筛选'
    }
    const people = isVideoMode.value ? '演员、片商' : '作者'
    const status = isVideoMode.value ? '' : '、阅读状态'
    const base = `筛选：按标签、${people}、系列、版本${status}、评分、清单组合筛选`
    return activeFilters.value.length ? `${base}（已生效 ${activeFilters.value.length} 项）` : base
  })

  // 卡片上点演员 / 作者 / 片商：只按这个人筛选（复用详情页跳转过来的 ?author= / ?maker= 逻辑）
  function onCardFilter({ field, value } = {}) {
    const name = String(value || '').trim()
    if (!name || !['author', 'maker', 'series'].includes(field)) return
    const query = { ...route.query }
    delete query.author
    delete query.maker
    delete query.series
    delete query.tagId
    query[field] = name
    router.push({ path: route.path, query })
  }

  function onItemClick(item) {
    if (isManageMode.value) {
      toggleSelection(item)
    } else {
      const name = isVideoMode.value ? config.detailRoutes.video : config.detailRoutes.comic
      router.push({ name, params: { id: item.id }, query: route.query })
    }
  }

  function toggleSelection(item) {
    const id = item.id
    if (selectedIds.value.includes(id)) {
      selectedIds.value = selectedIds.value.filter(i => i !== id)
      const nextMap = { ...selectedItemMap.value }
      delete nextMap[id]
      selectedItemMap.value = nextMap
    } else {
      selectedIds.value.push(id)
      selectedItemMap.value = { ...selectedItemMap.value, [id]: item }
    }
  }

  async function toggleSelectAllItems() {
    try {
      if (!isAllItemsSelected.value) {
        const scopeItems = await currentStore.value.fetchCustomOrderItems?.(buildSelectionScopeQueryParams())
        selectionScopeItems.value = Array.isArray(scopeItems) ? scopeItems : []
      }
      const scopeItems = selectionScopeItems.value.length > 0 ? selectionScopeItems.value : displayItems.value
      toggleSelectAll(selectedIds, scopeItems, (item) => item.id)
      rememberSelectedItems(scopeItems)
    } catch (error) {
      console.error('加载全选范围失败:', error)
      notify('加载列表失败，请稍后重试', 'error')
    }
  }

  function rememberSelectedItems(items = []) {
    const selectedIdSet = new Set(selectedIds.value)
    const nextMap = { ...selectedItemMap.value }
    for (const item of Array.isArray(items) ? items : []) {
      const id = String(item?.id || '').trim()
      if (id && selectedIdSet.has(id)) {
        nextMap[id] = item
      }
    }
    selectedItemMap.value = nextMap
  }

  function clearSelection() {
    selectedIds.value = []
    selectedItemMap.value = {}
    selectionScopeItems.value = []
  }

  function exitManageMode() {
    clearSelection()
    isManageMode.value = false
  }

  async function openBatchListPopup() {
    if (selectedIds.value.length === 0) {
      return
    }
    const contentType = isVideoMode.value ? 'video' : 'comic'
    await listStore.fetchLists(contentType)
    batchSelectedListIds.value = batchSelectedListIds.value.filter((listId) =>
      availableLists.value.some((list) => list.id === listId)
    )
    showBatchListPopup.value = true
  }

  function setViewMode(mode) {
    modeStore.setMediaViewMode(mode)
  }

  function isFavorited(item) {
    if (isVideoMode.value) {
      return listStore.isFavoritedVideo(item)
    } else {
      return listStore.isFavorited(item)
    }
  }

  async function toggleFavorite(item) {
    const source = item.source || config.source
    if (isVideoMode.value) {
      await listStore.toggleFavoriteVideo(item.id, source)
    } else {
      await listStore.toggleFavorite(item.id, source)
    }
  }

  async function batchMoveToTrash() {
    if (selectedIds.value.length === 0) return
    const ok = await askConfirm({
      title: '移入回收站',
      message: `确定将 ${selectedIds.value.length} 项内容移入回收站吗？`,
      confirmText: '移入回收站',
      danger: true
    })
    if (!ok) return
    try {
      const result = await currentStore.value.batchMoveToTrash(selectedIds.value)
      if (result !== true && result?.code !== 200) {
        notify(result?.msg || '移入回收站失败', 'error')
        return
      }
      notify('已移入回收站', 'success')
      exitManageMode()
      await loadData(true)
    } catch {
      notify('移入回收站失败', 'error')
    }
  }

  function toggleBatchListItem(listId) {
    const index = batchSelectedListIds.value.indexOf(listId)
    if (index > -1) {
      batchSelectedListIds.value.splice(index, 1)
    } else {
      batchSelectedListIds.value.push(listId)
    }
  }

  async function batchAddToLists() {
    if (batchSelectedListIds.value.length === 0) {
      notify('请选择清单', 'error')
      return
    }

    try {
      const { source } = config
      let successCount = 0
      
      for (const listId of batchSelectedListIds.value) {
        let result = false
        if (isVideoMode.value) {
          result = await listStore.bindVideos(listId, selectedIds.value, source)
        } else {
          result = await listStore.bindComics(listId, selectedIds.value, source)
        }
        if (result) {
          successCount += 1
        }
      }

      showBatchListPopup.value = false
      batchSelectedListIds.value = []
      exitManageMode()
      const contentType = isVideoMode.value ? 'video' : 'comic'
      await listStore.fetchLists(contentType)
      notify(`已添加到 ${successCount} 个清单`, 'success')
    } catch (error) {
      console.error('批量加入清单失败:', error)
      notify('操作失败', 'error')
    }
  }

  async function clearAllFilters() {
    includeTags.value = []
    excludeTags.value = []
    selectedAuthors.value = []
    selectedMakers.value = []
    selectedSeries.value = []
    selectedListIds.value = []
    minScore.value = 0
    readingStatus.value = []
    selectedBadges.value = []
    unratedOnly.value = false
    mediaFilters.value = emptyMediaFilters()
    clearSelection()
    skipNextPageFetch.value = currentPage.value !== 1
    goFirst()
    await loadData()
    await persistViewState()
  }

  function clearSearchKeyword() {
    searchKeyword.value = ''
  }

  async function removeFilter(filter) {
    clearSelection()
    if (filter.type === 'includeTag') {
      includeTags.value = includeTags.value.filter(id => id !== filter.value)
    } else if (filter.type === 'excludeTag') {
      excludeTags.value = excludeTags.value.filter(id => id !== filter.value)
    } else if (filter.type === 'author') {
      selectedAuthors.value = selectedAuthors.value.filter(author => author !== filter.value)
    } else if (filter.type === 'maker') {
      selectedMakers.value = selectedMakers.value.filter(maker => maker !== filter.value)
    } else if (filter.type === 'series') {
      selectedSeries.value = selectedSeries.value.filter(series => series !== filter.value)
    } else if (filter.type === 'list') {
      selectedListIds.value = selectedListIds.value.filter(id => id !== filter.value)
    } else if (filter.type === 'minScore') {
      minScore.value = 0
    } else if (filter.type === 'readingStatus') {
      readingStatus.value = readingStatus.value.filter(status => status !== filter.value)
    } else if (filter.type === 'badge') {
      selectedBadges.value = selectedBadges.value.filter(badge => badge !== filter.value)
    } else if (filter.type === 'media') {
      mediaFilters.value = { ...mediaFilters.value, [filter.key]: mediaFilters.value[filter.key].filter(value => value !== filter.value) }
    } else if (filter.type === 'unratedOnly') {
      unratedOnly.value = false
    }

    await applyFilters()
  }

  async function loadSupportData(force = false) {
    const contentType = isVideoMode.value ? 'video' : 'comic'
    const hasCurrentTypeLists = listStore.lists.some((list) => list.content_type === contentType)
    if (force || !hasCurrentTypeLists) {
      await listStore.fetchLists(contentType)
    }
    if (isVideoMode.value) {
      if (force || tagStore.videoTags.length === 0) {
        await tagStore.fetchTags('video', force)
      }
    } else {
      if (force || tagStore.tags.length === 0) {
        await tagStore.fetchTags('comic', force)
      }
    }
  }

  let loadVersion = 0
  let loadedFolder = ''

  async function fetchFolders(path) {
    try {
      return (await videoApi.getFolders(path))?.data || []
    } catch (error) {
      console.warn('读取文件夹失败:', error)
      return []
    }
  }

  async function fetchLastWatched(path) {
    if (!path) return null
    return videoApi.getFolderLastWatched(path).then((response) => response?.data || null, () => null)
  }

  /** 放完回来、别处刚停下：只更新「上次看到第几集」，不动列表 */
  let lastWatchedTimer = 0
  function refreshLastWatched() {
    clearTimeout(lastWatchedTimer)
    lastWatchedTimer = setTimeout(async () => {
      if (!pageActive || !pageWatchReady.value || !isVideoMode.value || !folderView.value || currentStore.value.loading) return
      const version = loadVersion
      const path = folder.value
      const [next, last] = await Promise.all([fetchFolders(path), fetchLastWatched(path)])
      if (version !== loadVersion || path !== folder.value) return
      const byPath = Object.fromEntries(next.map((item) => [item.path, item.last_watched]))
      folders.value = folders.value.map((item) => ({ ...item, last_watched: byPath[item.path] || null }))
      folderLastWatched.value = last
    }, 300)
  }
  onMounted(() => window.addEventListener('ulw-position-saved', refreshLastWatched))
  onUnmounted(() => {
    clearTimeout(lastWatchedTimer)
    window.removeEventListener('ulw-position-saved', refreshLastWatched)
  })

  /** 记下当前这一类的条件、页码、文件夹和列表，切回来时原样恢复 */
  function stashKind() {
    if (!showKinds.value) return
    const kind = videoKind.value
    kindStates[kind] = { filters: currentFilterState(), page: currentPage.value, folder: folder.value }
    // 列表还没换成这一类的（正在加载）就不记，下次重新取
    if (shownKind.value === kind && !currentStore.value.loading) {
      kindLists[kind] = { list: currentStore.value.snapshotList(), folders: folders.value, lastWatched: folderLastWatched.value }
    } else {
      delete kindLists[kind]
    }
  }

  let kindSwitch = 0
  let switchingKind = false

  async function setVideoKind(kind) {
    if (kind === videoKind.value) return
    const token = ++kindSwitch
    stashKind()
    clearSelection()
    const state = kindStates[kind] || {}
    switchingKind = true
    suppressSearchStateWatch.value = true
    videoKind.value = kind
    applyFilterState(state.filters || {})
    const page = state.page || 1
    skipNextPageFetch.value = currentPage.value !== page
    currentPage.value = page

    const cached = kindLists[kind]
    if (cached) {
      loadVersion += 1
      currentStore.value.restoreList(cached.list)
      folders.value = cached.folders
      folderLastWatched.value = cached.lastWatched
      refreshLastWatched()
      shownKind.value = kind
      shownFolder.value = kind === 'general' ? state.folder || '' : ''
      keepContent.value = true
    }

    // 点卡片带过来的一次性条件不再适用；文件夹换成这一类上次所在的
    const query = { ...route.query }
    MODE_SCOPED_JUMP_KEYS.forEach((key) => delete query[key])
    if (kind === 'general' && state.folder) query.folder = state.folder
    loadedFolder = kind === 'general' ? state.folder || '' : ''
    await router.replace({ path: route.path, query })
    await nextTick()
    if (token !== kindSwitch) return
    switchingKind = false
    suppressSearchStateWatch.value = false
    skipNextPageFetch.value = false

    try {
      // 有存着的就已经显示出来了，后台核对一遍有没有变化；随机排序再取一次顺序会变，不取
      if (!cached || currentSortField.value !== 'random') await loadData()
    } finally {
      if (token === kindSwitch) keepContent.value = false
    }
    if (token === kindSwitch) await persistViewState()
  }

  async function setFlatFolders(value) {
    flatFolders.value = value
    await applyFilters({ closePanel: false })
  }

  function openFolder(path) {
    const query = { ...route.query }
    delete query.folder
    if (path) query.folder = path
    const target = router.resolve({ path: route.path, query })
    // 刚从那里进来的就按返回处理，不越点越深
    const steps = stepsBackTo(target)
    if (steps) router.go(-steps)
    else router.push(target)
  }

  async function loadData(force = false, options = {}) {
    const isVideo = isVideoMode.value
    const params = buildListQueryParams({
      includeAvailableAuthors: options.includeAvailableAuthors === true || shouldRequestAvailableAuthors(),
    })
    setItem(lastQueryKey(isVideo), params)
    const kind = showKinds.value ? videoKind.value : ''
    const version = ++loadVersion
    loadedFolder = folder.value
    const path = folder.value
    const support = loadSupportData(force)
    support.catch(() => {})
    // 先拿到文件夹，再跟列表一起换上，免得列表出来后又被文件夹往下顶
    const [nextFolders, lastWatched] = folderView.value
      ? await Promise.all([fetchFolders(path), fetchLastWatched(path)])
      : [[], null]
    if (version !== loadVersion) return
    await config.fetchList(isVideo, force, params)
    // 看漫画时留着视频那边的，切回来不用重新生成
    if (version === loadVersion && isVideo) {
      // 没变就不换，文件夹不用重新渲染
      if (JSON.stringify(nextFolders) !== JSON.stringify(folders.value)) folders.value = nextFolders
      folderLastWatched.value = lastWatched
      shownKind.value = kind
      shownFolder.value = path
      folderShown()
    }
    await support
    if (isVideo === isVideoMode.value) ensureWithinRange(currentStore.value.queryTotalPages)
  }

  function lastQueryKey(isVideo) {
    return `browse_last_query:${config.scope}:${isVideo ? 'video' : 'comic'}`
  }

  // 空闲时把另一种内容按上次的条件先取好，第一次切换也不用等
  function prefetchOtherMode() {
    setTimeout(async () => {
      const other = !isVideoMode.value
      if (config.getItems(other).length > 0) return
      const params = getItem(lastQueryKey(other), null)
        || { paginate: 1, summary: 1, page: 1, page_size: pageSize.value, include_available_authors: 1 }
      try {
        await config.fetchList(other, false, params)
      } catch (_) {
        // 预取失败无所谓，切换时会正常加载
      }
    }, 1500)
  }

  function shouldRequestAvailableAuthors() {
    // 每次都带上：演员/片商列表是全量的，且与当前筛选无关，开销很小，避免列表被清空或过期
    return true
  }

  async function initializePage(force = false) {
    const currentVersion = ++initVersion.value
    pageWatchReady.value = false
    initializing.value = true
    try {
      await runInitialize(force, currentVersion)
    } finally {
      if (currentVersion === initVersion.value) {
        initializing.value = false
        keepContent.value = false
      }
    }
  }

  async function runInitialize(force, currentVersion) {
    await restoreViewState()
    if (currentVersion !== initVersion.value) return
    if (await applyPersonJumpFromRoute()) {
      currentPage.value = 1
    }
    if (route.query.tagId) {
      includeTags.value = [route.query.tagId]
    }

    await loadData(force, { includeAvailableAuthors: true })
    if (currentVersion !== initVersion.value) {
      return
    }
    sanitizeFilterStateForCurrentMode()
    pageWatchReady.value = true
  }

  // 从详情页 / 卡片跳过来的一次性筛选（?author= / ?maker= / ?series= / ?tagId=）只属于当时的漫画或视频，
  // 切换漫画 / 视频时要从地址栏去掉，否则会被带到另一边去筛选，结果为空
  const MODE_SCOPED_JUMP_KEYS = ['author', 'maker', 'series', 'tagId', 'folder']

  async function dropModeScopedJumpQuery() {
    if (!MODE_SCOPED_JUMP_KEYS.some((key) => key in route.query)) return
    const query = { ...route.query }
    MODE_SCOPED_JUMP_KEYS.forEach((key) => delete query[key])
    await router.replace({ path: route.path, query })
  }

  // 页面被缓存在后台时先不重新加载，等回到这一页再说，不跟前台页面抢
  let pageActive = true
  let loadedMode = modeStore.currentMode

  async function applyMode() {
    loadedMode = modeStore.currentMode
    initializing.value = true
    keepContent.value = true
    pageWatchReady.value = false
    exitManageMode()
    await dropModeScopedJumpQuery()
    await initializePage(false)
  }

  watch(() => modeStore.currentMode, () => {
    if (pageActive) return applyMode()
  })
  onDeactivated(() => { pageActive = false })
  onActivated(() => {
    pageActive = true
    if (loadedMode !== modeStore.currentMode) applyMode()
    else {
      onFolderChange()
      refreshLastWatched()
    }
  })

  // 回到窗口：别的设备可能读过，悄悄更新这一页的进度。随机排序再取一次顺序会变，不取
  useForeground(async () => {
    if (!pageActive || !pageWatchReady.value || initializing.value || isManageMode.value || currentStore.value.loading || currentSortField.value === 'random') return
    keepContent.value = true
    try {
      await loadData()
    } finally {
      keepContent.value = false
    }
  })

  // 来过的文件夹：列表、子文件夹、页码
  const folderLists = new Map()
  let folderShown = () => {}

  function stashFolder(path) {
    if (shownFolder.value !== path || shownKind.value !== 'general' || currentStore.value.loading) return
    folderLists.set(path, {
      list: currentStore.value.snapshotList(),
      folders: folders.value,
      lastWatched: folderLastWatched.value,
      page: currentPage.value,
      filters: JSON.stringify(currentFilterState())
    })
  }

  function onFolderChange() {
    if (!pageActive || switchingKind || !pageWatchReady.value || folder.value === loadedFolder) return
    const from = loadedFolder
    const path = folder.value
    stashFolder(from)
    const ready = new Promise((resolve) => { folderShown = resolve })
    const cached = folderLists.get(path)
    const back = !path || from.startsWith(`${path}/`)
    // 回到来过的：先原样摆出来，再在后台核对有没有变化
    if (cached && cached.filters === JSON.stringify(currentFilterState()) && (back || cached.page === 1)) {
      loadVersion += 1
      loadedFolder = path
      clearSelection()
      skipNextPageFetch.value = currentPage.value !== cached.page
      currentPage.value = cached.page
      currentStore.value.restoreList(cached.list)
      folders.value = cached.folders
      folderLastWatched.value = cached.lastWatched
      refreshLastWatched()
      shownFolder.value = path
      holdPage(nextTick())
      if (currentSortField.value === 'random') return
      keepContent.value = true
      return loadData().finally(() => { keepContent.value = false })
    }
    const loading = applyFilters({ closePanel: false })
    holdPage(Promise.race([ready, loading]))
    return loading
  }
  watch(folder, onFolderChange)

  // 从详情页点击演员/片商跳转过来：只按该演员/片商筛选，清掉之前残留的其它条件，
  // 避免与旧的标签/清单/评分条件叠加后结果对不上
  async function applyPersonJumpFromRoute() {
    const author = String(route.query.author || '').trim()
    const maker = String(route.query.maker || '').trim()
    const series = String(route.query.series || '').trim()
    if (!author && !maker && !series) {
      return false
    }
    if (searchKeyword.value) {
      // 清空搜索词时不要触发实时搜索的防抖刷新（下面会统一重新加载）
      suppressSearchStateWatch.value = true
      searchKeyword.value = ''
      await nextTick()
      suppressSearchStateWatch.value = false
    }
    if (videoKind.value) {
      stashKind()
      videoKind.value = ''
    }
    mediaFilters.value = emptyMediaFilters()
    includeTags.value = []
    excludeTags.value = []
    selectedListIds.value = []
    minScore.value = 0
    readingStatus.value = []
    selectedBadges.value = []
    unratedOnly.value = false
    selectedAuthors.value = author ? [author] : []
    selectedMakers.value = maker ? [maker] : []
    selectedSeries.value = series ? [series] : []
    return true
  }

  watch(() => [route.query.author, route.query.maker, route.query.series], async () => {
    if (await applyPersonJumpFromRoute()) {
      await applyFilters({ closePanel: false })
    }
  })

  watch(() => route.query.tagId, async (newTagId) => {
    if (newTagId) {
      includeTags.value = [newTagId]
      await applyFilters({ closePanel: false })
    }
  })

  watch(
    () => pagedItems.value.map((item) => item.id),
    () => {
      rememberSelectedItems(pagedItems.value)
    }
  )

  watch(currentPage, async (page, previousPage) => {
    // 切换漫画 / 视频途中页码会变，这时的筛选条件还是上一种内容的，不能存
    if (pageWatchReady.value) persistLocalBrowseState()
    if (skipNextPageFetch.value) {
      skipNextPageFetch.value = false
      return
    }
    if (!pageWatchReady.value || page === previousPage) {
      return
    }
    await loadData()
    window.scrollTo({ top: 0 })
  })

  const debouncedSearchRefresh = debounce(() => {
    loadData()
      .then(() => persistViewState())
      .catch(() => {})
  }, 260)

  watch(searchKeyword, () => {
    if (suppressSearchStateWatch.value) {
      return
    }
    clearSelection()
    skipNextPageFetch.value = currentPage.value !== 1
    goFirst()
    debouncedSearchRefresh()
  })
  const pullRefreshing = ref(false)

  onMounted(async () => {
    await initializePage(false)
    config.onReady?.()
    prefetchOtherMode()
  })

  return {
    enhancedFilters: Boolean(config.enhancedFilters),
    showSortPanel,
    showFilterPanel,
    showBatchListPopup,
    showCustomOrderEditor,
    isManageMode,
    selectedIds,
    batchSelectedListIds,
    searchKeyword,
    includeTags,
    excludeTags,
    selectedAuthors,
    selectedMakers,
    selectedSeries,
    selectedListIds,
    minScore,
    readingStatus,
    selectedBadges,
    unratedOnly,
    showKinds,
    isGeneral,
    videoKind,
    shownKind,
    shownFolder,
    kindOptions,
    setVideoKind,
    mediaFilters,
    folders,
    folderLastWatched,
    folderCrumbs,
    flatFolders,
    setFlatFolders,
    openFolder,
    currentSortField,
    currentSortOrder,
    mediaViewMode,
    viewModeOptions,
    unreadOnly,
    isVideoMode,
    isRefreshing,
    items,
    displayItems,
    showCustomSortBanner,
    orderEditorItems,
    pageSize,
    totalItems,
    pagedItems,
    applyFilters,
    isLoading,
    searchPlaceholder,
    emptyTitle,
    emptyDescription,
    sortOptions,
    onSortConfirm,
    openCustomOrderEditor,
    saveCustomOrder,
    filterTags,
    availableMakers,
    filterFacets,
    availableAuthors,
    availableLists,
    activeFilters,
    isAllItemsSelected,
    goToSearch,
    toggleManageMode,
    sortTip,
    filterTip,
    onCardFilter,
    onItemClick,
    toggleSelection,
    toggleSelectAllItems,
    exitManageMode,
    openBatchListPopup,
    setViewMode,
    isFavorited,
    toggleFavorite,
    batchMoveToTrash,
    toggleBatchListItem,
    batchAddToLists,
    clearAllFilters,
    clearSearchKeyword,
    removeFilter,
    initializePage,
    pullRefreshing,
    isDesktop,
    currentPage,
    selectedItemMap,
    selectionScopeItems,
    clearSelection,
    loadData
  }
}
