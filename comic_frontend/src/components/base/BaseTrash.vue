<template>
  <div class="base-trash manage-page-shell">
    <van-nav-bar :title="pageTitle" left-text="返回" left-arrow @click-left="$router.back()" />
    
    <van-tabs v-model:active="activeTab" sticky>
      <van-tab v-for="tab in tabs" :key="tab.key" :title="tab.title">
        <van-loading v-if="loading[tab.key]" type="spinner" color="var(--brand-600)" class="loading-center" />
        
        <EmptyState
          v-else-if="getTrashList(tab.key).length === 0"
          icon="🗑️"
          title="回收站为空"
          :description="`没有已删除的${tab.label}`"
        />
        
        <template v-else>
          <div class="manage-bar">
            <span class="selected-info">已选 {{ getSelectedIds(tab.key).length }} 个</span>
            <div class="manage-actions">
              <van-button
                size="small"
                plain
                type="primary"
                @click="toggleTabSelectAll(tab.key)"
              >
                {{ isAllTabSelected(tab.key) ? '取消全选' : '全选' }}
              </van-button>
              <van-button 
                size="small" 
                type="primary" 
                :disabled="getSelectedIds(tab.key).length === 0"
                @click="batchRestore(tab.key)"
              >
                批量恢复
              </van-button>
              <van-button 
                size="small" 
                type="danger" 
                :disabled="getSelectedIds(tab.key).length === 0"
                @click="batchDelete(tab.key)"
              >
                批量删除
              </van-button>
            </div>
          </div>
          
          <div class="media-grid">
            <div 
              v-for="item in getPagedTrashList(tab.key)" 
              :key="item.id" 
              class="media-item"
              :class="{ selected: getSelectedIds(tab.key).includes(item.id) }"
              @click="toggleItemSelection(tab.key, item.id)"
            >
              <van-image 
                :src="getCoverUrl(item)" 
                :fit="coverFit"
                class="media-thumb"
              />
              <div class="media-title">{{ item.title }}</div>
              <div class="select-check" v-if="getSelectedIds(tab.key).includes(item.id)">
                <van-icon name="success" />
              </div>
              <div class="item-actions">
                <van-button size="mini" type="primary" @click.stop="restoreItem(tab.key, item.id)">恢复</van-button>
                <van-button size="mini" type="danger" @click.stop="deleteItem(tab.key, item.id)">删除</van-button>
              </div>
            </div>
          </div>

          <AppPagination
            :model-value="getCurrentPage(tab.key)"
            class="tab-pagination"
            :total-items="getTrashList(tab.key).length"
            :page-size="pageSize"
            @update:model-value="(page) => onTabPageChange(tab.key, page)"
          />
        </template>
      </van-tab>
    </van-tabs>
  </div>
</template>

<script setup>
import { showToast, showConfirmDialog } from '@/composables/vantFeedback'
import { getCoverUrl } from '@/utils'
import { useTrash } from '@/composables/useTrash'
import AppPagination from '@/components/common/AppPagination.vue'
import EmptyState from '@/components/common/EmptyState.vue'

const props = defineProps({
  contentType: {
    type: String,
    default: 'comic',
    validator: (v) => ['comic', 'video'].includes(v)
  },
  stores: {
    type: Object,
    required: true
  },
  apis: {
    type: Object,
    required: true
  }
})

const {
  activeTab, tabs, loading, pageSize, pageTitle, coverFit,
  getTrashList, getSelectedIds, getPagedTrashList, getCurrentPage, onTabPageChange,
  toggleItemSelection, isAllTabSelected, toggleTabSelectAll,
  restoreItem, deleteItem, batchRestore, batchDelete
} = useTrash({
  contentType: () => props.contentType,
  stores: props.stores,
  apis: props.apis,
  notify: (message) => showToast(message),
  confirm: ({ title, message }) => showConfirmDialog({ title, message }).then(() => true, () => false)
})
</script>

<style scoped>
.base-trash {
  display: flex;
  flex-direction: column;
  min-height: 100vh;
  min-height: 100dvh;
  background: transparent;
  padding-bottom: 18px;
}

.loading-center {
  display: flex;
  justify-content: center;
  padding: 100px 0;
}

.manage-bar {
  display: flex;
  justify-content: space-between;
  align-items: center;
  gap: 12px;
  margin: 12px;
  padding: 12px 14px;
  background: var(--surface-2);
  border: 1px solid var(--border-soft);
  border-radius: var(--radius-lg);
  box-shadow: var(--shadow-sm);
}

.selected-info {
  font-size: 14px;
  color: var(--text-secondary);
}

.manage-actions {
  display: flex;
  flex-wrap: wrap;
  justify-content: flex-end;
  gap: 8px;
}

.media-grid {
  display: grid;
  grid-template-columns: repeat(auto-fill, minmax(132px, 1fr));
  gap: 12px;
  padding: 0 12px 12px;
}

.tab-pagination {
  margin-top: auto;
  background: var(--surface-1);
  padding: 8px 10px 12px;
}

.base-trash :deep(.van-tabs) {
  flex: 1;
  display: flex;
  flex-direction: column;
}

.base-trash :deep(.van-tabs__content) {
  flex: 1;
}

.base-trash :deep(.van-tab__panel) {
  display: flex;
  flex-direction: column;
  min-height: 100%;
}

.media-item {
  position: relative;
  background: var(--surface-2);
  border-radius: var(--radius-lg);
  overflow: hidden;
  border: 1px solid var(--border-soft);
  box-shadow: var(--shadow-xs);
  transition:
    transform var(--motion-fast) var(--ease-standard),
    border-color var(--motion-fast) var(--ease-standard),
    box-shadow var(--motion-fast) var(--ease-standard);
}

.media-item:hover {
  transform: translateY(-1px);
  box-shadow: var(--shadow-sm);
}

.media-item.selected {
  border-color: rgb(var(--brand-rgb) / 0.68);
  box-shadow: 0 0 0 2px rgb(var(--brand-rgb) / 0.16);
}

.media-thumb {
  width: 100%;
  aspect-ratio: 3/4;
}

.media-thumb :deep(.van-image__img) {
  width: 100%;
  height: 100%;
  object-fit: cover;
}

.media-title {
  padding: 6px 8px;
  font-size: 12px;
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

.item-actions {
  display: flex;
  gap: 6px;
  padding: 0 8px 8px;
}

.item-actions .van-button {
  flex: 1;
}

@media (max-width: 640px) {
  .manage-bar {
    align-items: stretch;
    flex-direction: column;
  }

  .manage-actions .van-button {
    flex: 1 1 calc(33.333% - 6px);
  }

  .media-grid {
    grid-template-columns: repeat(2, minmax(0, 1fr));
    gap: 10px;
    padding-inline: 10px;
  }
}
</style>
