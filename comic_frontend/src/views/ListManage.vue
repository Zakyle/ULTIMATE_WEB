<template>
  <div class="list-manage desktop-page-shell manage-page-shell">
    <van-nav-bar
      title="清单管理"
      left-text="返回"
      left-arrow
      @click-left="$router.back()"
    >
      <template #right>
        <div class="nav-right">
          <van-button size="mini" plain type="primary" round class="nav-action-btn" @click="showImportDialog = true">
            导入
          </van-button>
          <van-button size="mini" type="primary" round class="nav-action-btn" @click="showCreateDialog = true">
            新建
          </van-button>
        </div>
      </template>
    </van-nav-bar>
    
    <van-loading v-if="loading" class="loading-center" />
    
    <van-empty v-else-if="lists.length === 0" description="暂无清单" />
    
    <van-cell-group v-else inset class="list-group">
      <van-swipe-cell v-for="list in lists" :key="list.id">
        <van-cell
          :title="list.name"
          :label="list.desc || '暂无描述'"
          is-link
          @click="goToDetail(list.id)"
        >
          <template #value>
            <div class="list-counts">
              <van-button
                v-if="list.platform"
                size="mini"
                type="success"
                plain
                round
                class="sync-btn-inline"
                @click.stop="syncList(list)"
              >
                同步
              </van-button>
              <span v-if="list.content_type === 'comic'" class="count-pill">漫画 {{ list.comic_count }}</span>
              <span v-if="list.content_type === 'video'" class="count-pill">视频 {{ list.video_count }}</span>
              <template v-if="isDesktop && !list.is_default">
                <van-button
                  size="mini"
                  type="primary"
                  plain
                  round
                  class="sync-btn-inline"
                  @click.stop="openEditDialog(list)"
                >
                  编辑
                </van-button>
                <van-button
                  size="mini"
                  type="danger"
                  plain
                  round
                  class="sync-btn-inline"
                  @click.stop="confirmDelete(list)"
                >
                  删除
                </van-button>
              </template>
            </div>
          </template>
          <template #icon>
            <div class="list-icon-wrap">
              <van-icon v-if="list.is_default" name="star" color="#ffd21e" size="16" class="list-icon" />
              <van-icon v-else name="list-switch" size="16" class="list-icon" />
            </div>
          </template>
        </van-cell>
        <template #right v-if="!list.is_default && !isDesktop">
          <van-button square type="primary" text="编辑" class="edit-btn" @click="openEditDialog(list)" />
          <van-button square type="danger" text="删除" @click="confirmDelete(list)" />
        </template>
      </van-swipe-cell>
    </van-cell-group>
    
    <van-popup v-model:show="showCreateDialog" round position="center" teleport="body">
      <div class="dialog-content">
        <h3>新建清单</h3>
        <van-field v-model="newListName" label="清单名称" placeholder="请输入清单名称" />
        <van-field v-model="newListDesc" label="清单描述" placeholder="请输入清单描述（可选）" />
        <div class="dialog-buttons">
          <van-button @click="showCreateDialog = false">取消</van-button>
          <van-button type="primary" @click="createList" :loading="creating">确定</van-button>
        </div>
      </div>
    </van-popup>
    
    <van-popup v-model:show="showEditDialog" round position="center" teleport="body">
      <div class="dialog-content">
        <h3>编辑清单</h3>
        <van-field v-model="editListName" label="清单名称" placeholder="请输入清单名称" />
        <van-field v-model="editListDesc" label="清单描述" placeholder="请输入清单描述（可选）" />
        <div class="dialog-buttons">
          <van-button @click="showEditDialog = false">取消</van-button>
          <van-button type="primary" @click="updateList" :loading="updating">确定</van-button>
        </div>
      </div>
    </van-popup>
    
    <van-popup v-model:show="showImportDialog" round position="bottom" :style="{ height: '80%' }">
      <div class="import-dialog">
        <div class="import-header">
          <h3>导入清单</h3>
          <van-icon name="cross" size="20" @click="showImportDialog = false" />
        </div>
        
        <div class="import-content">
          <div class="import-step" v-if="currentStep === 1">
            <h4>选择平台</h4>
            <van-radio-group v-model="selectedPlatform">
              <van-cell-group inset>
                <van-cell v-for="platform in availablePlatforms" :key="platform.value" :title="platform.label" clickable @click="selectedPlatform = platform.value">
                  <template #right-icon>
                    <van-radio :name="platform.value" />
                  </template>
                </van-cell>
              </van-cell-group>
            </van-radio-group>
            <div class="step-buttons">
              <van-button type="primary" block @click="goToStep2" :disabled="!selectedPlatform">下一步</van-button>
            </div>
          </div>
          
          <div class="import-step" v-if="currentStep === 2">
            <div class="step-header">
              <van-icon name="arrow-left" class="glass-button" role="button" aria-label="返回" @click="currentStep = 1" />
              <h4>选择导入方式</h4>
            </div>
            <van-radio-group v-model="importMethod">
              <van-cell-group inset>
                <van-cell title="通过清单编号导入" clickable @click="importMethod = 'id'">
                  <template #right-icon>
                    <van-radio name="id" />
                  </template>
                </van-cell>
                <van-cell title="从我的清单导入" clickable @click="importMethod = 'mylist'">
                  <template #right-icon>
                    <van-radio name="mylist" />
                  </template>
                </van-cell>
              </van-cell-group>
            </van-radio-group>
            
            <div v-if="importMethod === 'id'" class="input-section">
              <van-field v-model="listIdInput" label="清单编号" placeholder="请输入清单编号" />
            </div>
            
            <div v-if="importMethod === 'mylist'" class="list-section">
              <van-loading v-if="loadingPlatformLists" class="loading-small" />
              <van-empty v-else-if="platformLists.length === 0" description="暂无清单" />
              <van-cell-group v-else inset>
                <van-cell 
                  v-for="list in platformLists" 
                  :key="list.list_id"
                  :title="list.list_name"
                  :label="`${list.video_count} 部影片`"
                  clickable
                  :is-link="true"
                  :class="{ 'selected': selectedPlatformList?.list_id === list.list_id }"
                  @click="selectPlatformList(list)"
                >
                  <template #icon>
                    <van-icon 
                      v-if="selectedPlatformList?.list_id === list.list_id" 
                      name="success" 
                      color="var(--success-500)" 
                    />
                  </template>
                </van-cell>
              </van-cell-group>
            </div>
            
            <div class="step-buttons">
              <van-button type="primary" block @click="goToStep3" :disabled="!canGoStep3">下一步</van-button>
            </div>
          </div>
          
          <div class="import-step" v-if="currentStep === 3">
            <div class="step-header">
              <van-icon name="arrow-left" class="glass-button" role="button" aria-label="返回" @click="currentStep = 2" />
              <h4>确认导入</h4>
            </div>
            
            <div class="confirm-section">
              <van-cell-group inset>
                <van-cell title="平台" :value="getPlatformLabel(selectedPlatform)" />
                <van-cell title="清单" :value="selectedPlatformList?.list_name || listIdInput" />
                <van-cell title="内容数量" :value="selectedPlatformList?.video_count || '未知'" />
                <van-cell title="目标清单" :value="getTargetListName()" />
                <van-cell title="导入位置" value="预览库（固定）" />
              </van-cell-group>
            </div>
            
            <div class="step-buttons">
              <van-button type="primary" block @click="doImport" :loading="importing">开始导入</van-button>
            </div>
          </div>
        </div>
      </div>
    </van-popup>
  </div>
</template>

<script setup>
import { showConfirmDialog, showSuccessToast, showFailToast } from '@/composables/vantFeedback'
import { useDevice } from '@/composables/useDevice'
import { useListManage } from '@/composables/useListManage'

defineOptions({ name: 'ListManageMobile' })

const { isDesktop } = useDevice()

const {
  loading, creating, updating, showCreateDialog, showEditDialog,
  newListName, newListDesc, editListName, editListDesc, lists,
  showImportDialog, currentStep, selectedPlatform, importMethod, listIdInput, platformLists,
  loadingPlatformLists, selectedPlatformList, importing, availablePlatforms, canGoStep3,
  goToDetail, openEditDialog, createList, updateList, confirmDelete,
  getPlatformLabel, getTargetListName, selectPlatformList, goToStep2, goToStep3, doImport, syncList
} = useListManage({
  notify: (message, kind) => (kind === 'success' ? showSuccessToast(message) : showFailToast(message)),
  confirm: ({ title, message }) => showConfirmDialog({ title, message }).then(() => true, () => false)
})
</script>

<style scoped>
.list-manage {
  min-height: 95vh;
  min-height: 95dvh;
  background: transparent;
  padding-bottom: 18px;
}

.loading-center {
  display: flex;
  justify-content: center;
  padding-top: 100px;
}

.list-group {
  margin: 12px;
  overflow: hidden;
  border: 1px solid var(--border-soft);
  border-radius: var(--radius-lg);
  background: var(--surface-2);
  box-shadow: var(--shadow-sm);
}

.list-group :deep(.van-cell) {
  background: transparent;
  min-height: 76px;
}

.list-icon {
  color: var(--text-secondary);
}

.list-icon-wrap {
  display: flex;
  align-items: center;
  margin-right: 8px;
}

.list-counts {
  display: flex;
  flex-wrap: wrap;
  gap: 8px;
  align-items: center;
  justify-content: flex-end;
  max-width: min(54vw, 520px);
}

.count-pill {
  display: inline-flex;
  align-items: center;
  padding: 4px 10px;
  border-radius: var(--radius-full);
  background: rgb(var(--brand-rgb) / 0.12);
  color: var(--brand-700);
  font-size: 12px;
  font-weight: 600;
}

.sync-btn-inline {
  box-shadow: none;
}

.edit-btn,
.sync-btn {
  width: 60px;
}

.nav-right {
  display: flex;
  gap: 8px;
  align-items: center;
}

.nav-action-btn {
  min-width: 52px;
}

.dialog-content {
  width: min(92vw, 360px);
  padding: 20px;
}

.dialog-content h3 {
  text-align: center;
  margin-bottom: 20px;
}

.dialog-buttons {
  display: flex;
  justify-content: flex-end;
  gap: 10px;
  margin-top: 20px;
}

.import-dialog {
  height: 100%;
  display: flex;
  flex-direction: column;
  background: var(--popup-bg);
}

.import-header {
  display: flex;
  justify-content: space-between;
  align-items: center;
  padding: 16px;
  background: var(--surface-2);
  border-bottom: 1px solid var(--border-soft);
}

.import-header h3 {
  margin: 0;
  font-size: 18px;
}

.import-content {
  flex: 1;
  overflow-y: auto;
  padding: 16px;
}

.import-step h4 {
  margin-top: 0;
  margin-bottom: 16px;
  font-size: 16px;
}

.step-header {
  display: flex;
  align-items: center;
  gap: 12px;
  margin-bottom: 16px;
}

.step-header h4 {
  margin: 0;
}

.step-header .van-icon {
  cursor: pointer;
}

.input-section,
.list-section {
  margin-top: 16px;
  margin-bottom: 16px;
}

.loading-small {
  display: flex;
  justify-content: center;
  padding: 20px;
}

.confirm-section {
  margin-bottom: 20px;
}

.section-title {
  font-size: 14px;
  color: var(--text-secondary);
  margin: 20px 0 12px;
  padding-left: 12px;
}

.step-buttons {
  margin-top: 24px;
}

.list-section .selected {
  background: rgba(0, 168, 117, 0.12);
}

.list-section .selected .van-cell__title {
  color: var(--success-500);
  font-weight: 500;
}

@media (max-width: 767px) {
  .list-group {
    margin-inline: 10px;
    border-radius: var(--radius-lg);
  }

  .list-group :deep(.van-cell) {
    align-items: flex-start;
  }

  .list-counts {
    max-width: 100%;
    gap: 6px;
  }

  .count-pill {
    padding: 4px 8px;
    font-size: 11px;
  }

  .nav-right {
    gap: 6px;
  }

  .nav-action-btn {
    min-width: 48px;
  }
}
</style>
