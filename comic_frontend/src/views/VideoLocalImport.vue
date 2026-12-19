<template>
  <!-- 嵌入导入页时不再自带 desktop-page-shell（否则会带上 980px 最小宽度并溢出父容器） -->
  <div
    class="video-local-import-page"
    :class="embedded ? 'is-embedded' : 'desktop-page-shell'"
  >
    <UiNavBar
      v-if="!embedded"
      title="一次性导入视频"
      left-arrow
      @click-left="$router.back()"
    />

    <section class="hero card-surface">
      <h2>一步导入</h2>
      <p>
        仅支持输入服务端本机「文件夹路径」。系统会递归扫描常见视频文件并导入到本地库。
        默认会把同一视频的分P（P1 / P2、第1集、上 / 下等）自动合并到一起，也可以改成逐文件或按叶子目录合并。
        你可以选择引用（文件保留在原位置）或托管（文件移入库目录），系统会自动忽略压缩包与非视频文件。
      </p>
      <div class="hero-steps">
        <span>1. 填写路径</span>
        <span>2. 选择导入策略</span>
        <span>3. 执行并查看结果</span>
      </div>
    </section>

    <section class="card-surface form-card">
      <div class="section-title">
        <h3>导入源</h3>
        <span class="hint">{{ desktopReady ? '点「浏览」选择文件夹，或直接把文件夹拖进窗口' : '仅支持服务端本机绝对路径' }}</span>
      </div>

      <UiField
        v-model="sourcePath"
        label="本地路径"
        placeholder="例如 D:\\Videos\\LOCAL"
        clearable
      >
        <template #right-icon>
          <DirectoryPicker v-model="sourcePath" />
        </template>
      </UiField>

      <div class="import-mode-switch">
        <span class="switch-side" :class="{ active: importMode === 'hardlink_move' }">托管</span>
        <UiSwitch
          v-model="isSoftlinkMode"
          size="20px"
        />
        <span class="switch-side" :class="{ active: importMode === 'softlink_ref' }">引用</span>
        <span class="switch-desc">{{ importMode === 'softlink_ref' ? '引用：文件保留在原位置，直接按原路径播放' : '托管：文件移入本地库目录，由库统一管理' }}</span>
      </div>

      <div class="picker-tip">
        路径模式会递归扫描常见视频文件；用引用导入后可以一键把这个目录设为同步文件夹，之后新放进去的视频会自动入库（也可以在上方「文件夹同步」里管理）。
      </div>

      <div class="grouping-mode-switch">
        <div class="section-title inline-title">
          <h3>视频类型</h3>
        </div>
        <div class="grouping-mode-buttons">
          <UiButton size="small" :type="videoKind === '' ? 'primary' : 'default'" class="grouping-button" @click="videoKind = ''">
            影片
          </UiButton>
          <UiButton size="small" :type="videoKind === 'general' ? 'primary' : 'default'" class="grouping-button" @click="videoKind = 'general'">
            普通视频
          </UiButton>
        </div>
        <div class="switch-desc">
          {{ videoKind === 'general' ? '普通视频：不联网，标题用文件名，每个文件一条，按文件夹浏览' : '影片：按文件名里的番号联网补全标题、封面、演员' }}
        </div>
      </div>

      <div v-if="videoKind !== 'general'" class="grouping-mode-switch">
        <div class="section-title inline-title">
          <h3>导入粒度</h3>
          <span class="hint">默认智能识别分P</span>
        </div>
        <div class="grouping-mode-buttons">
          <UiButton
            size="small"
            :type="groupingMode === 'smart' ? 'primary' : 'default'"
            class="grouping-button"
            @click="groupingMode = 'smart'"
          >
            智能识别分P
          </UiButton>
          <UiButton
            size="small"
            :type="groupingMode === 'per_file' ? 'primary' : 'default'"
            class="grouping-button"
            @click="groupingMode = 'per_file'"
          >
            每个视频单独导入
          </UiButton>
          <UiButton
            size="small"
            :type="groupingMode === 'leaf_dir' ? 'primary' : 'default'"
            class="grouping-button"
            @click="groupingMode = 'leaf_dir'"
          >
            叶子目录合并为多集
          </UiButton>
        </div>
        <div class="switch-desc">
          {{ groupingModeHints[groupingMode] }}
        </div>
      </div>

      <div v-if="importMode === 'hardlink_move'" class="mode-tip danger-tip">
        已启用托管导入：会把源目录中的视频文件移入库目录，请先确认路径和备份。
      </div>

      <div v-else class="mode-tip">
        已启用引用导入：源文件保留在原位置，库内只记录路径，适合已有整理好的媒体库。
      </div>

      <UiButton
        type="primary"
        block
        :loading="importing"
        :disabled="importing"
        @click="runImport"
      >
        开始导入
      </UiButton>
    </section>

    <section v-if="result" class="card-surface result-card">
      <div class="section-title">
        <h3>导入结果</h3>
      </div>
      <div class="summary">{{ result.summary || '导入完成' }}</div>
      <div class="stats-grid">
        <div class="stat-item">
          <div class="label">扫描文件</div>
          <div class="value">{{ result.scanned_files || 0 }}</div>
        </div>
        <div class="stat-item">
          <div class="label">视频文件</div>
          <div class="value">{{ result.scanned_video_files || 0 }}</div>
        </div>
        <div class="stat-item">
          <div class="label">成功导入</div>
          <div class="value success">{{ result.imported_count || 0 }}</div>
        </div>
        <div class="stat-item">
          <div class="label">跳过</div>
          <div class="value warning">{{ result.skipped_count || 0 }}</div>
        </div>
        <div class="stat-item">
          <div class="label">失败</div>
          <div class="value danger">{{ result.failed_count || 0 }}</div>
        </div>
      </div>

      <UiCellGroup v-if="previewSkippedItems.length" inset title="部分跳过项">
        <UiCell
          v-for="(item, index) in previewSkippedItems"
          :key="`skipped-${index}`"
          :title="item.file || '-'"
          :label="item.reason || ''"
        />
      </UiCellGroup>

      <UiCellGroup v-if="previewFailedItems.length" inset title="部分失败项">
        <UiCell
          v-for="(item, index) in previewFailedItems"
          :key="`failed-${index}`"
          :title="item.file || '-'"
          :label="item.reason || ''"
        />
      </UiCellGroup>
    </section>
  </div>
</template>

<script setup>
import { UiButton, UiCell, UiCellGroup, UiField, UiNavBar, UiSwitch } from '@/components/ui'
import { computed, onBeforeUnmount, ref } from 'vue'
import { useRouter } from 'vue-router'
import { desktopReady, onDesktopDrop } from '@/runtime/desktopShell'
import { checkSyncedFolder, offerWatchFolder } from '@/utils/watchFolderOffer'
import { closeToast, showConfirmDialog, showFailToast, showLoadingToast, showSuccessToast } from '@/composables/vantFeedback'
import DirectoryPicker from '@/components/common/DirectoryPicker.vue'
import { videoApi } from '@/api'
import { useVideoStore } from '@/stores'

const videoStore = useVideoStore()
const router = useRouter()

// 嵌入「导入」页的选项卡时隐藏自带导航栏
const props = defineProps({
  embedded: { type: Boolean, default: false }
})
// watch-folder：导入后把目录登记成了同步文件夹，由「导入」页切到同步选项卡
const emit = defineEmits(['watch-folder'])

const sourcePath = ref('')

// 桌面端：从资源管理器拖进窗口的文件夹直接填进路径
const stopDesktopDrop = onDesktopDrop((paths) => {
  sourcePath.value = paths[0]
  showSuccessToast(paths.length > 1 ? '已填入第一个路径' : '已填入拖入的路径')
})
onBeforeUnmount(stopDesktopDrop)
const importing = ref(false)
const result = ref(null)
const importMode = ref('softlink_ref') // 默认引用导入：不动源文件，直接引用源路径
const groupingMode = ref('smart')
const videoKind = ref('')
const groupingModeHints = {
  smart: '智能识别分P：同一目录里「xxx P1 / xxx P2」「第1集」「(1)」「上 / 下」这类文件合并成一个视频的多个分P，其余视频各自独立；已导入过的文件会自动跳过，新增的分P会追加到原视频。',
  per_file: '逐文件导入：每个视频默认是一个独立条目；识别到相同番号时，会并入已有本地视频并作为新分集。',
  leaf_dir: '叶子目录合并：同一叶子目录中的视频会优先按番号拆组，其余未识别番号的视频会合并为一个多集条目。'
}

const isSoftlinkMode = computed({
  get: () => importMode.value === 'softlink_ref',
  set: (enabled) => {
    importMode.value = enabled ? 'softlink_ref' : 'hardlink_move'
  }
})

const previewSkippedItems = computed(() => {
  const items = Array.isArray(result.value?.skipped_items) ? result.value.skipped_items : []
  return items.slice(0, 20)
})

const previewFailedItems = computed(() => {
  const items = Array.isArray(result.value?.failed_items) ? result.value.failed_items : []
  return items.slice(0, 20)
})

async function runImport() {
  const path = String(sourcePath.value || '').trim()
  if (!path) {
    showFailToast('请输入服务端目录路径')
    return
  }

  if (importMode.value === 'softlink_ref') {
    importing.value = true
    const synced = await checkSyncedFolder({ contentType: 'video', path })
    importing.value = false
    if (synced === 'sync') {
      if (props.embedded) emit('watch-folder')
      else router.push({ name: 'ImportCenter', query: { tab: 'sync' } })
    }
    if (synced !== 'none') return
  }

  if (importMode.value === 'hardlink_move') {
    try {
      await showConfirmDialog({
        title: '托管导入',
        message: '托管导入会把源文件移入库目录，若路径填写错误可能导致源目录文件变化，确定继续吗？',
        confirmButtonText: '继续',
        cancelButtonText: '取消'
      })
    } catch {
      return
    }
  }

  importing.value = true
  showLoadingToast({
    message: '正在导入本地视频…',
    forbidClick: true,
    duration: 0
  })

  try {
    const response = await videoApi.localImportFromPath(path, {
      importMode: importMode.value,
      groupingMode: groupingMode.value,
      kind: videoKind.value
    })
    closeToast()
    if (response?.code !== 200) {
      showFailToast(response?.msg || '导入失败')
      return
    }

    result.value = response.data || {}
    await videoStore.fetchList()
    const queued = Number(result.value.auto_processing_queued || 0)
    showSuccessToast(queued ? `导入完成，${queued} 个视频正在后台${videoKind.value ? '生成封面' : '补全信息 / 生成封面'}` : '导入任务执行完成')
    importing.value = false

    if (importMode.value === 'softlink_ref' && !Number(result.value.failed_count || 0)) {
      const added = await offerWatchFolder({ contentType: 'video', path, groupingMode: groupingMode.value, videoKind: videoKind.value })
      if (added) emit('watch-folder')
    }
  } catch (error) {
    closeToast()
    showFailToast(error?.message || '导入失败')
  } finally {
    importing.value = false
  }
}
</script>

<style scoped>
.video-local-import-page {
  min-height: 95vh;
  min-height: 95dvh;
  background: transparent;
  padding-bottom: 80px;
}

.video-local-import-page.is-embedded {
  width: 100%;
  min-height: auto;
  padding-bottom: 24px;
}

.card-surface {
  margin-top: 12px;
  padding: 14px;
  border: 1px solid var(--border-soft);
  border-radius: var(--radius-lg);
  background: var(--surface-2);
  box-shadow: var(--shadow-sm);
}

.hero h2 {
  margin: 0;
  font-size: 18px;
  color: var(--text-strong);
}

.hero p {
  margin: 10px 0 0;
  color: var(--text-secondary);
  line-height: 1.6;
}

.hero-steps {
  margin-top: 12px;
  display: flex;
  flex-wrap: wrap;
  gap: 8px;
}

.hero-steps span {
  padding: 4px 10px;
  border-radius: var(--radius-full);
  background: rgb(var(--brand-rgb) / 0.15);
  color: var(--brand-700);
  font-size: 12px;
}

.section-title {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 8px;
  margin-bottom: 10px;
}

.section-title h3 {
  margin: 0;
  font-size: 16px;
  color: var(--text-strong);
}

.hint {
  font-size: 12px;
  color: var(--text-tertiary);
}

.import-mode-switch {
  margin: 10px 0;
  border: 1px solid var(--border-soft);
  border-radius: var(--radius-md);
  background: var(--surface-1);
  padding: 10px 12px;
  display: flex;
  align-items: center;
  flex-wrap: wrap;
  gap: 8px;
}

.grouping-mode-switch {
  margin: 10px 0;
  border: 1px solid var(--border-soft);
  border-radius: var(--radius-md);
  background: var(--surface-1);
  padding: 10px 12px;
}

.inline-title {
  margin-bottom: 8px;
}

.grouping-mode-buttons {
  display: flex;
  flex-wrap: wrap;
  gap: 8px;
}

.grouping-button {
  min-width: 156px;
}

.switch-side {
  font-size: 13px;
  color: var(--text-tertiary);
  transition: color var(--motion-fast) var(--ease-standard);
}

.switch-side.active {
  color: var(--text-primary);
  font-weight: 600;
}

.switch-desc {
  font-size: 12px;
  color: var(--text-tertiary);
  line-height: 1.45;
  margin-left: auto;
  text-align: right;
  flex-shrink: 1;
  min-width: 0;
}

.mode-tip {
  margin: 8px 0 12px;
  color: var(--text-tertiary);
  line-height: 1.5;
  font-size: 12px;
}

.danger-tip {
  color: #9a3412;
}

.picker-tip {
  margin: 8px 0 12px;
  color: var(--text-tertiary);
  line-height: 1.5;
  font-size: 12px;
}

.summary {
  margin-top: 10px;
  color: var(--text-secondary);
  line-height: 1.6;
}

.stats-grid {
  margin-top: 12px;
  display: grid;
  grid-template-columns: repeat(5, minmax(0, 1fr));
  gap: 8px;
}

.stat-item {
  border: 1px solid var(--border-soft);
  border-radius: var(--radius-md);
  padding: 10px;
  background: var(--surface-1);
}

.stat-item .label {
  font-size: 12px;
  color: var(--text-tertiary);
}

.stat-item .value {
  margin-top: 6px;
  font-size: 16px;
  font-weight: 600;
  color: var(--text-primary);
}

.stat-item .value.success {
  color: #0f8a35;
}

.stat-item .value.warning {
  color: #a56200;
}

.stat-item .value.danger {
  color: #b42318;
}

@media (max-width: 1080px) {
  .stats-grid {
    grid-template-columns: repeat(2, minmax(0, 1fr));
  }
}

@media (min-width: 641px) {
  .video-local-import-page {
    padding-inline: 12px;
  }
}

@media (max-width: 640px) {
  .video-local-import-page {
    padding-bottom: calc(72px + env(safe-area-inset-bottom, 0px));
  }

  .card-surface {
    margin-inline: 10px;
    border-radius: var(--radius-lg);
  }


  .section-title {
    align-items: flex-start;
    flex-direction: column;
  }

  .import-mode-switch {
    align-items: flex-start;
  }

  .switch-desc {
    flex-basis: 100%;
    margin-left: 0;
    text-align: left;
  }

  .grouping-button {
    flex: 1 1 100%;
    min-width: 0;
  }

  .stats-grid {
    grid-template-columns: 1fr;
  }
}
</style>
