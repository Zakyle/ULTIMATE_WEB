<template>
  <div class="ld-page" :class="{ 'has-selection': selectedCount }">
    <div v-if="loading && !listInfo" class="ld-loading"><FSpinner /></div>
    <FEmpty v-else-if="!listInfo" glyph="&#xE8FD;" title="清单不存在或已删除">
      <template #actions>
        <FButton @click="router.push('/lists')">返回清单</FButton>
      </template>
    </FEmpty>

    <template v-else>
      <FPageHeader :title="listInfo.name">
        <template #subtitle>
          {{ listInfo.desc || (listInfo.is_default ? '默认收藏夹' : '') }}
          <template v-if="listInfo.desc || listInfo.is_default"> · </template>
          {{ currentItems.length }} {{ isVideo ? '部视频' : '本漫画' }}
          <template v-if="currentFilteredItems.length !== currentItems.length">，筛选后 {{ currentFilteredItems.length }}</template>
        </template>
        <FComboBox
          :model-value="currentSortType"
          :options="SORT_OPTIONS"
          aria-label="排序"
          @change="setSortType"
        />
        <FButton glyph="&#xE71C;" :class="{ 'is-filtering': filterCount }" @click="showFilterPanel = true">
          筛选<span v-if="filterCount" class="ld-badge">{{ filterCount }}</span>
        </FButton>
        <FButton
          v-if="!isVideo"
          glyph="&#xE896;"
          :disabled="downloadLoading || filteredComics.length === 0"
          @click="handleBatchDownload"
        >全部下载</FButton>
        <FButton v-if="!listInfo.is_default" v-tip="'更多'" variant="subtle" glyph="&#xE712;" aria-label="更多" @click="openListMenu($event.currentTarget)" />
      </FPageHeader>

      <div v-if="hasActiveFilter" class="ld-chips" aria-label="当前筛选">
        <button v-if="currentSortType" type="button" class="ld-chip" @click="clearSort">{{ sortLabel }}<i class="f-glyph">&#xE711;</i></button>
        <button v-if="minScore !== null && minScore > 0" type="button" class="ld-chip" @click="clearScoreFilter">评分 ≥ {{ minScore }}<i class="f-glyph">&#xE711;</i></button>
        <button v-for="tag in selectedIncludeTags" :key="`in-${tag.id}`" type="button" class="ld-chip is-include" @click="removeIncludeTag(tag.id)">包含 {{ tag.name }}<i class="f-glyph">&#xE711;</i></button>
        <button v-for="tag in selectedExcludeTags" :key="`ex-${tag.id}`" type="button" class="ld-chip is-exclude" @click="removeExcludeTag(tag.id)">排除 {{ tag.name }}<i class="f-glyph">&#xE711;</i></button>
        <button v-for="author in selectedAuthorsDisplay" :key="`au-${author}`" type="button" class="ld-chip" @click="removeAuthor(author)">作者 {{ author }}<i class="f-glyph">&#xE711;</i></button>
        <button v-for="list in selectedLists" :key="`li-${list.id}`" type="button" class="ld-chip" @click="removeList(list.id)">清单 {{ list.name }}<i class="f-glyph">&#xE711;</i></button>
        <button v-if="!isVideo && unreadOnly" type="button" class="ld-chip" @click="removeUnreadOnly">仅未读<i class="f-glyph">&#xE711;</i></button>
        <FButton variant="subtle" compact @click="clearAllFilters">全部清除</FButton>
      </div>

      <FEmpty
        v-if="currentFilteredItems.length === 0"
        :glyph="currentItems.length ? '' : ''"
        :title="currentItems.length ? '没有符合筛选的内容' : '清单还是空的'"
        :description="currentItems.length ? '换个筛选条件试试' : '在详情页或库里右键「加入清单」，内容就会出现在这里'"
      />

      <div v-else class="f-tiles" :class="{ 'is-video': isVideo, 'f-tiles-selecting': selectedCount }">
        <FMediaTile
          v-for="item in pagedItems"
          :key="getItemSelectionKey(item)"
          data-testid="list-detail-card"
          :src="isVideo ? getCoverUrl(item) : getCoverUrl(item.cover_path)"
          :title="item.title"
          :aspect="isVideo ? '16 / 9' : '3 / 4'"
          :badge="item.source === 'preview' ? '预览' : ''"
          selectable
          :selected="isItemSelected(item)"
          @click="onTileClick(item, $event)"
          @check="toggleItemSelection(item)"
          @open="openItem(item)"
          @contextmenu="openItemMenu($event, item)"
        >
          <template #subtitle>
            <template v-if="item.score">★ {{ item.score }} · </template>
            <template v-if="isVideo">{{ item.code || '视频' }}</template>
            <template v-else>{{ readProgress(item) }}</template>
          </template>
          <template v-if="!listInfo.is_default" #tools>
            <FButton v-tip="'移出清单'" compact glyph="&#xE711;" aria-label="移出清单" @click="removeOne(item)" />
          </template>
        </FMediaTile>
      </div>

      <AppPagination
        v-if="totalItems > pageSize"
        v-model="currentPage"
        class="ld-pager"
        :total-items="totalItems"
        :page-size="pageSize"
      />
    </template>

    <FCommandBar :count="selectedCount" label="对选中的内容操作" @clear="clearSelection">
      <FButton glyph="&#xE9F5;" @click="openBatchMenu($event.currentTarget)">批量处理</FButton>
      <FButton v-if="!isVideo" glyph="&#xE896;" :disabled="downloadLoading" @click="handleManageBatchDownload">下载</FButton>
      <FButton v-if="canMoveToLocal" glyph="&#xE8DE;" :disabled="moveToLocalLoading" @click="handleBatchMoveToLocal">移到本地库</FButton>
      <FButton glyph="&#xE711;" :disabled="batchRemoveLoading" @click="handleBatchRemoveFromList">移出清单</FButton>
      <FButton class="ld-danger" glyph="&#xE74D;" :disabled="batchTrashLoading" @click="handleBatchMoveToTrashFromList">移入回收站</FButton>
    </FCommandBar>

    <FDialog
      v-model:open="showFilterPanel"
      :focus-input="false"
      title="筛选"
      primary-text="应用"
      wide
      class="ld-filter-dialog"
      @primary="applyFilterAndClose"
    >
      <AdvancedFilter
        v-model:include-tags="tempIncludeTags"
        v-model:exclude-tags="tempExcludeTags"
        v-model:selected-authors="tempSelectedAuthors"
        v-model:selected-list-ids="tempSelectedListIds"
        v-model:min-score="tempMinScore"
        v-model:unread-only="tempUnreadOnly"
        :tags="allTags"
        :authors="availableAuthors"
        :lists="availableLists"
        :is-video-mode="isVideo"
      />
    </FDialog>
  </div>
</template>

<script setup>
// 桌面版清单详情：和本地库一样的封面墙，单击打开、点勾或 Ctrl+单击多选，底部命令栏批量操作。
// 数据和操作在 useListDetail，和手机版共用。
import { computed, watch } from 'vue'
import AdvancedFilter from '@/components/filter/AdvancedFilter.vue'
import AppPagination from '@/components/common/AppPagination.vue'
import { useListDetail } from '@/composables/useListDetail'
import { useSelectionKeys } from '@/desktop/useSelectionKeys'
import FButton from '@/desktop/ui/FButton.vue'
import FComboBox from '@/desktop/ui/FComboBox.vue'
import FCommandBar from '@/desktop/ui/FCommandBar.vue'
import FDialog from '@/desktop/ui/FDialog.vue'
import FEmpty from '@/desktop/ui/FEmpty.vue'
import FMediaTile from '@/desktop/ui/FMediaTile.vue'
import FPageHeader from '@/desktop/ui/FPageHeader.vue'
import { comicReadingStatus, READING_STATUS_LABELS } from '@/utils'
import FSpinner from '@/desktop/ui/FSpinner.vue'
import { confirmDialog, showMenu, toast, vTip } from '@/desktop/ui/overlays'

defineOptions({ name: 'ListDetailDesktop' })

const SORT_OPTIONS = [
  { value: '', label: '默认顺序' },
  { value: 'create_time', label: '按添加时间' },
  { value: 'composite', label: '按综合评分从高到低' },
  { value: 'score', label: '按我的评分从高到低' },
  { value: 'read_time', label: '按最后阅读时间' },
  { value: 'read_status', label: '未读优先' }
]

const {
  router, loading, listInfo, activeContentType, showFilterPanel, currentSortType, minScore, unreadOnly,
  tempMinScore, tempIncludeTags, tempExcludeTags, tempSelectedAuthors, tempSelectedListIds, tempUnreadOnly,
  downloadLoading, manageMode, selectedItemKeys, batchRemoveLoading, batchTrashLoading, moveToLocalLoading,
  includeTags, excludeTags, selectedAuthors, selectedListIds,
  currentItems, allTags, availableAuthors, availableLists, getItemSelectionKey,
  sortLabel, selectedIncludeTags, selectedExcludeTags, selectedAuthorsDisplay, selectedLists, hasActiveFilter,
  filteredComics, currentFilteredItems, pageSize, currentPage, totalItems, pagedItems,
  selectedCount, canMoveToLocal, batchTaskActions, getCoverUrl, goToComic, goToVideo,
  removeComic, removeVideo, confirmDelete, setSortType, clearSort,
  removeIncludeTag, removeExcludeTag, removeAuthor, removeList, removeUnreadOnly, clearScoreFilter, clearAllFilters,
  isItemSelected, toggleItemSelection, toggleSelectAllItems, allCurrentSelected,
  handleBatchTaskAction, applyFilterAndClose, handleBatchDownload, handleManageBatchDownload,
  handleBatchRemoveFromList, handleBatchMoveToTrashFromList, handleBatchMoveToLocal
} = useListDetail({
  notify: toast,
  confirm: ({ title, message, confirmButtonText, danger }) => confirmDialog(title, message, { primaryText: confirmButtonText || '确定', danger })
})

const isVideo = computed(() => activeContentType.value === 'video')
const filterCount = computed(() => includeTags.value.length + excludeTags.value.length + selectedAuthors.value.length
  + selectedListIds.value.length + (minScore.value > 0 ? 1 : 0) + (unreadOnly.value ? 1 : 0))

// 桌面版没有「管理模式」开关：有选中项时就是管理状态（批量下载按钮等看这个值）
watch(selectedCount, (count) => { manageMode.value = count > 0 })

function clearSelection() {
  selectedItemKeys.value = []
}

function openItem(item) {
  if (isVideo.value) goToVideo(item)
  else goToComic(item)
}

// 单击打开；Ctrl / Shift + 单击或已经有选中项时切换选中
function onTileClick(item, event) {
  if (event?.ctrlKey || event?.metaKey || event?.shiftKey || selectedCount.value > 0) toggleItemSelection(item)
  else openItem(item)
}

function readProgress(item) {
  const total = Number(item.total_page || 0)
  const current = Number(item.current_page || 0)
  const status = comicReadingStatus(item)
  if (status === 'read') return '已读完'
  if (!total) return READING_STATUS_LABELS[status]
  return status === 'reading' ? `读到 ${current} / ${total}` : `${total} 页 · 未读`
}

function removeOne(item) {
  if (isVideo.value) removeVideo(item.id, item.source)
  else removeComic(item.id, item.source)
}

function openItemMenu(event, item) {
  if (!isItemSelected(item) && selectedCount.value > 0) {
    // 右键没选中的项：只针对它自己
    selectedItemKeys.value = []
  }
  const many = selectedCount.value > 1 && isItemSelected(item)
  if (many) {
    showMenu(event, [
      { label: `批量处理选中的 ${selectedCount.value} 项…`, glyph: '', onClick: () => openBatchMenu(event) },
      { label: '移出清单', glyph: '', onClick: handleBatchRemoveFromList },
      { divider: true },
      { label: '移入回收站', glyph: '', danger: true, onClick: handleBatchMoveToTrashFromList }
    ])
    return
  }
  showMenu(event, [
    { label: '打开', glyph: '', onClick: () => openItem(item) },
    { label: isItemSelected(item) ? '取消选择' : '选择', glyph: '', onClick: () => toggleItemSelection(item) },
    !listInfo.value?.is_default && { divider: true },
    !listInfo.value?.is_default && { label: '移出清单', glyph: '', onClick: () => removeOne(item) }
  ])
}

function openBatchMenu(target) {
  const actions = batchTaskActions.value
  if (!actions.length) {
    toast('选中的内容没有可用的批量处理', 'warning')
    return
  }
  showMenu(target, actions.map((action) => ({
    label: action.disabled && action.subname ? `${action.name}（${action.subname}）` : action.name,
    disabled: Boolean(action.disabled),
    onClick: () => handleBatchTaskAction(action)
  })))
}

function openListMenu(target) {
  showMenu(target, [
    { label: '删除清单', glyph: '', danger: true, onClick: confirmDelete }
  ])
}

useSelectionKeys({
  selectAll: () => { if (!allCurrentSelected.value) toggleSelectAllItems() },
  clear: clearSelection,
  remove: () => { if (selectedCount.value && !listInfo.value?.is_default) handleBatchRemoveFromList() }
})
</script>

<style scoped>
.ld-page { padding-bottom: 40px; }
.ld-page.has-selection { padding-bottom: 96px; }
.ld-loading { display: grid; place-items: center; padding: 96px 0; }
.ld-badge {
  margin-left: 6px;
  padding: 0 6px;
  border-radius: 8px;
  background: var(--f-accent);
  color: var(--f-accent-text);
  font: 600 11px/16px var(--f-font-small);
}
.ld-chips {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  gap: 6px;
  margin: -6px 0 16px;
}
.ld-chip {
  display: inline-flex;
  align-items: center;
  gap: 6px;
  height: 26px;
  padding: 0 8px 0 10px;
  border: 1px solid var(--f-control-stroke);
  border-radius: 13px;
  background: var(--f-control);
  color: var(--f-text-1);
  font: 400 12px/16px var(--f-font-small);
  cursor: default;
}
.ld-chip:hover { background: var(--f-control-hover); }
.ld-chip .f-glyph { font-size: 9px; color: var(--f-text-2); }
.ld-chip.is-include { border-color: color-mix(in srgb, var(--f-success) 45%, transparent); }
.ld-chip.is-exclude { border-color: color-mix(in srgb, var(--f-danger) 45%, transparent); }
.ld-pager { margin-top: 24px; }
.ld-danger { color: var(--f-danger); }
</style>

