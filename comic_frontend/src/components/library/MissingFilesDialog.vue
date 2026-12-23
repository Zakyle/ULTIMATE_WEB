<template>
  <UiModal
    :show="show"
    round
    position="bottom"
    :style="{ height: '72%' }"
    :desktop-style="{ width: 'min(640px, calc(100vw - 48px))', height: 'min(72vh, 720px)' }"
    @update:show="emit('update:show', $event)"
  >
    <div class="missing-dialog">
      <header class="missing-header">
        <div>
          <h3>本地文件已失效</h3>
          <p>
            以下{{ typeLabel }}引用的文件已被移动或删除。清理只会移除库里的记录，不会删除磁盘上的任何文件。
            <template v-if="auto">关掉后不再提醒，直到又有新的失效文件。</template>
          </p>
        </div>
        <button type="button" class="missing-close" aria-label="关闭" @click="close">
          <UiIcon name="cross" />
        </button>
      </header>

      <div class="missing-toolbar">
        <UiCheckbox
          :model-value="allSelected"
          :indeterminate="someSelected"
          :disabled="!cleanable.length || !!busy"
          @update:model-value="toggleAll"
        >
          全选（{{ selectedIds.length }}/{{ items.length }}）
        </UiCheckbox>
        <button type="button" class="missing-refresh" :disabled="loading || !!busy" @click="load(true)">
          <UiIcon name="replay" /> 重新检查
        </button>
      </div>

      <div class="missing-body">
        <UiLoading v-if="loading" class="missing-loading" size="24">正在检查本地文件…</UiLoading>
        <div v-else-if="!items.length" class="missing-empty">
          <UiIcon name="passed" />
          <span>没有失效的{{ typeLabel }}，一切正常。</span>
        </div>
        <UiCheckboxGroup v-else v-model="selectedIds" class="missing-list">
          <div
            v-for="item in items"
            :key="item.id"
            class="missing-item"
            :class="{ selected: selectedIds.includes(item.id) }"
            @click="toggleItem(item.id)"
          >
            <UiCheckbox :name="item.id" :disabled="!!busy" @click.stop />
            <span class="missing-main">
              <span class="missing-title">{{ item.title }}</span>
              <span class="missing-meta">
                <span class="missing-badge" :class="item.offline ? 'offline' : item.status">
                  {{ item.offline ? '未连接' : item.status === 'partial' ? '部分失效' : '已失效' }}
                </span>
                {{ item.reason }}
              </span>
              <span v-if="item.location" class="missing-location" :title="item.location">{{ item.location }}</span>
            </span>
          </div>
        </UiCheckboxGroup>
      </div>

      <footer class="missing-footer">
        <span class="missing-tip">
          「部分失效」的视频只会去掉丢失的分P，视频本身保留。
          <template v-if="cleanable.length < items.length">「未连接」的先把磁盘接好再检查，一键清空会跳过它们。</template>
          <button v-if="showSyncLink" type="button" class="missing-link" @click="goSyncSettings">管理同步文件夹</button>
        </span>
        <div class="missing-actions">
          <UiButton size="small" :disabled="!selectedIds.length || !!busy" :loading="busy === 'selected'" @click="cleanSelected">
            删除选中
          </UiButton>
          <UiButton
            size="small"
            type="danger"
            :disabled="!cleanable.length || !!busy"
            :loading="busy === 'all'"
            @click="cleanAll"
          >
            一键清空
          </UiButton>
        </div>
      </footer>
    </div>
  </UiModal>
</template>

<script setup>
import { UiButton, UiCheckbox, UiCheckboxGroup, UiIcon, UiLoading, UiModal } from '@/components/ui'
/**
 * 失效本地文件清理弹窗（本地库漫画 / 视频通用）。
 * 打开时拉取失效列表；清理成功后 emit('cleaned', result)，并广播 MISSING_CLEANED_EVENT，由各页面刷新列表。
 */
import { computed, ref, watch } from 'vue'
import { useRouter } from 'vue-router'
import { showConfirmDialog, showFailToast, showSuccessToast } from '@/composables/vantFeedback'
import { localLibraryApi, MISSING_CLEANED_EVENT } from '@/api/localLibrary'
import { useCacheStore } from '@/stores'

const props = defineProps({
  show: { type: Boolean, default: false },
  contentType: { type: String, default: 'comic' },
  // 已经在「文件夹同步」页里打开时不需要再显示跳转链接
  showSyncLink: { type: Boolean, default: true },
  // 程序自动弹出来的
  auto: { type: Boolean, default: false }
})

const emit = defineEmits(['update:show', 'cleaned'])

const items = ref([])
const selectedIds = ref([])
const loading = ref(false)
const busy = ref('')

const typeLabel = computed(() => (props.contentType === 'video' ? '视频' : '漫画'))
// 磁盘没连上的不参与全选和一键清空，免得误删
const cleanable = computed(() => items.value.filter(item => !item.offline))
const allSelected = computed(() => cleanable.value.length > 0 && cleanable.value.every(item => selectedIds.value.includes(item.id)))
const someSelected = computed(() => selectedIds.value.length > 0 && !allSelected.value)

watch(
  () => props.show,
  (visible) => {
    if (visible) load(false)
  }
)

const router = useRouter()
const cacheStore = useCacheStore()

function close() {
  emit('update:show', false)
}

function goSyncSettings() {
  close()
  router.push({ name: 'ImportCenter', query: { tab: 'sync' } })
}

async function load(refresh) {
  loading.value = true
  try {
    const response = await localLibraryApi.listMissing(props.contentType, { refresh })
    items.value = Array.isArray(response?.data?.items) ? response.data.items : []
    selectedIds.value = selectedIds.value.filter(id => items.value.some(item => item.id === id))
  } catch (error) {
    showFailToast(error?.message || '检查失败')
  } finally {
    loading.value = false
  }
}

function toggleAll(checked) {
  selectedIds.value = checked ? cleanable.value.map(item => item.id) : []
}

function toggleItem(id) {
  if (busy.value) return
  selectedIds.value = selectedIds.value.includes(id)
    ? selectedIds.value.filter(item => item !== id)
    : [...selectedIds.value, id]
}

async function runCleanup(mode, payload, message) {
  try {
    await showConfirmDialog({ title: '清理失效内容', message, confirmButtonText: '清理' })
  } catch {
    return
  }
  busy.value = mode
  try {
    const response = await localLibraryApi.cleanupMissing(props.contentType, payload)
    const result = response?.data || {}
    const parts = []
    if (result.removed_count) parts.push(`移除 ${result.removed_count} 项`)
    if (result.pruned_count) parts.push(`${result.pruned_count} 个视频去掉了失效分P`)
    showSuccessToast(parts.join('，') || '没有需要清理的内容')
    selectedIds.value = []
    // 列表缓存里还有刚清掉的
    if (props.contentType === 'comic') cacheStore.clearCache('list')
    emit('cleaned', result)
    window.dispatchEvent(new CustomEvent(MISSING_CLEANED_EVENT, { detail: { contentType: props.contentType, result } }))
    await load(true)
    if (!items.value.length) close()
  } catch (error) {
    showFailToast(error?.message || '清理失败')
  } finally {
    busy.value = ''
  }
}

function cleanSelected() {
  const count = selectedIds.value.length
  return runCleanup('selected', { ids: [...selectedIds.value] }, `将从库中移除选中的 ${count} 项失效${typeLabel.value}记录（不会删除任何文件），确定吗？`)
}

function cleanAll() {
  return runCleanup('all', { all: true }, `将从库中移除全部 ${cleanable.value.length} 项失效${typeLabel.value}记录（不会删除任何文件），确定吗？`)
}
</script>

<style scoped>
.missing-dialog {
  height: 100%;
  display: flex;
  flex-direction: column;
  text-align: left;
}

.missing-header {
  display: flex;
  align-items: flex-start;
  justify-content: space-between;
  gap: 12px;
  padding: 18px 20px 12px;
}

.missing-header h3 {
  margin: 0 0 6px;
  font-size: 18px;
  font-weight: 700;
  color: var(--text-strong);
}

.missing-header p {
  margin: 0;
  font-size: 13px;
  line-height: 1.5;
  color: var(--text-secondary);
}

.missing-close,
.missing-refresh {
  appearance: none;
  border: none;
  background: transparent;
  color: var(--text-tertiary);
  cursor: pointer;
  font: inherit;
}

.missing-close {
  width: 30px;
  height: 30px;
  border-radius: var(--radius-sm);
  flex-shrink: 0;
  display: inline-flex;
  align-items: center;
  justify-content: center;
}

.missing-close:hover,
.missing-refresh:hover:not(:disabled) {
  background: var(--surface-hover);
  color: var(--text-primary);
}

.missing-toolbar {
  display: flex;
  align-items: center;
  justify-content: space-between;
  padding: 8px 20px;
  border-top: 1px solid var(--border-soft);
  border-bottom: 1px solid var(--border-soft);
  font-size: 13px;
}

.missing-refresh {
  display: inline-flex;
  align-items: center;
  gap: 4px;
  padding: 4px 8px;
  border-radius: var(--radius-sm);
  font-size: 13px;
}

.missing-refresh:disabled {
  opacity: 0.5;
  cursor: default;
}

.missing-body {
  flex: 1;
  min-height: 0;
  overflow-y: auto;
  padding: 10px 14px;
}

.missing-loading,
.missing-empty {
  display: flex;
  align-items: center;
  justify-content: center;
  gap: 8px;
  min-height: 160px;
  color: var(--text-tertiary);
  font-size: 14px;
}

.missing-empty .van-icon,
.missing-empty .ui-icon {
  font-size: 20px;
  color: var(--success, var(--success-500));
}

.missing-list {
  display: grid;
  gap: 6px;
}

.missing-item {
  display: flex;
  align-items: flex-start;
  gap: 10px;
  padding: 10px 12px;
  border: 1px solid var(--border-soft);
  border-radius: var(--radius-md);
  background: var(--surface-1);
  cursor: pointer;
  transition: border-color var(--motion-fast) var(--ease-standard), background-color var(--motion-fast) var(--ease-standard);
}

.missing-item:hover {
  border-color: rgb(var(--brand-rgb) / 0.35);
}

.missing-item.selected {
  border-color: rgb(var(--brand-rgb) / 0.55);
  background: rgb(var(--brand-rgb) / 0.06);
}

.missing-main {
  min-width: 0;
  display: grid;
  gap: 3px;
}

.missing-title {
  font-weight: 650;
  color: var(--text-primary);
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}

.missing-meta {
  display: flex;
  align-items: center;
  gap: 6px;
  font-size: 12px;
  color: var(--text-secondary);
}

.missing-badge {
  flex-shrink: 0;
  padding: 1px 6px;
  border-radius: var(--radius-xs);
  font-size: 11px;
  font-weight: 650;
  background: rgba(229, 72, 77, 0.1);
  color: var(--danger-500);
}

.missing-badge.offline {
  background: rgba(128, 128, 128, 0.16);
  color: var(--text-secondary);
}

.missing-badge.partial {
  background: rgba(255, 151, 106, 0.16);
  color: #d46b08;
}

.missing-location {
  font-size: 11px;
  color: var(--text-tertiary);
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}

.missing-footer {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 12px;
  padding: 12px 20px 16px;
  border-top: 1px solid var(--border-soft);
}

.missing-tip {
  font-size: 12px;
  color: var(--text-tertiary);
}

.missing-link {
  appearance: none;
  border: none;
  background: transparent;
  padding: 0;
  margin-left: 6px;
  font: inherit;
  color: var(--brand, var(--van-primary-color));
  cursor: pointer;
}

.missing-link:hover {
  text-decoration: underline;
}

.missing-actions {
  display: flex;
  gap: 8px;
  flex-shrink: 0;
}

@media (max-width: 640px) {
  .missing-footer {
    flex-direction: column;
    align-items: stretch;
  }

  .missing-actions .van-button {
    flex: 1;
  }
}
</style>
