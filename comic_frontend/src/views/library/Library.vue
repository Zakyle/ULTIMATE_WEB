<template>
  <div class="library-page" :class="{ 'is-manage-mode': isManageMode }">
    <!-- Filter & Sort Bar -->
    <div class="toolbar">
      <van-search
        v-model="searchKeyword"
        class="toolbar-search"
        type="text"
        shape="round"
        :placeholder="searchPlaceholder"
      >
        <template #right-icon>
          <button
            v-if="searchKeyword"
            type="button"
            class="toolbar-search-clear"
            aria-label="清空搜索"
            @click.stop="clearSearchKeyword"
          >
            <van-icon name="cross" />
          </button>
        </template>
      </van-search>
      
      <div class="actions" role="toolbar" aria-label="本地库工具">
        <div class="actions-group">
          <ToolbarIconButton
            label="排序"
            :tip="sortTip"
            icon="sort"
            :active="Boolean(currentSortField)"
            @click="showSortPanel = true"
          />
          <ToolbarIconButton
            label="高级筛选"
            :tip="filterTip"
            icon="filter-o"
            :active="activeFilters.length > 0"
            :badge="activeFilters.length || ''"
            @click="showFilterPanel = true"
          />
        </div>
        <div class="actions-group actions-group--views" role="group" aria-label="显示模式">
          <ToolbarIconButton
            v-for="option in viewModeOptions"
            :key="option.value"
            :label="option.label"
            :tip="option.tip"
            :active="mediaViewMode === option.value"
            pressable
            @click="setViewMode(option.value)"
          >
            <svg viewBox="0 0 20 20" fill="currentColor" aria-hidden="true">
              <template v-if="option.value === 'large'">
                <rect x="2.5" y="2.5" width="6.5" height="6.5" rx="1.4" /><rect x="11" y="2.5" width="6.5" height="6.5" rx="1.4" />
                <rect x="2.5" y="11" width="6.5" height="6.5" rx="1.4" /><rect x="11" y="11" width="6.5" height="6.5" rx="1.4" />
              </template>
              <template v-else-if="option.value === 'medium'">
                <rect v-for="cell in 9" :key="cell" :x="2 + ((cell - 1) % 3) * 5.6" :y="2 + Math.floor((cell - 1) / 3) * 5.6" width="4.4" height="4.4" rx="1" />
              </template>
              <template v-else-if="option.value === 'small'">
                <rect v-for="cell in 16" :key="cell" :x="2 + ((cell - 1) % 4) * 4.2" :y="2 + Math.floor((cell - 1) / 4) * 4.2" width="3.2" height="3.2" rx="0.7" />
              </template>
              <template v-else>
                <rect x="2.5" y="3" width="4" height="4" rx="1" /><rect x="8" y="4.2" width="9.5" height="1.6" rx="0.8" />
                <rect x="2.5" y="8" width="4" height="4" rx="1" /><rect x="8" y="9.2" width="9.5" height="1.6" rx="0.8" />
                <rect x="2.5" y="13" width="4" height="4" rx="1" /><rect x="8" y="14.2" width="9.5" height="1.6" rx="0.8" />
              </template>
            </svg>
          </ToolbarIconButton>
        </div>
        <div class="actions-group">
          <ToolbarIconButton
            label="全网搜索"
            :tip="isVideoMode ? '全网搜索：去第三方站点（JavDB 等）搜索视频并导入' : '全网搜索：去第三方站点（E-Hentai 等）搜索漫画并导入'"
            @click="goToSearch"
          >
            <svg viewBox="0 0 20 20" fill="none" stroke="currentColor" stroke-width="1.6" aria-hidden="true">
              <circle cx="10" cy="10" r="7.2" />
              <path d="M2.8 10h14.4M10 2.8c2 2 3 4.4 3 7.2s-1 5.2-3 7.2c-2-2-3-4.4-3-7.2s1-5.2 3-7.2Z" />
            </svg>
          </ToolbarIconButton>
          <ToolbarIconButton
            label="批量管理"
            tip-align="end"
            :tip="isManageMode ? '退出批量管理' : '批量管理：多选后批量加清单、改标签、整理或删除'"
            :active="isManageMode"
            pressable
            @click="toggleManageMode"
          >
            <svg viewBox="0 0 20 20" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">
              <rect x="2.6" y="2.6" width="6" height="6" rx="1.4" /><path d="m4.2 5.7 1.2 1.2 2-2.3" />
              <rect x="2.6" y="11.4" width="6" height="6" rx="1.4" /><path d="m4.2 14.5 1.2 1.2 2-2.3" />
              <path d="M11.4 5.6h6M11.4 14.4h6" />
            </svg>
          </ToolbarIconButton>
          <ToolbarIconButton
            label="刷新列表"
            tip-align="end"
            tip="刷新列表：重新加载当前列表、标签和清单"
            icon="replay"
            @click="initializePage(true)"
          />
        </div>
      </div>
    </div>

    <!-- Active Filters -->
    <div v-if="activeFilters.length > 0" class="active-filters">
      <van-tag 
        v-for="filter in activeFilters" 
        :key="filter.id" 
        closeable 
        type="primary" 
        @close="removeFilter(filter)"
      >
        {{ filter.label }}
      </van-tag>
      <van-button size="mini" plain @click="clearAllFilters">清空</van-button>
    </div>

    <div v-if="showCustomSortBanner" class="custom-sort-banner">
      <div class="custom-sort-banner__copy">当前按自定义顺序显示</div>
      <van-button size="small" plain type="primary" @click="openCustomOrderEditor">
        调整顺序
      </van-button>
    </div>

    <div v-if="missingCount > 0 && !missingDismissed" class="missing-banner" role="status">
      <van-icon name="warning-o" class="missing-banner-icon" />
      <span class="missing-banner-copy">
        有 {{ missingCount }} 个{{ isVideoMode ? '视频' : '漫画' }}的本地文件已被移动或删除
      </span>
      <van-button size="small" plain type="danger" @click="showMissingDialog = true">查看并清理</van-button>
      <button type="button" class="missing-banner-dismiss" aria-label="暂时忽略" title="暂时忽略" @click="dismissMissingBanner">
        <van-icon name="cross" />
      </button>
    </div>

    <!-- Content Area -->
    <div class="content-area">
      <MediaGridSkeleton v-if="isLoading" />
      
      <EmptyState 
        v-else-if="displayItems.length === 0" 
        :title="emptyTitle" 
        :description="emptyDescription"
      />

      <MediaGrid 
        v-else 
        :items="pagedItems" 
        :content-type="isVideoMode ? 'video' : 'comic'"
        :show-favorite="true"
        :is-favorited="isFavorited"
        :selectable="isManageMode"
        :selected-ids="selectedIds"
        :show-progress="!isVideoMode"
        virtual
        @click="onItemClick"
        @play="onItemPlay"
        @toggle-favorite="toggleFavorite"
        @select="toggleSelection"
        @direct-read="onDirectRead"
        person-filter
        @filter="onCardFilter"
        :class="{ 'video-mode': isVideoMode }"
      />
    </div>

    <AppPagination
      v-if="displayItems.length > 0"
      v-model="currentPage"
      class="content-pagination"
      :total-items="totalItems"
      :page-size="pageSize"
    />

    <!-- Management Bar (Bottom) -->
    <transition name="slide-up">
      <div v-if="isManageMode" class="manage-bar">
        <div class="selection-info">已选 {{ selectedIds.length }} 项</div>
        <div class="manage-btns">
          <van-button size="small" @click="exitManageMode">取消</van-button>
          <van-button size="small" plain @click="toggleSelectAllItems">
            {{ isAllItemsSelected ? '取消全选' : '全选全部' }}
          </van-button>
          <van-button size="small" type="primary" plain :disabled="selectedIds.length === 0" @click="openBatchTaskSheet">
            批量处理
          </van-button>
          <van-button size="small" type="primary" :disabled="selectedIds.length === 0" @click="openBatchListPopup">
            加入清单
          </van-button>
          <van-button size="small" type="danger" :disabled="selectedIds.length === 0" @click="batchDelete">
            删除
          </van-button>
        </div>
      </div>
    </transition>

    <!-- Panels -->
    <SortPanel
      v-model:show="showSortPanel"
      :options="sortOptions"
      :model-value="encodeSortSelection(currentSortField, currentSortOrder)"
      @confirm="onSortConfirm"
    />

    <van-action-sheet
      v-model:show="showBatchTaskSheet"
      title="批量处理"
      :actions="batchTaskActions"
      close-on-click-action
      @select="handleBatchTaskAction"
    />

    <van-popup
      v-model:show="showFilterPanel"
      :position="isDesktop ? 'center' : 'bottom'"
      round
      :style="isDesktop ? { width: '700px', height: '85vh' } : { height: '80%' }"
    >
      <div class="filter-panel">
        <van-nav-bar title="高级筛选" left-text="关闭" @click-left="showFilterPanel = false">
          <template #right>
            <van-button type="primary" size="small" @click="applyFilters">
              确定
            </van-button>
          </template>
        </van-nav-bar>

        <AdvancedFilter
          v-model:include-tags="includeTags"
          v-model:exclude-tags="excludeTags"
          v-model:selected-authors="selectedAuthors"
          v-model:selected-makers="selectedMakers"
          v-model:selected-list-ids="selectedListIds"
          v-model:min-score="minScore"
          v-model:reading-status="readingStatus"
          v-model:badges="selectedBadges"
          v-model:unrated-only="unratedOnly"
          v-model:selected-series="selectedSeries"
          enhanced
          :facets="filterFacets"
          :tags="availableTags"
          :authors="availableAuthors"
          :makers="availableMakers"
          :lists="availableLists"
          :is-video-mode="isVideoMode"
        />
      </div>
    </van-popup>

    <!-- Batch List Popup -->
    <van-popup
      v-model:show="showBatchListPopup"
      position="bottom"
      round
      :style="{ height: '60%' }"
    >
      <div class="batch-list-popup">
        <van-nav-bar title="批量加入清单">
          <template #right>
            <van-button type="primary" size="small" @click="batchAddToLists">保存</van-button>
          </template>
        </van-nav-bar>

        <van-checkbox-group v-model="batchSelectedListIds">
          <van-cell-group inset>
            <van-cell
              v-for="list in availableLists"
              :key="list.id"
              clickable
              @click="toggleBatchListItem(list.id)"
            >
              <template #title>
                <span>{{ list.name }}</span>
                <span class="list-count">({{ list.item_count || 0 }})</span>
              </template>
              <template #right-icon>
                <van-checkbox :name="list.id" />
              </template>
            </van-cell>
          </van-cell-group>
        </van-checkbox-group>

        <div class="list-action">
          <van-button type="primary" block @click="batchAddToLists">保存</van-button>
        </div>
      </div>
    </van-popup>

    <MissingFilesDialog
      v-model:show="showMissingDialog"
      :content-type="isVideoMode ? 'video' : 'comic'"
      @cleaned="onMissingCleaned"
    />

    <ContentOrderEditor
      v-model:show="showCustomOrderEditor"
      :items="orderEditorItems"
      @save="saveCustomOrder"
    />
  </div>
</template>

<script setup>
import SortPanel from '@/components/common/SortPanel.vue'
import MissingFilesDialog from '@/components/library/MissingFilesDialog.vue'
import { localLibraryApi } from '@/api/localLibrary'
import { videoApi } from '@/api/video'
import { ref, computed, watch, onMounted, nextTick } from 'vue'
import { useRouter, useRoute } from 'vue-router'
import { useModeStore, useComicStore, useVideoStore, useTagStore, useListStore, useImportTaskStore, useRuntimeStore, useConfigStore } from '@/stores'
import { uiStateApi } from '@/api'
import MediaGrid from '@/components/common/MediaGrid.vue'
import AppPagination from '@/components/common/AppPagination.vue'
import AdvancedFilter from '@/components/filter/AdvancedFilter.vue'
import ToolbarIconButton from '@/components/common/ToolbarIconButton.vue'
import ContentOrderEditor from '@/components/common/ContentOrderEditor.vue'
import EmptyState from '@/components/common/EmptyState.vue'
import MediaGridSkeleton from '@/components/common/MediaGridSkeleton.vue'
import { showToast, showConfirmDialog } from 'vant'
import { useDevice } from '@/composables/useDevice'
import { usePersistentPage } from '@/composables/useClientPagination'
import { toBackendUrl } from '@/utils/url'
import {
  buildBatchTaskActions,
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
  toggleSelectAll,
} from '@/utils'

const router = useRouter()
const route = useRoute()
const modeStore = useModeStore()
const comicStore = useComicStore()
const videoStore = useVideoStore()
const tagStore = useTagStore()
const listStore = useListStore()
const importTaskStore = useImportTaskStore()
const runtimeStore = useRuntimeStore()
const configStore = useConfigStore()
const { isDesktop } = useDevice()

// State
const showSortPanel = ref(false)
const showFilterPanel = ref(false)
const showBatchTaskSheet = ref(false)
const showMissingDialog = ref(false)
const missingCount = ref(0)
const missingDismissed = ref(false)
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
// 系列筛选（漫画 / 视频，高级筛选里选，或从详情页点击系列跳转）
const selectedSeries = ref([])
const selectedListIds = ref([])
const minScore = ref(0)
// 阅读状态（仅漫画）：unread / reading / read，多选；旧版的「仅未读」恢复成 ['unread']
const readingStatus = ref([])
// 版本标签：漫画 汉化 / 无修正，视频 LTX去码 / 普通去码 / 无码；'__none__' = 无标记
const selectedBadges = ref([])
const unratedOnly = ref(false)
const READING_STATUS_TEXT = { unread: '未读', reading: '在读', read: '已读' }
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
  return buildUiStateScope('library_state', isVideoMode.value)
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
  return normalized === 'create_time' || normalized === 'score'
}

function buildPersistedStatePayload() {
  const payload = {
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
    payload.sortField = currentSortField.value
    payload.sortOrder = currentSortOrder.value
  }
  if (
    payload.includeTags.length === 0 &&
    payload.excludeTags.length === 0 &&
    payload.selectedAuthors.length === 0 &&
    payload.selectedMakers.length === 0 &&
    payload.selectedSeries.length === 0 &&
    payload.selectedListIds.length === 0 &&
    Number(payload.minScore) <= 0 &&
    payload.readingStatus.length === 0 &&
    payload.badges.length === 0 &&
    !payload.unratedOnly &&
    !payload.searchKeyword &&
    !payload.sortField
  ) {
    return null
  }
  return payload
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
  if (!parsed) {
    searchKeyword.value = ''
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
    currentSortField.value = ''
    currentSortOrder.value = 'desc'
    currentStore.value.setSortState?.(null, currentSortOrder.value)
    suppressSearchStateWatch.value = false
    return false
  }
  searchKeyword.value = String(parsed.searchKeyword || '').trim()
  includeTags.value = parsed.includeTags || []
  excludeTags.value = parsed.excludeTags || []
  selectedAuthors.value = parsed.selectedAuthors || []
  selectedMakers.value = Array.isArray(parsed.selectedMakers) ? parsed.selectedMakers : []
  selectedSeries.value = Array.isArray(parsed.selectedSeries) ? parsed.selectedSeries : []
  selectedListIds.value = parsed.selectedListIds || []
  minScore.value = Number(parsed.minScore) > 0 ? Number(parsed.minScore) : 0
  readingStatus.value = Array.isArray(parsed.readingStatus)
    ? parsed.readingStatus
    : (parsed.unreadOnly ? ['unread'] : [])
  selectedBadges.value = Array.isArray(parsed.badges) ? parsed.badges : []
  unratedOnly.value = Boolean(parsed.unratedOnly)
  currentSortField.value = isSortFieldSupported(parsed.sortField) ? String(parsed.sortField || '').trim() : ''
  currentSortOrder.value = normalizeSortOrder(parsed.sortOrder)
  if (Number(parsed.currentPage) >= 1) {
    currentPage.value = Math.max(1, Math.floor(Number(parsed.currentPage)))
  }
  currentStore.value.setSortState?.(currentSortField.value || null, currentSortOrder.value)
  suppressSearchStateWatch.value = false
  return true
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
  if (selectedSeries.value.length > 0) {
    params.series = [...selectedSeries.value]
  }
  if (selectedListIds.value.length > 0) {
    params.list_ids = [...selectedListIds.value]
  }
  if (Number(minScore.value) > 0) {
    params.min_score = Number(minScore.value)
  }
  if (readingStatus.value.length > 0 && !isVideoMode.value) {
    params.reading_status = [...readingStatus.value]
  }
  if (selectedBadges.value.length > 0) {
    params.badges = [...selectedBadges.value]
  }
  if (unratedOnly.value) {
    params.unrated_only = 1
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

// Computed
const isVideoMode = computed(() => modeStore.isVideoMode)
const currentStore = computed(() => isVideoMode.value ? videoStore : comicStore)

const items = computed(() => {
  return isVideoMode.value ? videoStore.videoList : comicStore.comicList
})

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

const paginationStorageKey = computed(() => `library_${isVideoMode.value ? 'video' : 'comic'}`)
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
const totalItems = computed(() => {
  const total = isVideoMode.value ? videoStore.queryTotalCount : comicStore.queryTotalCount
  return Number(total) || 0
})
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

const isLoading = computed(() => currentStore.value.loading)

const searchPlaceholder = computed(() => 
  isVideoMode.value ? '实时搜索视频...' : '实时搜索漫画...'
)

const emptyTitle = computed(() => 
  isVideoMode.value ? '暂无视频' : '暂无漫画'
)

const emptyDescription = computed(() => {
  return String(searchKeyword.value || '').trim()
    ? '没有找到匹配的内容'
    : '快去导入一些内容吧'
})


const selectedItems = computed(() => {
  const selectedIdSet = new Set(selectedIds.value)
  const byId = {}
  const rememberItem = (item) => {
    const id = String(item?.id || '').trim()
    if (id && selectedIdSet.has(id) && !byId[id]) {
      byId[id] = item
    }
  }
  selectionScopeItems.value.forEach(rememberItem)
  Object.values(selectedItemMap.value).forEach(rememberItem)
  displayItems.value.forEach(rememberItem)
  return selectedIds.value.map((id) => byId[id]).filter(Boolean)
})

const batchTaskActions = computed(() => {
  return buildBatchTaskActions({
    contentType: isVideoMode.value ? 'video' : 'comic',
    selectedItems: selectedItems.value,
    thirdPartyEnabled: runtimeStore.thirdPartyEnabled,
    supportsVideoThumbnailBatch: runtimeStore.supportsLocalVideoThumbnailBatch,
  }).map((action) => ({
    ...action,
    subname: action.reason || '',
  }))
})

const sortOptions = computed(() => buildSortOptions(isVideoMode.value))

async function onSortConfirm({ selectedOptions }) {
  showSortPanel.value = false
  try {
    const selectedValue = selectedOptions?.[0]?.value || 'default'
    const nextSort = decodeSortSelection(selectedValue)
    currentSortField.value = isSortFieldSupported(nextSort.sortField) ? nextSort.sortField : ''
    currentSortOrder.value = nextSort.sortOrder
    currentStore.value.setSortState?.(currentSortField.value || null, currentSortOrder.value)
    clearSelection()
    skipNextPageFetch.value = currentPage.value !== 1
    goFirst()

    const customSortSelected = currentSortField.value === 'custom'
    if (customSortSelected) {
      await loadData(true)
    } else {
      await loadData(true)
    }
    await persistViewState()
    if (customSortSelected) {
      await openCustomOrderEditor()
    }
  } catch (e) {
    console.error('排序失败:', e)
    showToast('排序失败')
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
    showToast('加载自定义顺序失败')
  }
}

async function saveCustomOrder(itemIds) {
  try {
    const response = await currentStore.value.saveCustomOrder?.(itemIds)
    if (!response || response.code !== 200) {
      showToast(response?.msg || response?.message || '保存自定义顺序失败')
      return
    }

    showCustomOrderEditor.value = false
    customOrderItems.value = []
    await loadData(true)
    goFirst()
    await persistViewState()
    showToast('自定义顺序已保存')
  } catch (error) {
    console.error('保存自定义顺序失败:', error)
    showToast('保存自定义顺序失败')
  }
}

const availableTags = computed(() => {
  return isVideoMode.value ? tagStore.videoTags : tagStore.tags
})

const availableMakers = computed(() => (isVideoMode.value ? (videoStore.availableMakers || []) : []))
const filterFacets = computed(() => (isVideoMode.value ? videoStore.filterFacets : comicStore.filterFacets) || {})

const availableAuthors = computed(() => {
  return isVideoMode.value ? videoStore.availableAuthors : comicStore.availableAuthors
})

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

// Methods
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
  const people = isVideoMode.value ? '演员、片商' : '作者'
  const status = isVideoMode.value ? '' : '、阅读状态'
  const base = `高级筛选：按标签、${people}、系列、版本${status}、评分、清单组合筛选`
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
    const routeName = isVideoMode.value ? 'VideoDetail' : 'ComicDetail'
    router.push({ name: routeName, params: { id: item.id }, query: route.query })
  }
}

function onItemPlay(item) {
  if (isManageMode.value) return
  router.push({ name: 'VideoDetail', params: { id: item.id }, query: { ...route.query, autoplay: '1' } })
}

function onDirectRead(item) {
  if (isManageMode.value) return
  router.push({ name: 'ComicDetail', params: { id: item.id }, query: { autoread: '1' } })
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
    showToast('加载列表失败，请稍后重试')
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

async function openBatchTaskSheet() {
  if (selectedIds.value.length === 0) {
    return
  }
  await runtimeStore.fetchRuntime(true)
  showBatchTaskSheet.value = true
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

async function handleBatchTaskAction(action) {
  if (!action || action.disabled) {
    if (action?.reason) {
      showToast(action.reason)
    }
    return
  }

  const eligibleIds = Array.isArray(action.eligibleIds) ? action.eligibleIds : []
  if (eligibleIds.length === 0) {
    showToast('当前没有可执行的内容')
    return
  }
  if (action.taskType === 'video_merge_parts') {
    await mergeSelectedVideosAsParts(eligibleIds)
    return
  }

  try {
    await showConfirmDialog({
      title: action.name,
      message: `确定对 ${eligibleIds.length} 项内容执行“${action.name}”吗？`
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
    clearSelection()
    isManageMode.value = false
  }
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
  if (isVideoMode.value) {
    await listStore.toggleFavoriteVideo(item.id, item.source)
  } else {
    await listStore.toggleFavorite(item.id, item.source)
  }
}

async function batchDelete() {
  if (selectedIds.value.length === 0) return
  
  try {
    await showConfirmDialog({
      title: '移入回收站',
      message: `确定将 ${selectedIds.value.length} 项内容移入回收站吗？`
    })
    
    let success = false
    if (isVideoMode.value) {
      success = await videoStore.batchMoveToTrash(selectedIds.value)
    } else {
      const res = await comicStore.batchMoveToTrash(selectedIds.value)
      success = res.code === 200
    }
    
    if (!success) {
      showToast('移入回收站失败')
      return
    }
    
    showToast('已移入回收站')
    clearSelection()
    isManageMode.value = false
    await loadData(true)
  } catch (e) {
    if (e !== 'cancel') {
      showToast('移入回收站失败')
    }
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
    showToast('请选择清单')
    return
  }

  try {
    const source = 'local'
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
  clearSelection()
  isManageMode.value = false
    const contentType = isVideoMode.value ? 'video' : 'comic'
    await listStore.fetchLists(contentType)
    showToast(`已添加到 ${successCount} 个清单`)
  } catch (error) {
    console.error('批量加入清单失败:', error)
    showToast('操作失败')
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

async function loadData(force = false, options = {}) {
  await loadSupportData(force)
  const params = buildListQueryParams({
    includeAvailableAuthors: options.includeAvailableAuthors === true || shouldRequestAvailableAuthors(),
  })
  if (isVideoMode.value) {
    await videoStore.fetchList(params)
  } else {
    await comicStore.fetchComics(force, params)
  }
  ensureWithinRange(isVideoMode.value ? videoStore.queryTotalPages : comicStore.queryTotalPages)
}

function shouldRequestAvailableAuthors() {
  // 每次都带上：演员/片商列表是全量的，且与当前筛选无关，开销很小，避免列表被清空或过期
  return true
}

async function initializePage(force = false) {
  const currentVersion = ++initVersion.value
  pageWatchReady.value = false
  await restoreViewState()
  if (await applyPersonJumpFromRoute()) {
    currentPage.value = 1
  }
  if (route.query.tagId) {
    includeTags.value = [route.query.tagId]
  }

  await loadData(force, { includeAvailableAuthors: true })
  sanitizeFilterStateForCurrentMode()
  if (currentVersion !== initVersion.value) {
    return
  }
  pageWatchReady.value = true
}

// Lifecycle
// 从详情页 / 卡片跳过来的一次性筛选（?author= / ?maker= / ?series= / ?tagId=）只属于当时的漫画或视频，
// 切换漫画 / 视频时要从地址栏去掉，否则会被带到另一边去筛选，结果为空
const MODE_SCOPED_JUMP_KEYS = ['author', 'maker', 'series', 'tagId']

async function dropModeScopedJumpQuery() {
  if (!MODE_SCOPED_JUMP_KEYS.some((key) => key in route.query)) return
  const query = { ...route.query }
  MODE_SCOPED_JUMP_KEYS.forEach((key) => delete query[key])
  await router.replace({ path: route.path, query })
}

watch(() => modeStore.currentMode, async () => {
  clearSelection()
  isManageMode.value = false
  missingCount.value = 0
  await dropModeScopedJumpQuery()
  await initializePage(false)
  void refreshMissingCount()
})

// ---------- 本地文件失效提醒

const MISSING_DISMISS_KEY = 'ultimate.library.missingDismissed'

function missingDismissKey() {
  return `${MISSING_DISMISS_KEY}:${isVideoMode.value ? 'video' : 'comic'}`
}

async function refreshMissingCount({ refresh = false } = {}) {
  const contentType = isVideoMode.value ? 'video' : 'comic'
  try {
    const response = await localLibraryApi.listMissing(contentType, { refresh })
    if ((isVideoMode.value ? 'video' : 'comic') !== contentType) return
    missingCount.value = Number(response?.data?.count || 0)
    // 只在数量没变时保持「暂时忽略」；有新的失效项时重新提醒
    missingDismissed.value = sessionStorage.getItem(missingDismissKey()) === String(missingCount.value)
  } catch (error) {
    console.warn('检查本地失效文件失败:', error)
  }
}

function dismissMissingBanner() {
  missingDismissed.value = true
  sessionStorage.setItem(missingDismissKey(), String(missingCount.value))
}

async function onMissingCleaned(result) {
  missingCount.value = Number(result?.remaining || 0)
  clearSelection()
  await loadData(true)
}

// ---------- 合并分P

async function mergeSelectedVideosAsParts(ids) {
  const byId = Object.fromEntries(selectedItems.value.map(item => [item.id, item]))
  const ordered = ids.filter(id => byId[id])
  if (ordered.length < 2) {
    showToast('至少选择两个本地视频')
    return
  }
  const [target, ...rest] = ordered
  const titleOf = id => byId[id]?.title || id
  try {
    await showConfirmDialog({
      title: '合并为分P',
      message: `以「${titleOf(target)}」为主视频，按选择顺序把另外 ${rest.length} 个视频追加为它的分P：\n\n${ordered.map((id, index) => `P${index + 1}  ${titleOf(id)}`).join('\n')}\n\n被并入的视频条目会合并到主视频里（标签、清单一并带上），文件本身不会移动或删除。`,
      messageAlign: 'left',
      confirmButtonText: '合并'
    })
  } catch {
    return
  }
  try {
    const response = await videoApi.mergeLocalEpisodes(target, rest)
    showToast(response?.msg || '合并完成')
    showBatchTaskSheet.value = false
    clearSelection()
    isManageMode.value = false
    await loadData(true)
  } catch (error) {
    showToast(error?.message || '合并失败')
  }
}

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
  persistLocalBrowseState()
  if (skipNextPageFetch.value) {
    skipNextPageFetch.value = false
    return
  }
  if (!pageWatchReady.value || page === previousPage) {
    return
  }
  await loadData()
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

onMounted(async () => {
  await initializePage(false)
  void refreshMissingCount()
})
</script>

<style scoped>
.library-page {
  display: flex;
  flex-direction: column;
  min-height: 100vh;
  min-height: 100dvh;
  --manage-bar-reserved-space: 0px;
  padding-bottom: var(--manage-bar-reserved-space);
  transition: padding-bottom 180ms var(--ease-standard);
}

.library-page.is-manage-mode {
  --manage-bar-reserved-space: 112px;
}

.library-page.is-manage-mode .content-pagination {
  margin-bottom: 92px;
}

.missing-banner {
  display: flex;
  align-items: center;
  gap: 10px;
  margin: 0 10px 12px;
  padding: 10px 12px 10px 14px;
  border: 1px solid rgba(238, 10, 36, 0.22);
  border-radius: 14px;
  background: rgba(238, 10, 36, 0.06);
  color: var(--text-primary);
  font-size: 13px;
}

.missing-banner-icon {
  flex-shrink: 0;
  font-size: 18px;
  color: #e0383e;
}

.missing-banner-copy {
  flex: 1;
  min-width: 0;
}

.missing-banner-dismiss {
  appearance: none;
  flex-shrink: 0;
  width: 28px;
  height: 28px;
  border: none;
  border-radius: 8px;
  background: transparent;
  color: var(--text-tertiary);
  cursor: pointer;
  display: inline-flex;
  align-items: center;
  justify-content: center;
}

.missing-banner-dismiss:hover {
  background: var(--surface-hover);
  color: var(--text-primary);
}

.toolbar {
  display: flex;
  align-items: center;
  gap: 10px;
  padding: 10px;
  margin-bottom: 12px;
  position: sticky;
  top: 10px;
  z-index: 12;
}

.toolbar-search {
  flex: 1;
  min-width: 0;
  padding: 0;
  background: transparent;
  --van-search-background: transparent;
  --van-search-content-background: var(--surface-sunken);
  --van-field-input-text-color: var(--text-primary);
}

.toolbar-search :deep(.van-search__content) {
  height: 40px;
  border-radius: 12px;
  border: 1px solid transparent;
  background: var(--surface-sunken);
  box-shadow: none;
}

.toolbar-search :deep(.van-search__content:focus-within) {
  border-color: rgb(var(--brand-rgb) / 0.45);
  background: var(--surface-3);
  box-shadow: var(--focus-ring);
}

.toolbar-search :deep(.van-cell),
.toolbar-search :deep(.van-field),
.toolbar-search :deep(.van-field__body) {
  background: transparent;
}

.toolbar-search :deep(.van-field__control) {
  color: var(--text-primary);
}

.toolbar-search :deep(.van-field__control::placeholder) {
  color: var(--text-tertiary);
}

.toolbar-search :deep(.van-field__left-icon),
.toolbar-search :deep(.van-field__right-icon) {
  color: var(--text-tertiary);
}

.toolbar-search-clear {
  display: inline-flex;
  align-items: center;
  justify-content: center;
  width: 20px;
  height: 20px;
  padding: 0;
  border: 0;
  border-radius: 999px;
  background: transparent;
  color: var(--text-tertiary);
  cursor: pointer;
  transition:
    background-color var(--motion-fast) var(--ease-standard),
    color var(--motion-fast) var(--ease-standard);
}

.toolbar-search-clear:hover {
  background: rgb(var(--brand-rgb) / 0.1);
  color: var(--text-secondary);
}

.actions {
  display: flex;
  align-items: center;
  flex-shrink: 0;
  gap: 2px;
}

.actions-group {
  display: flex;
  align-items: center;
  gap: 2px;
}

.actions-group + .actions-group {
  margin-left: 4px;
  padding-left: 6px;
  border-left: 1px solid var(--border-soft, rgba(127, 127, 127, 0.18));
}

.active-filters {
  display: flex;
  align-items: center;
  gap: 8px;
  flex-wrap: wrap;
  padding: 2px 2px 10px;
}

.active-filters :deep(.van-tag) {
  border-radius: 999px;
  border: 0;
  padding: 3px 6px 3px 10px;
  background: var(--brand-soft);
  color: var(--brand-600);
  font-weight: 600;
}

.custom-sort-banner {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 12px;
  padding: 0 2px 12px;
}

.custom-sort-banner__copy {
  min-width: 0;
  color: var(--text-secondary);
  font-size: 13px;
}

.content-area {
  flex: 1;
  min-height: 200px;
}

.content-pagination {
  margin-top: auto;
  padding: 8px 8px 12px;
  background: var(--surface-1);
}

.loading-center {
  padding: 54px 0;
  text-align: center;
}

.manage-bar {
  position: fixed;
  left: 12px;
  right: 12px;
  bottom: 18px;
  background: var(--layout-tabbar-bg);
  border: 1px solid var(--border-soft);
  border-radius: 18px;
  padding: 10px 12px 10px 18px;
  display: flex;
  justify-content: space-between;
  align-items: center;
  gap: 14px;
  box-shadow: var(--shadow-lg);
  -webkit-backdrop-filter: saturate(1.8) blur(24px);
  backdrop-filter: saturate(1.8) blur(24px);
  z-index: 101;
}

.selection-info {
  color: var(--text-secondary);
  font-size: 13px;
  font-weight: 600;
  white-space: nowrap;
}

.manage-btns {
  display: flex;
  flex-wrap: wrap;
  justify-content: flex-end;
  gap: 8px;
}

.filter-panel {
  height: 100%;
  display: flex;
  flex-direction: column;
}

.filter-panel :deep(.advanced-filter) {
  flex: 1;
  overflow-y: auto;
}

.filter-panel :deep(.van-nav-bar) {
  border-radius: 14px 14px 0 0;
}

.view-mode-sheet {
  padding-bottom: 10px;
}

.batch-list-popup {
  height: 100%;
  display: flex;
  flex-direction: column;
}

.list-count {
  font-size: 12px;
  color: var(--text-tertiary);
  margin-left: 4px;
}

.list-action {
  padding: 16px;
}

@media (max-width: 767px) {
  .toolbar {
    top: calc(var(--mobile-header-offset, 0px) + 8px);
    padding: 8px;
    gap: 8px;
  }

  .toolbar-search :deep(.van-search__content) {
    height: 34px;
  }

  .toolbar {
    flex-wrap: wrap;
  }

  .toolbar-search {
    flex-basis: 100%;
  }

  .actions {
    width: 100%;
    justify-content: space-between;
    overflow-x: auto;
    scrollbar-width: none;
  }

  .custom-sort-banner {
    flex-direction: column;
    align-items: stretch;
  }

  .manage-bar {
    bottom: calc(var(--mobile-tabbar-offset, 0px) + 8px);
    padding: 10px 12px;
    align-items: stretch;
    flex-direction: column;
  }

  .manage-btns :deep(.van-button) {
    flex: 1 1 calc(33.333% - 8px);
    min-width: 74px;
  }

  .library-page.is-manage-mode {
    --manage-bar-reserved-space: 156px;
  }

  .library-page.is-manage-mode .content-pagination {
    margin-bottom: 136px;
  }
}

@media (min-width: 1024px) {
  .manage-bar {
    left: calc(var(--sidebar-width) + 22px);
    right: 22px;
    bottom: 18px;
  }
}
</style>
