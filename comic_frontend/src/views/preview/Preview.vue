<template>
  <MediaBrowsePage
    class="preview-page"
    :browse="browse"
    label="预览库"
    :pull-text="pullRefreshText"
    @pull="handlePullRefresh"
    @play="onItemClick"
    @direct-read="onItemClick"
  >
    <template v-if="desktopUi" #toolbar-end>
      <ToolbarIconButton
        label="同步网盘"
        tip-align="end"
        tip="同步网盘：从已配置的网盘插件拉取新增和变化的内容"
        :class="{ 'is-spinning': syncing }"
        @click="desktopSync"
      >
        <svg viewBox="0 0 20 20" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">
          <path d="M5.5 15.5h-.3a3.4 3.4 0 0 1-.4-6.8 5 5 0 0 1 9.6-1 3.9 3.9 0 0 1 .8 7.7" />
          <path d="m8 12.4 2-2 2 2M10 10.4v6" />
        </svg>
      </ToolbarIconButton>
    </template>
    <template #manage-after>
      <FButton v-if="desktopUi" glyph="&#xE896;" :disabled="selectedIds.length === 0" @click="batchImportToLocal">导入本地库</FButton>
      <UiButton v-else size="small" type="primary" :disabled="selectedIds.length === 0" @click="batchImportToLocal">
        导入本地库
      </UiButton>
    </template>
  </MediaBrowsePage>
</template>

<script setup>
import { UiButton } from '@/components/ui'
import { ref } from 'vue'
import { notify } from '@/composables/uiFeedback'
import FButton from '@/desktop/ui/FButton.vue'
// 提示和确认按界面选：桌面版 Fluent，手机版 Vant（调用方式和 Vant 一样）
const showToast = (message) => notify(message, /失败|至少|没有|不能|无法/.test(String(message)) ? 'error' : 'info')
import { useRecommendationStore, useVideoRecommendationStore, useImportTaskStore } from '@/stores'
import { librarySyncApi } from '@/api'
import MediaBrowsePage from '@/components/library/MediaBrowsePage.vue'
import ToolbarIconButton from '@/components/common/ToolbarIconButton.vue'
import { desktopUi } from '@/desktop/desktopUi'
import { toast } from '@/desktop/ui/overlays'
import { useMediaBrowse } from '@/composables/useMediaBrowse'

const comicRecStore = useRecommendationStore()
const videoRecStore = useVideoRecommendationStore()
const importTaskStore = useImportTaskStore()

const storeOf = (isVideo) => (isVideo ? videoRecStore : comicRecStore)

const browse = useMediaBrowse({
  scope: 'preview',
  source: 'preview',
  enhancedFilters: false,
  getStore: storeOf,
  getItems: (isVideo) => storeOf(isVideo).recommendationList,
  fetchList: (isVideo, force, params) => storeOf(isVideo).fetchRecommendations(force, params),
  detailRoutes: { comic: 'RecommendationDetail', video: 'VideoRecommendationDetail' },
  texts: {
    searchPlaceholder: (isVideo) => (isVideo ? '实时搜索预览库视频…' : '实时搜索预览库漫画…'),
    emptyTitle: (isVideo) => (isVideo ? '预览库还没有视频' : '预览库还没有漫画'),
    emptyHint: '导入到预览库的内容会出现在这里'
  },
  // 首次进页面：过了冷却期就在后台补一次，不阻塞渲染
  onReady: () => maybeAutoLibrarySync()
})
const { isVideoMode, selectedIds, exitManageMode, loadData, onItemClick, pullRefreshing } = browse

async function batchImportToLocal() {
  if (selectedIds.value.length === 0) return

  let res
  if (isVideoMode.value) {
    res = await videoRecStore.migrateToLocal(selectedIds.value)
  } else {
    res = await comicRecStore.migrateToLocal(selectedIds.value)
  }

  if (!res || res.code !== 200) {
    showToast(res?.msg || '导入本地库失败')
    return
  }

  const taskId = String(res?.data?.task_id || '').trim()
  if (!taskId) {
    showToast('导入任务创建失败')
    return
  }

  await importTaskStore.fetchTasks()
  importTaskStore.startPolling()
  showToast('任务已创建，请到「任务中心」查看进度')

  exitManageMode()
}

// ---------- 引用式入库：带冷却的懒同步 ----------
//
// 进页面时最多每 6 小时自动补一次；下拉刷新则强制同步一次。
// 不做成「进入就同步」，是因为扫描要逐层走网盘：慢，而且费账号请求配额。
const LIBRARY_SYNC_COOLDOWN_MS = 6 * 60 * 60 * 1000

const LIBRARY_SYNC_STORAGE_KEY = 'ultimate.preview.librarySyncAt'

const pullRefreshText = ref('')

let librarySyncRunning = false

function readLastLibrarySyncAt() {
  try {
    const value = Number(window.localStorage.getItem(LIBRARY_SYNC_STORAGE_KEY))
    return Number.isFinite(value) && value > 0 ? value : 0
  } catch (_) {
    return 0
  }
}

function writeLastLibrarySyncAt(timestamp) {
  try {
    window.localStorage.setItem(LIBRARY_SYNC_STORAGE_KEY, String(timestamp))
  } catch (_) {
    // 存不下就算了，最多下次多扫一遍
  }
}

async function runLibrarySyncAll(options = {}) {
  const requestOptions = options.silent ? { silentToast: true } : {}
  if (librarySyncRunning) {
    return { busy: true, applied: 0, changed: 0 }
  }
  librarySyncRunning = true
  try {
    const res = await librarySyncApi.listPlugins(requestOptions)
    const plugins = Array.isArray(res?.data?.plugins) ? res.data.plugins : []
    let applied = 0
    let changed = 0
    for (const plugin of plugins) {
      const pluginId = String(plugin?.plugin_id || '').trim()
      if (!pluginId) continue
      try {
        const appliedRes = await librarySyncApi.apply(pluginId, requestOptions)
        const stats = appliedRes?.data?.stats || {}
        changed += Number(stats.added || 0) + Number(stats.updated || 0)
        applied += 1
      } catch (err) {
        // 单个插件失败不该拖累其它插件（比如还没配桥地址的）
        console.warn('[preview][library-sync]', pluginId, err?.message || err)
      }
    }
    if (applied > 0) {
      writeLastLibrarySyncAt(Date.now())
    }
    return { busy: false, applied, changed }
  } finally {
    librarySyncRunning = false
  }
}

async function maybeAutoLibrarySync() {
  if (librarySyncRunning) return
  const lastAt = readLastLibrarySyncAt()
  if (lastAt > 0 && Date.now() - lastAt < LIBRARY_SYNC_COOLDOWN_MS) return
  try {
    // 后台自动同步：失败不弹提示（手动下拉刷新时才提示），并且无论成败都进入冷却，避免每次进页面都重试
    const result = await runLibrarySyncAll({ silent: true })
    if (!result.busy) writeLastLibrarySyncAt(Date.now())
    if (result.changed > 0) {
      await loadData(true)
    }
  } catch (err) {
    writeLastLibrarySyncAt(Date.now())
    console.warn('[preview][library-sync] auto sync failed', err?.message || err)
  }
}

// 桌面版没有下拉手势，工具栏上放一个「同步网盘」按钮做同样的事
const syncing = ref(false)

async function desktopSync() {
  if (syncing.value) return
  syncing.value = true
  try {
    const result = await runLibrarySyncAll()
    if (result.busy) {
      toast('正在同步，请稍候')
      return
    }
    await loadData(true)
    if (result.changed > 0) toast(`已同步 ${result.changed} 条更新`, 'success')
    else if (result.applied > 0) toast('已同步，没有变化', 'success')
    else toast('没有可同步的网盘插件', 'warning')
  } catch (err) {
    console.warn('[preview][library-sync] desktop sync failed', err?.message || err)
    toast('同步失败，请稍后再试', 'error')
  } finally {
    syncing.value = false
  }
}

async function handlePullRefresh() {
  pullRefreshing.value = true
  pullRefreshText.value = ''
  try {
    const result = await runLibrarySyncAll()
    await loadData(true)
    if (result.changed > 0) {
      pullRefreshText.value = `已同步 ${result.changed} 条更新`
    } else if (result.applied > 0) {
      pullRefreshText.value = '已同步，没有变化'
    } else {
      pullRefreshText.value = '没有可同步的插件'
      showToast('没有可同步的插件')
    }
  } catch (err) {
    console.warn('[preview][library-sync] pull sync failed', err?.message || err)
    pullRefreshText.value = '同步失败'
    showToast('同步失败，请稍后再试')
  } finally {
    pullRefreshing.value = false
  }
}
</script>

<style>
/* 同步中：云图标上的箭头一闪一闪 */
.preview-page .is-spinning svg path:last-child {
  animation: preview-sync-pulse 900ms ease-in-out infinite;
}
@keyframes preview-sync-pulse {
  50% { opacity: 0.25; transform: translateY(-1.5px); }
}
</style>
