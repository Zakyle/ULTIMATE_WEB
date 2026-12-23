<template>
  <div class="tg-page" :class="{ 'is-batch': activeTab === 1 }">
    <FPageHeader :title="pageTitle" :subtitle="activeTab === 0 ? `${tagList.length} 个标签 · 点标签查看内容，右键改名或删除` : '先在左边选内容，再在右边选标签'">
      <FButton v-if="activeTab === 0" variant="accent" glyph="&#xE710;" @click="openAdd">添加</FButton>
    </FPageHeader>

    <nav class="tg-pivot" role="tablist" aria-label="标签管理分类">
      <button
        type="button"
        role="tab"
        class="tg-pivot__item"
        :class="{ 'is-active': activeTab === 0 }"
        :aria-selected="activeTab === 0"
        @click="activeTab = 0"
      >{{ tabs[0]?.title }}</button>
      <button
        type="button"
        role="tab"
        class="tg-pivot__item"
        :class="{ 'is-active': activeTab === 1 }"
        :aria-selected="activeTab === 1"
        @click="activeTab = 1"
      >批量打标签</button>
    </nav>

    <!-- 标签列表 -->
    <template v-if="activeTab === 0">
      <div v-if="loading" class="tg-loading"><FSpinner /></div>
      <FEmpty v-else-if="tagList.length === 0" glyph="&#xE8EC;" title="还没有标签" description="标签可以在详情页添加，也可以在这里先建好">
        <template #actions>
          <FButton variant="accent" glyph="&#xE710;" @click="openAdd">添加标签</FButton>
        </template>
      </FEmpty>
      <template v-else>
        <FTextBox
          v-model.trim="tagListKeyword"
          class="tg-search"
          glyph="&#xE721;"
          placeholder="搜索标签…"
          aria-label="搜索标签"
          esc-clears
        />
        <div v-if="visibleTags.length === 0" class="tg-none">没有匹配的标签</div>
        <div v-else class="tg-list">
          <div
            v-for="tag in visibleTags"
            :key="tag.id"
            class="tg-row"
            role="link"
            tabindex="0"
            data-testid="tag-row"
            @click="goToTagDetail(tag.id, tabKey)"
            @keydown.enter.prevent="goToTagDetail(tag.id, tabKey)"
            @contextmenu="openTagMenu($event, tag)"
          >
            <i class="f-glyph tg-row__icon" aria-hidden="true">&#xE8EC;</i>
            <span class="tg-row__name">{{ tag.name }}</span>
            <span class="tg-row__count">{{ getTagLabel(tag, tabKey) }}</span>
            <span class="tg-row__tools" @click.stop>
              <FButton v-tip="'改名'" variant="subtle" compact glyph="&#xE70F;" aria-label="改名" data-testid="tag-edit-inline" @click="openEditPopup(tag)" />
              <FButton v-tip="'删除'" variant="subtle" compact glyph="&#xE74D;" aria-label="删除" data-testid="tag-delete-inline" @click="confirmDelete(tag)" />
            </span>
            <i class="f-glyph tg-row__chevron" aria-hidden="true">&#xE76C;</i>
          </div>
        </div>
      </template>
    </template>

    <!-- 批量打标签 -->
    <div v-else class="tg-batch">
      <section class="tg-batch__content">
        <div class="tg-bar">
          <span class="tg-bar__text">
            {{ hasBatchFilter ? `筛选出 ${filteredContentList.length} 项` : `共 ${contentList.length} 项` }}
            <template v-if="selectedContentIds.length"> · 已选 {{ selectedContentIds.length }}</template>
          </span>
          <FButton v-if="hasBatchFilter" variant="subtle" compact @click="clearBatchFilters">清除筛选</FButton>
          <FButton glyph="&#xE71C;" compact @click="showBatchFilterPanel = true">筛选</FButton>
          <FButton glyph="&#xE8B3;" compact @click="toggleSelectAllContent">{{ isAllContentSelected ? '取消全选' : '全选' }}</FButton>
        </div>
        <div class="f-tiles" :class="{ 'is-video': isVideo, 'f-tiles-selecting': selectedContentIds.length }">
          <FMediaTile
            v-for="item in pagedContentList"
            :key="item.id"
            :src="getCoverUrl(item)"
            :title="item.title"
            :subtitle="item.code || ''"
            :aspect="isVideo ? '16 / 9' : '3 / 4'"
            :fit="coverFit"
            selectable
            :selected="selectedContentIds.includes(item.id)"
            @click="toggleContentSelection(item.id)"
            @check="toggleContentSelection(item.id)"
          />
        </div>
        <AppPagination
          v-if="filteredContentList.length > pageSize"
          v-model="currentPage"
          class="tg-pager"
          :total-items="totalItems"
          :page-size="pageSize"
        />
      </section>

      <aside class="tg-batch__side" aria-label="选择标签">
        <h2 class="tg-side__title">选择标签<span v-if="selectedTagIds.length">（{{ selectedTagIds.length }}）</span></h2>
        <FTextBox v-model.trim="batchTagKeyword" glyph="&#xE721;" placeholder="搜索标签…" aria-label="搜索可添加的标签" esc-clears />
        <div class="tg-chips" role="group" aria-label="标签">
          <button
            v-for="tag in filteredBatchTags"
            :key="tag.id"
            type="button"
            class="tg-chip"
            :class="{ 'is-on': selectedTagIds.includes(tag.id) }"
            :aria-pressed="selectedTagIds.includes(tag.id)"
            @click="toggleTagSelection(tag.id)"
          >{{ tag.name }}</button>
          <span v-if="filteredBatchTags.length === 0" class="tg-none">没有匹配的标签</span>
        </div>
        <div class="tg-side__actions">
          <FButton variant="accent" glyph="&#xE710;" :disabled="!canBatchAdd" @click="batchAddTags">给选中内容加上标签</FButton>
          <FButton glyph="&#xE738;" :disabled="!canBatchRemove" @click="batchRemoveTags">从选中内容移除标签</FButton>
          <FButton glyph="&#xE9F5;" :disabled="selectedContentIds.length === 0" @click="openBatchMenu($event.currentTarget)">批量处理…</FButton>
        </div>
      </aside>
    </div>

    <FDialog v-model:open="showAddPopup" title="添加标签" primary-text="添加" :primary-disabled="!newTagName.trim()" @primary="addTag">
      <p class="f-dialog__hint">新标签会建在当前的{{ isVideo ? '视频' : '漫画' }}标签下。</p>
      <FTextBox v-model="newTagName" label="标签名称" placeholder="输入标签名称" autofocus />
    </FDialog>
    <FDialog v-model:open="showEditPopup" title="编辑标签" primary-text="保存" :primary-disabled="!editTagName.trim()" @primary="editTag">
      <p class="f-dialog__hint">只改名称，已经打上这个标签的内容不变。</p>
      <FTextBox v-model="editTagName" label="标签名称" placeholder="输入标签名称" autofocus />
    </FDialog>
    <FDialog v-model:open="showBatchFilterPanel" :focus-input="false" title="筛选" primary-text="应用" wide @primary="applyBatchFilterAndClose">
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
    </FDialog>
  </div>
</template>

<script setup>
// 桌面版标签管理：标签列表（搜索、改名、删除）+ 批量打标签（左边选内容、右边选标签）。
// 数据和操作在 useTagManage，和手机版共用。
import { computed, onMounted } from 'vue'
import { useRoute } from 'vue-router'
import AdvancedFilter from '@/components/filter/AdvancedFilter.vue'
import AppPagination from '@/components/common/AppPagination.vue'
import { useTagManage } from '@/composables/useTagManage'
import { tagApi } from '@/api'
import { useModeStore, useTagStore } from '@/stores'
import { getCoverUrl } from '@/utils'
import FButton from '@/desktop/ui/FButton.vue'
import FDialog from '@/desktop/ui/FDialog.vue'
import FEmpty from '@/desktop/ui/FEmpty.vue'
import FMediaTile from '@/desktop/ui/FMediaTile.vue'
import FPageHeader from '@/desktop/ui/FPageHeader.vue'
import FSpinner from '@/desktop/ui/FSpinner.vue'
import FTextBox from '@/desktop/ui/FTextBox.vue'
import { confirmDialog, showMenu, toast, vTip } from '@/desktop/ui/overlays'

defineOptions({ name: 'TagManageDesktop' })

const modeStore = useModeStore()
const route = useRoute()

// 从「视频标签管理」进来时切到视频模式（和手机版一致）
onMounted(() => { if (route.name === 'VideoTagManage') modeStore.setMode('video') })

const {
  activeTab, loading, contentList, showAddPopup, showEditPopup, newTagName, editTagName,
  tagListKeyword, batchTagKeyword, selectedContentIds, selectedTagIds, showBatchFilterPanel,
  tempBatchMinScore, tempBatchIncludeTags, tempBatchExcludeTags, tempBatchSelectedAuthors, tempBatchSelectedListIds, tempBatchUnreadOnly,
  isVideo, pageTitle, coverFit, tabs, allTags, filteredBatchTags, availableBatchAuthors, availableBatchLists,
  hasBatchFilter, filteredContentList, pagedContentList, canBatchAdd, canBatchRemove, isAllContentSelected, batchTaskActions,
  getTagList, getFilteredTagList, getTagLabel, addTag, openEditPopup, editTag, confirmDelete, goToTagDetail,
  toggleContentSelection, toggleSelectAllContent, applyBatchFilterAndClose, clearBatchFilters, toggleTagSelection,
  handleBatchTaskAction, batchAddTags, batchRemoveTags, pageSize, currentPage, totalItems
} = useTagManage({
  props: {
    get contentType() { return modeStore.isVideoMode ? 'video' : 'comic' },
    tagStore: useTagStore(),
    tagApi,
    homePath: '/library'
  },
  notify: toast,
  confirm: ({ title, message, confirmButtonText, danger }) => confirmDialog(title, message, {
    primaryText: confirmButtonText || (title?.includes('删除') ? '删除' : '确定'),
    danger: danger ?? title?.includes('删除')
  })
})

const tabKey = computed(() => tabs.value[0]?.key)
const tagList = computed(() => getTagList(tabKey.value))
const visibleTags = computed(() => getFilteredTagList(tabKey.value))

function openAdd() {
  newTagName.value = ''
  showAddPopup.value = true
}

function openTagMenu(event, tag) {
  showMenu(event, [
    { label: '查看内容', glyph: '', onClick: () => goToTagDetail(tag.id, tabKey.value) },
    { label: '改名', glyph: '', onClick: () => openEditPopup(tag) },
    { divider: true },
    { label: '删除标签', glyph: '', danger: true, onClick: () => confirmDelete(tag) }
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
</script>

<style scoped>
.tg-page { padding-bottom: 40px; }
.tg-loading { display: grid; place-items: center; padding: 96px 0; }

.tg-pivot { display: flex; gap: 4px; margin-bottom: 16px; }
.tg-pivot__item {
  position: relative;
  height: 36px;
  padding: 0 12px;
  border: 0;
  border-radius: var(--f-radius-control);
  background: transparent;
  color: var(--f-text-2);
  font: 400 14px/20px var(--f-font);
  cursor: default;
}
.tg-pivot__item:hover { background: var(--f-subtle-hover); color: var(--f-text-1); }
.tg-pivot__item.is-active { color: var(--f-text-1); font-weight: 600; }
.tg-pivot__item.is-active::after {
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

.tg-search { width: 320px; margin-bottom: 12px; }
.tg-none { padding: 16px 4px; color: var(--f-text-2); font: 400 13px/18px var(--f-font); }

.tg-list {
  display: grid;
  grid-template-columns: repeat(auto-fill, minmax(280px, 1fr));
  gap: 4px 8px;
}
.tg-row {
  display: flex;
  align-items: center;
  gap: 12px;
  height: 48px;
  padding: 0 8px 0 14px;
  border: 1px solid var(--f-card-stroke);
  border-radius: var(--f-radius-control);
  background: var(--f-card);
  background-clip: padding-box;
  outline: none;
  cursor: default;
}
.tg-row:hover { background: var(--f-card-hover); }
.tg-row:focus-visible { box-shadow: 0 0 0 2px var(--f-text-1); }
.tg-row__icon { color: var(--f-accent); font-size: 14px; }
.tg-row__name {
  flex: 1;
  min-width: 0;
  overflow: hidden;
  color: var(--f-text-1);
  font: 400 14px/20px var(--f-font);
  white-space: nowrap;
  text-overflow: ellipsis;
}
.tg-row__count { color: var(--f-text-2); font: 400 12px/16px var(--f-font-small); white-space: nowrap; }
.tg-row__tools { display: flex; gap: 2px; opacity: 0; transition: opacity var(--f-fast) var(--f-ease); }
.tg-row:hover .tg-row__tools,
.tg-row:focus-within .tg-row__tools { opacity: 1; }
.tg-row__chevron { color: var(--f-text-3); font-size: 11px; }

.tg-batch {
  display: grid;
  grid-template-columns: minmax(0, 1fr) 300px;
  gap: 20px;
  align-items: start;
}
.tg-bar {
  display: flex;
  align-items: center;
  gap: 6px;
  margin-bottom: 12px;
}
.tg-bar__text { flex: 1; color: var(--f-text-2); font: 400 13px/18px var(--f-font); }
.tg-pager { margin-top: 20px; }
.tg-batch__side {
  position: sticky;
  top: 12px;
  display: flex;
  flex-direction: column;
  gap: 12px;
  max-height: calc(100vh - 140px);
  padding: 16px;
  border: 1px solid var(--f-card-stroke);
  border-radius: var(--f-radius-overlay);
  background: var(--f-card);
  background-clip: padding-box;
}
.tg-side__title { margin: 0; color: var(--f-text-1); font: 600 14px/20px var(--f-font); }
.tg-chips {
  display: flex;
  flex-wrap: wrap;
  gap: 6px;
  min-height: 60px;
  overflow: auto;
}
.tg-chip {
  height: 28px;
  padding: 0 10px;
  border: 1px solid var(--f-control-stroke);
  border-radius: 14px;
  background: var(--f-control);
  color: var(--f-text-1);
  font: 400 13px/18px var(--f-font);
  cursor: default;
}
.tg-chip:hover { background: var(--f-control-hover); }
.tg-chip.is-on { border-color: transparent; background: var(--f-accent); color: var(--f-accent-text); }
.tg-side__actions { display: flex; flex-direction: column; gap: 6px; }
.tg-side__actions .f-btn { justify-content: flex-start; }
</style>
