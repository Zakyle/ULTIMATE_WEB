<template>
  <div class="base-tag-manage manage-page-shell">
    <van-nav-bar :title="pageTitle" left-text="返回" left-arrow @click-left="$router.back()">
      <template #right>
        <button type="button" class="nav-add-button" @click="showAddPopup = true">
          <van-icon name="plus" />
          <span>添加</span>
        </button>
      </template>
    </van-nav-bar>
    
    <van-tabs v-model:active="activeTab" sticky>
      <van-tab v-for="tab in tabs" :key="tab.key" :title="tab.title">
        <van-loading v-if="loading" type="spinner" color="var(--brand-600)" />
        
        <div v-else-if="getTagList(tab.key).length === 0" class="empty">
          <van-empty description="暂无标签" />
          <van-button type="primary" @click="showAddPopup = true">添加标签</van-button>
        </div>
        
        <div v-else class="tag-list" :class="{ 'tag-list-desktop': isDesktop }">
          <van-search
            v-model.trim="tagListKeyword"
            class="tag-search-bar"
            shape="round"
            clearable
            placeholder="搜索标签…"
          />
          <template v-for="tag in getFilteredTagList(tab.key)" :key="tag.id">
            <van-cell
              v-if="isDesktop"
              class="tag-cell-desktop"
              :title="tag.name"
              :label="getTagLabel(tag, tab.key)"
              is-link
              @click="goToTagDetail(tag.id, tab.key)"
            >
              <template #icon>
                <van-icon name="label-o" class="tag-icon" />
              </template>
              <template #right-icon>
                <div class="desktop-tag-actions" @click.stop>
                  <van-button
                    size="small"
                    plain
                    round
                    type="primary"
                    class="tag-action-btn edit-btn"
                    data-testid="tag-edit-inline"
                    @click.stop="openEditPopup(tag)"
                  >
                    编辑
                  </van-button>
                  <van-button
                    size="small"
                    plain
                    round
                    type="danger"
                    class="tag-action-btn delete-btn"
                    data-testid="tag-delete-inline"
                    @click.stop="confirmDelete(tag)"
                  >
                    删除
                  </van-button>
                  <van-icon name="arrow" class="desktop-tag-arrow" />
                </div>
              </template>
            </van-cell>

            <van-swipe-cell v-else>
              <van-cell 
                :title="tag.name" 
                :label="getTagLabel(tag, tab.key)"
                is-link
                @click="goToTagDetail(tag.id, tab.key)"
              >
                <template #icon>
                  <van-icon name="label-o" class="tag-icon" />
                </template>
              </van-cell>
              <template #right>
                <van-button square type="primary" text="编辑" class="swipe-btn edit-btn" @click="openEditPopup(tag)" />
                <van-button square type="danger" text="删除" class="swipe-btn delete-btn" @click="confirmDelete(tag)" />
              </template>
            </van-swipe-cell>
          </template>
          <div v-if="getFilteredTagList(tab.key).length === 0" class="empty-search-result">
            没有匹配的标签
          </div>
        </div>
      </van-tab>
      
      <van-tab title="批量操作">
        <div class="batch-section">
          <div class="section-header">
            <span class="section-title">{{ contentLabel }}</span>
            <div class="section-right">
              <span class="selected-count" v-if="selectedContentIds.length > 0">
                已选 {{ selectedContentIds.length }} 项
              </span>
              <van-button size="mini" plain type="primary" icon="filter-o" @click="showBatchFilterPanel = true">
                筛选
              </van-button>
              <van-button size="mini" plain type="primary" @click="toggleSelectAllContent">
                {{ isAllContentSelected ? '取消全选' : '全选' }}
              </van-button>
            </div>
          </div>

          <div v-if="hasBatchFilter" class="active-batch-filter-bar">
            <span class="active-batch-filter-label">已应用筛选</span>
            <van-tag type="primary" round>{{ filteredContentList.length }} 项结果</van-tag>
            <van-button size="mini" plain type="primary" @click="clearBatchFilters">清除</van-button>
          </div>
          
          <div class="content-select-grid">
            <div 
              v-for="item in pagedContentList" 
              :key="item.id" 
              class="content-select-item"
              :class="{ selected: selectedContentIds.includes(item.id) }"
              @click="toggleContentSelection(item.id)"
            >
              <van-image 
                :src="getCoverUrl(item)" 
                :fit="coverFit"
                class="content-thumb"
              />
              <div class="content-title-line">{{ item.title }}</div>
              <div v-if="item.code" class="content-code-line">{{ item.code }}</div>
              <div class="select-check" v-if="selectedContentIds.includes(item.id)">
                <van-icon name="success" />
              </div>
            </div>
          </div>

          <AppPagination
            v-if="contentList.length > 0"
            v-model="currentPage"
            class="batch-pagination"
            :total-items="totalItems"
            :page-size="pageSize"
          />
          
          <div class="section-header">
            <span class="section-title">选择标签</span>
          </div>

          <van-search
            v-model.trim="batchTagKeyword"
            class="tag-search-bar"
            shape="round"
            clearable
            placeholder="搜索可添加的标签…"
          />
          
          <div class="tag-select-grid">
            <van-tag 
              v-for="tag in filteredBatchTags" 
              :key="tag.id" 
              :type="selectedTagIds.includes(tag.id) ? 'primary' : 'default'"
              size="large"
              class="tag-select-item"
              @click="toggleTagSelection(tag.id)"
            >
              {{ tag.name }}
            </van-tag>
          </div>
          <div v-if="filteredBatchTags.length === 0" class="empty-search-result">
            没有匹配的标签
          </div>
          
          <div class="batch-actions">
            <van-button 
              type="primary" 
              block 
              :disabled="!canBatchAdd"
              @click="batchAddTags"
            >
              批量添加标签
            </van-button>
            <van-button
              type="primary"
              plain
              block
              :disabled="selectedContentIds.length === 0"
              @click="openBatchTaskSheet"
            >
              批量处理
            </van-button>
            <van-button 
              type="danger" 
              block 
              :disabled="!canBatchRemove"
              @click="batchRemoveTags"
            >
              批量移除标签
            </van-button>
          </div>
        </div>
      </van-tab>
    </van-tabs>
    
    <van-popup
      v-model:show="showAddPopup"
      position="center"
      round
      teleport="body"
      :style="{ width: 'min(420px, calc(100vw - 32px))' }"
    >
      <div class="tag-dialog">
        <div class="tag-dialog__header">
          <div>
            <div class="tag-dialog__title">添加标签</div>
            <div class="tag-dialog__desc">新标签会创建到当前内容类型下。</div>
          </div>
          <button type="button" class="tag-dialog__close" @click="showAddPopup = false">
            <van-icon name="cross" />
          </button>
        </div>
        <van-field
          v-model="newTagName"
          label="标签名称"
          placeholder="请输入标签名称"
        />
        <div class="tag-dialog__actions">
          <van-button round plain @click="showAddPopup = false">取消</van-button>
          <van-button round type="primary" @click="addTag">确定</van-button>
        </div>
      </div>
    </van-popup>

    <van-popup
      v-model:show="showEditPopup"
      position="center"
      round
      teleport="body"
      :style="{ width: 'min(420px, calc(100vw - 32px))' }"
    >
      <div class="tag-dialog">
        <div class="tag-dialog__header">
          <div>
            <div class="tag-dialog__title">编辑标签</div>
            <div class="tag-dialog__desc">只会修改标签名称，不改变已绑定内容。</div>
          </div>
          <button type="button" class="tag-dialog__close" @click="showEditPopup = false">
            <van-icon name="cross" />
          </button>
        </div>
        <van-field
          v-model="editTagName"
          label="标签名称"
          placeholder="请输入标签名称"
        />
        <div class="tag-dialog__actions">
          <van-button round plain @click="showEditPopup = false">取消</van-button>
          <van-button round type="primary" @click="editTag">保存</van-button>
        </div>
      </div>
    </van-popup>

    <van-popup
      v-model:show="showBatchFilterPanel"
      position="bottom"
      round
      :style="{ height: '70%' }"
    >
      <div class="filter-panel">
        <van-nav-bar title="筛选" left-text="关闭" @click-left="showBatchFilterPanel = false">
          <template #right>
            <van-button type="primary" size="small" @click="applyBatchFilterAndClose">确定</van-button>
          </template>
        </van-nav-bar>
        <AdvancedFilter
          v-model:include-tags="tempBatchIncludeTags"
          v-model:exclude-tags="tempBatchExcludeTags"
          v-model:selected-authors="tempBatchSelectedAuthors"
          v-model:selected-list-ids="tempBatchSelectedListIds"
          v-model:min-score="tempBatchMinScore"
          v-model:unread-only="tempBatchUnreadOnly"
          :tags="allTags"
          :authors="availableBatchAuthors"
          :lists="availableBatchLists"
          :is-video-mode="isVideo"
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
import { showConfirmDialog, showFailToast, showSuccessToast, showToast } from '@/composables/vantFeedback'
import AdvancedFilter from '@/components/filter/AdvancedFilter.vue'
import AppPagination from '@/components/common/AppPagination.vue'
import { getCoverUrl } from '@/utils'
import { useTagManage } from '@/composables/useTagManage'

const props = defineProps({
  contentType: {
    type: String,
    default: 'comic',
    validator: (v) => ['comic', 'video'].includes(v)
  },
  tagStore: {
    type: Object,
    required: true
  },
  tagApi: {
    type: Object,
    required: true
  },
  homePath: {
    type: String,
    default: '/'
  }
})

const emit = defineEmits(['tab-change'])

// eslint-disable-next-line no-unused-vars
const {
  router, importTaskStore, listStore, modeStore, runtimeStore, activeTab,
  loading, contentList, showAddPopup, showEditPopup, newTagName, editTagName,
  editingTag, tagListKeyword, batchTagKeyword, selectedContentIds, selectedTagIds, showBatchTaskSheet,
  showBatchFilterPanel, batchMinScore, batchIncludeTags, batchExcludeTags, batchSelectedAuthors, batchSelectedListIds,
  batchUnreadOnly, tempBatchMinScore, tempBatchIncludeTags, tempBatchExcludeTags, tempBatchSelectedAuthors, tempBatchSelectedListIds,
  tempBatchUnreadOnly, currentContentType, isVideo, pageTitle, contentLabel, coverFit,
  tabs, allTags, filteredBatchTags, availableBatchAuthors, availableBatchLists, hasBatchFilter,
  itemMatchesBatchAuthors, itemMatchesBatchLists, filteredContentList, paginationStorageKey, pagedContentList, getBrowseStateKey,
  persistBrowseState, restoreBrowseState, canBatchAdd, canBatchRemove, selectedContentItems, isAllContentSelected,
  batchTaskActions, getTagList, getFilteredTagList, sortTags, filterTagsByKeyword, getTagLabel,
  fetchTagList, fetchContentList, addTag, openEditPopup, editTag, confirmDelete,
  deleteTag, goToTagDetail, toggleContentSelection, toggleSelectAllContent, applyBatchFilterAndClose, clearBatchFilters,
  toggleTagSelection, openBatchTaskSheet, handleBatchTaskAction, batchAddTags, batchRemoveTags, isDesktop,
  pageSize, currentPage, totalItems, pagedItems, goFirst
} = useTagManage({
  props,
  emit,
  notify: (message, kind) => (kind === 'success' ? showSuccessToast(message) : kind === 'error' ? showFailToast(message) : showToast(message)),
  confirm: ({ title, message }) => showConfirmDialog({ title, message }).then(() => true, () => false)
})
</script>

<style scoped>
.base-tag-manage {
  display: flex;
  flex-direction: column;
  min-height: 100vh;
  min-height: 100dvh;
  background: transparent;
  padding-bottom: 18px;
}

.nav-add-button {
  display: inline-flex;
  align-items: center;
  gap: 4px;
  min-height: 30px;
  padding: 0 10px;
  border: 1px solid var(--plain-primary-border);
  border-radius: var(--radius-full);
  background: var(--plain-btn-bg);
  color: var(--plain-primary-text);
  font-size: 12px;
  font-weight: 700;
  cursor: pointer;
}

.base-tag-manage :deep(.van-tabs) {
  flex: 1;
  display: flex;
  flex-direction: column;
}

.base-tag-manage :deep(.van-tabs__content) {
  flex: 1;
}

.base-tag-manage :deep(.van-tab__panel) {
  display: flex;
  flex-direction: column;
  min-height: 100%;
}

.tag-list {
  margin: 12px;
  padding: 12px;
  border: 1px solid var(--border-soft);
  border-radius: var(--radius-lg);
  background: var(--surface-2);
  box-shadow: var(--shadow-sm);
}

.tag-list-desktop {
  display: grid;
  gap: 12px;
  grid-template-columns: repeat(auto-fill, minmax(280px, 1fr));
}

.tag-icon {
  margin-right: 8px;
  color: var(--brand-600);
}

.tag-search-bar {
  margin-bottom: 12px;
  grid-column: 1 / -1;
}

.tag-search-bar :deep(.van-search) {
  padding: 0;
  background: transparent;
}

.tag-search-bar :deep(.van-search__content) {
  border-radius: var(--radius-full);
  border: 1px solid var(--border-soft);
  background: var(--surface-2);
}

.swipe-btn {
  height: 100%;
}

.tag-cell-desktop {
  min-height: 72px;
  border-radius: var(--radius-lg);
  border: 1px solid var(--border-soft);
  background: var(--surface-1);
  box-shadow: none;
  transition:
    transform var(--motion-fast) var(--ease-standard),
    border-color var(--motion-fast) var(--ease-standard),
    box-shadow var(--motion-fast) var(--ease-standard);
}

.tag-cell-desktop:hover {
  transform: translateY(-1px);
  border-color: rgb(var(--brand-rgb) / 0.26);
  box-shadow: 0 16px 32px rgba(12, 24, 43, 0.12);
}

.tag-cell-desktop :deep(.van-cell__right-icon) {
  display: flex;
  align-items: center;
}

.desktop-tag-actions {
  display: inline-flex;
  align-items: center;
  gap: 8px;
}

.tag-action-btn {
  min-width: 68px;
}

.desktop-tag-arrow {
  color: var(--text-tertiary);
  font-size: 15px;
}

.empty {
  margin: 12px;
  padding: 40px 0;
  border: 1px solid var(--border-soft);
  border-radius: var(--radius-lg);
  background: var(--surface-2);
  text-align: center;
}

.empty .van-button {
  margin-top: 20px;
}

.tag-dialog {
  padding: 16px;
  background: var(--surface-2);
}

.tag-dialog__header {
  display: flex;
  align-items: flex-start;
  justify-content: space-between;
  gap: 14px;
  margin-bottom: 14px;
}

.tag-dialog__title {
  font-size: 18px;
  font-weight: 800;
  color: var(--text-strong);
}

.tag-dialog__desc {
  margin-top: 5px;
  font-size: 12px;
  line-height: 1.5;
  color: var(--text-tertiary);
}

.tag-dialog__close {
  display: inline-grid;
  place-items: center;
  width: 30px;
  height: 30px;
  border: 0;
  border-radius: var(--radius-full);
  background: var(--surface-1);
  color: var(--text-secondary);
  cursor: pointer;
}

.tag-dialog :deep(.van-cell) {
  border-radius: var(--radius-lg);
  background: var(--surface-1);
}

.tag-dialog__actions {
  display: grid;
  grid-template-columns: repeat(2, minmax(0, 1fr));
  gap: 10px;
  margin-top: 16px;
}

.filter-panel {
  height: 100%;
  overflow: auto;
  background: var(--surface-2);
}

.filter-panel :deep(.van-nav-bar) {
  background: var(--surface-2);
  border-bottom: 1px solid var(--border-soft);
}

.active-batch-filter-bar {
  display: flex;
  align-items: center;
  gap: 8px;
  flex-wrap: wrap;
  margin: -2px 0 14px;
  padding: 8px 10px;
  border-radius: var(--radius-md);
  background: var(--surface-1);
  color: var(--text-secondary);
  font-size: 12px;
}

.active-batch-filter-label {
  font-weight: 700;
  color: var(--text-strong);
}

.batch-section {
  margin: 12px;
  padding: 14px;
  border: 1px solid var(--border-soft);
  border-radius: var(--radius-lg);
  background: var(--surface-2);
  box-shadow: var(--shadow-sm);
}

.section-header {
  display: flex;
  justify-content: space-between;
  align-items: center;
  margin-bottom: 12px;
}

.section-title {
  font-size: 14px;
  font-weight: 600;
  color: var(--text-strong);
}

.selected-count {
  font-size: 12px;
  color: var(--brand-600);
}

.section-right {
  display: flex;
  align-items: center;
  gap: 8px;
}

.content-select-grid {
  display: grid;
  grid-template-columns: repeat(auto-fill, minmax(120px, 1fr));
  gap: 12px;
  margin-bottom: 20px;
}

.batch-pagination {
  margin-top: auto;
  background: var(--surface-1);
  padding: 8px 0 12px;
  margin-bottom: 0;
}

.content-select-item {
  position: relative;
  background: var(--surface-1);
  border-radius: var(--radius-lg);
  overflow: hidden;
  border: 1px solid var(--border-soft);
  transition:
    transform var(--motion-fast) var(--ease-standard),
    border-color var(--motion-fast) var(--ease-standard),
    box-shadow var(--motion-fast) var(--ease-standard);
}

.content-select-item:hover {
  transform: translateY(-1px);
  box-shadow: var(--shadow-sm);
}

.content-select-item.selected {
  border-color: rgb(var(--brand-rgb) / 0.68);
  box-shadow: 0 0 0 2px rgb(var(--brand-rgb) / 0.16);
}

.content-thumb {
  width: 100%;
  height: auto;
  display: block;
}

.content-thumb :deep(.van-image__img) {
  width: 100%;
  height: auto;
  object-fit: contain;
}

.content-title-line {
  padding: 4px 6px;
  font-size: 11px;
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}

.content-code-line {
  padding: 0 6px 4px;
  font-size: 11px;
  color: var(--text-tertiary);
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}

.select-check {
  position: absolute;
  top: 4px;
  right: 4px;
  width: 20px;
  height: 20px;
  background: var(--brand-600);
  border-radius: 50%;
  display: flex;
  align-items: center;
  justify-content: center;
  color: #fff;
  font-size: 12px;
}

.tag-select-grid {
  display: flex;
  flex-wrap: wrap;
  gap: 8px;
  margin-bottom: 20px;
}

.tag-select-item {
  cursor: pointer;
}

.empty-search-result {
  padding: 8px 0 16px;
  font-size: 12px;
  color: var(--text-tertiary);
}

.batch-actions {
  display: grid;
  grid-template-columns: repeat(3, minmax(0, 1fr));
  gap: 10px;
}

@media (max-width: 767px) {
  .tag-list {
    margin-top: 8px;
    padding: 10px;
  }

  .nav-add-button span {
    display: none;
  }

  .content-select-grid {
    grid-template-columns: repeat(3, minmax(0, 1fr));
    gap: 8px;
  }

  .section-header {
    align-items: flex-start;
    gap: 8px;
  }

  .section-right {
    flex-wrap: wrap;
    justify-content: flex-end;
  }

  .batch-actions {
    grid-template-columns: 1fr;
  }
}
</style>

