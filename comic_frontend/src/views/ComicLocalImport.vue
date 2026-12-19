<template>
  <!-- 嵌入导入页时不再自带 desktop-page-shell（否则会带上 980px 最小宽度并溢出父容器） -->
  <div
    class="comic-local-import-page"
    :class="embedded ? 'is-embedded' : 'desktop-page-shell'"
  >
    <UiNavBar
      v-if="!embedded"
      :title="watchMode ? '调整同步分组' : '一次性导入漫画'"
      left-arrow
      @click-left="$router.back()"
    />

    <section v-if="watchMode" class="hero card-surface">
      <h2>调整同步分组</h2>
      <p class="mono">{{ watchFolder?.path || '' }}</p>
      <p>
        点目录树里的目录，按上面选的模式标记它所在的那一层：作者层、作品层，或标签层（这一层的文件夹名记成作品标签，可以和作者层 / 作品层并存）。
        保存后以后同步都按这里的标记；之后新出现的文件夹仍会自动判断。
      </p>
      <div class="watch-layout-actions">
        <UiButton plain size="small" @click="leaveWatchMode">返回</UiButton>
        <UiButton v-if="watchFolder?.custom_layout" plain size="small" @click="resetWatchLayout">恢复自动判断</UiButton>
      </div>
    </section>

    <section v-else class="hero card-surface">
      <h2>两阶段导入</h2>
      <p>
        先解析目录结构，再标记作者层/作品层，最后提交导入。系统会在导入完成后自动清理缓冲目录；若中断，可继续当前会话。
      </p>
      <div class="hero-steps">
        <span>1. 导入源</span>
        <span>2. 标记层级</span>
        <span>3. 提交入库</span>
      </div>
    </section>

    <section v-if="!watchMode" class="card-surface source-card">
      <div class="section-title">
        <h3>导入源</h3>
        <span class="hint">压缩包支持 zip / rar / 7z / cbz / cbr，支持单层压缩包</span>
      </div>

      <div class="mode-toggle" role="tablist" aria-label="导入源切换">
        <button
          class="mode-btn"
          :class="{ active: sourceMode === 'path' }"
          @click="sourceMode = 'path'"
        >
          服务端路径导入（推荐）
        </button>
        <button
          class="mode-btn"
          :class="{ active: sourceMode === 'upload' }"
          @click="sourceMode = 'upload'"
        >
          从设备上传
        </button>
      </div>

      <div v-if="sourceMode === 'upload'" class="source-panel">
        <div class="picker-row">
          <UiButton type="primary" plain size="small" @click="triggerArchiveInput">
            选择压缩包
          </UiButton>
          <UiTag type="primary" plain>{{ archiveFiles.length }} 个</UiTag>
        </div>

        <div class="picker-tip">
          上传模式仅支持压缩包，这是跨设备访问服务器时最稳定的方式。
        </div>

        <input
          ref="archiveInputRef"
          type="file"
          multiple
          accept=".zip,.rar,.7z,.cbz,.cbr,.cb7"
          class="hidden-input"
          @change="onArchiveFilesSelected"
        >

        <UiButton
          type="primary"
          block
          :loading="parsing"
          :disabled="parsing"
          @click="startUploadParse"
        >
          上传并解析
        </UiButton>
      </div>

      <div v-else class="source-panel">
        <UiField
          v-model="sourcePath"
          label="本地路径"
          placeholder="例如 D:\\漫画\\合集 或 /data/comic.zip"
        >
          <template #right-icon>
            <DirectoryPicker v-model="sourcePath" />
          </template>
        </UiField>
        <UiField
          v-if="pathImportMode === 'softlink_ref'"
          v-model="pathArchivePassword"
          label="压缩包密码"
          type="password"
          autocomplete="new-password"
          placeholder="可选：用于解析加密压缩包目录"
        />
        <div class="import-mode-switch">
          <span class="switch-side" :class="{ active: pathImportMode === 'hardlink_move' }">托管</span>
          <UiSwitch
            v-model="isSoftlinkMode"
            size="20px"
          />
          <span class="switch-side" :class="{ active: pathImportMode === 'softlink_ref' }">引用</span>
          <span class="switch-desc">{{ pathImportMode === 'softlink_ref' ? '引用：文件保留在原位置，库内只记录路径' : '托管：文件移入库目录，由库统一管理' }}</span>
        </div>
        <div v-if="recoverableSessions.length" class="recover-row">
          <div class="hint">检测到未完成导入会话，可继续上一次任务。</div>
          <UiButton plain size="small" :loading="recoveringSession" @click="resumeLatestSession">
            继续上次任务
          </UiButton>
        </div>
        <div class="picker-tip">
          路径模式仅支持手动输入服务端本机绝对路径（可填写压缩包或文件夹）。
        </div>
        <div v-if="pathImportMode === 'hardlink_move'" class="picker-tip danger-tip">
          已启用托管导入：会把源目录内的作品移入库目录，若中断或断电可能导致数据损坏，请先备份重要数据。
        </div>
        <div v-if="pathImportMode === 'softlink_ref'" class="picker-tip">
          引用导入会保持源文件不变：只建立索引并入库，不会移动或删除源文件。
        </div>
        <div v-if="pathImportMode === 'softlink_ref'" class="picker-tip">
          引用导入当前仅支持单层压缩包，不支持继续解析压缩包内嵌套压缩包。
        </div>
        <UiButton
          type="primary"
          block
          :loading="parsing"
          :disabled="parsing"
          @click="startPathParse"
        >
          从路径解析
        </UiButton>
      </div>
    </section>

    <!-- 桌面版还没有会话时不显示一排「-」 -->
    <section v-if="!watchMode && (!desktopUi || sessionId)" class="card-surface session-card">
      <div class="session-grid">
        <div>
          <div class="label">会话 ID</div>
          <div class="value mono">{{ sessionId || '-' }}</div>
        </div>
        <div>
          <div class="label">清洗目录</div>
          <div class="value mono">{{ cleanRoot || '-' }}</div>
        </div>
        <div>
          <div class="label">当前选中</div>
          <div class="value mono">{{ selectedNode?.rel_path || '-' }}</div>
        </div>
      </div>
      <div class="session-actions">
        <UiButton size="small" plain @click="clearCurrentSession" :disabled="!sessionId">清理会话</UiButton>
      </div>
    </section>

    <section class="main-grid">
      <div class="card-surface tree-card">
        <div class="section-title">
          <h3>目录树</h3>
          <span class="hint">点击目录后，会按当前标记模式作用到该目录所在层</span>
        </div>

        <div class="mark-mode-row">
          <button class="mark-mode-btn" :class="{ active: markMode === 'author' }" @click="markMode = 'author'">
            标记为作者层
          </button>
          <button class="mark-mode-btn" :class="{ active: markMode === 'work' }" @click="markMode = 'work'">
            标记为作品层
          </button>
          <button class="mark-mode-btn" :class="{ active: markMode === 'tag' }" @click="markMode = 'tag'">
            标记为标签层
          </button>
          <button class="mark-mode-btn" :class="{ active: markMode === 'clear' }" @click="markMode = 'clear'">
            清除此层
          </button>
        </div>

        <div v-if="layoutLoading" class="empty-block">正在扫描文件夹…</div>
        <div v-else-if="!treeRows.length" class="empty-block">尚未导入可解析目录。</div>
        <div v-else-if="!hasImportableImages" class="empty-block">
          未识别到可导入图片，请先查看右侧「导入警告」并检查压缩包支持能力。
        </div>
        <div v-else class="tree-list">
          <div
            v-for="row in treeRows"
            :key="row.id"
            class="tree-row"
            :class="{ selected: selectedNodeId === row.id }"
            :style="{ paddingLeft: `${12 + row.depth * 16}px` }"
            @click="onTreeNodeClick(row.id)"
          >
            <button
              v-if="row.hasChildren"
              class="tree-toggle"
              @click.stop="toggleNode(row.id)"
            >
              {{ row.collapsed ? '▸' : '▾' }}
            </button>
            <span v-else class="tree-toggle placeholder">·</span>
            <span class="tree-name">{{ row.id === '.' ? '根目录' : row.real_name }}</span>
            <UiTag plain size="mini">图片数量 {{ row.total_images }}</UiTag>
            <UiTag v-if="row.role === 'author'" type="success" size="mini">作者目录</UiTag>
            <UiTag v-if="row.role === 'work'" type="primary" size="mini">作品目录</UiTag>
            <UiTag v-if="row.isTag" type="warning" size="mini">标签目录</UiTag>
          </div>
        </div>
        <div class="tree-footer-actions">
          <UiButton plain size="small" @click="restoreDefaultLayers">恢复默认标记</UiButton>
          <UiButton plain size="small" @click="clearAllLayers">清空全部标记</UiButton>
        </div>
      </div>

      <div class="side-column">
        <div class="card-surface action-card">
          <div class="section-title">
            <h3>层级标记</h3>
          </div>
          <div class="selection-info">
            <template v-if="selectionLayerInfo">
              <div>当前模式：{{ markModeText }}</div>
              <div>当前目录：{{ selectedNode?.rel_path }}</div>
              <div>层父目录：{{ selectionLayerInfo.parent?.rel_path || '-' }}</div>
              <div>同层数量：{{ selectionLayerInfo.siblingCount }}</div>
              <div>当前状态：{{ layerStateText(selectionLayerInfo.role, selectionLayerInfo.isTag) }}</div>
            </template>
            <template v-else>
              当前模式：{{ markModeText }}，请点击目录树中的目录节点。
            </template>
          </div>
          <div class="action-buttons">
            <span class="hint">提示：作者层/作品层会自动清理同路径冲突；标签层支持多级并存。</span>
          </div>
        </div>

        <div class="card-surface action-card">
          <div class="section-title">
            <h3>标记概览</h3>
          </div>
          <div v-if="assignmentEntries.length === 0" class="empty-block small">暂无标记。</div>
          <div v-else class="assignment-list">
            <div v-for="entry in assignmentEntries" :key="entry.parentId" class="assignment-item">
              <div class="assignment-title">{{ entry.parentRelPath }} → {{ layerStateText(entry.role, entry.isTag) }}</div>
              <div class="hint">该层共 {{ entry.childCount }} 个目录</div>
            </div>
          </div>
        </div>

        <div class="card-surface action-card">
          <div class="section-title">
            <h3>导入警告</h3>
          </div>
          <div v-if="warnings.length === 0" class="empty-block small">暂无警告。</div>
          <div v-else class="warning-list">
            <div v-for="(warning, index) in warnings" :key="index" class="warning-item">{{ warning }}</div>
          </div>
        </div>
      </div>
    </section>

    <section v-if="watchMode" class="card-surface result-card">
      <div class="section-title">
        <h3>保存并同步</h3>
        <span class="hint">保存后会按新的标记导入一遍；已导入的作品不会重复导入</span>
      </div>
      <div class="result-actions">
        <UiButton plain :loading="previewing" :disabled="!sessionId" @click="previewWatchLayout">预览作品</UiButton>
        <UiButton type="success" :loading="committing" :disabled="!sessionId" @click="saveWatchLayout">保存并同步</UiButton>
      </div>
      <div v-if="layoutPreview" class="layout-preview">
        <div class="hint">按当前标记共 {{ layoutPreview.items.length }} 部作品</div>
        <div class="layout-list">
          <div v-for="item in layoutPreview.items" :key="item.source" class="layout-item">
            <span class="mono">{{ item.source }}</span>
            <span class="hint">{{ item.author || '无作者' }}{{ item.tags.length ? ` · ${item.tags.join('、')}` : '' }} · {{ item.images }} 张</span>
          </div>
        </div>
      </div>
      <div v-if="layoutResult" class="commit-summary">
        <div>{{ layoutResult.message }}</div>
        <template v-if="layoutResult.stale.length">
          <div class="hint">
            下面这些已导入的条目按新的分组不再是作品（比如之前被当成作品的分类文件夹）。可以移到回收站，不会删除磁盘上的文件。
          </div>
          <div class="layout-list">
            <label v-for="item in layoutResult.stale" :key="item.id" class="layout-item stale-item">
              <input type="checkbox" :checked="staleSelected.has(item.id)" @change="toggleStale(item.id)">
              <span class="mono">{{ item.source }}</span>
              <span class="hint">读到 {{ item.current_page }} / {{ item.total_page }} 页</span>
            </label>
          </div>
          <div class="result-actions">
            <UiButton type="danger" plain size="small" :loading="removingStale" :disabled="!staleSelected.size" @click="removeStale">
              移到回收站（{{ staleSelected.size }}）
            </UiButton>
          </div>
        </template>
      </div>
    </section>

    <section v-else class="card-surface result-card">
      <div class="section-title">
        <h3>提交导入</h3>
      </div>
      <div class="result-actions">
        <UiButton
          type="success"
          @click="commitImport"
          :loading="committing"
          :disabled="!sessionId"
        >
          提交导入
        </UiButton>
      </div>
      <div class="commit-summary" v-if="commitSummary">
        <div>状态：{{ commitSummary.status }}</div>
        <div>成功：{{ commitSummary.imported_count }}</div>
        <div>跳过：{{ commitSummary.skipped_count }}</div>
        <div>失败：{{ commitSummary.failed_count }}</div>
      </div>
    </section>
  </div>
</template>

<script setup>
import { UiButton, UiField, UiNavBar, UiSwitch, UiTag } from '@/components/ui'
import { desktopUi } from '@/desktop/desktopUi'
import { computed, onBeforeUnmount, onMounted, ref, watch } from 'vue'
import { onDesktopDrop } from '@/runtime/desktopShell'
import { useRoute, useRouter } from 'vue-router'
import { showConfirmDialog, showFailToast, showSuccessToast } from '@/composables/vantFeedback'
import DirectoryPicker from '@/components/common/DirectoryPicker.vue'
import { comicApi } from '@/api'
import { localLibraryApi } from '@/api/localLibrary'
import { useComicStore, useTagStore } from '@/stores'
import { checkSyncedFolder, offerWatchFolder } from '@/utils/watchFolderOffer'

const STORAGE_KEY = 'comic_local_import_session_v1'
const ARCHIVE_INTENT_SESSION_KEY = 'ultimate_android_open_archive_path'

// 嵌入「导入」页的选项卡时隐藏自带导航栏
const props = defineProps({
  embedded: { type: Boolean, default: false }
})
// watch-folder：导入后把目录登记成了同步文件夹，由「导入」页切到同步选项卡
const emit = defineEmits(['watch-folder'])

const comicStore = useComicStore()
const tagStore = useTagStore()
const route = useRoute()
const router = useRouter()

// 从「文件夹同步」点「调整分组」进来：编辑这个同步文件夹的作者 / 作品 / 标签标记
const watchFolderId = computed(() => {
  const value = Array.isArray(route.query.watch_folder) ? route.query.watch_folder[0] : route.query.watch_folder
  return String(value || '')
})
const watchMode = computed(() => Boolean(watchFolderId.value))
const watchFolder = ref(null)
const layoutLoading = ref(false)
const previewing = ref(false)
const layoutPreview = ref(null)
const layoutResult = ref(null)
const staleSelected = ref(new Set())
const removingStale = ref(false)

const sourceMode = ref('path')

// 桌面端：从资源管理器拖进窗口的文件夹 / 压缩包直接填进路径
const stopDesktopDrop = onDesktopDrop((paths) => {
  sourceMode.value = 'path'
  sourcePath.value = paths[0]
  showSuccessToast(paths.length > 1 ? '已填入第一个路径' : '已填入拖入的路径')
})
onBeforeUnmount(stopDesktopDrop)
const sourcePath = ref('')
const archiveFiles = ref([])
const pathImportMode = ref('softlink_ref') // 默认引用导入：不动源文件，可配合文件夹同步
// 最近一次按路径解析的来源，提交成功后用来询问是否设为同步文件夹
const lastParsedSource = ref(null)
const pathArchivePassword = ref('')
const recoverableSessions = ref([])
const recoveringSession = ref(false)

const archiveInputRef = ref(null)

const parsing = ref(false)
const committing = ref(false)

const sessionId = ref('')
const cleanRoot = ref('')
const warnings = ref([])
const tree = ref(null)
const nodeMap = ref({})
const assignments = ref({})
const tagAssignments = ref({})
const selectedNodeId = ref('')
const collapsedIds = ref(new Set())
const commitSummary = ref(null)
const markMode = ref('work')

const selectedNode = computed(() => {
  if (!selectedNodeId.value) return null
  return nodeMap.value[selectedNodeId.value] || null
})

const selectionLayerInfo = computed(() => {
  const node = selectedNode.value
  if (!node || node.parentId === null || !nodeMap.value[node.parentId]) return null
  const parent = nodeMap.value[node.parentId]
  return {
    parent,
    role: assignments.value[node.parentId] || '',
    isTag: Boolean(tagAssignments.value[node.parentId]),
    siblingCount: Array.isArray(parent.childIds) ? parent.childIds.length : 0
  }
})

const assignmentEntries = computed(() => {
  const bucket = {}

  Object.entries(assignments.value).forEach(([parentId, role]) => {
    const parent = nodeMap.value[parentId]
    bucket[parentId] = {
      parentId,
      role,
      isTag: false,
      parentRelPath: parent?.rel_path || parentId,
      childCount: Array.isArray(parent?.childIds) ? parent.childIds.length : 0
    }
  })

  Object.keys(tagAssignments.value).forEach((parentId) => {
    const parent = nodeMap.value[parentId]
    if (!bucket[parentId]) {
      bucket[parentId] = {
        parentId,
        role: '',
        isTag: true,
        parentRelPath: parent?.rel_path || parentId,
        childCount: Array.isArray(parent?.childIds) ? parent.childIds.length : 0
      }
      return
    }
    bucket[parentId].isTag = true
  })

  return Object.values(bucket)
    .sort((a, b) => a.parentRelPath.localeCompare(b.parentRelPath, 'zh-CN'))
})

const treeRows = computed(() => {
  if (!tree.value) return []
  const rows = []
  const collapsed = collapsedIds.value

  const walk = (node, depth) => {
    const mapNode = nodeMap.value[node.id] || {}
    const hasChildren = Array.isArray(node.children) && node.children.length > 0
    const isCollapsed = collapsed.has(node.id)
    rows.push({
      ...node,
      depth,
      hasChildren,
      collapsed: isCollapsed,
      role: mapNode.parentId === null ? '' : (assignments.value[mapNode.parentId] || ''),
      isTag: mapNode.parentId === null ? false : Boolean(tagAssignments.value[mapNode.parentId])
    })
    if (hasChildren && !isCollapsed) {
      node.children.forEach((child) => walk(child, depth + 1))
    }
  }

  walk(tree.value, 0)
  return rows
})

const hasImportableImages = computed(() => {
  if (!tree.value) return false
  return Number(tree.value.total_images || 0) > 0
})

const markModeText = computed(() => {
  if (markMode.value === 'author') return '标记为作者层'
  if (markMode.value === 'work') return '标记为作品层'
  if (markMode.value === 'tag') return '标记为标签层'
  if (markMode.value === 'clear') return '清除此层'
  return '未选择'
})

const isSoftlinkMode = computed({
  get: () => pathImportMode.value === 'softlink_ref',
  set: (enabled) => {
    pathImportMode.value = enabled ? 'softlink_ref' : 'hardlink_move'
  }
})

function normalizeIncomingArchivePath(raw) {
  const text = String(raw || '').trim()
  return text || ''
}

function applyIncomingArchivePath(rawPath) {
  const nextPath = normalizeIncomingArchivePath(rawPath)
  if (!nextPath) return false
  sourceMode.value = 'path'
  sourcePath.value = nextPath
  return true
}

function consumeIncomingArchivePath() {
  let queryPath = route?.query?.source_path
  if (Array.isArray(queryPath)) {
    queryPath = queryPath[0]
  }
  const normalizedQueryPath = normalizeIncomingArchivePath(queryPath)

  let storagePath = ''
  if (typeof window !== 'undefined') {
    try {
      storagePath = normalizeIncomingArchivePath(
        window.sessionStorage.getItem(ARCHIVE_INTENT_SESSION_KEY)
      )
    } catch (_error) {
      storagePath = ''
    }
  }

  const finalPath = normalizedQueryPath || storagePath
  if (!finalPath) return

  const applied = applyIncomingArchivePath(finalPath)
  if (!applied || typeof window === 'undefined') return

  try {
    const currentStored = normalizeIncomingArchivePath(
      window.sessionStorage.getItem(ARCHIVE_INTENT_SESSION_KEY)
    )
    if (currentStored && currentStored === finalPath) {
      window.sessionStorage.removeItem(ARCHIVE_INTENT_SESSION_KEY)
    }
  } catch (_error) {
    // ignore storage errors
  }
}

function roleText(role) {
  if (role === 'author') return '作者层'
  if (role === 'work') return '作品层'
  if (role === 'tag') return '标签层'
  return '未标记'
}

function layerStateText(role, isTag) {
  if (role && isTag) {
    return `${roleText(role)} + ${roleText('tag')}`
  }
  if (isTag) {
    return roleText('tag')
  }
  return roleText(role)
}

function rebuildNodeMap(treePayload) {
  const map = {}
  const walk = (node, parentId = null) => {
    map[node.id] = {
      ...node,
      parentId,
      childIds: Array.isArray(node.children) ? node.children.map((child) => child.id) : []
    }
    if (Array.isArray(node.children)) {
      node.children.forEach((child) => walk(child, node.id))
    }
  }
  walk(treePayload, null)
  nodeMap.value = map
}

// 默认标记由后端按和文件夹同步同一套规则算好（分类 / 年份文件夹当作透明层，并记成标签）
const defaultLayers = ref({ assignments: {}, tags: {} })

function setImportedPayload(payload) {
  sessionId.value = payload.session_id || ''
  cleanRoot.value = payload.clean_root || ''
  warnings.value = Array.isArray(payload.warnings) ? payload.warnings : []
  tree.value = payload.tree || null
  commitSummary.value = null
  collapsedIds.value = new Set()

  if (tree.value) {
    rebuildNodeMap(tree.value)
    defaultLayers.value = {
      assignments: { ...(payload?.default_assignments || {}) },
      tags: { ...(payload?.default_tag_assignments || {}) }
    }
    const providedAssignments = payload?.saved_assignments
    const providedTagAssignments = payload?.saved_tag_assignments
    if (providedAssignments && typeof providedAssignments === 'object' && Object.keys(providedAssignments).length) {
      assignments.value = { ...providedAssignments }
      tagAssignments.value = providedTagAssignments && typeof providedTagAssignments === 'object' ? { ...providedTagAssignments } : {}
    } else {
      assignments.value = { ...defaultLayers.value.assignments }
      tagAssignments.value = { ...defaultLayers.value.tags }
    }
    const firstChild = Array.isArray(tree.value.children) && tree.value.children[0]
    selectedNodeId.value = firstChild ? firstChild.id : tree.value.id
  } else {
    nodeMap.value = {}
    defaultLayers.value = { assignments: {}, tags: {} }
    assignments.value = {}
    tagAssignments.value = {}
    selectedNodeId.value = ''
  }
}

function persistSessionDraft() {
  // 调整同步分组用的是临时会话，不能覆盖普通导入的草稿
  if (watchMode.value) return
  if (!sessionId.value) {
    localStorage.removeItem(STORAGE_KEY)
    return
  }
  const payload = {
    sessionId: sessionId.value,
    assignments: assignments.value,
    tagAssignments: tagAssignments.value,
    selectedNodeId: selectedNodeId.value,
    markMode: markMode.value
  }
  localStorage.setItem(STORAGE_KEY, JSON.stringify(payload))
}

async function restoreSessionDraft() {
  const raw = localStorage.getItem(STORAGE_KEY)
  if (!raw) return

  try {
    const draft = JSON.parse(raw)
    if (!draft?.sessionId) return

    const payload = await comicApi.localImportGetSessionTree(draft.sessionId)
    setImportedPayload(payload)

    if (draft.assignments && typeof draft.assignments === 'object') {
      assignments.value = { ...draft.assignments }
    }
    if (draft.tagAssignments && typeof draft.tagAssignments === 'object') {
      tagAssignments.value = { ...draft.tagAssignments }
    }
    if (draft.selectedNodeId && nodeMap.value[draft.selectedNodeId]) {
      selectedNodeId.value = draft.selectedNodeId
    }
    if (['author', 'work', 'tag', 'clear'].includes(draft.markMode)) {
      markMode.value = draft.markMode
    }
  } catch (error) {
    localStorage.removeItem(STORAGE_KEY)
  }
}

async function loadRecoverableSessions() {
  try {
    const payload = await comicApi.localImportListRecoverableSessions(10)
    recoverableSessions.value = Array.isArray(payload?.sessions) ? payload.sessions : []
  } catch (_error) {
    recoverableSessions.value = []
  }
}

async function resumeLatestSession() {
  const latest = recoverableSessions.value[0]
  if (!latest?.session_id) return

  recoveringSession.value = true
  try {
    const payload = await comicApi.localImportResumeSession(latest.session_id)
    setImportedPayload(payload)
    showSuccessToast('已恢复上次会话')
    await loadRecoverableSessions()
  } catch (error) {
    showFailToast(error?.message || '恢复会话失败')
  } finally {
    recoveringSession.value = false
  }
}

function triggerArchiveInput() {
  archiveInputRef.value?.click()
}

function onArchiveFilesSelected(event) {
  archiveFiles.value = Array.from(event?.target?.files || [])
}

function clearRuntimeState({ keepDraft = false } = {}) {
  sessionId.value = ''
  cleanRoot.value = ''
  warnings.value = []
  tree.value = null
  nodeMap.value = {}
  assignments.value = {}
  tagAssignments.value = {}
  selectedNodeId.value = ''
  collapsedIds.value = new Set()
  commitSummary.value = null
  markMode.value = 'work'
  pathImportMode.value = 'softlink_ref'
  pathArchivePassword.value = ''
  if (!keepDraft) localStorage.removeItem(STORAGE_KEY)
}

function layoutPayload() {
  return { sessionId: sessionId.value, assignments: assignments.value, tagAssignments: tagAssignments.value }
}

async function loadWatchLayout({ keepResult = false } = {}) {
  const folderId = watchFolderId.value
  if (!folderId) return
  layoutLoading.value = true
  layoutPreview.value = null
  if (!keepResult) layoutResult.value = null
  clearRuntimeState({ keepDraft: true })
  try {
    const payload = (await localLibraryApi.openComicLayout(folderId)).data
    if (folderId !== watchFolderId.value) {
      void comicApi.localImportClearSession(payload.session_id).catch(() => {})
      return
    }
    watchFolder.value = payload.watch_folder || null
    setImportedPayload(payload)
    // 整个同步文件夹的目录树很长，先只展开到作者下面一层
    const collapsed = new Set()
    const walk = (node, depth) => {
      const children = Array.isArray(node.children) ? node.children : []
      if (children.length && depth >= 2) collapsed.add(node.id)
      children.forEach(child => walk(child, depth + 1))
    }
    if (tree.value) walk(tree.value, 0)
    collapsedIds.value = collapsed
  } catch (error) {
    showFailToast(error?.message || '读取文件夹失败')
  } finally {
    layoutLoading.value = false
  }
}

async function previewWatchLayout() {
  previewing.value = true
  try {
    layoutPreview.value = (await localLibraryApi.previewComicLayout(watchFolderId.value, layoutPayload())).data
  } catch (error) {
    showFailToast(error?.message || '预览失败')
  } finally {
    previewing.value = false
  }
}

async function saveWatchLayout() {
  committing.value = true
  try {
    const result = (await localLibraryApi.saveComicLayout(watchFolderId.value, layoutPayload())).data
    // 服务端已经清掉了这次的会话
    sessionId.value = ''
    layoutResult.value = { ...result, stale: Array.isArray(result.stale) ? result.stale : [] }
    staleSelected.value = new Set(layoutResult.value.stale.map(item => item.id))
    showSuccessToast(result.message || '已保存')
    comicStore.clearCache('list')
    comicStore.clearCache('detail')
    void tagStore.fetchTags('comic', true)
    await loadWatchLayout({ keepResult: true })
  } catch (error) {
    showFailToast(error?.message || '保存失败')
  } finally {
    committing.value = false
  }
}

function toggleStale(id) {
  const next = new Set(staleSelected.value)
  if (next.has(id)) next.delete(id)
  else next.add(id)
  staleSelected.value = next
}

async function removeStale() {
  const ids = [...staleSelected.value]
  if (!ids.length) return
  removingStale.value = true
  try {
    await comicApi.batchMoveToTrash(ids)
    layoutResult.value = { ...layoutResult.value, stale: layoutResult.value.stale.filter(item => !staleSelected.value.has(item.id)) }
    staleSelected.value = new Set()
    comicStore.clearCache('list')
    comicStore.clearCache('detail')
    showSuccessToast(`已移到回收站：${ids.length} 部`)
  } catch (error) {
    showFailToast(error?.message || '移到回收站失败')
  } finally {
    removingStale.value = false
  }
}

async function resetWatchLayout() {
  try {
    await showConfirmDialog({ title: '恢复自动判断', message: '丢掉这个文件夹手动调整过的标记，之后同步重新按默认规则判断。已导入的作品不受影响。' })
  } catch (_error) {
    return
  }
  try {
    await localLibraryApi.resetComicLayout(watchFolderId.value)
    if (sessionId.value) void comicApi.localImportClearSession(sessionId.value).catch(() => {})
    showSuccessToast('已恢复自动判断')
    await loadWatchLayout()
  } catch (error) {
    showFailToast(error?.message || '操作失败')
  }
}

function leaveWatchMode() {
  // 桌面版在「导入」页里：回到「文件夹同步」分栏；单独页面直接返回
  if (route.name === 'ImportCenter') router.replace({ query: { ...route.query, watch_folder: undefined, tab: 'sync' } })
  else if (window.history.state?.back) router.back()
  else router.replace({ query: { ...route.query, watch_folder: undefined } })
}

async function startPathParse() {
  const path = sourcePath.value.trim()
  if (!path) {
    showFailToast('请输入服务端本地路径')
    return
  }

  if (pathImportMode.value === 'hardlink_move') {
    try {
      await showConfirmDialog({
        title: '托管导入',
        message: '托管导入会把源文件移入库目录，若中断可能造成数据损坏。确定继续吗？'
      })
    } catch (_error) {
      return
    }
  }

  parsing.value = true
  try {
    // 托管和带密码的压缩包是文件夹同步做不到的，不拦
    if (pathImportMode.value === 'softlink_ref' && !pathArchivePassword.value.trim()) {
      const synced = await checkSyncedFolder({ contentType: 'comic', path })
      if (synced === 'sync') {
        if (props.embedded) emit('watch-folder')
        else router.push({ name: 'ImportCenter', query: { tab: 'sync' } })
      }
      if (synced !== 'none') return
    }
    const options = {
      importMode: pathImportMode.value
    }
    if (pathImportMode.value === 'softlink_ref' && pathArchivePassword.value.trim()) {
      options.archivePassword = pathArchivePassword.value.trim()
    }
    const payload = await comicApi.localImportCreateSessionFromPath(path, {
      ...options
    })
    setImportedPayload(payload)
    lastParsedSource.value = { path, mode: pathImportMode.value }
    await loadRecoverableSessions()
    showSuccessToast('解析完成')
  } catch (error) {
    showFailToast(error?.message || '解析失败')
  } finally {
    parsing.value = false
  }
}

function collectUploadSources() {
  const uploads = []
  const paths = []

  archiveFiles.value.forEach((file) => {
    uploads.push(file)
    paths.push(file.name)
  })

  return { uploads, paths }
}

async function startUploadParse() {
  const { uploads, paths } = collectUploadSources()
  if (!uploads.length) {
    showFailToast('请先选择压缩包或文件夹')
    return
  }

  parsing.value = true
  try {
    const payload = await comicApi.localImportCreateSessionFromUpload(uploads, paths)
    setImportedPayload(payload)
    showSuccessToast('上传解析完成')
  } catch (error) {
    showFailToast(error?.message || '上传解析失败')
  } finally {
    parsing.value = false
  }
}

function selectNode(nodeId) {
  selectedNodeId.value = nodeId
}

function isAncestorOrSame(ancestorId, nodeId) {
  if (!ancestorId || !nodeId) return false
  let currentId = nodeId
  while (currentId !== null && currentId !== undefined) {
    if (currentId === ancestorId) return true
    const currentNode = nodeMap.value[currentId]
    if (!currentNode) break
    currentId = currentNode.parentId
  }
  return false
}

function getLayerNodeIds(parentId) {
  const parent = nodeMap.value[parentId]
  if (!parent || !Array.isArray(parent.childIds)) return []
  return parent.childIds
}

function hasLayerPathConflict(existingParentId, targetParentId) {
  const existingNodeIds = getLayerNodeIds(existingParentId)
  const targetNodeIds = getLayerNodeIds(targetParentId)
  if (!existingNodeIds.length || !targetNodeIds.length) return false

  for (const existingNodeId of existingNodeIds) {
    for (const targetNodeId of targetNodeIds) {
      if (
        isAncestorOrSame(existingNodeId, targetNodeId) ||
        isAncestorOrSame(targetNodeId, existingNodeId)
      ) {
        return true
      }
    }
  }
  return false
}

function getLayerOrder(existingParentId, targetParentId) {
  const existingNodeIds = getLayerNodeIds(existingParentId)
  const targetNodeIds = getLayerNodeIds(targetParentId)

  let existingAboveTarget = false
  let targetAboveExisting = false

  for (const existingNodeId of existingNodeIds) {
    for (const targetNodeId of targetNodeIds) {
      if (isAncestorOrSame(existingNodeId, targetNodeId)) {
        existingAboveTarget = true
      }
      if (isAncestorOrSame(targetNodeId, existingNodeId)) {
        targetAboveExisting = true
      }
      if (existingAboveTarget && targetAboveExisting) {
        return {
          existingAboveTarget: true,
          targetAboveExisting: true
        }
      }
    }
  }

  return {
    existingAboveTarget,
    targetAboveExisting
  }
}

function shouldRemoveExistingMark(existingRole, newRole, existingParentId, targetParentId) {
  if (!hasLayerPathConflict(existingParentId, targetParentId)) {
    return false
  }

  if (existingRole === newRole) {
    return true
  }

  const order = getLayerOrder(existingParentId, targetParentId)

  // 合法关系：作者在上，作品在下
  if (existingRole === 'author' && newRole === 'work') {
    return !order.existingAboveTarget
  }
  if (existingRole === 'work' && newRole === 'author') {
    return !order.targetAboveExisting
  }

  return true
}

function applyLayerMarkWithConstraints(targetParentId, role, baseAssignments = assignments.value) {
  const next = { ...baseAssignments }
  if (role === 'clear') {
    delete next[targetParentId]
    return next
  }

  Object.entries(next).forEach(([existingParentId, existingRole]) => {
    if (existingParentId === targetParentId) return
    if (shouldRemoveExistingMark(existingRole, role, existingParentId, targetParentId)) {
      delete next[existingParentId]
    }
  })

  next[targetParentId] = role
  return next
}

function applyMarkModeToNode(nodeId) {
  const node = nodeMap.value[nodeId]
  if (!node) {
    return
  }

  const parentId = node.parentId === null ? node.id : node.parentId
  if (markMode.value === 'tag') {
    tagAssignments.value = {
      ...tagAssignments.value,
      [parentId]: true
    }
  } else if (markMode.value === 'clear') {
    assignments.value = applyLayerMarkWithConstraints(parentId, 'clear')
    const nextTagAssignments = { ...tagAssignments.value }
    delete nextTagAssignments[parentId]
    tagAssignments.value = nextTagAssignments
  } else {
    assignments.value = applyLayerMarkWithConstraints(parentId, markMode.value)
  }
  commitSummary.value = null
}

function onTreeNodeClick(nodeId) {
  selectNode(nodeId)
  applyMarkModeToNode(nodeId)
}

function toggleNode(nodeId) {
  const next = new Set(collapsedIds.value)
  if (next.has(nodeId)) {
    next.delete(nodeId)
  } else {
    next.add(nodeId)
  }
  collapsedIds.value = next
}

function clearAllLayers() {
  assignments.value = {}
  tagAssignments.value = {}
  commitSummary.value = null
}

function restoreDefaultLayers() {
  assignments.value = { ...defaultLayers.value.assignments }
  tagAssignments.value = { ...defaultLayers.value.tags }
  commitSummary.value = null
  showSuccessToast('已恢复默认标记')
}

async function commitImport() {
  if (!sessionId.value) {
    showFailToast('请先创建解析会话')
    return
  }

  committing.value = true
  try {
    const result = await comicApi.localImportCommit(sessionId.value, assignments.value, tagAssignments.value)
    commitSummary.value = result

    if (Number(result.imported_count || 0) > 0) {
      comicStore.clearCache('list')
      comicStore.clearCache('detail')
      await comicStore.fetchComics(true)
      await tagStore.fetchTags('comic', true)
    }

    const parsedSource = lastParsedSource.value
    if (Number(result.failed_count || 0) > 0) {
      showFailToast(`部分失败：成功 ${result.imported_count}，失败 ${result.failed_count}`)
    } else {
      showSuccessToast(`导入完成：${result.imported_count} 部`)
    }

    if (result.session_removed) {
      clearRuntimeState()
      lastParsedSource.value = null
    }

    committing.value = false
    if (!Number(result.failed_count || 0) && parsedSource?.mode === 'softlink_ref') {
      const added = await offerWatchFolder({ contentType: 'comic', path: parsedSource.path })
      if (added) emit('watch-folder')
    }
  } catch (error) {
    showFailToast(error?.message || '提交导入失败')
  } finally {
    committing.value = false
  }
}

async function clearCurrentSession() {
  if (!sessionId.value) {
    clearRuntimeState()
    await loadRecoverableSessions()
    return
  }

  try {
    await comicApi.localImportClearSession(sessionId.value)
  } catch (_error) {
    // 忽略服务端清理失败，前端仍清理本地状态
  }
  clearRuntimeState()
  await loadRecoverableSessions()
  showSuccessToast('会话已清理')
}

watch([sessionId, assignments, tagAssignments, selectedNodeId, markMode], () => {
  persistSessionDraft()
}, { deep: true })

onMounted(async () => {
  if (watchMode.value) {
    await loadWatchLayout()
    return
  }
  await restoreSessionDraft()
  await loadRecoverableSessions()
  consumeIncomingArchivePath()
})

// 离开「调整分组」时丢掉临时会话，换回普通导入
watch(watchFolderId, async (next, previous) => {
  if (previous && sessionId.value) void comicApi.localImportClearSession(sessionId.value).catch(() => {})
  if (next) {
    await loadWatchLayout()
    return
  }
  watchFolder.value = null
  layoutPreview.value = null
  layoutResult.value = null
  clearRuntimeState({ keepDraft: true })
  await restoreSessionDraft()
  await loadRecoverableSessions()
})

onBeforeUnmount(() => {
  if (watchMode.value && sessionId.value) void comicApi.localImportClearSession(sessionId.value).catch(() => {})
})

watch(
  () => route.query.source_path,
  () => {
    consumeIncomingArchivePath()
  }
)
</script>

<style scoped>
.comic-local-import-page {
  min-height: 95vh;
  min-height: 95dvh;
  background: transparent;
  padding-bottom: 80px;
}

.watch-layout-actions {
  display: flex;
  gap: 8px;
  margin-top: 10px;
}

.layout-preview {
  margin-top: 12px;
}

.layout-list {
  max-height: 320px;
  overflow: auto;
  margin: 8px 0;
  display: grid;
  gap: 4px;
}

.layout-item {
  display: flex;
  flex-wrap: wrap;
  align-items: baseline;
  gap: 4px 10px;
  font-size: 13px;
}

.stale-item {
  cursor: pointer;
}

.comic-local-import-page.is-embedded {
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
  justify-content: space-between;
  align-items: center;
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

.source-panel {
  padding: 8px 4px 4px;
}

.mode-toggle {
  display: inline-flex;
  width: 100%;
  border: 1px solid var(--border-soft);
  border-radius: var(--radius-md);
  overflow: hidden;
  background: var(--surface-1);
  margin-bottom: 10px;
}

.mode-btn {
  border: 0;
  flex: 1;
  background: transparent;
  color: var(--text-secondary);
  padding: 8px 10px;
  cursor: pointer;
  transition: all var(--motion-fast) var(--ease-standard);
  font-size: 12px;
}

.mode-btn + .mode-btn {
  border-left: 1px solid var(--border-soft);
}

.mode-btn.active {
  background: linear-gradient(140deg, rgb(var(--brand-rgb) / 0.2), rgb(var(--brand-rgb) / 0.12));
  color: var(--brand-700);
}

.picker-row {
  display: flex;
  align-items: center;
  justify-content: space-between;
  margin-bottom: 10px;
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

.recover-row {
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

.recover-row {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 8px;
  margin: 8px 0;
  padding: 8px 10px;
  border-radius: var(--radius-md);
  border: 1px dashed var(--border-soft);
  background: var(--surface-1);
}

.picker-tip {
  margin: 8px 0 12px;
  color: var(--text-tertiary);
  line-height: 1.5;
  font-size: 12px;
}

.danger-tip {
  color: #9a3412;
}

.hidden-input {
  display: none;
}

.session-grid {
  display: grid;
  grid-template-columns: repeat(3, minmax(0, 1fr));
  gap: 10px;
}

.label {
  font-size: 12px;
  color: var(--text-tertiary);
}

.value {
  margin-top: 4px;
  color: var(--text-primary);
  line-height: 1.4;
  word-break: break-all;
}

.mono {
  font-family: ui-monospace, SFMono-Regular, Menlo, Consolas, monospace;
  font-size: 12px;
}

.session-actions {
  margin-top: 12px;
  display: flex;
  justify-content: flex-end;
}

.main-grid {
  display: grid;
  grid-template-columns: minmax(0, 1.35fr) minmax(320px, 1fr);
  gap: 12px;
  margin-top: 12px;
}

.tree-card {
  min-height: 560px;
}

.tree-list {
  max-height: 620px;
  overflow: auto;
  border: 1px solid var(--border-soft);
  border-radius: var(--radius-md);
  background: var(--surface-1);
  padding: 8px 0;
}

.tree-footer-actions {
  margin-top: 10px;
  display: flex;
  flex-wrap: wrap;
  gap: 8px;
  justify-content: flex-end;
}

.mark-mode-row {
  display: inline-flex;
  width: 100%;
  border: 1px solid var(--border-soft);
  border-radius: var(--radius-md);
  overflow: hidden;
  background: var(--surface-1);
  margin-bottom: 10px;
}

.mark-mode-btn {
  border: 0;
  flex: 1;
  background: transparent;
  color: var(--text-secondary);
  padding: 8px 10px;
  cursor: pointer;
  font-size: 12px;
  transition: all var(--motion-fast) var(--ease-standard);
}

.mark-mode-btn + .mark-mode-btn {
  border-left: 1px solid var(--border-soft);
}

.mark-mode-btn.active {
  background: linear-gradient(140deg, rgb(var(--brand-rgb) / 0.24), rgb(var(--brand-rgb) / 0.1));
  color: var(--brand-700);
}

.tree-row {
  min-height: 34px;
  display: flex;
  align-items: center;
  gap: 6px;
  padding-right: 10px;
  cursor: pointer;
}

.tree-row:hover {
  background: rgb(var(--brand-rgb) / 0.1);
}

.tree-row.selected {
  background: rgb(var(--brand-rgb) / 0.2);
  border-right: 2px solid var(--brand-600);
}

.tree-toggle {
  width: 20px;
  border: 0;
  background: transparent;
  color: var(--text-tertiary);
  cursor: pointer;
  padding: 0;
}

.tree-toggle.placeholder {
  text-align: center;
}

.tree-name {
  font-size: 13px;
  color: var(--text-primary);
  max-width: 260px;
  white-space: nowrap;
  overflow: hidden;
  text-overflow: ellipsis;
}

.side-column {
  display: grid;
  gap: 12px;
}

.selection-info {
  border: 1px dashed var(--border-soft);
  border-radius: var(--radius-md);
  padding: 10px;
  background: var(--surface-1);
  color: var(--text-secondary);
  line-height: 1.65;
  margin-bottom: 10px;
}

.action-buttons {
  display: flex;
  justify-content: flex-start;
  align-items: center;
  min-height: 24px;
}

.assignment-list,
.warning-list {
  border: 1px dashed var(--border-soft);
  border-radius: var(--radius-md);
  background: var(--surface-1);
  padding: 10px;
}

.assignment-item,
.warning-item {
  padding: 6px 0;
  border-bottom: 1px solid var(--border-soft);
}

.assignment-item:last-child,
.warning-item:last-child {
  border-bottom: 0;
}

.assignment-title {
  color: var(--text-strong);
  font-size: 13px;
  margin-bottom: 2px;
}

.result-card {
  margin-top: 12px;
}

.result-actions {
  display: flex;
  flex-wrap: wrap;
  gap: 10px;
}

.commit-summary {
  margin-top: 10px;
  display: flex;
  gap: 14px;
  flex-wrap: wrap;
  color: var(--text-secondary);
  font-size: 13px;
}

.empty-block {
  border: 1px dashed var(--border-soft);
  border-radius: var(--radius-md);
  background: var(--surface-1);
  color: var(--text-tertiary);
  padding: 14px;
}

.empty-block.small {
  padding: 10px;
  font-size: 13px;
}

@media (max-width: 1080px) {
  .main-grid {
    grid-template-columns: 1fr;
  }

  .session-grid {
    grid-template-columns: 1fr;
  }

  .tree-name {
    max-width: 170px;
  }
}

@media (min-width: 641px) {
  .comic-local-import-page {
    padding-inline: 12px;
  }
}

@media (max-width: 640px) {
  .comic-local-import-page {
    padding-bottom: calc(72px + env(safe-area-inset-bottom, 0px));
  }

  .card-surface {
    margin-inline: 10px;
    border-radius: var(--radius-lg);
  }

  .section-title,
  .picker-row,
  .recover-row {
    align-items: flex-start;
    flex-direction: column;
  }

  .mode-btn,
  .mark-mode-btn {
    flex: 1 1 100%;
  }

  .mode-toggle,
  .mark-mode-row {
    display: flex;
    flex-direction: column;
  }

  .mode-btn + .mode-btn,
  .mark-mode-btn + .mark-mode-btn {
    border-left: 0;
    border-top: 1px solid var(--border-soft);
  }

  .switch-desc {
    flex-basis: 100%;
    margin-left: 0;
    text-align: left;
  }

  .tree-card {
    min-height: 420px;
  }

  .tree-list {
    max-height: 52vh;
  }

  .tree-footer-actions .van-button,
  .result-actions .van-button {
    flex: 1 1 100%;
  }
}
</style>
