<template>
  <div class="tr-page" :class="{ 'has-selection': selected.length }">
    <FPageHeader :title="pageTitle" subtitle="删除的内容先放在这里，可以恢复；永久删除后无法找回">
      <FButton glyph="&#xE72C;" :disabled="loading[tabKey]" @click="fetchTrashList(tabKey)">刷新</FButton>
    </FPageHeader>

    <nav class="tr-pivot" role="tablist" aria-label="回收站分类">
      <button
        v-for="(tab, index) in tabs"
        :key="tab.key"
        type="button"
        role="tab"
        class="tr-pivot__item"
        :class="{ 'is-active': activeTab === index }"
        :aria-selected="activeTab === index"
        @click="activeTab = index"
      >
        {{ tab.title.replace('回收站', '') }}
        <span class="tr-pivot__count">{{ getTrashList(tab.key).length }}</span>
      </button>
    </nav>

    <div v-if="loading[tabKey] && list.length === 0" class="tr-loading"><FSpinner /></div>
    <FEmpty
      v-else-if="list.length === 0"
      glyph="&#xE74D;"
      title="回收站是空的"
      :description="`没有已删除的${currentTab?.label || '内容'}`"
    />

    <template v-else>
      <div class="tr-bar">
        <span class="tr-bar__text">共 {{ list.length }} 项 · 点击选择，Ctrl+A 全选，Delete 永久删除</span>
        <FButton variant="subtle" glyph="&#xE8B3;" @click="toggleTabSelectAll(tabKey)">
          {{ isAllTabSelected(tabKey) ? '取消全选' : '全选' }}
        </FButton>
      </div>

      <div class="f-tiles" :class="{ 'is-video': isVideo, 'f-tiles-selecting': selected.length }">
        <FMediaTile
          v-for="item in getPagedTrashList(tabKey)"
          :key="item.id"
          data-testid="trash-card"
          :src="getCoverUrl(item)"
          :title="item.title || item.id"
          :subtitle="itemSubtitle(item)"
          :aspect="isVideo ? '16 / 9' : '3 / 4'"
          :fit="coverFit"
          selectable
          :selected="selected.includes(item.id)"
          @click="toggleItemSelection(tabKey, item.id)"
          @check="toggleItemSelection(tabKey, item.id)"
          @contextmenu="openMenu($event, item)"
        >
          <template #tools>
            <FButton v-tip="'恢复'" compact glyph="&#xE7A7;" aria-label="恢复" @click="restoreItem(tabKey, item.id)" />
            <FButton v-tip="'永久删除'" compact glyph="&#xE74D;" aria-label="永久删除" @click="deleteItem(tabKey, item.id)" />
          </template>
        </FMediaTile>
      </div>

      <AppPagination
        v-if="list.length > pageSize"
        :model-value="getCurrentPage(tabKey)"
        class="tr-pager"
        :total-items="list.length"
        :page-size="pageSize"
        @update:model-value="(page) => onTabPageChange(tabKey, page)"
      />
    </template>

    <FCommandBar :count="selected.length" label="对选中的内容操作" @clear="clearSelection">
      <FButton variant="accent" glyph="&#xE7A7;" @click="batchRestore(tabKey)">恢复</FButton>
      <FButton class="tr-danger" glyph="&#xE74D;" @click="batchDelete(tabKey)">永久删除</FButton>
    </FCommandBar>
  </div>
</template>

<script setup>
// 桌面版回收站：本地库 / 预览库分栏，封面墙多选，批量恢复或永久删除。数据和操作在 useTrash，和手机版共用。
import { computed, watch } from 'vue'
import AppPagination from '@/components/common/AppPagination.vue'
import { useTrash } from '@/composables/useTrash'
import { comicApi, recommendationApi } from '@/api'
import { useModeStore, useVideoRecommendationStore, useVideoStore } from '@/stores'
import { getCoverUrl } from '@/utils'
import { useSelectionKeys } from '@/desktop/useSelectionKeys'
import FButton from '@/desktop/ui/FButton.vue'
import FCommandBar from '@/desktop/ui/FCommandBar.vue'
import FEmpty from '@/desktop/ui/FEmpty.vue'
import FMediaTile from '@/desktop/ui/FMediaTile.vue'
import FPageHeader from '@/desktop/ui/FPageHeader.vue'
import FSpinner from '@/desktop/ui/FSpinner.vue'
import { confirmDialog, showMenu, toast, vTip } from '@/desktop/ui/overlays'

defineOptions({ name: 'TrashDesktop' })

const modeStore = useModeStore()
const contentType = computed(() => (modeStore.isVideoMode ? 'video' : 'comic'))

const {
  activeTab, tabs, loading, pageSize, pageTitle, coverFit, isVideo,
  getTrashList, getSelectedIds, getPagedTrashList, getCurrentPage, onTabPageChange,
  toggleItemSelection, isAllTabSelected, toggleTabSelectAll,
  fetchTrashList, restoreItem, deleteItem, batchRestore, batchDelete
} = useTrash({
  contentType,
  stores: { video: useVideoStore(), videoRecommendation: useVideoRecommendationStore() },
  apis: { comic: comicApi, recommendation: recommendationApi },
  notify: toast,
  confirm: ({ title, message, confirmButtonText, danger }) => confirmDialog(title, message, { primaryText: confirmButtonText || '确定', danger })
})

const currentTab = computed(() => tabs.value[activeTab.value] || tabs.value[0])
const tabKey = computed(() => currentTab.value?.key)
const list = computed(() => getTrashList(tabKey.value))
const selected = computed(() => getSelectedIds(tabKey.value))

// 切换漫画 / 视频后分栏的 key 不同，重新取一次
watch(contentType, () => {
  if (activeTab.value >= tabs.value.length) activeTab.value = 0
  tabs.value.forEach((tab) => fetchTrashList(tab.key))
})

function itemSubtitle(item) {
  if (isVideo.value) return item.code || (Array.isArray(item.actors) ? item.actors.slice(0, 2).join(' / ') : '')
  return item.author || ''
}

function clearSelection() {
  selected.value.splice(0)
}

function openMenu(event, item) {
  const isSelected = selected.value.includes(item.id)
  const many = isSelected && selected.value.length > 1
  showMenu(event, [
    { label: many ? `恢复选中的 ${selected.value.length} 项` : '恢复', glyph: '', onClick: () => (many ? batchRestore(tabKey.value) : restoreItem(tabKey.value, item.id)) },
    { divider: true },
    {
      label: many ? `永久删除选中的 ${selected.value.length} 项` : '永久删除',
      glyph: '',
      danger: true,
      onClick: () => (many ? batchDelete(tabKey.value) : deleteItem(tabKey.value, item.id))
    }
  ])
}

useSelectionKeys({
  selectAll: () => { if (list.value.length && !isAllTabSelected(tabKey.value)) toggleTabSelectAll(tabKey.value) },
  clear: clearSelection,
  remove: () => { if (selected.value.length) batchDelete(tabKey.value) }
})
</script>

<style scoped>
.tr-page { padding-bottom: 40px; }
.tr-page.has-selection { padding-bottom: 96px; }
.tr-loading { display: grid; place-items: center; padding: 96px 0; }

.tr-pivot {
  display: flex;
  gap: 4px;
  margin-bottom: 16px;
}
.tr-pivot__item {
  position: relative;
  display: inline-flex;
  align-items: center;
  gap: 6px;
  height: 36px;
  padding: 0 12px;
  border: 0;
  border-radius: var(--f-radius-control);
  background: transparent;
  color: var(--f-text-2);
  font: 400 14px/20px var(--f-font);
  cursor: default;
}
.tr-pivot__item:hover { background: var(--f-subtle-hover); color: var(--f-text-1); }
.tr-pivot__item.is-active { color: var(--f-text-1); font-weight: 600; }
.tr-pivot__item.is-active::after {
  content: '';
  position: absolute;
  left: 50%;
  bottom: 2px;
  width: 16px;
  height: 3px;
  border-radius: 2px;
  background: var(--f-accent);
  transform: translateX(-50%);
}
.tr-pivot__count {
  min-width: 18px;
  padding: 0 5px;
  border-radius: 9px;
  background: var(--f-subtle-hover);
  color: var(--f-text-2);
  font: 400 11px/18px var(--f-font-small);
  text-align: center;
}

.tr-bar {
  display: flex;
  align-items: center;
  justify-content: space-between;
  margin-bottom: 12px;
}
.tr-bar__text { color: var(--f-text-2); font: 400 13px/18px var(--f-font); }
.tr-pager { margin-top: 24px; }
.tr-danger { color: var(--f-danger); }
</style>
