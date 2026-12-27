<template>
  <!-- iOS App 的视频本地库是原生的，这里不用画 -->
  <div v-if="nativeVideo" class="library-native" />
  <MediaBrowsePage
    v-else
    class="library-page"
    :browse="browse"
    label="本地库"
    @pull="handlePullRefresh"
    @play="onItemPlay"
    @direct-read="onDirectRead"
  >
    <template #banner>
      <div v-if="desktopUi && missingCount > 0 && !missingDismissed" class="f-infobar is-warning missing-infobar" role="status">
        <i class="f-glyph" aria-hidden="true">&#xE7BA;</i>
        <span>有 {{ missingCount }} 个{{ isVideoMode ? '视频' : '漫画' }}的本地文件已被移动或删除</span>
        <FButton compact @click="showMissingDialog = true">查看并清理</FButton>
        <FButton v-tip="'暂时忽略'" variant="subtle" compact glyph="&#xE711;" aria-label="暂时忽略" @click="dismissMissingBanner" />
      </div>
      <div v-else-if="missingCount > 0 && !missingDismissed" class="missing-banner" role="status">
        <UiIcon name="warning-o" class="missing-banner-icon" />
        <span class="missing-banner-copy">
          有 {{ missingCount }} 个{{ isVideoMode ? '视频' : '漫画' }}的本地文件已被移动或删除
        </span>
        <UiButton size="small" plain type="danger" @click="showMissingDialog = true">查看并清理</UiButton>
        <button type="button" class="missing-banner-dismiss" aria-label="暂时忽略" title="暂时忽略" @click="dismissMissingBanner">
          <UiIcon name="cross" />
        </button>
      </div>
    </template>

    <template #manage-before>
      <FButton v-if="desktopUi" glyph="&#xE9F5;" :disabled="selectedIds.length === 0" @click="openBatchTaskMenu($event.currentTarget)">批量处理</FButton>
      <UiButton v-else size="small" type="primary" plain :disabled="selectedIds.length === 0" @click="openBatchTaskSheet">
        批量处理
      </UiButton>
    </template>

    <UiActionSheet
      v-if="!desktopUi"
      v-model:show="showBatchTaskSheet"
      title="批量处理"
      :actions="batchTaskActions"
      close-on-click-action
      @select="handleBatchTaskAction"
    />

    <MissingFilesDialog
      v-model:show="showMissingDialog"
      :content-type="isVideoMode ? 'video' : 'comic'"
    />
  </MediaBrowsePage>
</template>

<script setup>
import { UiActionSheet, UiButton, UiIcon } from '@/components/ui'
import { ref, computed, watch, onActivated, onBeforeUnmount } from 'vue'
import { useRouter, useRoute } from 'vue-router'
import { confirmAction, notify } from '@/composables/uiFeedback'
// 提示和确认按界面选：桌面版 Fluent，手机版 Vant（调用方式和 Vant 一样）
const showToast = (message) => notify(message, /失败|至少|没有|不能|无法/.test(String(message)) ? 'error' : 'info')
const showConfirmDialog = (options) => confirmAction(options).then((ok) => { if (!ok) throw new Error('cancel') })
import { useModeStore, useComicStore, useVideoStore, useImportTaskStore, useRuntimeStore } from '@/stores'
import { localLibraryApi, MISSING_CLEANED_EVENT } from '@/api/localLibrary'
import { videoApi } from '@/api/video'
import MediaBrowsePage from '@/components/library/MediaBrowsePage.vue'
import FButton from '@/desktop/ui/FButton.vue'
import { showMenu, vTip } from '@/desktop/ui/overlays'
import { desktopUi } from '@/desktop/desktopUi'
import MissingFilesDialog from '@/components/library/MissingFilesDialog.vue'
import { useMediaBrowse } from '@/composables/useMediaBrowse'
import { buildBatchTaskActions } from '@/utils'
import { nativeComics, nativeUi } from '@/runtime/iosNative'

const router = useRouter()
const route = useRoute()
const modeStore = useModeStore()
const comicStore = useComicStore()
const videoStore = useVideoStore()
const importTaskStore = useImportTaskStore()
const runtimeStore = useRuntimeStore()

const browse = useMediaBrowse({
  scope: 'library',
  source: 'local',
  enhancedFilters: true,
  videoKinds: true,
  getStore: (isVideo) => (isVideo ? videoStore : comicStore),
  getItems: (isVideo) => (isVideo ? videoStore.videoList : comicStore.comicList),
  fetchList: (isVideo, force, params) => (
    isVideo ? videoStore.fetchList(params) : comicStore.fetchComics(force, params)
  ),
  detailRoutes: { comic: 'ComicDetail', video: 'VideoDetail' },
  texts: {
    searchPlaceholder: (isVideo) => (isVideo ? '实时搜索视频…' : '实时搜索漫画…'),
    emptyTitle: (isVideo) => (isVideo ? '暂无视频' : '暂无漫画'),
    emptyHint: '快去导入一些内容吧'
  },
  onReady: () => void refreshMissingCount()
})
const {
  isVideoMode,
  selectedIds,
  selectedItemMap,
  selectionScopeItems,
  displayItems,
  isManageMode,
  clearSelection,
  exitManageMode,
  loadData,
  initializePage,
  pullRefreshing
} = browse
// iOS App 里本地库是原生的，网页这页留空
const nativeVideo = computed(() => route.query.web !== '1' && ((nativeUi && isVideoMode.value) || (nativeComics && !isVideoMode.value)))

const showBatchTaskSheet = ref(false)
const showMissingDialog = ref(false)
const missingCount = ref(0)
const missingDismissed = ref(false)

const selectedItems = computed(() => {
  const selectedIdSet = new Set(selectedIds.value)
  const byId = {}
  const rememberItem = (item) => {
    const id = String(item?.id || '').trim()
    if (id && selectedIdSet.has(id) && !byId[id]) {
      byId[id] = item
    }
  }
  selectionScopeItems.value.forEach(rememberItem)
  Object.values(selectedItemMap.value).forEach(rememberItem)
  displayItems.value.forEach(rememberItem)
  return selectedIds.value.map((id) => byId[id]).filter(Boolean)
})

const batchTaskActions = computed(() => {
  return buildBatchTaskActions({
    contentType: isVideoMode.value ? 'video' : 'comic',
    selectedItems: selectedItems.value,
    thirdPartyEnabled: runtimeStore.thirdPartyEnabled,
    supportsVideoThumbnailBatch: runtimeStore.supportsLocalVideoThumbnailBatch,
  }).map((action) => ({
    ...action,
    subname: action.reason || '',
  }))
})

function onItemPlay(item) {
  if (isManageMode.value) return
  router.push({ name: 'VideoDetail', params: { id: item.id }, query: { ...route.query, autoplay: '1' } })
}

function onDirectRead(item) {
  if (isManageMode.value) return
  router.push({ name: 'ComicDetail', params: { id: item.id }, query: { autoread: '1' } })
}

// 桌面版：批量处理直接弹菜单，做不了的项灰着并写明原因
async function openBatchTaskMenu(target) {
  if (selectedIds.value.length === 0) return
  await runtimeStore.fetchRuntime(true)
  const actions = batchTaskActions.value
  if (!actions.length) {
    showToast('选中的内容没有可用的批量处理')
    return
  }
  showMenu(target, actions.map((action) => ({
    label: action.disabled && action.reason ? `${action.name}（${action.reason}）` : action.name,
    disabled: Boolean(action.disabled),
    onClick: () => handleBatchTaskAction(action)
  })))
}

async function openBatchTaskSheet() {
  if (selectedIds.value.length === 0) {
    return
  }
  await runtimeStore.fetchRuntime(true)
  showBatchTaskSheet.value = true
}

async function handleBatchTaskAction(action) {
  if (!action || action.disabled) {
    if (action?.reason) {
      showToast(action.reason)
    }
    return
  }

  const eligibleIds = Array.isArray(action.eligibleIds) ? action.eligibleIds : []
  if (eligibleIds.length === 0) {
    showToast('当前没有可执行的内容')
    return
  }
  if (action.taskType === 'video_merge_parts') {
    await mergeSelectedVideosAsParts(eligibleIds)
    return
  }

  if (action.taskType === 'video_kind') {
    await changeSelectedKind(action)
    return
  }

  try {
    await showConfirmDialog({
      title: action.name,
      message: `确定对 ${eligibleIds.length} 项内容执行「${action.name}」吗？`
    })
  } catch {
    return
  }

  const created = await importTaskStore.createContentTask({
    taskType: action.taskType,
    itemIds: eligibleIds
  })
  if (created) {
    showBatchTaskSheet.value = false
    exitManageMode()
  }
}

async function changeSelectedKind({ name, kind, eligibleIds }) {
  try {
    await showConfirmDialog({
      title: name,
      message: kind === 'general'
        ? `把 ${eligibleIds.length} 个视频改为普通视频？以后不再按番号联网，按文件夹浏览。标题、封面和标签不变。`
        : `把 ${eligibleIds.length} 个视频改为影片？能识别出番号的会按番号补全信息。`
    })
  } catch {
    return
  }
  try {
    const response = await videoApi.setKind(eligibleIds, kind)
    showToast(response?.msg || '已修改')
    exitManageMode()
    await loadData(true)
  } catch (error) {
    showToast(error?.message || '修改失败')
  }
}

// ---------- 本地文件失效提醒

const MISSING_DISMISS_KEY = 'ultimate.library.missingDismissed'

function missingDismissKey() {
  return `${MISSING_DISMISS_KEY}:${isVideoMode.value ? 'video' : 'comic'}`
}

async function refreshMissingCount({ refresh = false } = {}) {
  const contentType = isVideoMode.value ? 'video' : 'comic'
  try {
    const response = await localLibraryApi.listMissing(contentType, { refresh })
    if ((isVideoMode.value ? 'video' : 'comic') !== contentType) return
    missingCount.value = Number(response?.data?.count || 0)
    // 只在数量没变时保持「暂时忽略」；有新的失效项时重新提醒
    missingDismissed.value = sessionStorage.getItem(missingDismissKey()) === String(missingCount.value)
  } catch (error) {
    console.warn('检查本地失效文件失败:', error)
  }
}

function dismissMissingBanner() {
  missingDismissed.value = true
  sessionStorage.setItem(missingDismissKey(), String(missingCount.value))
}

// 在这页的弹窗或自动弹出的窗口里清理过
async function onMissingCleaned({ detail }) {
  if (detail?.contentType !== (isVideoMode.value ? 'video' : 'comic')) return
  // 替换文件去掉重复条目时也会广播，那时没有 remaining
  if (detail.result?.remaining != null) missingCount.value = Number(detail.result.remaining) || 0
  clearSelection()
  await loadData(true)
}
window.addEventListener(MISSING_CLEANED_EVENT, onMissingCleaned)
onBeforeUnmount(() => window.removeEventListener(MISSING_CLEANED_EVENT, onMissingCleaned))

// 页面是缓存着的，再次进来要重新数（首次由 onReady 数）
let activatedOnce = false
onActivated(() => {
  if (activatedOnce) void refreshMissingCount()
  activatedOnce = true
})

// ---------- 合并分P

async function mergeSelectedVideosAsParts(ids) {
  const byId = Object.fromEntries(selectedItems.value.map(item => [item.id, item]))
  const ordered = ids.filter(id => byId[id])
  if (ordered.length < 2) {
    showToast('至少选择两个本地视频')
    return
  }
  const [target, ...rest] = ordered
  const titleOf = id => byId[id]?.title || id
  try {
    await showConfirmDialog({
      title: '合并为分P',
      message: `以「${titleOf(target)}」为主视频，按选择顺序把另外 ${rest.length} 个视频追加为它的分P：\n\n${ordered.map((id, index) => `P${index + 1}  ${titleOf(id)}`).join('\n')}\n\n被并入的视频条目会合并到主视频里（标签、清单一并带上），文件本身不会移动或删除。`,
      messageAlign: 'left',
      confirmButtonText: '合并'
    })
  } catch {
    return
  }
  try {
    const response = await videoApi.mergeLocalEpisodes(target, rest)
    showToast(response?.msg || '合并完成')
    showBatchTaskSheet.value = false
    exitManageMode()
    await loadData(true)
  } catch (error) {
    showToast(error?.message || '合并失败')
  }
}

async function handlePullRefresh() {
  try {
    await initializePage(true)
  } finally {
    pullRefreshing.value = false
  }
}

watch(() => modeStore.currentMode, () => {
  missingCount.value = 0
  void refreshMissingCount()
})
</script>

<style scoped>
.missing-banner {
  display: flex;
  align-items: center;
  gap: 10px;
  margin: 0 10px 12px;
  padding: 10px 12px 10px 14px;
  border: 1px solid rgba(229, 72, 77, 0.22);
  border-radius: var(--radius-lg);
  background: rgba(229, 72, 77, 0.06);
  color: var(--text-primary);
  font-size: 13px;
}

.missing-banner-icon {
  flex-shrink: 0;
  font-size: 18px;
  color: var(--danger-500);
}

.missing-banner-copy {
  flex: 1;
  min-width: 0;
}

.missing-banner-dismiss {
  appearance: none;
  flex-shrink: 0;
  width: 28px;
  height: 28px;
  border: none;
  border-radius: var(--radius-sm);
  background: transparent;
  color: var(--text-tertiary);
  cursor: pointer;
  display: inline-flex;
  align-items: center;
  justify-content: center;
}

.missing-banner-dismiss:hover {
  background: var(--surface-hover);
  color: var(--text-primary);
}
</style>
