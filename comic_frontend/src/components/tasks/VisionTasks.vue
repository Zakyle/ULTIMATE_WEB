<template>
  <section v-if="visible" class="vision-tasks">
    <div class="vision-title">
      <UiIcon name="photograph" />
      <span>识图补全</span>
    </div>
    <div class="vision-card">
      <div class="vision-batch">
        <div class="vision-batch-head">
          <strong>批量补全</strong>
          <span>{{ visionBatchSummary }}</span>
        </div>
        <div v-if="visionBatch.total" class="vision-batch-bar">
          <i :style="{ width: visionBatchPercent + '%' }"></i>
        </div>
        <p v-if="visionBatchUsage" class="vision-provider-note">{{ visionBatchUsage }}</p>
        <div class="vision-batch-actions">
          <UiButton
            size="mini"
            type="primary"
            round
            :loading="Boolean(visionBatch.running)"
            :disabled="Boolean(visionBatch.running) || !visionMissingCount"
            @click="startVisionBatchAll"
          >
            批量补全缺失（{{ visionMissingCount }} 本）
          </UiButton>
          <UiButton
            v-if="visionBatch.running"
            size="mini"
            plain
            round
            @click="stopVisionBatchRun"
          >
            停止
          </UiButton>
        </div>
        <p class="vision-provider-note">
          逐本排队跑识图，结果进「待确认草稿」；跑完不会自动写回。顺序按页数从少到多。
        </p>
      </div>
      <div v-if="visionFailures.length" class="vision-failures">
        <div class="vision-batch-head">
          <strong>识图失败</strong>
          <span>{{ visionFailures.length }} 本 · 失败原因见下</span>
        </div>
        <div v-for="failure in visionFailures" :key="failure.comic_id" class="vision-failure">
          <div class="vision-draft-head">
            <strong>{{ failure.title || failure.comic_id }}</strong>
            <span class="vision-draft-meta">{{ failure.at }}</span>
          </div>
          <p class="vision-failure-error">{{ failure.error }}</p>
          <div class="vision-draft-actions">
            <UiButton size="mini" type="primary" round @click="retryVisionDraft(failure)">重试</UiButton>
            <UiButton size="mini" plain round @click="clearVisionFailure(failure)">清除</UiButton>
          </div>
        </div>
      </div>
      <div v-if="visionDrafts.length" class="vision-drafts">
        <div v-for="draft in visionDrafts" :key="draft.comic_id" class="vision-draft">
          <div class="vision-draft-head">
            <strong>{{ draft.current_title || draft.title || draft.comic_id }}</strong>
            <span class="vision-draft-meta">{{ draft.sampled_count || 0 }} 页 · {{ draft.model }}</span>
          </div>
          <p class="vision-draft-text">{{ draft.draft?.vibe || '（没有梗概）' }}</p>
          <p class="vision-draft-text secondary">{{ draft.draft?.catalog || '（没有速览）' }}</p>
          <p class="vision-draft-tags">{{ draftTagText(draft) }}</p>
          <p v-if="draftUsageText(draft)" class="vision-draft-meta">{{ draftUsageText(draft) }}</p>
          <div class="vision-draft-actions">
            <UiButton size="mini" type="primary" round @click="applyVisionDraft(draft)">写回</UiButton>
            <UiButton size="mini" plain round @click="discardVisionDraft(draft)">丢弃</UiButton>
          </div>
        </div>
      </div>
    </div>
  </section>
</template>

<script setup>
import { UiButton, UiIcon } from '@/components/ui'
// 识图补全的批量任务、失败重试和待确认草稿；模型和接口在「系统设置 → 漫画 → 检索方式」里配置
import { computed, onMounted, onUnmounted, ref } from 'vue'
import { showFailToast, showSuccessToast } from '@/composables/vantFeedback'

import { semanticApi } from '@/api/semantic'
import { useRuntimeStore } from '@/stores'

const runtimeStore = useRuntimeStore()
const supported = ref(false)
const configured = ref(false)
const visionDrafts = ref([])
const visionFailures = ref([])
const visionMissing = ref([])
const visionBatch = ref({ running: false, total: 0, done: 0, failed: 0, current: '', error: '', items: [] })
let visionBatchTimer = null

// 没配置过识图、也没有遗留任务时不占地方
const visible = computed(() => supported.value && Boolean(
  configured.value || visionDrafts.value.length || visionFailures.value.length || visionBatch.value?.total
))
const visionMissingCount = computed(() => visionMissing.value.length)
const visionBatchPercent = computed(() => {
  const total = Number(visionBatch.value?.total || 0)
  if (!total) return 0
  const finished = Number(visionBatch.value?.done || 0) + Number(visionBatch.value?.failed || 0)
  return Math.min(100, Math.round((finished / total) * 100))
})
const visionBatchSummary = computed(() => {
  const batch = visionBatch.value || {}
  if (!batch.total) return visionMissingCount.value ? `${visionMissingCount.value} 本待补全` : '暂无需要补全的漫画'
  if (batch.running) {
    return `进行中 ${(batch.done || 0) + (batch.failed || 0)}/${batch.total}${batch.current ? ' · ' + batch.current : ''}`
  }
  const failed = Number(batch.failed || 0)
  return `已完成 ${batch.done || 0}/${batch.total}${failed ? ` · 失败 ${failed}` : ''}`
})
const visionBatchUsage = computed(() => {
  const usage = visionBatch.value?.usage || {}
  const promptTokens = Number(usage.prompt_tokens || 0)
  if (!promptTokens) return ''
  const cached = Number(usage.cached_tokens || 0)
  const percent = Math.round((cached / promptTokens) * 100)
  return `输入 ${promptTokens} tokens · 缓存命中 ${percent}%（${cached}）`
})

function draftUsageText(draft) {
  const usage = draft?.usage || {}
  const promptTokens = Number(usage.prompt_tokens || 0)
  if (!promptTokens) return ''
  const cached = Number(usage.cached_tokens || 0)
  return `${promptTokens} tokens · 缓存命中 ${Math.round((cached / promptTokens) * 100)}%`
}

function draftTagText(draft) {
  const tags = (draft.draft?.tags || []).map(tag => tag.name).filter(Boolean)
  return tags.length ? tags.join('、') : '（没有标签）'
}

async function retryVisionDraft(failure) {
  const comicId = failure?.comic_id
  if (!comicId) return
  try {
    const started = await semanticApi.createDraft(comicId)
    if (started?.code !== 200) {
      showFailToast(started?.msg || '重试失败')
      return
    }
    showSuccessToast('已重新开始识图')
    const deadline = Date.now() + 5 * 60 * 1000
    while (Date.now() < deadline) {
      await new Promise(resolve => setTimeout(resolve, 3000))
      const res = await semanticApi.getDraft(comicId)
      const data = res?.data || {}
      if (data.draft) {
        showSuccessToast('草稿已生成')
        break
      }
      const state = data.state || {}
      if (!state.running && data.failure) {
        showFailToast(`仍然失败：${data.failure.error}`)
        break
      }
    }
    await Promise.all([loadDrafts(), loadVisionMissing()])
  } catch {
    showFailToast('重试失败')
  }
}

async function clearVisionFailure(failure) {
  try {
    const res = await semanticApi.clearVisionFailure(failure.comic_id)
    if (res?.code === 200) {
      await loadDrafts()
    }
  } catch {
    showFailToast('清除失败')
  }
}

async function loadVisionMissing() {
  try {
    const res = await semanticApi.listVisionMissing(true)
    if (res?.code === 200) {
      visionMissing.value = res.data?.items || []
    }
  } catch {
    visionMissing.value = []
  }
}

async function loadVisionBatch() {
  try {
    const res = await semanticApi.getVisionBatch()
    if (res?.code === 200) {
      visionBatch.value = res.data || visionBatch.value
      if (visionBatch.value?.running) {
        startVisionBatchPolling()
      }
    }
  } catch {
    // 忽略
  }
}

function startVisionBatchPolling() {
  if (visionBatchTimer) return
  visionBatchTimer = setInterval(async () => {
    try {
      const res = await semanticApi.getVisionBatch()
      if (res?.code === 200) {
        visionBatch.value = res.data || visionBatch.value
      }
      if (!visionBatch.value?.running) {
        stopVisionBatchPolling()
        await Promise.all([loadDrafts(), loadVisionMissing()])
      }
    } catch {
      // 单次失败不打断轮询
    }
  }, 3000)
}

function stopVisionBatchPolling() {
  if (visionBatchTimer) {
    clearInterval(visionBatchTimer)
    visionBatchTimer = null
  }
}

async function startVisionBatchAll() {
  try {
    const res = await semanticApi.startVisionBatch({ only_missing: true })
    if (res?.code === 200) {
      visionBatch.value = res.data || visionBatch.value
      if (visionBatch.value?.running) {
        showSuccessToast(`已开始批量补全 ${visionBatch.value.total} 本`)
        startVisionBatchPolling()
      } else {
        showFailToast(res?.msg || '没有需要补全的漫画')
      }
    } else {
      showFailToast(res?.msg || '启动批量补全失败')
    }
  } catch {
    showFailToast('启动批量补全失败')
  }
}

async function stopVisionBatchRun() {
  try {
    const res = await semanticApi.stopVisionBatch()
    if (res?.code === 200) {
      showSuccessToast('已请求停止，当前这本跑完就停')
    }
  } catch {
    showFailToast('停止失败')
  }
}

async function applyVisionDraft(draft) {
  try {
    const res = await semanticApi.applyDraft(draft.comic_id)
    if (res?.code === 200) {
      showSuccessToast('已写回漫画元数据')
      await loadDrafts()
    } else {
      showFailToast(res?.msg || '写回失败')
    }
  } catch {
    showFailToast('写回失败')
  }
}

async function discardVisionDraft(draft) {
  try {
    const res = await semanticApi.deleteDraft(draft.comic_id)
    if (res?.code === 200) {
      showSuccessToast('草稿已丢弃')
      await loadDrafts()
    }
  } catch {
    showFailToast('丢弃草稿失败')
  }
}

async function loadDrafts() {
  try {
    const res = await semanticApi.listDrafts()
    if (res?.code === 200) {
      visionDrafts.value = res.data?.drafts || []
      visionFailures.value = res.data?.failures || []
      configured.value = Boolean(res.data?.status?.configured)
    }
  } catch {
    visionDrafts.value = []
  }
}

onMounted(async () => {
  try {
    await runtimeStore.fetchRuntime()
  } catch {
    // 读取失败按电脑端处理
  }
  if (runtimeStore.isMobileCore) return
  supported.value = true
  await Promise.all([loadDrafts(), loadVisionMissing(), loadVisionBatch()])
})

onUnmounted(stopVisionBatchPolling)
</script>

<style scoped>
.vision-tasks {
  margin-bottom: 18px;
}

.vision-title {
  display: flex;
  align-items: center;
  gap: 6px;
  margin-bottom: 12px;
  font-size: 15px;
  font-weight: 600;
  color: var(--text-strong);
}

.vision-card {
  padding-top: 12px;
  border: 1px solid var(--border-soft);
  border-radius: var(--radius-lg);
  background: var(--surface-2);
  box-shadow: var(--shadow-sm);
}

.vision-drafts {
  display: flex;
  flex-direction: column;
  gap: 12px;
  padding: 4px 16px 16px;
}

.vision-batch {
  padding: 4px 16px 12px;
}

.vision-batch-head {
  display: flex;
  align-items: baseline;
  justify-content: space-between;
  gap: 12px;
  color: var(--text-strong);
  font-size: 14px;
}

.vision-batch-head span {
  color: var(--text-tertiary);
  font-size: 12px;
}

.vision-batch-bar {
  height: 4px;
  margin: 8px 0 10px;
  border-radius: var(--radius-full);
  background: var(--border-soft, rgba(0, 0, 0, 0.08));
  overflow: hidden;
}

.vision-batch-bar i {
  display: block;
  height: 100%;
  background: var(--brand-600, #8a6f52);
  transition: width 0.3s ease;
}

.vision-batch-actions {
  display: flex;
  gap: 8px;
}

.vision-failures {
  padding: 4px 16px 12px;
}

.vision-failure {
  margin-top: 10px;
  padding: 12px 14px;
  border: 1px solid rgba(180, 84, 63, 0.24);
  border-radius: var(--radius-lg);
  background: rgba(180, 84, 63, 0.04);
}

.vision-failure-error {
  margin: 0 0 10px;
  color: #b4543f;
  font-size: 13px;
  line-height: 1.6;
  word-break: break-word;
}

.vision-draft {
  border: 1px solid var(--border-soft, rgba(0, 0, 0, 0.08));
  border-radius: var(--radius-lg);
  padding: 12px 14px;
  background: var(--surface-muted, rgba(0, 0, 0, 0.02));
}

.vision-draft-head {
  display: flex;
  align-items: baseline;
  justify-content: space-between;
  gap: 12px;
  margin-bottom: 6px;
}

.vision-draft-head strong {
  color: var(--text-strong);
  font-size: 14px;
  font-weight: 500;
}

.vision-draft-meta {
  color: var(--text-tertiary);
  font-size: 12px;
}

.vision-draft-text {
  margin: 0 0 6px;
  color: var(--text-secondary, var(--text-strong));
  font-size: 13px;
  line-height: 1.65;
}

.vision-draft-text.secondary,
.vision-draft-tags {
  color: var(--text-tertiary);
  font-size: 13px;
  line-height: 1.6;
}

.vision-draft-tags {
  margin: 0 0 10px;
}

.vision-draft-actions {
  display: flex;
  gap: 8px;
}

.vision-provider-note {
  margin: 8px 0;
  color: var(--text-tertiary);
  font-size: 12px;
  line-height: 1.6;
}
</style>
