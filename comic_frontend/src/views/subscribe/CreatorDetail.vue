<template>
  <div class="creator-detail-page">
    <van-nav-bar :title="creatorName" left-text="返回" left-arrow @click-left="$router.back()" />

    <div class="creator-header">
      <div class="avatar-placeholder">
        <van-icon name="user-circle-o" size="64" color="#ddd" />
      </div>
      <div class="info">
        <h1>{{ creatorName }}</h1>
        <p>{{ worksCountText }}</p>
        <button
          v-if="isSubscribed && authorSubscription && !isVideoMode"
          type="button"
          class="search-name-link"
          :disabled="loading"
          @click="openSearchName(authorSubscription)"
        >{{ searchNameText || '搜索用名：未填' }}</button>
      </div>
      <div class="actions">
        <van-button
          :type="isSubscribed ? 'default' : 'primary'"
          size="small"
          round
          :loading="subscribing"
          @click="toggleSubscribe"
        >
          {{ isSubscribed ? '已订阅' : '订阅' }}
        </van-button>
        <van-button
          type="primary"
          plain
          size="small"
          round
          @click="queryWorks"
        >
          查询作品
        </van-button>
      </div>
    </div>

    <div class="works-area">
      <van-loading v-if="loading" class="loading-center" />

      <EmptyState
        v-else-if="works.length === 0"
        :title="emptyHint.title"
        :description="emptyHint.description"
      />

      <template v-else>
        <div class="remote-select-bar">
          <span class="selected-count">已选 {{ selectedIds.length }} 项</span>
          <van-button size="small" plain type="primary" @click="toggleSelectAllWorks">
            {{ isAllWorksSelected ? '取消全选' : '全选' }}
          </van-button>
        </div>

        <div class="remote-results-grid" :class="{ 'video-mode': isVideoMode }">
          <div
            v-for="item in works"
            :key="getItemId(item)"
            class="remote-result-card"
            :class="{ selected: isSelected(item) }"
            @click="toggleSelection(item)"
          >
            <div class="card-cover" :style="getCoverStyle(item)">
              <van-image
                :src="getCoverUrl(item)"
                :fit="getCoverFit(item)"
                class="cover-image"
                lazy-load
              />
              <div v-if="shouldRenderPlatformBadge(item)" class="platform-badge">{{ getPlatformBadgeLabel(item) }}</div>
              <div v-if="presenceList(item).length" class="presence-badges">
                <button
                  v-for="presence in presenceList(item)"
                  :key="presence.source"
                  type="button"
                  class="presence-badge"
                  :class="`presence-badge--${presence.source}`"
                  :title="`已在${presenceLabel(presence)}，点击查看`"
                  @click.stop="openPresence(presence)"
                >
                  {{ presenceLabel(presence) }}
                </button>
              </div>
              <div v-if="isSelected(item)" class="select-overlay">
                <van-icon name="success" class="select-icon" />
              </div>
            </div>
            <div class="card-info">
              <div class="card-title">{{ item.title }}</div>
              <div v-if="getItemCreator(item)" class="card-author">{{ getItemCreator(item) }}</div>
            </div>
          </div>
        </div>
      </template>

        <AppPagination
          v-if="totalWorks > 0"
          :model-value="currentPage"
          class="works-pagination"
          :has-more="hasMoreWorks"
          :total-items="totalWorks"
          :page-size="pageSize"
          @update:model-value="handlePageChange"
        />
    </div>

    <van-dialog
      v-model:show="searchNameOpen"
      title="搜索用名"
      show-cancel-button
      confirm-button-text="保存并搜索"
      :before-close="beforeSearchNameClose"
    >
      <div class="search-name-body">
        <van-field v-model="searchNameInput" label="搜索用名" :placeholder="SEARCH_NAME_PLACEHOLDER" clearable />
        <p class="search-name-hint">{{ SEARCH_NAME_HINT }}</p>
      </div>
    </van-dialog>

    <div class="floating-import-bar" v-if="selectedIds.length > 0">
      <span class="floating-selection-info">已选 {{ selectedIds.length }} 项</span>
      <van-button type="primary" @click="handleImport">导入选中</van-button>
    </div>

    <van-action-sheet v-model:show="showImportSheet" title="导入位置">
      <div class="sheet-content">
        <van-button block type="primary" @click="confirmImport('home')">导入到本地库</van-button>
        <van-button block type="success" @click="confirmImport('recommendation')">导入到预览库</van-button>
      </div>
    </van-action-sheet>
  </div>
</template>
<script setup>
import { ref } from 'vue'
import AppPagination from '@/components/common/AppPagination.vue'
import EmptyState from '@/components/common/EmptyState.vue'
import { showToast, showConfirmDialog } from '@/composables/vantFeedback'
import { useCreatorDetail } from '@/composables/useCreatorDetail'
import { SEARCH_NAME_HINT, SEARCH_NAME_PLACEHOLDER } from '@/composables/useAuthorSearchName'

defineOptions({ name: 'CreatorDetailMobile' })

const showImportSheet = ref(false)

const {
  creatorName,
  isVideoMode,
  pageSize,
  currentPage,
  loading,
  works,
  totalWorks,
  hasMoreWorks,
  selectedIds,
  isSubscribed,
  subscribing,
  authorSubscription,
  emptyHint,
  searchNameText,
  searchNameOpen,
  searchNameInput,
  openSearchName,
  saveSearchName,
  worksCountText,
  isAllWorksSelected,
  queryWorks,
  handlePageChange,
  toggleSelection,
  toggleSelectAllWorks,
  getItemId,
  getItemCreator,
  getCoverUrl,
  getCoverFit,
  getCoverStyle,
  shouldRenderPlatformBadge,
  getPlatformBadgeLabel,
  isSelected,
  confirmImport: runImport,
  toggleSubscribe,
  presenceList,
  presenceLabel,
  openPresence
} = useCreatorDetail({
  notify: (message) => showToast(message),
  confirm: (title, message) => showConfirmDialog({ title, message }).then(() => true, () => false)
})

function handleImport() {
  showImportSheet.value = true
}

function confirmImport(target) {
  showImportSheet.value = false
  return runImport(target)
}

async function beforeSearchNameClose(action) {
  return action === 'confirm' ? saveSearchName() : true
}
</script>
<style scoped>
.presence-badges {
  position: absolute;
  left: 6px;
  bottom: 6px;
  z-index: 2;
  display: flex;
  flex-wrap: wrap;
  gap: 4px;
}

.presence-badge {
  padding: 2px 8px;
  border: 0;
  border-radius: var(--radius-full);
  color: #fff;
  font-size: 11px;
  font-weight: 700;
  line-height: 18px;
  cursor: pointer;
  box-shadow: 0 2px 6px rgba(0, 0, 0, 0.25);
  transition: transform var(--motion-fast, 0.15s) ease, filter var(--motion-fast, 0.15s) ease;
}

.presence-badge--local {
  background: var(--success-500);
}

.presence-badge--preview {
  background: var(--brand-600);
}

.presence-badge:hover,
.presence-badge:focus-visible {
  filter: brightness(1.1);
  transform: translateY(-1px);
  outline: none;
}

.search-name-body {
  padding: 8px 0 12px;
}

.search-name-hint {
  margin: 6px 16px 0;
  color: var(--text-tertiary);
  font-size: 12px;
  line-height: 1.5;
}

.search-name-link {
  margin-top: 6px;
  padding: 0;
  border: 0;
  background: transparent;
  color: var(--brand-600);
  font-size: 13px;
  text-align: left;
  overflow-wrap: anywhere;
  cursor: pointer;
}

.creator-detail-page {
  display: flex;
  flex-direction: column;
  min-height: 100vh;
  min-height: 100dvh;
  background: transparent;
}

.creator-header {
  padding: 24px;
  display: flex;
  align-items: center;
  gap: 20px;
  border-bottom: 1px solid var(--border-soft);
  background: var(--surface-2);
  border-radius: var(--radius-lg);
  margin: 10px 10px 0;
}

.info h1 {
  font-size: 20px;
  margin: 0 0 8px 0;
}

.info p {
  color: var(--text-tertiary);
  font-size: 14px;
}

.actions {
  margin-left: auto;
  display: flex;
  align-items: center;
  gap: 8px;
}

.works-area {
  flex: 1;
  padding: 16px;
}

.loading-center {
  padding: 40px;
  text-align: center;
}

.works-pagination {
  margin-top: auto;
  padding: 8px 16px 12px;
  background: var(--surface-1);
}

.remote-select-bar {
  display: flex;
  justify-content: space-between;
  align-items: center;
  padding: 0 12px 8px;
}

.remote-select-bar .selected-count {
  font-size: 13px;
  color: var(--text-secondary);
}

.sheet-content {
  padding: 20px;
  display: flex;
  flex-direction: column;
  gap: 12px;
}

.floating-import-bar {
  position: fixed;
  bottom: 20px;
  left: 50%;
  transform: translateX(-50%);
  z-index: 100;
  background: var(--surface-2);
  border: 1px solid var(--border-soft);
  padding: 12px 20px;
  border-radius: var(--radius-xl);
  display: flex;
  justify-content: space-between;
  align-items: center;
  gap: 12px;
  box-shadow: 0 4px 16px rgba(0,0,0,0.15);
  max-width: 90%;
  width: auto;
}

.floating-selection-info {
  font-size: 14px;
  color: var(--text-primary);
  white-space: nowrap;
}

.remote-results-grid {
  display: grid;
  grid-template-columns: repeat(2, 1fr);
  gap: 12px;
  padding: 12px;
}

.remote-results-grid.video-mode {
  align-items: start;
}

.remote-result-card {
  background: var(--surface-2);
  border: 1px solid var(--border-soft);
  border-radius: var(--radius-sm);
  overflow: hidden;
  box-shadow: 0 10px 22px rgba(2, 8, 18, 0.34);
  cursor: pointer;
  transition: transform 0.2s;
  position: relative;
}

.remote-results-grid.video-mode .remote-result-card {
  align-self: start;
}

.remote-result-card:hover {
  transform: translateY(-2px);
}

.remote-result-card.selected {
  box-shadow: 0 0 0 2px var(--brand-600);
}

.card-cover {
  position: relative;
  aspect-ratio: var(--media-cover-aspect-ratio, 2 / 3);
  background: linear-gradient(145deg, rgba(70, 108, 171, 0.24) 0%, rgba(102, 138, 198, 0.2) 100%);
}

.cover-image {
  width: 100%;
  height: 100%;
}

.platform-badge {
  position: absolute;
  top: 6px;
  left: 6px;
  background: var(--surface-3);
  color: var(--text-primary);
  border: 1px solid var(--border-soft);
  padding: 2px 8px;
  border-radius: 4px;
  font-size: 11px;
  font-weight: 600;
}

.select-overlay {
  position: absolute;
  top: 0;
  left: 0;
  right: 0;
  bottom: 0;
  background: rgba(25, 137, 250, 0.3);
  display: flex;
  align-items: center;
  justify-content: center;
}

.select-icon {
  font-size: 32px;
  color: #fff;
  background: var(--brand-500);
  border-radius: 50%;
  padding: 8px;
}

.card-info {
  padding: 10px;
}

.card-title {
  font-size: 14px;
  font-weight: 600;
  color: var(--text-strong);
  margin-bottom: 4px;
  overflow: hidden;
  text-overflow: ellipsis;
  display: -webkit-box;
  -webkit-line-clamp: 2;
  -webkit-box-orient: vertical;
  line-height: 1.4;
}

.card-author {
  font-size: 12px;
  color: var(--text-secondary);
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}

@media (min-width: 768px) {
  .remote-results-grid {
    grid-template-columns: repeat(4, 1fr);
    gap: 20px;
    padding: 20px;
  }
}

@media (max-width: 767px) {
  .card-cover {
    aspect-ratio: var(--media-cover-aspect-ratio-mobile, var(--media-cover-aspect-ratio, 2 / 3));
  }

  .remote-results-grid.video-mode .card-title {
    font-size: 12px;
    line-height: 1.35;
  }

  .remote-results-grid.video-mode .card-author {
    font-size: 11px;
  }
}
</style>


