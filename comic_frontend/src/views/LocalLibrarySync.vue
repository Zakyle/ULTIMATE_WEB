<template>
  <div class="local-sync-page" :class="{ 'desktop-page-shell': !embedded, embedded }">
    <UiNavBar v-if="!embedded" title="本地文件夹同步" left-text="返回" left-arrow @click-left="$router.back()">
      <template #right>
        <UiButton
          size="small"
          type="primary"
          :loading="syncingAll"
          :disabled="!enabledFolderCount || Boolean(syncingId)"
          @click="syncAll"
        >
          全部同步
        </UiButton>
      </template>
    </UiNavBar>

    <main class="sync-shell">
      <section class="sync-card settings-card">
        <div class="settings-copy">
          <h2>自动导入</h2>
          <p>
            把常放漫画 / 视频的文件夹加进来，新放进去的内容会按间隔自动导入本地库。
            导入方式为引用：文件保留在原位置，库内只记录路径；已导入过的会自动跳过，
            视频新增的分P会追加到原视频。
          </p>
        </div>
        <div class="settings-controls">
          <label class="settings-row">
            <span>定时自动同步</span>
            <UiSwitch :model-value="overview.auto_sync" size="20px" @update:model-value="setAutoSync" />
          </label>
          <label class="settings-row">
            <span>同步间隔</span>
            <select
              class="settings-select"
              :value="overview.interval_minutes"
              :disabled="!overview.auto_sync"
              @change="setSyncInterval(Number($event.target.value))"
            >
              <option v-for="option in INTERVAL_OPTIONS" :key="option.value" :value="option.value">
                {{ option.label }}
              </option>
            </select>
          </label>
          <UiButton
            v-if="embedded"
            size="small"
            type="primary"
            plain
            :loading="syncingAll"
            :disabled="!enabledFolderCount || Boolean(syncingId)"
            @click="syncAll"
          >
            立即全部同步
          </UiButton>
          <span class="settings-hint">
            {{ overview.last_auto_sync_at ? `上次全部同步：${formatTime(overview.last_auto_sync_at)}` : '还没有执行过全部同步' }}
          </span>
        </div>
      </section>

      <section v-if="showVideoProcessing" class="sync-card process-card">
        <div class="process-main">
          <div>
            <h3>导入后自动补全视频</h3>
            <p>
              一次性导入或文件夹同步进来的视频会在后台逐个处理：能识别番号的先按番号补全标题、封面、演员等信息
              （远端结果的番号对不上、或像登录页 / 错误页的会被丢弃）；仍然没有封面的再用 ffmpeg 截图生成封面。
            </p>
          </div>
          <UiSwitch
            :model-value="overview.auto_process_videos !== false"
            size="20px"
            @update:model-value="setAutoProcess"
          />
        </div>
        <div class="process-footer">
          <span class="settings-hint">
            <template v-if="processing.running_id || processing.queued > 0">
              <UiLoading size="12" /> 正在处理，剩余 {{ processing.queued + (processing.running_id ? 1 : 0) }} 个
            </template>
            <template v-else-if="processing.done > 0">
              本次已处理 {{ processing.done }} 个：补全 {{ processing.enriched }}，生成封面 {{ processing.thumbnails }}
            </template>
            <template v-else>队列空闲</template>
          </span>
          <UiButton size="small" plain :loading="queueingExisting" @click="processExisting">
            处理现有视频
          </UiButton>
        </div>
      </section>

      <section v-for="section in visibleSections" :key="section.type" class="sync-card">
        <header class="section-header">
          <div>
            <h3>{{ section.title }}</h3>
            <p>{{ section.hint }}</p>
          </div>
          <UiButton size="small" plain :loading="checking === section.type" @click="openMissing(section.type)">
            检查失效文件
            <span v-if="missingCounts[section.type] > 0" class="missing-count">{{ missingCounts[section.type] }}</span>
          </UiButton>
        </header>

        <div class="add-row">
          <UiField
            v-model="drafts[section.type]"
            class="add-field"
            :placeholder="section.placeholder"
            clearable
            @keyup.enter="addFolder(section.type)"
          >
            <template #right-icon>
              <DirectoryPicker v-model="drafts[section.type]" />
            </template>
          </UiField>
          <select v-if="section.type === 'video'" v-model="draftKind" class="settings-select" aria-label="视频类型">
            <option value="">影片</option>
            <option value="general">普通视频</option>
          </select>
          <UiButton type="primary" size="small" :loading="adding === section.type" @click="addFolder(section.type)">
            添加文件夹
          </UiButton>
        </div>

        <div v-if="!foldersOf(section.type).length" class="empty-folders">
          还没有监视的{{ section.label }}文件夹
        </div>

        <ul v-else class="folder-list">
          <li v-for="folder in foldersOf(section.type)" :key="folder.id" class="folder-item" :class="{ disabled: !folder.enabled }">
            <div class="folder-main">
              <div class="folder-path" :title="folder.path">
                <UiIcon name="folder-o" />
                <span>{{ folder.path }}</span>
                <span v-if="!folder.exists" class="folder-badge danger">目录不可访问</span>
              </div>
              <div class="folder-status">
                <template v-if="syncingId === folder.id || overview.running_folder_id === folder.id">
                  <UiLoading size="12" /> 正在同步…
                </template>
                <template v-else-if="folder.last_sync_at">
                  <span :class="folder.last_status === 'error' ? 'status-error' : 'status-ok'">
                    {{ folder.last_status === 'error' ? '同步失败' : '已同步' }}
                  </span>
                  · {{ formatTime(folder.last_sync_at) }} · {{ folder.last_message }}
                </template>
                <template v-else>尚未同步</template>
              </div>
              <details v-if="folder.skipped_archive_count" class="skipped-archives">
                <summary>查看没有导入的 {{ folder.skipped_archive_count }} 个压缩包</summary>
                <ul>
                  <li v-for="item in folder.skipped_archives" :key="item.path">
                    <span class="skipped-reason">{{ item.reason }}</span>
                    <span class="skipped-path">{{ item.path }}</span>
                  </li>
                </ul>
                <p v-if="folder.skipped_archive_count > folder.skipped_archives.length">
                  只列出前 {{ folder.skipped_archives.length }} 个
                </p>
                <p v-if="folder.skipped_archives.some((item) => item.reason.includes('密码'))">
                  有密码的，先用解压软件解压到原来的位置，下次同步就会算进来。
                </p>
              </details>
            </div>

            <div class="folder-actions">
              <select
                v-if="section.type === 'video'"
                :key="`kind-${kindSelectKey}`"
                class="settings-select compact"
                :value="folder.video_kind || ''"
                title="视频类型"
                @change="changeFolderKind(folder, $event.target.value)"
              >
                <option value="">影片</option>
                <option value="general">普通视频</option>
              </select>
              <select
                v-if="section.type === 'video' && folder.video_kind !== 'general'"
                class="settings-select compact"
                :value="folder.grouping_mode || 'smart'"
                title="导入粒度"
                @change="updateFolder(folder, { groupingMode: $event.target.value })"
              >
                <option value="smart">智能识别分P</option>
                <option value="per_file">每个视频单独</option>
                <option value="leaf_dir">按目录合并</option>
              </select>
              <UiButton
                v-if="section.type === 'comic'"
                size="small"
                plain
                :title="folder.custom_layout ? '已手动调整过分组' : '手动改正作者 / 作品 / 标签的识别'"
                :disabled="!folder.exists"
                @click="openComicLayout(folder)"
              >
                {{ folder.custom_layout ? '调整分组 · 已手动' : '调整分组' }}
              </UiButton>
              <UiSwitch
                :model-value="folder.enabled"
                size="18px"
                title="参与自动同步"
                @update:model-value="updateFolder(folder, { enabled: $event })"
              />
              <UiButton
                size="small"
                plain
                type="primary"
                :loading="syncingId === folder.id"
                :disabled="(Boolean(syncingId) && syncingId !== folder.id) || syncingAll"
                @click="syncFolder(folder)"
              >
                立即同步
              </UiButton>
              <button type="button" class="icon-btn" title="移除监视（不会删除已导入的内容）" @click="removeFolder(folder)">
                <UiIcon name="delete-o" />
              </button>
            </div>
          </li>
        </ul>
      </section>
    </main>

    <MissingFilesDialog
      v-model:show="showMissing"
      :content-type="missingType"
      :show-sync-link="false"
      @cleaned="refreshMissingCounts"
    />
  </div>
</template>

<script setup>
import { UiButton, UiField, UiIcon, UiLoading, UiNavBar, UiSwitch } from '@/components/ui'
import { computed, onBeforeUnmount, onMounted, reactive, ref } from 'vue'
import { showConfirmDialog, showFailToast, showSuccessToast, showToast } from '@/composables/vantFeedback'
import DirectoryPicker from '@/components/common/DirectoryPicker.vue'
import MissingFilesDialog from '@/components/library/MissingFilesDialog.vue'
import { localLibraryApi } from '@/api/localLibrary'
import { onDesktopDrop } from '@/runtime/desktopShell'
import { useRouter } from 'vue-router'
import { useComicStore, useVideoStore } from '@/stores'

const props = defineProps({
  // 嵌入「导入」页的选项卡时不显示导航栏，只显示当前模式（漫画 / 视频）的文件夹
  embedded: { type: Boolean, default: false },
  contentType: { type: String, default: '' }
})

const SECTIONS = [
  {
    type: 'comic',
    label: '漫画',
    title: '漫画文件夹',
    hint: '自动识别作者 / 作品 / 章节层级；子文件夹（如「第1话」）会作为章节。',
    placeholder: '例如 D:\\Comics'
  },
  {
    type: 'video',
    label: '视频',
    title: '视频文件夹',
    hint: '影片：按番号联网补全，「xxx P1 / P2」「上 / 下」等文件合并为分P。普通视频：不联网，标题用文件名，按文件夹浏览。',
    placeholder: '例如 D:\\Videos'
  }
]

const INTERVAL_OPTIONS = [
  { value: 10, label: '每 10 分钟' },
  { value: 30, label: '每 30 分钟' },
  { value: 60, label: '每小时' },
  { value: 180, label: '每 3 小时' },
  { value: 720, label: '每 12 小时' },
  { value: 1440, label: '每天' }
]

const comicStore = useComicStore()
const videoStore = useVideoStore()

const overview = ref({
  auto_sync: true,
  interval_minutes: 30,
  last_auto_sync_at: '',
  running_folder_id: '',
  auto_process_videos: true,
  processing: {},
  folders: []
})
const drafts = reactive({ comic: '', video: '' })
const draftKind = ref('')

// 桌面端：把文件夹拖进窗口直接填进「添加文件夹」
if (props.contentType) {
  onBeforeUnmount(onDesktopDrop((paths) => {
    drafts[props.contentType] = paths[0]
    showSuccessToast('已填入拖入的路径，点「添加文件夹」开始同步')
  }))
}
const adding = ref('')
const kindSelectKey = ref(0)
const syncingId = ref('')
const syncingAll = ref(false)
const checking = ref('')
const missingCounts = reactive({ comic: 0, video: 0 })
const showMissing = ref(false)
const missingType = ref('comic')

const visibleSections = computed(() => (
  props.contentType ? SECTIONS.filter(section => section.type === props.contentType) : SECTIONS
))

const showVideoProcessing = computed(() => !props.contentType || props.contentType === 'video')
const processing = computed(() => ({ queued: 0, running_id: '', done: 0, enriched: 0, thumbnails: 0, ...(overview.value.processing || {}) }))
const queueingExisting = ref(false)
let processPollTimer = null

const enabledFolderCount = computed(() => overview.value.folders.filter(folder => folder.enabled).length)

function foldersOf(type) {
  return overview.value.folders.filter(folder => folder.content_type === type)
}

function formatTime(value) {
  if (!value) return ''
  const date = new Date(value)
  if (Number.isNaN(date.getTime())) return value
  const pad = number => String(number).padStart(2, '0')
  return `${date.getMonth() + 1}-${pad(date.getDate())} ${pad(date.getHours())}:${pad(date.getMinutes())}`
}

async function load() {
  try {
    const response = await localLibraryApi.getWatchOverview()
    overview.value = response.data
    scheduleProcessPoll()
  } catch (error) {
    showFailToast(error?.message || '读取失败')
  }
}

// 后台还有视频在处理时定时刷新进度，处理完刷新一次列表让新封面显示出来
function scheduleProcessPoll() {
  if (processPollTimer) return
  const busy = processing.value.running_id || processing.value.queued > 0
  if (!busy) return
  processPollTimer = setTimeout(async () => {
    processPollTimer = null
    const wasBusy = processing.value.running_id || processing.value.queued > 0
    await load()
    const stillBusy = processing.value.running_id || processing.value.queued > 0
    if (wasBusy && !stillBusy) void videoStore.fetchList?.()
  }, 3000)
}

async function setAutoProcess(value) {
  try {
    overview.value = (await localLibraryApi.updateWatchSettings({ autoProcessVideos: value })).data
  } catch (error) {
    showFailToast(error?.message || '保存失败')
  }
}

async function processExisting() {
  queueingExisting.value = true
  try {
    const result = (await localLibraryApi.processExistingVideos()).data || {}
    showToast(result.queued ? `已加入队列：${result.queued} 个视频` : '没有需要处理的视频')
    await load()
  } catch (error) {
    showFailToast(error?.message || '操作失败')
  } finally {
    queueingExisting.value = false
  }
}

async function refreshMissingCounts() {
  await Promise.all(SECTIONS.map(async ({ type }) => {
    try {
      const response = await localLibraryApi.listMissing(type)
      missingCounts[type] = Number(response?.data?.count || 0)
    } catch {
      // 忽略，按钮上不显示数量即可
    }
  }))
}

async function setAutoSync(value) {
  try {
    overview.value = (await localLibraryApi.updateWatchSettings({ autoSync: value })).data
  } catch (error) {
    showFailToast(error?.message || '保存失败')
  }
}

async function setSyncInterval(value) {
  try {
    overview.value = (await localLibraryApi.updateWatchSettings({ intervalMinutes: value })).data
    showToast('已保存')
  } catch (error) {
    showFailToast(error?.message || '保存失败')
  }
}

async function addFolder(type) {
  const path = String(drafts[type] || '').trim()
  if (!path) {
    showFailToast('请填写文件夹路径')
    return
  }
  adding.value = type
  try {
    const response = await localLibraryApi.addWatchFolder({ contentType: type, path, videoKind: type === 'video' ? draftKind.value : '' })
    drafts[type] = ''
    await load()
    showSuccessToast('已添加，开始首次同步')
    await syncFolder(response.data)
  } catch (error) {
    showFailToast(error?.message || '添加失败')
  } finally {
    adding.value = ''
  }
}

async function updateFolder(folder, patch) {
  try {
    await localLibraryApi.updateWatchFolder(folder.id, patch)
    await load()
  } catch (error) {
    showFailToast(error?.message || '保存失败')
  }
}

async function changeFolderKind(folder, kind) {
  try {
    await showConfirmDialog({
      title: kind ? '改为普通视频' : '改为影片',
      message: kind
        ? '这个文件夹里已经导入的视频也会改成普通视频：不再按番号联网，按文件夹浏览。标题、封面和标签不变。'
        : '这个文件夹里已经导入的视频也会改成影片，能识别出番号的会按番号联网补全。',
      confirmButtonText: '修改'
    })
  } catch {
    // 取消：重新生成下拉框，变回原来的值
    kindSelectKey.value += 1
    return
  }
  await updateFolder(folder, { videoKind: kind || 'movie' })
  await afterImport(new Set(['video']))
}

async function removeFolder(folder) {
  try {
    await showConfirmDialog({
      title: '移除监视文件夹',
      message: `不再自动同步「${folder.path}」？已经导入的内容会保留。`,
      confirmButtonText: '移除'
    })
  } catch {
    return
  }
  try {
    await localLibraryApi.removeWatchFolder(folder.id)
    await load()
  } catch (error) {
    showFailToast(error?.message || '移除失败')
  }
}

async function afterImport(types) {
  await refreshMissingCounts()
  if (types.has('comic')) void comicStore.fetchList?.()
  if (types.has('video')) void videoStore.fetchList?.()
}

const router = useRouter()

function openComicLayout(folder) {
  router.push({ name: 'ComicLocalImport', query: { watch_folder: folder.id } })
}

async function syncFolder(folder) {
  syncingId.value = folder.id
  try {
    const result = (await localLibraryApi.syncWatchFolder(folder.id)).data
    if (result.status === 'error') {
      showFailToast(result.message || '同步失败')
    } else {
      showSuccessToast(result.message || '同步完成')
    }
    await load()
    await afterImport(new Set([folder.content_type]))
  } catch (error) {
    showFailToast(error?.message || '同步失败')
  } finally {
    syncingId.value = ''
  }
}

async function syncAll() {
  syncingAll.value = true
  try {
    const result = (await localLibraryApi.syncAllWatchFolders()).data
    const message = result.imported ? `新增 ${result.imported} 项` : '没有新内容'
    if (result.failed) {
      showFailToast(`${message}，${result.failed} 个文件夹同步失败`)
    } else {
      showSuccessToast(message)
    }
    await load()
    await afterImport(new Set(['comic', 'video']))
  } catch (error) {
    showFailToast(error?.message || '同步失败')
  } finally {
    syncingAll.value = false
  }
}

async function openMissing(type) {
  missingType.value = type
  showMissing.value = true
}

onMounted(async () => {
  await load()
  await refreshMissingCounts()
})

onBeforeUnmount(() => {
  if (processPollTimer) clearTimeout(processPollTimer)
  processPollTimer = null
})
</script>

<style scoped>
.local-sync-page.embedded .sync-shell {
  padding: 16px 12px 0;
}

.sync-shell {
  display: grid;
  gap: 16px;
  padding: 16px;
  max-width: 980px;
  margin: 0 auto;
}

.sync-card {
  padding: 18px 20px;
  border: 1px solid var(--border-soft);
  border-radius: var(--radius-lg);
  background: var(--surface-1);
  box-shadow: var(--shadow-sm, none);
}

.process-main {
  display: flex;
  align-items: flex-start;
  justify-content: space-between;
  gap: 20px;
}

.process-main > .van-switch {
  flex-shrink: 0;
  margin-top: 2px;
}

.process-main h3 {
  margin: 0 0 4px;
  font-size: 16px;
  color: var(--text-strong);
}

.process-main p {
  margin: 0;
  font-size: 13px;
  line-height: 1.6;
  color: var(--text-secondary);
}

.process-footer {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 12px;
  margin-top: 12px;
}

.process-footer .settings-hint {
  display: inline-flex;
  align-items: center;
  gap: 6px;
}

.settings-card {
  display: flex;
  gap: 24px;
  justify-content: space-between;
  flex-wrap: wrap;
}

.settings-copy {
  flex: 1 1 340px;
}

.settings-copy h2 {
  margin: 0 0 6px;
  font-size: 18px;
  color: var(--text-strong);
}

.settings-copy p,
.section-header p {
  margin: 0;
  font-size: 13px;
  line-height: 1.6;
  color: var(--text-secondary);
}

.settings-controls {
  display: grid;
  gap: 10px;
  align-content: start;
  min-width: 240px;
}

.settings-row {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 16px;
  font-size: 14px;
  color: var(--text-primary);
}

.settings-select {
  height: 32px;
  padding: 0 8px;
  border: 1px solid var(--border-soft);
  border-radius: var(--radius-sm);
  background: var(--surface-2, var(--surface-1));
  color: var(--text-primary);
  font: inherit;
  font-size: 13px;
}

.settings-select.compact {
  height: 30px;
}

.settings-select:disabled {
  opacity: 0.5;
}

.settings-hint {
  font-size: 12px;
  color: var(--text-tertiary);
}

.section-header {
  display: flex;
  align-items: flex-start;
  justify-content: space-between;
  gap: 16px;
  margin-bottom: 14px;
}

.section-header > .van-button {
  flex-shrink: 0;
}

.section-header h3 {
  margin: 0 0 4px;
  font-size: 16px;
  color: var(--text-strong);
}

.missing-count {
  margin-left: 6px;
  min-width: 18px;
  padding: 0 5px;
  border-radius: var(--radius-full);
  background: var(--danger-500);
  color: #fff;
  font-size: 11px;
  line-height: 18px;
  display: inline-block;
}

.add-row {
  display: flex;
  align-items: center;
  gap: 10px;
}

.add-field {
  flex: 1;
  padding: 6px 12px;
  border: 1px solid var(--border-soft);
  border-radius: var(--radius-md);
  background: var(--surface-2, var(--surface-1));
}

.empty-folders {
  padding: 18px 4px 4px;
  font-size: 13px;
  color: var(--text-tertiary);
}

.folder-list {
  list-style: none;
  margin: 14px 0 0;
  padding: 0;
  display: grid;
  gap: 8px;
}

.folder-item {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 16px;
  padding: 12px 14px;
  border: 1px solid var(--border-soft);
  border-radius: var(--radius-md);
  background: var(--surface-2, var(--surface-1));
}

.folder-item.disabled {
  opacity: 0.6;
}

.folder-main {
  min-width: 0;
  display: grid;
  gap: 4px;
}

.folder-path {
  display: flex;
  align-items: center;
  gap: 6px;
  font-weight: 600;
  color: var(--text-primary);
  min-width: 0;
}

.folder-path span:first-of-type {
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}

.folder-badge {
  flex-shrink: 0;
  padding: 1px 6px;
  border-radius: var(--radius-xs);
  font-size: 11px;
  font-weight: 600;
}

.folder-badge.danger {
  background: rgba(229, 72, 77, 0.1);
  color: var(--danger-500);
}

.folder-status {
  display: flex;
  align-items: center;
  gap: 4px;
  font-size: 12px;
  color: var(--text-tertiary);
}

.status-ok {
  color: var(--success, var(--success-500));
}

.skipped-archives {
  margin-top: 6px;
  font-size: 12px;
  color: var(--text-secondary);
}

.skipped-archives summary {
  cursor: pointer;
  width: fit-content;
}

.skipped-archives ul {
  list-style: none;
  margin: 6px 0;
  padding: 0;
  max-height: 260px;
  overflow: auto;
}

.skipped-archives li {
  display: flex;
  gap: 10px;
  padding: 3px 0;
}

.skipped-archives p {
  margin: 4px 0 0;
}

.skipped-reason {
  flex-shrink: 0;
  color: var(--text-primary);
}

.skipped-path {
  min-width: 0;
  overflow-wrap: anywhere;
}

.status-error {
  color: var(--danger-500);
}

.folder-actions {
  display: flex;
  align-items: center;
  gap: 10px;
  flex-shrink: 0;
}

.icon-btn {
  appearance: none;
  width: 30px;
  height: 30px;
  border: none;
  border-radius: var(--radius-sm);
  background: transparent;
  color: var(--text-tertiary);
  cursor: pointer;
  display: inline-flex;
  align-items: center;
  justify-content: center;
  font-size: 16px;
}

.icon-btn:hover {
  background: rgba(229, 72, 77, 0.08);
  color: var(--danger-500);
}

@media (max-width: 720px) {
  .settings-controls {
    flex: 1 1 100%;
  }

  .folder-item,
  .add-row {
    flex-direction: column;
    align-items: stretch;
  }

  .folder-actions {
    justify-content: flex-end;
    flex-wrap: wrap;
  }
}
</style>
