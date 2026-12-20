<template>
  <div class="sub-page" :class="{ 'is-video': isVideoMode }">
    <header class="sub-head">
      <div class="sub-head__text">
        <h1 class="sub-head__title">{{ isVideoMode ? '演员订阅' : '作者订阅' }}</h1>
        <p class="sub-head__sub">
          <template v-if="items.length">
            共 {{ items.length }} 位<template v-if="updatedCount">，{{ updatedCount }} 位有新作品</template>
          </template>
          <template v-else>{{ isVideoMode ? '追踪演员的最新视频' : '追踪作者的最新漫画' }}</template>
        </p>
      </div>
      <div class="sub-head__actions">
        <FTextBox
          esc-clears
          v-model="searchKeyword"
          class="sub-search"
          glyph="&#xE721;"
          placeholder="搜索已订阅"
        />
        <FButton glyph="&#xE895;" :disabled="checkingUpdates" @click="checkAllUpdates">
          {{ checkingUpdates ? '正在检查…' : '检查更新' }}
        </FButton>
        <FButton variant="accent" glyph="&#xE710;" @click="openAddDialog">添加</FButton>
      </div>
    </header>

    <div v-if="items.length" class="sub-filter" role="tablist" aria-label="筛选">
      <button
        v-for="option in filterOptions"
        :key="option.value"
        type="button"
        role="tab"
        class="sub-filter__item"
        :class="{ 'is-active': filter === option.value }"
        :aria-selected="filter === option.value"
        @click="filter = option.value"
      >
        {{ option.label }}<span v-if="option.count" class="sub-filter__count">{{ option.count }}</span>
      </button>
    </div>

    <div v-if="loading && !items.length" class="sub-loading"><FSpinner /></div>

    <FEmpty
      v-else-if="!shownItems.length"
      glyph="&#xE7ED;"
      :title="items.length ? '没有符合条件的订阅' : '还没有订阅'"
      :description="items.length ? '换个关键词试试' : (isVideoMode ? '订阅演员后，有新视频时会在这里提醒' : '订阅作者后，有新作品时会在这里提醒')"
    >
      <FButton v-if="!items.length" variant="accent" glyph="&#xE710;" @click="openAddDialog">添加订阅</FButton>
    </FEmpty>

    <div v-else class="sub-grid">
      <article
        v-for="item in shownItems"
        :key="item.id"
        class="sub-card"
        :data-testid="isVideoMode ? 'subscription-actor-card' : 'subscription-author-card'"
        tabindex="0"
        @click="goToDetail(item)"
        @keydown.enter.self="goToDetail(item)"
        @contextmenu="openMenu($event, item)"
      >
        <div class="sub-card__cover">
          <img v-if="getCoverUrl(item)" :src="getCoverUrl(item)" alt="" loading="lazy" decoding="async" draggable="false">
          <div v-else class="sub-card__placeholder" :style="getPlaceholderStyle(item)">{{ getInitials(item.name) }}</div>
          <span v-if="item.new_work_count > 0" class="sub-card__badge">{{ item.new_work_count }} 部新作</span>
          <div class="sub-card__tools">
            <button
              v-tip="'取消订阅'"
              type="button"
              class="sub-card__tool f-glyph"
              :data-testid="isVideoMode ? 'subscription-actor-unsubscribe' : 'subscription-author-unsubscribe'"
              :disabled="unsubscribingIds.has(String(item.id || ''))"
              @click.stop="unsubscribe(item)"
            >&#xE711;</button>
            <button
              v-tip="'更多'"
              type="button"
              class="sub-card__tool f-glyph"
              @click.stop="openMenu($event.currentTarget, item)"
            >&#xE712;</button>
          </div>
        </div>
        <div class="sub-card__body">
          <h2 class="sub-card__name">{{ item.name }}</h2>
          <button
            v-if="needsSearchName(item)"
            type="button"
            class="sub-card__fix"
            @click.stop="openSearchName(item)"
          >没搜到作品，填搜索用名</button>
          <p v-else class="sub-card__latest" :title="getStatusText(item)">{{ getStatusText(item) }}</p>
          <p v-if="getLatestMeta(item)" class="sub-card__work">{{ getLatestMeta(item) }}</p>
          <div class="sub-card__meta">
            <button
              v-for="presence in latestPresenceList(item)"
              :key="presence.source"
              type="button"
              class="sub-card__presence"
              :class="`is-${presence.source}`"
              @click.stop="openLatestPresence(presence)"
            >
              已在{{ latestPresenceLabel(presence) }}
            </button>
            <span>{{ formatCheckTime(item.last_check_time) }}</span>
            <span v-if="item.latest_work_platform">· {{ item.latest_work_platform }}</span>
          </div>
        </div>
      </article>
    </div>

    <FDialog
      v-model:open="showAddDialog"
      :title="addDialogTitle"
      primary-text="订阅"
      :busy="adding"
      :primary-disabled="!newSubscriptionName.trim()"
      @primary="submitAdd"
      @close="resetAddForm"
    >
      <FTextBox
        v-model="newSubscriptionName"
        :label="isVideoMode ? '演员' : '作者'"
        :placeholder="isVideoMode ? '输入演员名称' : '输入作者名称'"
        autofocus
      />
      <FTextBox
        v-if="!isVideoMode"
        v-model="newSearchName"
        label="搜索用名（可选）"
        :placeholder="SEARCH_NAME_PLACEHOLDER"
        :hint="SEARCH_NAME_HINT"
      />
      <template v-if="isVideoMode">
        <button
          type="button"
          class="sub-expander"
          :aria-expanded="showManualActorSource"
          @click="showManualActorSource = !showManualActorSource"
        >
          <span>
            <strong>手动指定来源</strong>
            <small>同名演员或自动识别不准时使用</small>
          </span>
          <i class="f-glyph" aria-hidden="true">{{ showManualActorSource ? '' : '' }}</i>
        </button>
        <div v-if="showManualActorSource" class="sub-expander__panel">
          <FTextBox v-model="manualActorPlatform" label="平台" placeholder="输入平台标识" />
          <FTextBox
            v-model="manualActorSource"
            label="链接或 ID"
            placeholder="输入平台演员页链接或演员 ID"
            hint="留空则按演员名自动订阅；填写后优先用这个 ID 查作品。"
          />
        </div>
      </template>
    </FDialog>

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
  </div>
</template>

<script setup>
// 桌面版订阅列表（作者 / 演员）。数据和操作在 useSubscriptionList，和手机版共用。
import { computed, ref, watch } from 'vue'
import { useSubscriptionList } from '@/composables/useSubscriptionList'
import { SEARCH_NAME_HINT, SEARCH_NAME_PLACEHOLDER } from '@/composables/useAuthorSearchName'
import FButton from '@/desktop/ui/FButton.vue'
import FDialog from '@/desktop/ui/FDialog.vue'
import FEmpty from '@/desktop/ui/FEmpty.vue'
import FSpinner from '@/desktop/ui/FSpinner.vue'
import FTextBox from '@/desktop/ui/FTextBox.vue'
import { confirmDialog, showMenu, toast, vTip } from '@/desktop/ui/overlays'

defineOptions({ name: 'SubscriptionListDesktop' })

const filter = ref('all')

const {
  isVideoMode,
  loading,
  items,
  filteredItems,
  searchKeyword,
  checkingUpdates,
  unsubscribingIds,
  addDialogTitle,
  newSubscriptionName,
  newSearchName,
  showManualActorSource,
  manualActorPlatform,
  manualActorSource,
  getCoverUrl,
  getStatusText,
  getLatestMeta,
  needsSearchName,
  searchNameOpen,
  searchNameLabel,
  searchNameInput,
  searchNameSaving,
  openSearchName,
  saveSearchName,
  getInitials,
  getPlaceholderStyle,
  formatCheckTime,
  checkAllUpdates,
  resetAddForm,
  goToDetail,
  latestPresenceList,
  latestPresenceLabel,
  openLatestPresence,
  addSubscription,
  unsubscribe
} = useSubscriptionList({
  notify: toast,
  confirm: (title, message) => confirmDialog(title, message, { primaryText: '取消订阅', closeText: '保留', danger: true }),
  onModeChange: () => { filter.value = 'all' }
})

const hasNew = (item) => Number(item?.new_work_count || 0) > 0
const updatedCount = computed(() => items.value.filter(hasNew).length)

const filterOptions = computed(() => [
  { value: 'all', label: '全部', count: null },
  { value: 'new', label: '有新作品', count: updatedCount.value }
])

// 有新作品的排前面，其余保持原顺序
const shownItems = computed(() => {
  const list = filter.value === 'new' ? filteredItems.value.filter(hasNew) : filteredItems.value
  return [...list].sort((a, b) => Number(hasNew(b)) - Number(hasNew(a)))
})

watch(updatedCount, (count) => {
  if (!count && filter.value === 'new') filter.value = 'all'
})

// ---------- 添加
const showAddDialog = ref(false)
const adding = ref(false)

function openAddDialog() {
  resetAddForm()
  showAddDialog.value = true
}

async function submitAdd() {
  if (adding.value) return
  adding.value = true
  try {
    if (await addSubscription()) showAddDialog.value = false
  } finally {
    adding.value = false
  }
}

// ---------- 菜单
function openMenu(target, item) {
  const presences = latestPresenceList(item)
  showMenu(target, [
    { label: '打开', glyph: '', onClick: () => goToDetail(item) },
    ...presences.map((presence) => ({
      label: `打开最新作品（${latestPresenceLabel(presence)}）`,
      glyph: '',
      onClick: () => openLatestPresence(presence)
    })),
    ...(isVideoMode.value ? [] : [{ label: '搜索用名…', glyph: '\uE721', onClick: () => openSearchName(item) }]),
    { divider: true },
    { label: '取消订阅', glyph: '', danger: true, onClick: () => unsubscribe(item) }
  ])
}
</script>

<style scoped>
.sub-page { padding-bottom: 40px; }

.sub-head {
  display: flex;
  align-items: flex-end;
  gap: 24px;
  margin-bottom: 16px;
}
.sub-head__text { flex: 1; min-width: 0; }
.sub-head__title {
  margin: 0;
  color: var(--f-text-1);
  font: 600 28px/36px var(--f-font-display);
}
.sub-head__sub {
  margin: 2px 0 0;
  color: var(--f-text-2);
  font: 400 13px/18px var(--f-font);
}
.sub-head__actions {
  display: flex;
  align-items: center;
  gap: 8px;
}
.sub-search { width: 240px; }

.sub-filter {
  display: flex;
  gap: 4px;
  margin-bottom: 16px;
}
.sub-filter__item {
  display: inline-flex;
  align-items: center;
  gap: 6px;
  height: 32px;
  padding: 0 12px;
  border: 1px solid transparent;
  border-radius: 16px;
  background: transparent;
  color: var(--f-text-2);
  font: 400 14px/20px var(--f-font);
  cursor: pointer;
}
.sub-filter__item:hover { background: var(--f-subtle-hover); color: var(--f-text-1); }
.sub-filter__item.is-active {
  border-color: var(--f-control-stroke);
  background: var(--f-control);
  color: var(--f-text-1);
  font-weight: 600;
}
.sub-filter__count {
  min-width: 20px;
  padding: 0 6px;
  border-radius: 10px;
  background: var(--f-accent);
  color: var(--f-accent-text);
  font: 600 11px/18px var(--f-font-small);
  text-align: center;
}

.sub-loading {
  display: grid;
  place-items: center;
  padding: 96px 0;
}

.sub-grid {
  display: grid;
  grid-template-columns: repeat(auto-fill, minmax(184px, 1fr));
  gap: 20px 16px;
}
.is-video .sub-grid { grid-template-columns: repeat(auto-fill, minmax(260px, 1fr)); }

.sub-card {
  display: flex;
  flex-direction: column;
  min-width: 0;
  border-radius: var(--f-radius-overlay);
  outline: none;
  cursor: pointer;
}
.sub-card:focus-visible { box-shadow: 0 0 0 2px var(--f-text-1); }
.sub-card__cover {
  position: relative;
  aspect-ratio: 3 / 4;
  overflow: hidden;
  border-radius: var(--f-radius-overlay);
  background: var(--f-subtle-hover);
  box-shadow: 0 0 0 1px var(--f-card-stroke);
  transition: box-shadow var(--f-fast) var(--f-ease), transform var(--f-normal) var(--f-ease);
}
.is-video .sub-card__cover { aspect-ratio: 16 / 10; }
.sub-card:hover .sub-card__cover {
  box-shadow: 0 0 0 1px var(--f-card-stroke), var(--f-shadow-flyout);
  transform: translateY(-2px);
}
.sub-card__cover img {
  width: 100%;
  height: 100%;
  object-fit: cover;
}
.sub-card__placeholder {
  display: grid;
  place-items: center;
  width: 100%;
  height: 100%;
  color: rgb(255 255 255 / 0.92);
  font: 600 32px/1 var(--f-font-display);
}
.sub-card__badge {
  position: absolute;
  left: 8px;
  top: 8px;
  padding: 2px 8px 3px;
  border-radius: 10px;
  background: var(--f-accent);
  color: var(--f-accent-text);
  font: 600 12px/16px var(--f-font-small);
  box-shadow: var(--f-shadow-tip);
}
.sub-card__tools {
  position: absolute;
  top: 8px;
  right: 8px;
  display: flex;
  gap: 4px;
  opacity: 0;
  transition: opacity var(--f-fast) var(--f-ease);
}
.sub-card:hover .sub-card__tools,
.sub-card:focus-within .sub-card__tools { opacity: 1; }
.sub-card__tool {
  display: grid;
  place-items: center;
  width: 30px;
  height: 30px;
  border: 0;
  border-radius: var(--f-radius-control);
  background: rgb(0 0 0 / 0.55);
  color: #fff;
  font-size: 12px;
  cursor: pointer;
  backdrop-filter: blur(8px);
}
.sub-card__tool:hover { background: rgb(0 0 0 / 0.75); }
.sub-card__tool:disabled { opacity: 0.5; }

.sub-card__body { padding: 10px 2px 0; min-width: 0; }
.sub-card__name {
  margin: 0;
  overflow: hidden;
  color: var(--f-text-1);
  font: 600 14px/20px var(--f-font);
  white-space: nowrap;
  text-overflow: ellipsis;
}
.sub-card__latest {
  margin: 2px 0 0;
  overflow: hidden;
  color: var(--f-text-2);
  font: 400 13px/18px var(--f-font);
  white-space: nowrap;
  text-overflow: ellipsis;
}
.sub-card__fix {
  max-width: 100%;
  margin: 2px 0 0;
  padding: 0;
  overflow: hidden;
  border: 0;
  background: transparent;
  color: var(--f-accent);
  font: 400 13px/18px var(--f-font);
  text-align: left;
  white-space: nowrap;
  text-overflow: ellipsis;
  cursor: pointer;
}
.sub-card__fix:hover { text-decoration: underline; }
.sub-card__meta {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  gap: 4px 6px;
  margin-top: 4px;
  color: var(--f-text-3);
  font: 400 12px/16px var(--f-font-small);
}
.sub-card__work {
  margin: 2px 0 0;
  overflow: hidden;
  color: var(--f-text-3);
  font: 400 12px/16px var(--f-font-small);
  white-space: nowrap;
  text-overflow: ellipsis;
}
.sub-card__presence {
  padding: 0 6px 1px;
  border: 1px solid var(--f-control-stroke);
  border-radius: var(--f-radius-control);
  background: var(--f-control);
  color: var(--f-text-1);
  font: inherit;
  cursor: pointer;
}
.sub-card__presence:hover { background: var(--f-control-hover); }
.sub-card__presence.is-local { color: var(--f-success); }

.sub-expander {
  display: flex;
  align-items: center;
  justify-content: space-between;
  width: 100%;
  margin-top: 16px;
  padding: 10px 12px;
  border: 1px solid var(--f-card-stroke);
  border-radius: var(--f-radius-control);
  background: var(--f-card);
  color: var(--f-text-1);
  text-align: left;
  cursor: pointer;
}
.sub-expander:hover { background: var(--f-control-hover); }
.sub-expander span { display: flex; flex-direction: column; }
.sub-expander strong { font: 400 14px/20px var(--f-font); }
.sub-expander small { color: var(--f-text-2); font: 400 12px/16px var(--f-font-small); }
.sub-expander .f-glyph { font-size: 12px; }
.sub-expander__panel {
  display: flex;
  flex-direction: column;
  gap: 12px;
  padding: 12px;
  border: 1px solid var(--f-card-stroke);
  border-top: 0;
  border-radius: 0 0 var(--f-radius-control) var(--f-radius-control);
}
</style>
