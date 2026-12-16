<template>
  <div class="list-detail desktop-page-shell">
    <van-nav-bar
      :title="listInfo?.name || '清单详情'"
      left-text="返回"
      left-arrow
      @click-left="$router.back()"
    >
      <template #right v-if="listInfo">
        <div class="nav-right">
          <van-button
            size="mini"
            plain
            type="primary"
            class="manage-btn"
            @click="toggleManageMode"
          >
            {{ manageMode ? '完成' : '管理' }}
          </van-button>
          <van-icon
            v-if="!listInfo?.is_default && !manageMode"
            name="delete-o"
            size="18"
            @click="confirmDelete"
          />
        </div>
      </template>
    </van-nav-bar>
    
    <van-loading v-if="loading && !listInfo" class="loading-center" />
    
    <template v-else-if="listInfo">
      <div class="list-header">
        <p class="list-desc">{{ listInfo.desc || '暂无描述' }}</p>
        <div class="list-stats">
          <span class="tab-count">
            {{ listInfo.content_type === 'comic' ? '漫画' : '视频' }}: ({{ (listInfo.content_type === 'comic' ? (listInfo.comics || []).length : (listInfo.videos || []).length) }})
          </span>
        </div>
      </div>
      
      <div class="action-bar">
        <van-button 
          size="small" 
          type="primary" 
          plain 
          @click="showSortPanel = true"
          class="action-btn"
        >
          排序
          <van-icon name="sort" />
        </van-button>
        <van-button 
          size="small" 
          type="primary" 
          plain 
          @click="showFilterPanel = true"
          class="action-btn"
        >
          筛选
          <van-icon name="filter-o" />
        </van-button>
        <van-button 
          v-if="listInfo.content_type === 'comic'"
          size="small" 
          type="primary" 
          plain 
          @click="handleBatchDownload"
          :loading="downloadLoading"
          :disabled="filteredComics.length === 0 || manageMode"
          class="action-btn"
        >
          批量下载
          <van-icon name="down" />
        </van-button>
      </div>

      <div v-if="manageMode" class="manage-action-bar">
        <div class="manage-summary">已选 {{ selectedCount }} 项</div>
        <div class="manage-actions">
          <van-button size="small" plain type="primary" @click="toggleSelectAllItems">
            {{ allCurrentSelected ? '取消全选' : '全选' }}
          </van-button>
          <van-button
            size="small"
            type="primary"
            plain
            :disabled="selectedCount === 0"
            @click="openBatchTaskSheet"
          >
            批量处理
          </van-button>
          <van-button
            size="small"
            type="primary"
            plain
            :disabled="selectedCount === 0"
            :loading="downloadLoading"
            @click="handleManageBatchDownload"
          >
            下载
          </van-button>
          <van-button
            size="small"
            type="warning"
            plain
            :disabled="selectedCount === 0 || !canMoveToLocal"
            :loading="moveToLocalLoading"
            @click="handleBatchMoveToLocal"
          >
            移动到本地
          </van-button>
          <van-button
            size="small"
            type="danger"
            plain
            :disabled="selectedCount === 0"
            :loading="batchRemoveLoading"
            @click="handleBatchRemoveFromList"
          >
            移出清单
          </van-button>
          <van-button
            size="small"
            type="danger"
            :disabled="selectedCount === 0"
            :loading="batchTrashLoading"
            @click="handleBatchMoveToTrashFromList"
          >
            移入回收站
          </van-button>
        </div>
      </div>
      
      <div v-if="hasActiveFilter" class="active-filter-bar">
        <van-tag 
          v-if="currentSortType" 
          type="primary" 
          closeable 
          @close="clearSort"
          class="filter-tag"
        >
          {{ sortLabel }}
        </van-tag>
        <van-tag 
          v-if="minScore !== null && minScore > 0" 
          type="primary" 
          closeable 
          @close="clearScoreFilter"
          class="filter-tag"
        >
          评分 ≥ {{ minScore }}
        </van-tag>
        <van-tag 
          v-for="tag in selectedIncludeTags" 
          :key="tag.id" 
          type="success" 
          closeable 
          @close="removeIncludeTag(tag.id)"
          class="filter-tag"
        >
          包含: {{ tag.name }}
        </van-tag>
        <van-tag 
          v-for="tag in selectedExcludeTags" 
          :key="tag.id" 
          type="danger" 
          closeable 
          @close="removeExcludeTag(tag.id)"
          class="filter-tag"
        >
          排除: {{ tag.name }}
        </van-tag>
        <van-tag
          v-for="author in selectedAuthorsDisplay"
          :key="`author-${author}`"
          type="success"
          closeable
          @close="removeAuthor(author)"
          class="filter-tag"
        >
          作者: {{ author }}
        </van-tag>
        <van-tag
          v-for="list in selectedLists"
          :key="`list-${list.id}`"
          type="warning"
          closeable
          @close="removeList(list.id)"
          class="filter-tag"
        >
          清单: {{ list.name }}
        </van-tag>
        <van-tag
          v-if="activeContentType === 'comic' && unreadOnly"
          type="danger"
          closeable
          @close="removeUnreadOnly"
          class="filter-tag"
        >
          仅未读
        </van-tag>
        <van-button size="mini" plain @click="clearAllFilters">清空</van-button>
      </div>
      
      <van-empty v-if="listInfo.content_type === 'comic' && filteredComics.length === 0" description="没有匹配的漫画" />
      <van-empty v-else-if="listInfo.content_type === 'video' && filteredVideos.length === 0" description="没有匹配的视频" />
      
      <div v-else-if="listInfo.content_type === 'comic'" class="comic-grid">
        <div
          v-for="comic in pagedComics"
          :key="comic.id"
          class="comic-card"
          :class="{ selected: isItemSelected(comic) }"
          @click="handleComicCardClick(comic)"
        >
          <van-checkbox
            v-if="manageMode"
            :model-value="isItemSelected(comic)"
            class="select-check"
            @click.stop="toggleItemSelection(comic)"
          />
          <img :src="getCoverUrl(comic.cover_path)" class="comic-cover" alt="" />
          <div class="comic-info">
            <p class="comic-title">{{ comic.title }}</p>
            <div class="comic-meta">
              <span v-if="comic.score" class="comic-score">{{ comic.score }}分</span>
              <span class="comic-pages">{{ comic.current_page }}/{{ comic.total_page }}</span>
            </div>
          </div>
          <van-tag
            v-if="comic.source === 'preview'"
            type="primary"
            size="small"
            class="source-tag"
          >预览</van-tag>
          <van-icon
            v-if="!listInfo.is_default && !manageMode"
            name="cross"
            class="remove-btn"
            @click.stop="removeComic(comic.id, comic.source)"
          />
        </div>
      </div>
      
      <div v-else class="video-grid">
        <div
          v-for="video in pagedVideos"
          :key="video.id"
          class="video-card"
          :class="{ selected: isItemSelected(video) }"
          @click="handleVideoCardClick(video)"
        >
          <van-checkbox
            v-if="manageMode"
            :model-value="isItemSelected(video)"
            class="select-check"
            @click.stop="toggleItemSelection(video)"
          />
          <img :src="getCoverUrl(video)" class="video-cover" alt="" />
          <div class="video-info">
            <p class="video-title">{{ video.title }}</p>
            <div class="video-meta">
              <span v-if="video.score" class="video-score">{{ video.score }}分</span>
              <span v-if="video.code" class="video-code">{{ video.code }}</span>
            </div>
          </div>
          <van-tag
            v-if="video.source === 'preview'"
            type="primary"
            size="small"
            class="source-tag"
          >预览</van-tag>
          <van-icon
            v-if="!listInfo.is_default && !manageMode"
            name="cross"
            class="remove-btn"
            @click.stop="removeVideo(video.id, video.source)"
          />
        </div>
      </div>

      <AppPagination
        v-if="currentFilteredItems.length > 0"
        v-model="currentPage"
        class="content-pagination"
        :total-items="totalItems"
        :page-size="pageSize"
      />
    </template>
    
    <van-popup 
      v-model:show="showSortPanel" 
      position="bottom" 
      round 
      :style="{ height: '40%' }"
    >
      <div class="sort-panel">
        <van-nav-bar title="排序方式" left-text="关闭" @click-left="showSortPanel = false" />
        <van-cell-group>
          <van-cell 
            title="按添加时间" 
            clickable 
            @click="setSortType('create_time')"
          >
            <template #right-icon>
              <van-icon v-if="currentSortType === 'create_time'" name="success" color="var(--brand-600)" />
            </template>
          </van-cell>
          <van-cell
            title="按综合评分从高到低"
            clickable
            @click="setSortType('composite')"
          >
            <template #right-icon>
              <van-icon v-if="currentSortType === 'composite'" name="success" color="var(--brand-600)" />
            </template>
          </van-cell>
          <van-cell 
            title="按我的评分从高到低" 
            clickable 
            @click="setSortType('score')"
          >
            <template #right-icon>
              <van-icon v-if="currentSortType === 'score'" name="success" color="var(--brand-600)" />
            </template>
          </van-cell>
          <van-cell 
            title="按最后阅读时间" 
            clickable 
            @click="setSortType('read_time')"
          >
            <template #right-icon>
              <van-icon v-if="currentSortType === 'read_time'" name="success" color="var(--brand-600)" />
            </template>
          </van-cell>
          <van-cell 
            title="已读/未读（未读优先）" 
            clickable 
            @click="setSortType('read_status')"
          >
            <template #right-icon>
              <van-icon v-if="currentSortType === 'read_status'" name="success" color="var(--brand-600)" />
            </template>
          </van-cell>
        </van-cell-group>
      </div>
    </van-popup>
    
    <van-popup 
      v-model:show="showFilterPanel" 
      position="bottom" 
      round 
      :style="{ height: '70%' }"
    >
      <div class="filter-panel">
        <van-nav-bar title="筛选" left-text="关闭" @click-left="showFilterPanel = false">
          <template #right>
            <van-button type="primary" size="small" @click="applyFilterAndClose">确定</van-button>
          </template>
        </van-nav-bar>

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
          :is-video-mode="activeContentType === 'video'"
        />
      </div>
    </van-popup>

    <van-action-sheet
      v-model:show="showBatchTaskSheet"
      title="批量处理"
      :actions="batchTaskActions"
      close-on-click-action
      @select="handleBatchTaskAction"
    />
  </div>
</template>

<script setup>
import { showConfirmDialog, showSuccessToast, showFailToast } from '@/composables/vantFeedback'
import AdvancedFilter from '@/components/filter/AdvancedFilter.vue'
import AppPagination from '@/components/common/AppPagination.vue'
import { useListDetail } from '@/composables/useListDetail'

defineOptions({ name: 'ListDetailMobile' })

const {
  route, router, listStore, tagStore, importTaskStore, runtimeStore,
  loading, listInfo, listId, activeContentType, showSortPanel, showFilterPanel,
  showBatchTaskSheet, currentSortType, minScore, includeTags, excludeTags, selectedAuthors,
  selectedListIds, unreadOnly, tempMinScore, tempIncludeTags, tempExcludeTags, tempSelectedAuthors,
  tempSelectedListIds, tempUnreadOnly, downloadLoading, manageMode, selectedItemKeys, batchRemoveLoading,
  batchTrashLoading, moveToLocalLoading, getFilterStorageKey, saveFilterState, restoreFilterState, comics,
  videos, allTags, currentItems, availableAuthors, availableLists, getItemSelectionKey,
  normalizeSelectedItemKeys, selectedItems, sortLabel, selectedIncludeTags, selectedExcludeTags, selectedAuthorsDisplay,
  selectedLists, hasActiveFilter, hasAnySelectedAuthor, belongsToSelectedLists, filteredComics, filteredVideos,
  currentFilteredItems, paginationStorageKey, pagedComics, pagedVideos, selectedCount, allCurrentSelected,
  canMoveToLocal, batchTaskActions, getCoverUrl, loadDetail, goToComic, goToVideo,
  removeComic, removeVideo, confirmDelete, setSortType, clearSort, removeIncludeTag,
  removeExcludeTag, removeAuthor, removeList, removeUnreadOnly, clearScoreFilter, clearAllFilters,
  toggleManageMode, isItemSelected, toggleItemSelection, toggleSelectAllItems, openBatchTaskSheet, handleBatchTaskAction,
  handleComicCardClick, handleVideoCardClick, buildSourceIdGroups, getDownloadableComics, applyFilterAndClose, handleBatchDownload,
  handleManageBatchDownload, handleBatchRemoveFromList, handleBatchMoveToTrashFromList, handleBatchMoveToLocal, pageSize, currentPage,
  totalItems, pagedItems, goFirst
} = useListDetail({
  notify: (message, kind) => (kind === 'success' ? showSuccessToast(message) : showFailToast(message)),
  confirm: ({ title, message }) => showConfirmDialog({ title, message }).then(() => true, () => false)
})
</script>

<style scoped>
.list-detail {
  display: flex;
  flex-direction: column;
  min-height: 100vh;
  min-height: 100dvh;
  background: var(--surface-0);
  padding-bottom: 0;
}

.loading-center {
  display: flex;
  justify-content: center;
  padding-top: 100px;
}

.list-header {
  padding: 16px;
  background: var(--surface-2);
  border: 1px solid var(--border-soft);
  border-radius: var(--radius-lg);
  margin-bottom: 12px;
}

.list-desc {
  font-size: 14px;
  color: var(--text-secondary);
  margin-bottom: 8px;
}

.list-count {
  font-size: 12px;
  color: var(--text-tertiary);
}

.list-stats {
  margin-top: 8px;
}

.tab-count {
  margin-left: 4px;
  font-size: 12px;
  color: var(--text-secondary);
}

.action-bar {
  padding: 8px 16px;
  background: var(--surface-2);
  border: 1px solid var(--border-soft);
  border-radius: var(--radius-md);
  display: flex;
  gap: 8px;
  margin-bottom: 8px;
}

.action-btn {
  flex: 1;
}

.nav-right {
  display: flex;
  align-items: center;
  gap: 8px;
}

.manage-btn {
  min-width: 52px;
}

.manage-action-bar {
  padding: 10px 16px;
  background: var(--surface-2);
  border: 1px solid var(--border-soft);
  border-radius: var(--radius-md);
  margin-bottom: 8px;
}

.manage-summary {
  font-size: 13px;
  color: var(--text-secondary);
  margin-bottom: 8px;
}

.manage-actions {
  display: flex;
  flex-wrap: wrap;
  gap: 8px;
}

.active-filter-bar {
  padding: 8px 16px;
  background: var(--surface-2);
  display: flex;
  align-items: center;
  flex-wrap: wrap;
  gap: 8px;
  border-bottom: 1px solid var(--border-soft);
  border-left: 1px solid var(--border-soft);
  border-right: 1px solid var(--border-soft);
  border-radius: var(--radius-md);
}

.filter-tag {
  margin-right: 4px;
}

.comic-grid {
  display: grid;
  grid-template-columns: repeat(auto-fill, minmax(140px, 1fr));
  gap: 10px;
  padding: 10px;
}

.video-grid {
  display: grid;
  grid-template-columns: repeat(auto-fill, minmax(180px, 1fr));
  gap: 10px;
  padding: 10px;
}

.content-pagination {
  margin-top: auto;
  padding: 8px 10px 12px;
  background: var(--surface-1);
}

.comic-card {
  position: relative;
  background: var(--surface-2);
  border: 1px solid var(--border-soft);
  border-radius: var(--radius-sm);
  overflow: hidden;
  cursor: pointer;
}

.video-card {
  position: relative;
  background: var(--surface-2);
  border: 1px solid var(--border-soft);
  border-radius: var(--radius-sm);
  overflow: hidden;
  cursor: pointer;
}

.comic-card.selected,
.video-card.selected {
  border-color: var(--brand-600);
  box-shadow: 0 0 0 1px rgba(25, 137, 250, 0.25);
}

.comic-cover {
  width: 100%;
  aspect-ratio: 3/4;
  object-fit: cover;
}

.video-cover {
  width: 100%;
  aspect-ratio: 16/9;
  object-fit: cover;
}

.comic-info {
  padding: 8px;
}

.video-info {
  padding: 8px;
}

.comic-title {
  font-size: 12px;
  line-height: 1.4;
  overflow: hidden;
  text-overflow: ellipsis;
  display: -webkit-box;
  -webkit-line-clamp: 2;
  -webkit-box-orient: vertical;
  margin-bottom: 4px;
}

.video-title {
  font-size: 12px;
  line-height: 1.4;
  overflow: hidden;
  text-overflow: ellipsis;
  display: -webkit-box;
  -webkit-line-clamp: 2;
  -webkit-box-orient: vertical;
  margin-bottom: 4px;
}

.comic-meta {
  display: flex;
  justify-content: space-between;
  font-size: 11px;
  color: var(--text-tertiary);
}

.video-meta {
  display: flex;
  justify-content: space-between;
  font-size: 11px;
  color: var(--text-tertiary);
}

.comic-score {
  color: #ffd21e;
}

.video-score {
  color: #ffd21e;
}

.video-code {
  color: var(--text-secondary);
}

.remove-btn {
  position: absolute;
  top: 4px;
  right: 4px;
  background: rgba(0, 0, 0, 0.5);
  color: #fff;
  border-radius: 50%;
  padding: 4px;
  font-size: 12px;
}

.source-tag {
  position: absolute;
  top: 4px;
  left: 4px;
  z-index: 1;
}

.select-check {
  position: absolute;
  top: 6px;
  right: 6px;
  z-index: 2;
  padding: 2px;
  border-radius: var(--radius-xs);
  background: rgba(255, 255, 255, 0.86);
}

.filter-panel {
  height: 100%;
  display: flex;
  flex-direction: column;
}

.filter-panel :deep(.advanced-filter) {
  flex: 1;
  overflow-y: auto;
  border-radius: 0;
  box-shadow: none;
}

@media (min-width: 768px) {
  .comic-grid {
    grid-template-columns: repeat(auto-fill, minmax(170px, 1fr));
  }
  
  .video-grid {
    grid-template-columns: repeat(auto-fill, minmax(240px, 1fr));
  }
}
</style>
