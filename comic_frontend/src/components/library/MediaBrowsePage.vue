<template>
  <div ref="rootEl" class="media-browse" :class="{ 'is-manage-mode': isManageMode }" @pointerdown="marquee.onPointerDown">
    <!-- Filter & Sort Bar -->
    <div class="toolbar">
      <FTextBox
        v-if="desktopUi"
        v-model="searchKeyword"
        class="toolbar-search toolbar-search--desktop"
        glyph="&#xE721;"
        :placeholder="searchPlaceholder"
        :aria-label="searchPlaceholder"
        clearable
        esc-clears
      />
      <van-search
        v-else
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
            <UiIcon name="cross" />
          </button>
        </template>
      </van-search>
      
      <div class="actions" role="toolbar" :aria-label="`${label}工具`">
        <div class="actions-group">
          <ToolbarIconButton
            label="排序"
            :tip="sortTip"
            icon="sort"
            :active="Boolean(currentSortField)"
            @click="onSortClick"
          />
          <ToolbarIconButton
            label="筛选"
            :tip="filterTip"
            icon="filter-o"
            :active="activeFilters.length > 0"
            :badge="activeFilters.length || ''"
            @click="showFilterPanel = true"
          />
        </div>
        <div v-slider class="actions-group actions-group--views" role="group" aria-label="显示模式">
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
          <slot name="toolbar-end" />
          <ToolbarIconButton
            label="刷新列表"
            tip-align="end"
            tip="刷新列表：重新加载当前列表、标签和清单"
            icon="replay"
            :class="{ 'is-spinning': refreshing }"
            @click="refresh"
          />
        </div>
      </div>
    </div>

    <div v-if="showKinds" class="kind-bar">
      <div v-slider class="kind-tabs" role="tablist" aria-label="视频分类">
        <button
          v-for="kind in kindOptions"
          :key="kind.value"
          type="button"
          role="tab"
          class="kind-tab"
          :class="{ 'is-active': videoKind === kind.value }"
          :aria-selected="videoKind === kind.value"
          @click="switchKind(kind.value)"
        >
          {{ kind.label }}<span v-if="kind.count !== undefined" class="kind-tab__count">{{ kind.count }}</span>
        </button>
      </div>
      <button v-if="isGeneral" type="button" class="folder-toggle" @click="setFlatFolders(!flatFolders)">
        <UiIcon :name="flatFolders ? 'cluster-o' : 'apps-o'" />{{ flatFolders ? '按文件夹看' : '平铺全部' }}
      </button>
    </div>

    <nav v-if="showKinds && shownKind === 'general' && (folderCrumbs.length > 1 || !flatFolders)" class="folder-crumbs" aria-label="当前文件夹">
      <template v-for="(crumb, index) in folderCrumbs" :key="crumb.path">
        <UiIcon v-if="index" name="arrow" class="folder-crumbs__arrow" />
        <button
          type="button"
          class="folder-crumb"
          :disabled="index === folderCrumbs.length - 1"
          @click="openFolder(crumb.path)"
        >{{ crumb.name }}</button>
      </template>
      <LastWatchedButton v-if="folderLastWatched && !isManageMode" :last="folderLastWatched" class="folder-crumbs__resume" @play="emit('play', $event)" />
    </nav>

    <!-- Active Filters -->
    <div v-if="desktopUi && activeFilters.length > 0" class="f-chips browse-chips" aria-label="当前筛选">
      <button
        v-for="filter in activeFilters"
        :key="filter.id"
        type="button"
        class="f-chip"
        :aria-label="`去掉筛选：${filter.label}`"
        @click="removeFilter(filter)"
      >{{ filter.label }}<i class="f-glyph" aria-hidden="true">&#xE711;</i></button>
      <FButton variant="subtle" compact @click="clearAllFilters">全部清除</FButton>
    </div>
    <div v-else-if="activeFilters.length > 0" class="active-filters">
      <UiTag 
        v-for="filter in activeFilters" 
        :key="filter.id" 
        closeable 
        type="primary" 
        @close="removeFilter(filter)"
      >
        {{ filter.label }}
      </UiTag>
      <UiButton size="mini" plain @click="clearAllFilters">清空</UiButton>
    </div>

    <div v-if="showCustomSortBanner && desktopUi" class="f-infobar browse-infobar" role="status">
      <i class="f-glyph" aria-hidden="true">&#xE946;</i>
      <span>当前按自定义顺序显示</span>
      <FButton compact @click="openCustomOrderEditor">调整顺序</FButton>
    </div>
    <div v-else-if="showCustomSortBanner" class="custom-sort-banner">
      <div class="custom-sort-banner__copy">当前按自定义顺序显示</div>
      <UiButton size="small" plain type="primary" @click="openCustomOrderEditor">
        调整顺序
      </UiButton>
    </div>

    <slot name="banner" />

    <!-- Content Area -->
    <UiPullRefresh v-model="pullRefreshing" class="browse-pull" :disabled="desktopUi" :success-text="pullText" @refresh="emit('pull')">
    <div ref="contentEl" class="content-area" :class="{ 'is-refreshing': isRefreshing }">
      <KeepAlive>
        <FolderGrid v-if="isVideoMode && folders.length" :folders="folders" :mode="mediaViewMode" @open="openFolder" @play="emit('play', $event)" />
      </KeepAlive>

      <!-- 漫画、各类视频各留一份网格，来回切换不用重新生成卡片和加载封面 -->
      <KeepAlive include="MediaGrid">
      <MediaGridSkeleton v-if="isLoading" />
      
      <EmptyState 
        v-else-if="displayItems.length === 0 && !folders.length" 
        :title="emptyTitle" 
        :description="emptyDescription"
      />

      <MediaGrid
        v-else-if="displayItems.length > 0"
        :key="isVideoMode ? `video-${shownKind}` : 'comic'"
        :landscape="isVideoMode && shownKind === 'general'"
        :items="pagedItems" 
        :content-type="isVideoMode ? 'video' : 'comic'"
        :show-favorite="true"
        :is-favorited="isFavorited"
        :selectable="isManageMode"
        :selected-ids="selectedIds"
        :show-progress="!isVideoMode"
        virtual
        @click="onItemClick"
        @play="emit('play', $event)"
        @toggle-favorite="toggleFavorite"
        @select="toggleSelection"
        @direct-read="emit('direct-read', $event)"
        @context-menu="onCardContextMenu"
        person-filter
        @filter="onCardFilter"
        :class="{ 'video-mode': isVideoMode }"
      />
      </KeepAlive>
    </div>

    <AppPagination
      v-if="displayItems.length > 0"
      v-model="currentPage"
      class="content-pagination"
      :total-items="totalItems"
      :page-size="pageSize"
    />
    </UiPullRefresh>

    <!-- Management Bar (Bottom) -->
    <FCommandBar
      v-if="desktopUi"
      :show="isManageMode"
      :count="selectedIds.length"
      :label="`${label}批量操作`"
      class="browse-cmdbar"
      @clear="exitManageMode"
    >
      <FButton glyph="&#xE8B3;" @click="toggleSelectAllItems">{{ isAllItemsSelected ? '取消全选' : '全选全部' }}</FButton>
      <slot name="manage-before" />
      <FButton glyph="&#xE8FD;" :disabled="selectedIds.length === 0" @click="openBatchListPopup">加入清单</FButton>
      <slot name="manage-after" />
      <FButton class="browse-danger" glyph="&#xE74D;" :disabled="selectedIds.length === 0" @click="batchMoveToTrash">移入回收站</FButton>
    </FCommandBar>
    <transition v-else name="slide-up">
      <div v-if="isManageMode" class="manage-bar">
        <div class="selection-info">已选 {{ selectedIds.length }} 项</div>
        <div class="manage-btns">
          <UiButton size="small" @click="exitManageMode">取消</UiButton>
          <UiButton size="small" plain @click="toggleSelectAllItems">
            {{ isAllItemsSelected ? '取消全选' : '全选全部' }}
          </UiButton>
          <slot name="manage-before" />
          <UiButton size="small" type="primary" :disabled="selectedIds.length === 0" @click="openBatchListPopup">
            加入清单
          </UiButton>
          <slot name="manage-after" />
          <UiButton size="small" type="danger" :disabled="selectedIds.length === 0" @click="batchMoveToTrash">
            移入回收站
          </UiButton>
        </div>
      </div>
    </transition>

    <!-- Panels -->
    <SortPanel
      v-if="!desktopUi"
      v-model:show="showSortPanel"
      :options="sortOptions"
      :model-value="encodeSortSelection(currentSortField, currentSortOrder)"
      @confirm="onSortConfirm"
    />

    <FDialog
      v-if="desktopUi"
      v-model:open="showFilterPanel"
      :focus-input="false"
      title="筛选"
      primary-text="应用"
      wide
      @primary="applyFilters()"
    >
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
        v-model:unread-only="unreadOnly"
        :enhanced="enhancedFilters"
        :facets="filterFacets"
        :tags="filterTags"
        :authors="availableAuthors"
        :makers="availableMakers"
        :lists="availableLists"
        :is-video-mode="isVideoMode"
        :general="isGeneral"
        v-model:media="mediaFilters"
      />
    </FDialog>
    <van-popup
      v-else
      v-model:show="showFilterPanel"
      :position="isDesktop ? 'center' : 'bottom'"
      round
      :style="isDesktop ? { width: 'min(700px, 92vw)', height: '85vh' } : { height: '80%' }"
    >
      <div class="filter-panel">
        <UiNavBar title="筛选" left-text="关闭" @click-left="showFilterPanel = false">
          <template #right>
            <UiButton type="primary" size="small" @click="applyFilters()">
              确定
            </UiButton>
          </template>
        </UiNavBar>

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
          v-model:unread-only="unreadOnly"
          :enhanced="enhancedFilters"
          :facets="filterFacets"
          :tags="filterTags"
          :authors="availableAuthors"
          :makers="availableMakers"
          :lists="availableLists"
          :is-video-mode="isVideoMode"
          :general="isGeneral"
          v-model:media="mediaFilters"
        />
      </div>
    </van-popup>

    <!-- Batch List Popup -->
    <FDialog
      v-if="desktopUi"
      v-model:open="showBatchListPopup"
      title="加入清单"
      primary-text="加入"
      :primary-disabled="batchSelectedListIds.length === 0"
      @primary="batchAddToLists"
    >
      <p class="f-dialog__hint">把选中的 {{ selectedIds.length }} 项加入下面勾选的清单。</p>
      <div v-if="availableLists.length" class="browse-lists" role="group" aria-label="清单">
        <label v-for="list in availableLists" :key="list.id" class="browse-list">
          <input
            type="checkbox"
            :checked="batchSelectedListIds.includes(list.id)"
            @change="toggleBatchListItem(list.id)"
          >
          <span class="browse-list__name">{{ list.name }}</span>
          <span class="browse-list__count">{{ list.item_count || 0 }}</span>
        </label>
      </div>
      <p v-else class="f-dialog__hint">还没有清单，先到「管理 → 清单」新建一个。</p>
    </FDialog>
    <van-popup
      v-else
      v-model:show="showBatchListPopup"
      position="bottom"
      round
      :style="{ height: '60%' }"
    >
      <div class="batch-list-popup">
        <UiNavBar title="批量加入清单">
          <template #right>
            <UiButton type="primary" size="small" @click="batchAddToLists">保存</UiButton>
          </template>
        </UiNavBar>

        <UiCheckboxGroup v-model="batchSelectedListIds">
          <UiCellGroup inset>
            <UiCell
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
                <UiCheckbox :name="list.id" @click.stop />
              </template>
            </UiCell>
          </UiCellGroup>
        </UiCheckboxGroup>

        <div class="list-action">
          <UiButton type="primary" block @click="batchAddToLists">保存</UiButton>
        </div>
      </div>
    </van-popup>

    <ContentOrderEditor
      v-model:show="showCustomOrderEditor"
      :items="orderEditorItems"
      @save="saveCustomOrder"
    />

    <slot />
  </div>
</template>

<script setup>
import { UiButton, UiCell, UiCellGroup, UiCheckbox, UiCheckboxGroup, UiIcon, UiNavBar, UiPullRefresh, UiTag } from '@/components/ui'
import SortPanel from '@/components/common/SortPanel.vue'
import FolderGrid from '@/components/library/FolderGrid.vue'
import LastWatchedButton from '@/components/library/LastWatchedButton.vue'
import MediaGrid from '@/components/common/MediaGrid.vue'
import AppPagination from '@/components/common/AppPagination.vue'
import AdvancedFilter from '@/components/filter/AdvancedFilter.vue'
import ToolbarIconButton from '@/components/common/ToolbarIconButton.vue'
import ContentOrderEditor from '@/components/common/ContentOrderEditor.vue'
import EmptyState from '@/components/common/EmptyState.vue'
import MediaGridSkeleton from '@/components/common/MediaGridSkeleton.vue'
import { computed, nextTick, onActivated, onBeforeUnmount, onDeactivated, onMounted, ref, watch } from 'vue'
import { desktopUi } from '@/desktop/desktopUi'
import { useLibraryDesktop } from '@/desktop/useLibraryDesktop'
import { notify } from '@/composables/uiFeedback'
import FButton from '@/desktop/ui/FButton.vue'
import FCommandBar from '@/desktop/ui/FCommandBar.vue'
import FDialog from '@/desktop/ui/FDialog.vue'
import FTextBox from '@/desktop/ui/FTextBox.vue'
import { showMenu } from '@/desktop/ui/overlays'
import { isIosApp } from '@/runtime/iosShell'
import { encodeSortSelection } from '@/utils'
import { captureLayout, slideIn, vSlider } from '@/utils/motion'

// 本地库 / 预览库共用的页面。browse 是 useMediaBrowse() 的返回值（一组 ref 和方法，不会整体替换）
const props = defineProps({
  browse: { type: Object, required: true },
  label: { type: String, required: true },
  pullText: { type: String, default: '已刷新' }
})
const emit = defineEmits(['pull', 'play', 'direct-read'])

const {
  enhancedFilters,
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
  items,
  displayItems,
  showCustomSortBanner,
  orderEditorItems,
  pageSize,
  totalItems,
  pagedItems,
  applyFilters,
  isLoading,
  isRefreshing,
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
  currentPage
} = props.browse

const rootEl = ref(null)
const contentEl = ref(null)

// ---------- 桌面版：右键菜单、框选、快捷键
const { marquee, onCardContextMenu, bindKeys, unbindKeys } = useLibraryDesktop({
  browse: props.browse,
  rootEl,
  isLocal: props.label === '本地库',
  emit
})
onMounted(bindKeys)
onActivated(bindKeys)
onDeactivated(unbindKeys)
onBeforeUnmount(unbindKeys)

const refreshing = ref(false)

async function refresh() {
  if (refreshing.value) return
  refreshing.value = true
  try {
    // 很快就好也转满一圈，看得出来刷新过
    await Promise.all([initializePage(true), new Promise((resolve) => setTimeout(resolve, 600))])
    notify('已刷新', 'success')
  } catch (error) {
    console.error('刷新失败:', error)
    notify('刷新失败', 'error')
  } finally {
    refreshing.value = false
  }
}

// 排序：桌面版直接弹菜单，点了就生效；手机版用底部选择器
function onSortClick(event) {
  if (!desktopUi.value) {
    showSortPanel.value = true
    return
  }
  const current = encodeSortSelection(currentSortField.value, currentSortOrder.value)
  showMenu(event.currentTarget || event, sortOptions.value.map((option) => ({
    label: option.text,
    glyph: option.value === current ? '\uE73E' : ' ',
    onClick: () => onSortConfirm({ selectedOptions: [option] })
  })))
}

function switchKind(kind) {
  // 换内容的瞬间页面会变短，先撑住，免得滚动位置跳一下
  if (rootEl.value) rootEl.value.style.minHeight = `${Math.ceil(window.innerHeight + window.scrollY)}px`
  return setVideoKind(kind)
}

// 换了漫画 / 视频、分类、文件夹：新内容从对应的一侧滑进来
const kindIndex = (kind) => kindOptions.value.findIndex((option) => option.value === kind)
const folderDepth = (path) => (path ? path.split('/').length : 0)

watch([isVideoMode, shownKind, shownFolder], ([video, kind, folder], [oldVideo, oldKind, oldFolder]) => {
  let direction
  if (video !== oldVideo) direction = video ? 1 : -1
  else if (!video) return
  else if (kind !== oldKind) direction = Math.sign(kindIndex(kind) - kindIndex(oldKind))
  // App 里进出文件夹由系统来动，见 iosPages.js
  else if (isIosApp) return
  else direction = Math.sign(folderDepth(folder) - folderDepth(oldFolder))
  slideIn(contentEl.value, direction)
}, { flush: 'post' })

// 大 / 中 / 小 / 列表：卡片从原来的位置变过去
watch(mediaViewMode, async () => {
  const play = captureLayout(contentEl.value, '.media-card, .folder-tile')
  await nextTick()
  await nextTick()
  play()
})
</script>

<style scoped>
.media-browse {
  display: flex;
  flex-direction: column;
  overflow-x: clip;
  min-height: 100vh;
  min-height: 100dvh;
  --manage-bar-reserved-space: 0px;
  padding-bottom: var(--manage-bar-reserved-space);
  transition: padding-bottom 180ms var(--ease-standard);
}

.media-browse.is-manage-mode {
  --manage-bar-reserved-space: 112px;
}

.media-browse.is-manage-mode .content-pagination {
  margin-bottom: 92px;
}

/* ---------- 影片 / 普通视频 ---------- */
.kind-bar {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 10px;
  min-height: 48px;
  padding: 0 10px 12px;
}

.kind-tabs {
  display: flex;
  padding: 3px;
  border-radius: var(--radius-md);
  background: var(--surface-sunken);
  --slide-radius: var(--radius-sm);
  --slide-bg: var(--surface-3);
  --slide-shadow: var(--shadow-xs);
}

.kind-tab {
  display: inline-flex;
  align-items: center;
  gap: 5px;
  padding: 5px 14px;
  border: 0;
  border-radius: var(--radius-sm);
  background: transparent;
  color: var(--text-secondary);
  font: inherit;
  font-size: 13px;
  font-weight: 600;
  white-space: nowrap;
  cursor: pointer;
  transition: color var(--motion-base) var(--ease-standard);
}

.kind-tab.is-active {
  color: var(--brand-600);
}

.is-spinning :deep(.van-icon),
.is-spinning :deep(.ui-icon) {
  animation: refresh-spin 600ms linear infinite;
}

@keyframes refresh-spin {
  to {
    transform: rotate(360deg);
  }
}

.actions-group--views :deep(.tib.is-active) {
  background: transparent;
}

.kind-tab__count {
  color: var(--text-tertiary);
  font-size: 11px;
  font-variant-numeric: tabular-nums;
}

.folder-toggle,
.folder-crumb {
  border: 0;
  background: none;
  color: var(--text-secondary);
  font: inherit;
  font-size: 13px;
  cursor: pointer;
}

.folder-toggle {
  display: inline-flex;
  align-items: center;
  gap: 5px;
  padding: 6px;
  white-space: nowrap;
}

.folder-toggle:hover,
.folder-crumb:hover:not(:disabled) {
  color: var(--brand-600);
}

.folder-crumbs {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  gap: 2px;
  padding: 0 10px 10px;
}

.folder-crumb {
  padding: 4px 6px;
}

.folder-crumb:disabled {
  color: var(--text-strong);
  font-weight: 600;
  cursor: default;
}

.folder-crumbs__resume {
  margin-left: 8px;
}

.folder-crumbs__arrow {
  color: var(--text-tertiary);
  font-size: 11px;
}

@media (max-width: 767px) {
  .kind-tab {
    padding: 5px 10px;
  }
}

/* 撑满剩余高度，列表短的时候也能下拉 */
.browse-pull {
  flex: 1;
  display: flex;
  flex-direction: column;
  min-height: 55vh;
}

.toolbar {
  display: flex;
  align-items: center;
  gap: 10px;
  padding: 10px;
  margin-bottom: 12px;
  position: sticky;
  top: calc(var(--app-sticky-top, 0px) + 10px);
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
  border-radius: var(--radius-md);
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
  border-radius: var(--radius-full);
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
  border-radius: var(--radius-full);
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

@media (max-width: 767px) {
  .content-pagination {
    margin-inline: 12px;
  }
}

.manage-bar {
  position: fixed;
  left: 12px;
  right: 12px;
  bottom: 18px;
  background: var(--layout-tabbar-bg);
  border: 1px solid var(--border-soft);
  border-radius: var(--radius-lg);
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
  border-radius: var(--radius-lg) var(--radius-lg) 0 0;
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
    margin-inline: 10px;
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
  }

  .actions-group {
    min-width: 0;
  }

  .actions :deep(.tib) {
    flex: 0 1 34px;
    min-width: 26px;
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

  .media-browse.is-manage-mode {
    --manage-bar-reserved-space: 156px;
  }

  .media-browse.is-manage-mode .content-pagination {
    margin-bottom: 136px;
  }
}

.content-area {
  transition: opacity 120ms ease;
}

.content-area.is-refreshing {
  opacity: 0.5;
  transition: opacity 200ms ease 180ms;
}

@media (min-width: 768px) {
  .manage-bar {
    left: calc(var(--sidebar-width) + 22px + env(safe-area-inset-left, 0px));
    right: calc(22px + env(safe-area-inset-right, 0px));
    bottom: calc(18px + env(safe-area-inset-bottom, 0px));
  }
}
</style>
