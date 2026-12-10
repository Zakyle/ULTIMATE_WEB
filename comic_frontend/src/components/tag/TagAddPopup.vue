<template>
  <AdaptiveSheet
    :show="show"
    title="添加标签"
    primary-text="添加"
    :busy="adding"
    round
    position="bottom"
    :style="{ height: '50%' }"
    @update:show="emit('update:show', $event)"
    @primary="submit"
  >
    <div class="tag-add-popup">
      <van-nav-bar v-if="!desktopUi" title="添加标签" left-text="取消" @click-left="close" />
      <div class="tag-add-content">
        <FTextBox
          v-if="desktopUi"
          v-model="keyword"
          glyph="&#xE721;"
          placeholder="搜索已有标签，或输入新标签"
          aria-label="搜索或新建标签"
          clearable
        />
        <van-search
          v-else
          v-model="keyword"
          shape="round"
          placeholder="搜索已有标签，或输入新标签"
          clearable
          @search="submit"
        />
        <div v-if="options.length > 0" class="tag-option-list">
          <button
            v-for="tag in options"
            :key="tag.id"
            type="button"
            class="tag-option"
            :disabled="adding"
            @click="addExisting(tag)"
          >
            <span class="tag-option-name">{{ tag.name }}</span>
            <span class="tag-option-count">{{ tag[countField] || 0 }} 项</span>
          </button>
        </div>
        <div v-else class="tag-option-empty">
          {{ keyword.trim() ? '没有匹配的已有标签，可直接新建。' : '输入关键词后会实时显示可选标签。' }}
        </div>
        <van-button v-if="!desktopUi" type="primary" block :loading="adding" class="tag-add-submit" @click="submit">
          添加
        </van-button>
      </div>
    </div>
  </AdaptiveSheet>
</template>

<script setup>
import AdaptiveSheet from '@/components/common/AdaptiveSheet.vue'
import FTextBox from '@/desktop/ui/FTextBox.vue'
import { desktopUi } from '@/desktop/desktopUi'
/**
 * 详情页「添加标签」弹窗（漫画 / 视频 / 推荐通用）。
 *
 * 弹窗负责：搜索过滤、重名校验、命中已有标签直接绑定、否则先建标签再绑定、提示与关闭。
 * 页面只需提供 bind(tagId, { created })：完成绑定并刷新详情；失败时抛错，错误信息会提示给用户。
 */
import { computed, ref, watch } from 'vue'
import { showFailToast, showSuccessToast } from '@/composables/vantFeedback'
import { tagApi } from '@/api/tag'

const props = defineProps({
  show: { type: Boolean, default: false },
  /** 可选标签（同类内容的全部标签） */
  tags: { type: Array, default: () => [] },
  /** 当前条目已有的标签对象，用于重名判断和排除 */
  currentTags: { type: Array, default: () => [] },
  /** 当前条目已有的标签 id（有些接口只返回 id） */
  currentTagIds: { type: Array, default: () => [] },
  /** 'comic' | 'video'：决定新建标签的类型和计数字段 */
  contentType: { type: String, default: 'comic' },
  bind: { type: Function, required: true }
})

const emit = defineEmits(['update:show'])

const keyword = ref('')
const adding = ref(false)

const countField = computed(() => (props.contentType === 'video' ? 'video_count' : 'comic_count'))

const currentIdSet = computed(() => {
  const ids = [
    ...props.currentTagIds.map(item => (item && typeof item === 'object' ? item.id : item)),
    ...props.currentTags.map(tag => tag?.id)
  ]
  return new Set(ids.filter(Boolean).map(String))
})

const candidates = computed(() =>
  props.tags.filter(tag => tag?.id && !currentIdSet.value.has(String(tag.id)))
)

const options = computed(() => {
  const term = keyword.value.trim().toLowerCase()
  return candidates.value
    .filter(tag => !term || String(tag.name || '').toLowerCase().includes(term))
    .slice(0, 32)
})

watch(
  () => props.show,
  (visible) => {
    if (visible) {
      keyword.value = ''
    }
  }
)

function close() {
  emit('update:show', false)
}

function normalizeName(name) {
  return String(name || '').trim().toLowerCase()
}

async function runBind(tagId, created) {
  adding.value = true
  try {
    await props.bind(tagId, { created })
    keyword.value = ''
    close()
    showSuccessToast('标签已添加')
  } catch (error) {
    console.error('添加标签失败:', error)
    showFailToast(error?.message || '添加失败')
  } finally {
    adding.value = false
  }
}

function addExisting(tag) {
  if (adding.value || !tag?.id || currentIdSet.value.has(String(tag.id))) return
  return runBind(tag.id, false)
}

/** 新建标签；若已存在（创建接口报错）则按名称回查 id */
async function createTag(name) {
  try {
    const res = await tagApi.add(name, props.contentType)
    const tagId = res?.data?.tag_id || res?.data?.id
    if (res?.code === 200 && tagId) return tagId
  } catch (_) {
    // 落到下面按名称查找
  }
  try {
    const listRes = await tagApi.list(props.contentType)
    const found = (listRes?.data || []).find(tag => normalizeName(tag.name) === normalizeName(name))
    return found?.id || null
  } catch (_) {
    return null
  }
}

async function submit() {
  if (adding.value) return
  const name = keyword.value.trim()
  if (!name) {
    showFailToast('请输入标签名称')
    return
  }
  if (props.currentTags.some(tag => normalizeName(tag?.name) === normalizeName(name))) {
    showFailToast('标签已存在')
    return
  }
  const existing = candidates.value.find(tag => normalizeName(tag.name) === normalizeName(name))
  if (existing) {
    await addExisting(existing)
    return
  }

  adding.value = true
  let tagId = null
  try {
    tagId = await createTag(name)
  } finally {
    adding.value = false
  }
  if (!tagId) {
    showFailToast('标签创建失败')
    return
  }
  await runBind(tagId, true)
}
</script>

<style scoped>
.tag-add-popup {
  height: 100%;
  display: flex;
  flex-direction: column;
  text-align: left;
}

.tag-add-content {
  flex: 1;
  min-height: 0;
  display: flex;
  flex-direction: column;
  padding: 16px;
}

.tag-add-content :deep(.van-search) {
  padding: 0;
  background: transparent;
}

.tag-add-content :deep(.van-search__content) {
  background: var(--surface-1);
  border: 1px solid var(--border-soft);
}

.tag-option-list {
  display: grid;
  align-content: start;
  gap: 8px;
  margin-top: 12px;
  min-height: 0;
  overflow-y: auto;
}

.tag-option {
  appearance: none;
  border: 1px solid var(--border-soft);
  border-radius: var(--radius-md);
  background: var(--surface-1);
  color: var(--text-primary);
  padding: 10px 12px;
  display: flex;
  justify-content: space-between;
  align-items: center;
  gap: 10px;
  font: inherit;
  cursor: pointer;
  text-align: left;
  transition: border-color 0.15s ease, background 0.15s ease;
}

.tag-option:hover:not(:disabled) {
  border-color: var(--accent, var(--van-primary-color));
}

.tag-option:disabled {
  cursor: progress;
  opacity: 0.6;
}

.tag-option-name {
  font-weight: 700;
  min-width: 0;
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}

.tag-option-count,
.tag-option-empty {
  color: var(--text-tertiary);
  font-size: 12px;
}

.tag-option-count {
  flex-shrink: 0;
}

.tag-option-empty {
  padding: 16px 2px 4px;
  text-align: center;
}

.tag-add-submit {
  margin-top: 12px;
  flex-shrink: 0;
}
</style>
