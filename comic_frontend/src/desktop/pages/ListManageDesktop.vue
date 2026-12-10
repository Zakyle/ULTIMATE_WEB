<template>
  <div class="lm-page">
    <FPageHeader :title="`${typeLabel}清单`" :subtitle="`${lists.length} 个清单 · 清单只是收藏夹，删除清单不会删除里面的内容`">
      <FButton glyph="&#xE896;" @click="showImportDialog = true">从平台导入</FButton>
      <FButton variant="accent" glyph="&#xE710;" @click="openCreate">新建</FButton>
    </FPageHeader>

    <div v-if="loading" class="lm-loading"><FSpinner /></div>
    <FEmpty v-else-if="lists.length === 0" glyph="&#xE8FD;" title="还没有清单" description="新建一个清单，把常看的内容归到一起">
      <template #actions>
        <FButton variant="accent" glyph="&#xE710;" @click="openCreate">新建清单</FButton>
      </template>
    </FEmpty>

    <div v-else class="lm-grid">
      <article
        v-for="list in lists"
        :key="list.id"
        class="lm-card"
        role="link"
        tabindex="0"
        data-testid="list-card"
        :aria-label="`${list.name}，${countOf(list)} 项`"
        @click="goToDetail(list.id)"
        @keydown.enter.prevent="goToDetail(list.id)"
        @contextmenu="openMenu($event, list)"
      >
        <span class="lm-card__icon" :class="{ 'is-favorite': list.is_default, 'is-remote': list.platform }" aria-hidden="true">
          <i class="f-glyph">{{ list.is_default ? '' : list.platform ? '' : '' }}</i>
        </span>
        <div class="lm-card__body">
          <h2 class="lm-card__name" :title="list.name">{{ list.name }}</h2>
          <p class="lm-card__desc">{{ list.desc || (list.is_default ? '默认收藏夹' : '暂无描述') }}</p>
          <p class="lm-card__meta">
            {{ countOf(list) }} {{ currentContentType === 'video' ? '部视频' : '本漫画' }}
            <template v-if="list.platform"> · 跟踪 {{ list.platform }}</template>
          </p>
        </div>
        <div class="lm-card__tools" @click.stop>
          <FButton v-if="list.platform" v-tip="'从平台同步'" variant="subtle" compact glyph="&#xE895;" aria-label="同步" :disabled="syncing" @click="syncList(list)" />
          <FButton v-if="!list.is_default" v-tip="'更多'" variant="subtle" compact glyph="&#xE712;" aria-label="更多" @click="openMenu($event.currentTarget, list)" />
        </div>
      </article>
    </div>

    <!-- 新建 / 编辑 -->
    <FDialog
      v-model:open="showCreateDialog"
      title="新建清单"
      primary-text="创建"
      :primary-disabled="!newListName.trim()"
      :busy="creating"
      @primary="createList"
    >
      <div class="lm-form">
        <FTextBox v-model="newListName" label="清单名称" placeholder="例如：周末补完" autofocus />
        <FTextBox v-model="newListDesc" label="清单描述" placeholder="可选" />
      </div>
    </FDialog>
    <FDialog
      v-model:open="showEditDialog"
      title="编辑清单"
      primary-text="保存"
      :primary-disabled="!editListName.trim()"
      :busy="updating"
      @primary="updateList"
    >
      <div class="lm-form">
        <FTextBox v-model="editListName" label="清单名称" autofocus />
        <FTextBox v-model="editListDesc" label="清单描述" placeholder="可选" />
      </div>
    </FDialog>

    <!-- 从平台导入 -->
    <FDialog
      v-model:open="showImportDialog"
      title="从平台导入清单"
      primary-text="开始导入"
      wide
      :primary-disabled="!canImport"
      :busy="importing"
      @primary="startImport"
    >
      <p class="f-dialog__hint">导入后会新建一个「远程跟踪」清单，内容进入预览库，之后可以随时同步。</p>
      <div v-if="availablePlatforms.length === 0" class="lm-note">没有支持清单导入的平台插件（可在 设置 › 第三方平台 里启用）。</div>
      <div v-else class="lm-form">
        <label class="f-field">
          <span class="f-field__label">平台</span>
          <FComboBox v-model="selectedPlatform" :options="availablePlatforms" aria-label="平台" @change="onPlatformChange" />
        </label>
        <div class="lm-seg" role="radiogroup" aria-label="导入方式">
          <button
            v-for="option in IMPORT_METHODS"
            :key="option.value"
            type="button"
            role="radio"
            class="lm-seg__item"
            :class="{ 'is-active': importMethod === option.value }"
            :aria-checked="importMethod === option.value"
            @click="importMethod = option.value"
          >{{ option.label }}</button>
        </div>

        <FTextBox v-if="importMethod === 'id'" v-model="listIdInput" label="清单编号" placeholder="平台上的清单 ID" @update:model-value="selectedPlatformList = null" />

        <div v-else-if="importMethod === 'mylist'" class="lm-picker" role="listbox" aria-label="我的平台清单">
          <div v-if="loadingPlatformLists" class="lm-picker__empty"><FSpinner size="20" /> 正在读取…</div>
          <div v-else-if="platformLists.length === 0" class="lm-picker__empty">这个平台上没有清单，或还没登录</div>
          <button
            v-for="list in platformLists"
            v-else
            :key="list.list_id"
            type="button"
            role="option"
            class="lm-picker__item"
            :class="{ 'is-active': selectedPlatformList?.list_id === list.list_id }"
            :aria-selected="selectedPlatformList?.list_id === list.list_id"
            @click="selectPlatformList(list)"
          >
            <span>{{ list.list_name }}</span>
            <small>{{ list.video_count }} 项</small>
          </button>
        </div>

        <dl v-if="canImport" class="lm-summary">
          <dt>新清单</dt><dd>{{ targetName }}</dd>
          <dt>导入位置</dt><dd>预览库</dd>
        </dl>
      </div>
    </FDialog>
  </div>
</template>

<script setup>
// 桌面版清单管理：清单卡片墙，新建 / 编辑用对话框，从平台导入合成一个对话框。数据和操作在 useListManage，和手机版共用。
import { computed, watch } from 'vue'
import { useListManage } from '@/composables/useListManage'
import FButton from '@/desktop/ui/FButton.vue'
import FComboBox from '@/desktop/ui/FComboBox.vue'
import FDialog from '@/desktop/ui/FDialog.vue'
import FEmpty from '@/desktop/ui/FEmpty.vue'
import FPageHeader from '@/desktop/ui/FPageHeader.vue'
import FSpinner from '@/desktop/ui/FSpinner.vue'
import FTextBox from '@/desktop/ui/FTextBox.vue'
import { confirmDialog, showMenu, toast, vTip } from '@/desktop/ui/overlays'

defineOptions({ name: 'ListManageDesktop' })

const IMPORT_METHODS = [
  { value: 'mylist', label: '从我的清单选' },
  { value: 'id', label: '输入清单编号' }
]

const {
  loading, creating, updating, showCreateDialog, showEditDialog,
  newListName, newListDesc, editListName, editListDesc, lists, currentContentType,
  showImportDialog, currentStep, selectedPlatform, importMethod, listIdInput, platformLists,
  loadingPlatformLists, selectedPlatformList, importing, syncing, availablePlatforms,
  loadLists, goToDetail, openEditDialog, createList, updateList, confirmDelete,
  getTargetListName, selectPlatformList, loadPlatformLists, goToStep3, doImport, syncList
} = useListManage({
  notify: toast,
  confirm: ({ title, message, confirmButtonText, danger }) => confirmDialog(title, message, { primaryText: confirmButtonText || '确定', danger })
})

const typeLabel = computed(() => (currentContentType.value === 'video' ? '视频' : '漫画'))
const countOf = (list) => Number(currentContentType.value === 'video' ? list.video_count : list.comic_count) || 0

// 切换漫画 / 视频时清单列表也要换
watch(currentContentType, () => loadLists())

function openCreate() {
  newListName.value = ''
  newListDesc.value = ''
  showCreateDialog.value = true
}

// 导入：手机版是三步向导，这里合成一个表单；打开对话框时 composable 会重置状态
watch(showImportDialog, (open) => {
  if (open) importMethod.value = 'mylist'
})

function onPlatformChange() {
  selectedPlatformList.value = null
  if (importMethod.value === 'mylist') loadPlatformLists()
}

const canImport = computed(() => Boolean(selectedPlatform.value) && (
  importMethod.value === 'id' ? listIdInput.value.trim() !== '' : Boolean(selectedPlatformList.value)
))
const targetName = computed(() => {
  if (importMethod.value === 'id' && !selectedPlatformList.value) {
    const id = listIdInput.value.trim()
    return currentContentType.value === 'comic' ? `远程跟踪：${selectedPlatform.value}${id}` : `远程跟踪：${id}`
  }
  return getTargetListName()
})

async function startImport() {
  if (!canImport.value) return
  currentStep.value = 2
  goToStep3()
  await doImport()
}

function openMenu(target, list) {
  showMenu(target, [
    { label: '打开', glyph: '', onClick: () => goToDetail(list.id) },
    list.platform && { label: '从平台同步', glyph: '', onClick: () => syncList(list) },
    !list.is_default && { label: '编辑名称和描述', glyph: '', onClick: () => openEditDialog(list) },
    !list.is_default && { divider: true },
    !list.is_default && { label: '删除清单', glyph: '', danger: true, onClick: () => confirmDelete(list) }
  ])
}
</script>

<style scoped>
.lm-page { padding-bottom: 40px; }
.lm-loading { display: grid; place-items: center; padding: 96px 0; }

.lm-grid {
  display: grid;
  grid-template-columns: repeat(auto-fill, minmax(300px, 1fr));
  gap: 8px;
}
.lm-card {
  position: relative;
  display: flex;
  align-items: flex-start;
  gap: 14px;
  padding: 14px 14px 14px 16px;
  border: 1px solid var(--f-card-stroke);
  border-radius: var(--f-radius-overlay);
  background: var(--f-card);
  background-clip: padding-box;
  outline: none;
  cursor: default;
  transition: background var(--f-fast) var(--f-ease);
}
.lm-card:hover { background: var(--f-card-hover); }
.lm-card:active { background: var(--f-subtle-pressed); }
.lm-card:focus-visible { box-shadow: 0 0 0 2px var(--f-text-1); }
.lm-card__icon {
  flex: none;
  display: grid;
  place-items: center;
  width: 44px;
  height: 44px;
  border-radius: var(--f-radius-overlay);
  background: color-mix(in srgb, var(--f-accent) 14%, transparent);
  color: var(--f-accent);
  font-size: 20px;
}
.lm-card__icon.is-favorite { background: color-mix(in srgb, #f7b500 18%, transparent); color: #c98a00; }
.lm-card__icon.is-remote { background: color-mix(in srgb, var(--f-success) 16%, transparent); color: var(--f-success); }
.lm-card__body { flex: 1; min-width: 0; }
.lm-card__name {
  margin: 0;
  overflow: hidden;
  color: var(--f-text-1);
  font: 600 14px/20px var(--f-font);
  white-space: nowrap;
  text-overflow: ellipsis;
}
.lm-card__desc {
  margin: 2px 0 0;
  overflow: hidden;
  color: var(--f-text-2);
  font: 400 12px/16px var(--f-font-small);
  white-space: nowrap;
  text-overflow: ellipsis;
}
.lm-card__meta {
  margin: 6px 0 0;
  color: var(--f-text-3);
  font: 400 12px/16px var(--f-font-small);
}
.lm-card__tools {
  display: flex;
  gap: 2px;
  opacity: 0;
  transition: opacity var(--f-fast) var(--f-ease);
}
.lm-card:hover .lm-card__tools,
.lm-card:focus-within .lm-card__tools { opacity: 1; }

.lm-form { display: flex; flex-direction: column; gap: 14px; }
.lm-note { color: var(--f-text-2); font: 400 13px/20px var(--f-font); }

.lm-seg {
  display: inline-flex;
  align-self: flex-start;
  padding: 2px;
  border: 1px solid var(--f-control-stroke);
  border-radius: var(--f-radius-control);
  background: var(--f-control);
}
.lm-seg__item {
  height: 28px;
  padding: 0 12px;
  border: 0;
  border-radius: 3px;
  background: transparent;
  color: var(--f-text-2);
  font: 400 13px/18px var(--f-font);
  cursor: default;
}
.lm-seg__item:hover { color: var(--f-text-1); }
.lm-seg__item.is-active { background: var(--f-accent); color: var(--f-accent-text); }

.lm-picker {
  max-height: 220px;
  overflow: auto;
  border: 1px solid var(--f-control-stroke);
  border-radius: var(--f-radius-control);
  background: var(--f-control);
}
.lm-picker__empty {
  display: flex;
  align-items: center;
  gap: 8px;
  padding: 16px;
  color: var(--f-text-2);
  font: 400 13px/18px var(--f-font);
}
.lm-picker__item {
  display: flex;
  align-items: center;
  justify-content: space-between;
  width: 100%;
  padding: 8px 12px;
  border: 0;
  background: transparent;
  color: var(--f-text-1);
  font: 400 13px/18px var(--f-font);
  text-align: left;
  cursor: default;
}
.lm-picker__item:hover { background: var(--f-subtle-hover); }
.lm-picker__item.is-active { background: color-mix(in srgb, var(--f-accent) 14%, transparent); }
.lm-picker__item small { color: var(--f-text-2); }
.lm-summary {
  display: grid;
  grid-template-columns: max-content 1fr;
  gap: 4px 16px;
  margin: 0;
  font: 400 13px/20px var(--f-font);
}
.lm-summary dt { color: var(--f-text-2); }
.lm-summary dd { margin: 0; color: var(--f-text-1); }
</style>
