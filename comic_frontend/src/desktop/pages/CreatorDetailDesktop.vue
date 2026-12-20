<template>
  <div class="cr-page" :class="{ 'is-video': isVideoMode, 'has-selection': selectedIds.length }">
    <header class="cr-head">
      <div class="cr-avatar" :style="avatarStyle">{{ initials }}</div>
      <div class="cr-head__text">
        <span class="cr-head__kind">{{ isVideoMode ? '演员' : '作者' }}</span>
        <h1 class="cr-head__title">{{ creatorName }}</h1>
        <p class="cr-head__sub">
          {{ worksCountText }}<template v-if="searchNameText"> · {{ searchNameText }}</template>
        </p>
      </div>
      <div class="cr-head__actions">
        <FButton
          v-if="isSubscribed"
          glyph="&#xE73E;"
          :disabled="subscribing"
          class="cr-subscribed"
          @click="toggleSubscribe"
        >
          <span class="cr-subscribed__on">已订阅</span>
          <span class="cr-subscribed__off">取消订阅</span>
        </FButton>
        <FButton v-else variant="accent" glyph="&#xE710;" :disabled="subscribing" @click="toggleSubscribe">订阅</FButton>
        <FButton
          v-if="isSubscribed && authorSubscription && !isVideoMode"
          v-tip="'作者名搜不到作品时，换成来源网站上的写法去搜'"
          glyph="&#xE721;"
          :disabled="loading"
          @click="openSearchName(authorSubscription)"
        >搜索用名</FButton>
        <FButton v-tip="'从网站重新拉取作品列表'" glyph="&#xE895;" :disabled="loading" @click="queryWorks">查询作品</FButton>
      </div>
    </header>

    <div v-if="works.length" class="cr-bar">
      <span class="cr-bar__hint">点击作品选择，选好后导入到本地库或预览库</span>
      <FButton variant="subtle" compact @click="toggleSelectAllWorks">
        {{ isAllWorksSelected ? '取消全选' : '全选本页' }}
      </FButton>
    </div>

    <div v-if="loading" class="cr-loading"><FSpinner /></div>

    <FEmpty
      v-else-if="!works.length"
      glyph="&#xE8F1;"
      :title="emptyHint.title"
      :description="emptyHint.description"
    >
      <FButton
        v-if="emptyHint.canSetSearchName"
        variant="accent"
        glyph="&#xE721;"
        @click="openSearchName(authorSubscription)"
      >填搜索用名</FButton>
      <FButton v-else glyph="&#xE895;" @click="queryWorks">查询作品</FButton>
    </FEmpty>

    <div v-else class="cr-grid">
      <article
        v-for="item in works"
        :key="getItemId(item)"
        class="cr-card"
        :class="{ 'is-selected': isSelected(item) }"
        role="checkbox"
        :aria-checked="isSelected(item)"
        tabindex="0"
        @click="toggleSelection(item)"
        @keydown.space.prevent.self="toggleSelection(item)"
        @contextmenu="openMenu($event, item)"
      >
        <div class="cr-card__cover" :style="getCoverStyle(item)">
          <img
            v-if="getCoverUrl(item)"
            :src="getCoverUrl(item)"
            alt=""
            loading="lazy"
            decoding="async"
            draggable="false"
            :style="{ objectFit: getCoverFit(item) }"
          >
          <span class="cr-card__check f-glyph" aria-hidden="true">&#xE73E;</span>
          <span v-if="shouldRenderPlatformBadge(item)" class="cr-card__platform">{{ getPlatformBadgeLabel(item) }}</span>
          <div v-if="presenceList(item).length" class="cr-card__presences">
            <button
              v-for="presence in presenceList(item)"
              :key="presence.source"
              v-tip="`已在${presenceLabel(presence)}，点击打开`"
              type="button"
              class="cr-card__presence"
              :class="`is-${presence.source}`"
              @click.stop="openPresence(presence)"
            >
              {{ presenceLabel(presence) }}
            </button>
          </div>
        </div>
        <h2 class="cr-card__title" :title="item.title">{{ item.title }}</h2>
        <p v-if="getItemCreator(item)" class="cr-card__sub">{{ getItemCreator(item) }}</p>
      </article>
    </div>

    <AppPagination
      v-if="totalWorks > 0"
      :model-value="currentPage"
      class="cr-pager"
      :has-more="hasMoreWorks"
      :total-items="totalWorks"
      :page-size="pageSize"
      @update:model-value="handlePageChange"
    />

    <FDialog
      v-model:open="searchNameOpen"
      title="搜索用名"
      primary-text="保存并搜索"
      :busy="searchNameSaving"
      @primary="saveSearchName"
    >
      <FTextBox
        v-model="searchNameInput"
        :label="searchNameLabel"
        :placeholder="SEARCH_NAME_PLACEHOLDER"
        :hint="SEARCH_NAME_HINT"
        autofocus
      />
    </FDialog>

    <!-- 选中后的命令栏 -->
    <transition name="cr-cmd">
      <div v-if="selectedIds.length" class="cr-cmd" role="toolbar" aria-label="导入选中的作品">
        <span class="cr-cmd__count">已选 {{ selectedIds.length }} 项</span>
        <FButton variant="accent" glyph="&#xE896;" :disabled="importing" @click="runImport('home')">导入到本地库</FButton>
        <FButton glyph="&#xE890;" :disabled="importing" @click="runImport('recommendation')">导入到预览库</FButton>
        <FButton v-tip="'清除选择（Esc）'" variant="subtle" glyph="&#xE711;" @click="selectedIds = []" />
      </div>
    </transition>
  </div>
</template>

<script setup>
// 桌面版作者 / 演员详情：作品墙 + 多选导入。数据和操作在 useCreatorDetail，和手机版共用。
import { computed, onActivated, onDeactivated, onUnmounted, ref } from 'vue'
import AppPagination from '@/components/common/AppPagination.vue'
import { useCreatorDetail } from '@/composables/useCreatorDetail'
import { SEARCH_NAME_HINT, SEARCH_NAME_PLACEHOLDER } from '@/composables/useAuthorSearchName'
import FButton from '@/desktop/ui/FButton.vue'
import FDialog from '@/desktop/ui/FDialog.vue'
import FEmpty from '@/desktop/ui/FEmpty.vue'
import FSpinner from '@/desktop/ui/FSpinner.vue'
import FTextBox from '@/desktop/ui/FTextBox.vue'
import { confirmDialog, showMenu, toast, vTip } from '@/desktop/ui/overlays'

defineOptions({ name: 'CreatorDetailDesktop' })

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
  searchNameLabel,
  searchNameInput,
  searchNameSaving,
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
  confirmImport,
  toggleSubscribe,
  presenceList,
  presenceLabel,
  openPresence
} = useCreatorDetail({
  notify: toast,
  confirm: (title, message) => confirmDialog(title, message, { primaryText: '取消订阅', closeText: '保留', danger: true })
})

const initials = computed(() => Array.from(String(creatorName.value || '').trim()).slice(0, 2).join('') || '?')
const avatarStyle = computed(() => {
  const seed = Array.from(String(creatorName.value || '')).reduce((sum, char) => sum + char.charCodeAt(0), 0)
  const hue = seed % 360
  return { background: `linear-gradient(135deg, hsl(${hue} 62% 42%), hsl(${(hue + 48) % 360} 70% 58%))` }
})

const importing = ref(false)
async function runImport(target) {
  if (importing.value) return
  importing.value = true
  try {
    await confirmImport(target)
  } finally {
    importing.value = false
  }
}

function openMenu(event, item) {
  const selected = isSelected(item)
  showMenu(event, [
    { label: selected ? '取消选择' : '选择', glyph: '', onClick: () => toggleSelection(item) },
    ...presenceList(item).map((presence) => ({
      label: `打开（${presenceLabel(presence)}）`,
      glyph: '',
      onClick: () => openPresence(presence)
    })),
    { divider: true },
    {
      label: '导入到本地库',
      glyph: '',
      onClick: () => {
        if (!selected) selectedIds.value = [getItemId(item)]
        runImport('home')
      }
    },
    {
      label: '导入到预览库',
      glyph: '',
      onClick: () => {
        if (!selected) selectedIds.value = [getItemId(item)]
        runImport('recommendation')
      }
    }
  ])
}

// Ctrl+A 全选本页，Esc 清除选择
function onKeydown(event) {
  const tag = event.target?.tagName
  if (tag === 'INPUT' || tag === 'TEXTAREA') return
  if ((event.ctrlKey || event.metaKey) && event.key.toLowerCase() === 'a' && works.value.length) {
    event.preventDefault()
    if (!isAllWorksSelected.value) toggleSelectAllWorks()
  } else if (event.key === 'Escape' && selectedIds.value.length) {
    selectedIds.value = []
  }
}
onActivated(() => window.addEventListener('keydown', onKeydown))
onDeactivated(() => window.removeEventListener('keydown', onKeydown))
onUnmounted(() => window.removeEventListener('keydown', onKeydown))
</script>

<style scoped>
.cr-page { padding-bottom: 40px; }
.cr-page.has-selection { padding-bottom: 96px; }

.cr-head {
  display: flex;
  align-items: center;
  gap: 20px;
  margin-bottom: 20px;
}
.cr-avatar {
  flex: none;
  display: grid;
  place-items: center;
  width: 88px;
  height: 88px;
  border-radius: 50%;
  color: #fff;
  font: 600 30px/1 var(--f-font-display);
  box-shadow: var(--f-shadow-flyout);
}
.cr-head__text { flex: 1; min-width: 0; }
.cr-head__kind {
  color: var(--f-text-2);
  font: 600 12px/16px var(--f-font);
}
.cr-head__title {
  margin: 0;
  overflow: hidden;
  color: var(--f-text-1);
  font: 600 28px/36px var(--f-font-display);
  white-space: nowrap;
  text-overflow: ellipsis;
}
.cr-head__sub {
  margin: 2px 0 0;
  color: var(--f-text-2);
  font: 400 13px/18px var(--f-font);
}
.cr-head__actions { display: flex; gap: 8px; }
.cr-subscribed__off { display: none; }
.cr-subscribed:hover:not(:disabled) .cr-subscribed__on { display: none; }
.cr-subscribed:hover:not(:disabled) .cr-subscribed__off { display: inline; color: var(--f-danger); }

.cr-bar {
  display: flex;
  align-items: center;
  justify-content: space-between;
  margin-bottom: 12px;
  color: var(--f-text-2);
  font: 400 13px/18px var(--f-font);
}

.cr-loading {
  display: grid;
  place-items: center;
  padding: 96px 0;
}

.cr-grid {
  display: grid;
  grid-template-columns: repeat(auto-fill, minmax(168px, 1fr));
  gap: 20px 16px;
}
.is-video .cr-grid { grid-template-columns: repeat(auto-fill, minmax(260px, 1fr)); }

.cr-card {
  min-width: 0;
  border-radius: var(--f-radius-overlay);
  outline: none;
  cursor: pointer;
}
.cr-card:focus-visible .cr-card__cover { box-shadow: 0 0 0 2px var(--f-text-1); }
.cr-card__cover {
  position: relative;
  aspect-ratio: var(--media-cover-aspect-ratio, 3 / 4);
  overflow: hidden;
  border-radius: var(--f-radius-overlay);
  background: var(--f-subtle-hover);
  box-shadow: 0 0 0 1px var(--f-card-stroke);
  transition: box-shadow var(--f-fast) var(--f-ease), transform var(--f-normal) var(--f-ease);
}
.cr-card:hover .cr-card__cover {
  box-shadow: 0 0 0 1px var(--f-card-stroke), var(--f-shadow-flyout);
  transform: translateY(-2px);
}
.cr-card.is-selected .cr-card__cover { box-shadow: 0 0 0 3px var(--f-accent); }
.cr-card__cover img {
  width: 100%;
  height: 100%;
}
/* 左上角的勾：悬停时出现空框，选中后填满强调色 */
.cr-card__check {
  position: absolute;
  top: 8px;
  left: 8px;
  display: grid;
  place-items: center;
  width: 22px;
  height: 22px;
  border: 1px solid rgb(255 255 255 / 0.9);
  border-radius: var(--f-radius-control);
  background: rgb(0 0 0 / 0.35);
  color: transparent;
  font-size: 12px;
  opacity: 0;
  transition: opacity var(--f-fast) var(--f-ease), background var(--f-fast) var(--f-ease);
}
.cr-card:hover .cr-card__check,
.has-selection .cr-card__check { opacity: 1; }
.cr-card.is-selected .cr-card__check {
  border-color: var(--f-accent);
  background: var(--f-accent);
  color: var(--f-accent-text);
  opacity: 1;
}
.cr-card__platform {
  position: absolute;
  top: 8px;
  right: 8px;
  padding: 1px 6px 2px;
  border-radius: var(--f-radius-control);
  background: rgb(0 0 0 / 0.55);
  color: #fff;
  font: 400 11px/16px var(--f-font-small);
  backdrop-filter: blur(8px);
}
.cr-card__presences {
  position: absolute;
  left: 8px;
  bottom: 8px;
  display: flex;
  gap: 4px;
}
.cr-card__presence {
  padding: 1px 6px 2px;
  border: 0;
  border-radius: var(--f-radius-control);
  background: rgb(0 0 0 / 0.6);
  color: #fff;
  font: 400 11px/16px var(--f-font-small);
  cursor: pointer;
  backdrop-filter: blur(8px);
}
.cr-card__presence.is-local { background: color-mix(in srgb, var(--f-success) 85%, black); }
.cr-card__presence:hover { filter: brightness(1.15); }
.cr-card__title {
  display: -webkit-box;
  margin: 8px 2px 0;
  overflow: hidden;
  color: var(--f-text-1);
  font: 400 13px/18px var(--f-font);
  -webkit-box-orient: vertical;
  -webkit-line-clamp: 2;
}
.cr-card__sub {
  margin: 2px 2px 0;
  overflow: hidden;
  color: var(--f-text-3);
  font: 400 12px/16px var(--f-font-small);
  white-space: nowrap;
  text-overflow: ellipsis;
}

.cr-pager { margin-top: 24px; }

.cr-cmd {
  position: fixed;
  left: calc(50vw + var(--f-pane-w, 0px) / 2);
  bottom: 24px;
  z-index: 40;
  display: flex;
  align-items: center;
  gap: 8px;
  padding: 8px 8px 8px 16px;
  border: 1px solid var(--f-flyout-stroke);
  border-radius: var(--f-radius-overlay);
  background: var(--f-flyout-solid);
  box-shadow: var(--f-shadow-flyout);
  transform: translateX(-50%);
}
.pane-compact .cr-cmd { left: calc(50vw + var(--f-pane-compact-w, 0px) / 2); }
.cr-cmd__count {
  margin-right: 8px;
  color: var(--f-text-1);
  font: 600 14px/20px var(--f-font);
  white-space: nowrap;
}
.cr-cmd-enter-active { transition: opacity var(--f-fast) var(--f-ease), transform var(--f-normal) var(--f-ease); }
.cr-cmd-leave-active { transition: opacity 120ms linear; }
.cr-cmd-enter-from { opacity: 0; transform: translate(-50%, 16px); }
.cr-cmd-leave-to { opacity: 0; }
</style>
