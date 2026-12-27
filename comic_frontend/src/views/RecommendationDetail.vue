<template>
  <div
    class="comic-detail recommendation-detail desktop-page-shell f-detail"
    :class="{ 'has-tint': coverTint }"
    :style="tintStyle(coverTint)"
  >
    <UiNavBar title="预览漫画详情" left-text="返回" left-arrow @click-left="$router.back()">
      <template #right>
        <UiIcon
          :name="isFavorited ? 'star' : 'star-o'"
          class="nav-icon"
          :class="{ active: isFavorited }"
          @click="handleToggleFavorite"
          :title="isFavorited ? '取消收藏' : '收藏'"
        />
        <UiIcon
          name="ellipsis"
          class="nav-icon"
          @click="openMore"
          title="更多操作"
        />
      </template>
    </UiNavBar>

    <div v-if="isLoading" class="detail-skeleton" aria-busy="true">
      <div class="ui-skeleton detail-skeleton__cover" />
      <div class="detail-skeleton__lines">
        <div class="ui-skeleton detail-skeleton__line" style="width: 62%; height: 26px" />
        <div class="ui-skeleton detail-skeleton__line" style="width: 30%" />
        <div class="ui-skeleton detail-skeleton__line" style="width: 46%" />
        <div class="ui-skeleton detail-skeleton__line" style="width: 180px; height: 44px; border-radius: 12px; margin-top: 24px" />
      </div>
    </div>

    <EmptyState
      v-else-if="!recommendation"
      title="预览漫画不存在"
      description="它可能已被删除，或链接已失效"
    />

    <div v-else class="detail-content">
      <section class="hero" :style="{ '--hero-cover': heroCoverUrl ? `url(&quot;${heroCoverUrl}&quot;)` : 'none' }">
        <div class="hero-backdrop" aria-hidden="true" />

        <div class="hero-cover">
          <UiImage
            :src="heroCoverUrl"
            fit="cover"
            class="cover"
            lazy-load
            @click="canRead ? startReading() : openSource()"
          >
            <template #loading>
              <UiLoading class="loading" />
            </template>
          </UiImage>
          <span class="source-badge source-badge--preview">预览库</span>
          <div v-if="canRead && progressPercent > 0" class="cover-progress" aria-hidden="true">
            <i :style="{ width: `${progressPercent}%` }" />
          </div>
        </div>

        <div class="hero-body">
          <div class="hero-eyebrow">
            <span v-if="platformLabel" class="eyebrow-chip">{{ platformLabel }}</span>
            <router-link
              v-if="recommendation.library_presence?.id"
              class="eyebrow-chip eyebrow-chip--local"
              title="本地库已有这部作品，点击打开"
              :to="{ name: 'ComicDetail', params: { id: recommendation.library_presence.id } }"
            >本地库</router-link>
            <ReadingStatusChip :status="readingStatus" @change="changeReadingStatus" />
            <UiIcon name="edit" class="info-edit-btn" title="编辑信息" @click="openEdit" />
          </div>

          <h1 class="title">{{ recommendation.title }}</h1>
          <p v-if="subTitle" class="title-sub">{{ subTitle }}</p>

          <div class="author-row">
            <button v-if="recommendation.author" type="button" class="author-chip" @click="filterByAuthor(recommendation.author)">
              <span class="author-avatar">{{ String(recommendation.author).slice(0, 1) }}</span>
              <span class="author-name">{{ recommendation.author }}</span>
            </button>
            <span v-else class="author-unknown">未知作者</span>
            <UiButton
              v-if="recommendation.author && !isSubscribed"
              size="mini"
              type="primary"
              plain
              :loading="subscribing"
              @click="subscribeAuthor"
            >
              订阅作者
            </UiButton>
            <span v-else-if="recommendation.author && isSubscribed" class="subscribed-tag">已订阅</span>
          </div>

          <div class="stat-row">
            <div v-for="stat in heroStats" :key="stat.label" class="stat">
              <span class="stat-value">{{ stat.value }}</span>
              <span class="stat-label">{{ stat.label }}</span>
            </div>
          </div>

          <div v-if="canRead" class="hero-progress" :title="`阅读进度 ${progressPercent}%`">
            <div class="hero-progress__head">
              <span>阅读进度</span>
              <span class="hero-progress__text">
                {{ recommendation.current_page || 0 }} / {{ recommendation.total_page || 0 }} 页 · {{ progressPercent }}%
              </span>
            </div>
            <div class="hero-progress__track">
              <div class="hero-progress__bar" :style="{ width: `${progressPercent}%` }" />
            </div>
          </div>

          <div class="hero-actions">
            <UiButton v-if="canRead" type="primary" class="read-button" @click="startReading">
              <span class="read-button__inner">
                <AppIcon name="play" :size="14" />
                {{ readButtonText }}
              </span>
            </UiButton>
            <template v-else>
              <UiButton v-if="sourcePageUrl" type="primary" class="read-button" @click="openSource">
                <span class="read-button__inner">
                  <AppIcon name="external" :size="14" />
                  去 {{ sourceLabel }} 看
                </span>
              </UiButton>
              <p class="read-note">{{ sourceLabel }} 只提供资料和封面，不能在这里看，也不能导入本地库</p>
            </template>
            <div class="detail-action-strip">
              <UiButton
                size="small"
                plain
                class="favorite-action"
                :class="{ 'is-active': isFavorited }"
                :icon="isFavorited ? 'star' : 'star-o'"
                :loading="favoriteLoading"
                @click="handleToggleFavorite"
              >
                {{ isFavorited ? '已收藏' : '收藏' }}
              </UiButton>
              <UiButton size="small" plain icon="records-o" @click="openListManager">
                加入清单
              </UiButton>
              <UiButton v-if="canRead" size="small" plain icon="down" :loading="migratingToLocal" @click="handleMigrateToLocal">
                导入本地库
              </UiButton>
              <UiButton size="small" plain type="danger" icon="delete-o" @click="handleMoveToTrash">
                删除
              </UiButton>
              <!-- 桌面版没有顶栏，顶栏「更多」里的操作放到这里 -->
              <UiButton
                v-if="desktopUi"
                size="small"
                plain
                icon="ellipsis"
                class="more-action"
                title="更多操作"
                @click="openMore"
              />
            </div>
          </div>
        </div>
      </section>

      <div class="detail-body">
        <div class="detail-main">
          <section v-if="recommendation.desc" class="panel">
            <h2 class="section-title">简介</h2>
            <p class="desc">{{ recommendation.desc }}</p>
          </section>

          <section class="panel">
            <div class="section-heading">
              <h2 class="section-title">标签</h2>
              <span v-if="recommendation.tags && recommendation.tags.length" class="section-hint">{{ recommendation.tags.length }} 个</span>
            </div>
            <div class="tags-container">
              <UiTag
                v-for="tag in recommendation.tags"
                :key="tag.id"
                size="medium"
                type="primary"
                plain
                class="tag tag-filter-link"
                tabindex="0"
                role="link"
                :title="`点击筛选「${tag.name}」`"
                @keydown.enter="filterByTag(tag.id)"
                :closeable="showTagRemove"
                @click="filterByTag(tag.id)"
                @close="handleRemoveTag(tag)"
              >
                {{ tag.name }}
              </UiTag>
              <span v-if="!recommendation.tags || recommendation.tags.length === 0" class="tags-empty">暂无标签</span>
              <button type="button" class="tag-tool" title="添加标签" @click="openAddTagPopup">
                <UiIcon name="plus" />
              </button>
              <button
                v-if="recommendation.tags && recommendation.tags.length > 0"
                type="button"
                class="tag-tool tag-tool--danger"
                :class="{ 'is-active': showTagRemove }"
                title="移除标签"
                @click="showTagRemove = !showTagRemove"
              >
                <UiIcon name="minus" />
              </button>
            </div>
          </section>

          <section v-if="previewImages.length > 0" class="panel">
            <div class="section-heading">
              <h2 class="section-title">内容预览</h2>
              <span class="section-hint">{{ previewImages.length }} 张</span>
            </div>
            <div class="preview-grid">
              <div
                v-for="(url, index) in previewImages"
                :key="index"
                class="preview-item"
                @click="previewImage(index)"
              >
                <img :src="pagePreviewUrl(url)" class="preview-image" loading="lazy" />
                <span class="preview-page">P{{ recommendation.preview_pages?.[index] ?? index + 1 }}</span>
              </div>
            </div>
          </section>
        </div>

        <aside class="detail-side">
          <section class="panel score-panel">
            <div class="section-heading">
              <h2 class="section-title">我的评分</h2>
            </div>
            <MyScoreRate v-model="scoreValue" :clearable="true" class="score-rate" @change="handleScoreChange" />
          </section>

          <section class="panel">
            <h2 class="section-title">详细信息</h2>
            <dl class="info-grid">
              <div v-for="row in infoRows" :key="row.label" class="info-row">
                <dt class="info-label">{{ row.label }}</dt>
                <dd class="info-value" :class="{ 'info-value--mono': row.mono }">
                  <span v-if="row.kind === 'lists'" class="list-chips">
                    <button
                      v-for="list in row.lists"
                      :key="list.id"
                      type="button"
                      class="list-chip"
                      @click="router.push({ name: 'ListDetail', params: { id: list.id } })"
                    >
                      {{ list.name }}
                    </button>
                  </span>
                  <template v-else>
                    <span class="info-text" :title="row.value">{{ row.value }}</span>
                    <span v-if="row.hint" class="info-hint">{{ row.hint }}</span>
                  </template>
                </dd>
              </div>
            </dl>
          </section>
        </aside>
      </div>

      <UiImagePreview
        v-model:show="showPreview"
        :images="previewImages"
        :start-position="previewIndex"
        :closeable="true"
        close-icon="close"
        @change="onPreviewChange"
      />
    </div>

    <UiActionSheet
      v-model:show="showActionSheet"
      :actions="actions"
      @select="onActionSelect"
    />

    <ComicEditDialog
      v-if="desktopUi"
      v-model:show="showEditPopup"
      v-model:form="editForm"
      :comic="recommendation"
      :cover-url="recommendationCoverUrl"
      :saving="savingEdit"
      @save="saveEdit"
    />
    <AdaptiveSheet
      v-else
      v-model:show="showEditPopup"
      position="bottom"
      round
      :style="{ height: '60%' }"
    >
      <div class="edit-popup">
        <UiNavBar title="编辑漫画信息">
          <template #right>
            <UiButton type="primary" size="small" @click="saveEdit">保存</UiButton>
          </template>
        </UiNavBar>

        <UiCellGroup inset>
          <UiField v-model="editForm.title" label="标题" placeholder="请输入标题" />
          <UiField v-model="editForm.author" label="作者" placeholder="请输入作者" />
          <UiField
            v-model="editForm.desc"
            label="简介"
            type="textarea"
            rows="3"
            placeholder="请输入简介"
          />
        </UiCellGroup>
      </div>
    </AdaptiveSheet>

    <AdaptiveSheet
      v-model:show="showListPopup"
      position="bottom"
      round
      :style="{ height: '50%' }"
      title="加入清单"
      primary-text="保存"
      @primary="addToLists"
    >
      <div class="list-popup">
        <UiNavBar v-if="!desktopUi" title="加入清单" left-text="取消" @click-left="showListPopup = false" />

        <UiCheckboxGroup v-model="selectedListIds">
          <UiCellGroup inset>
            <UiCell
              v-for="list in customLists"
              :key="list.id"
              clickable
              @click="toggleListItem(list.id)"
            >
              <template #title>
                <span>{{ list.name }}</span>
                <span class="list-count">({{ list.comic_count || 0 }})</span>
              </template>
              <template #right-icon>
                <UiCheckbox :name="list.id" @click.stop />
              </template>
            </UiCell>
          </UiCellGroup>
        </UiCheckboxGroup>

        <div v-if="!desktopUi" class="list-action">
          <UiButton type="primary" block @click="addToLists">保存</UiButton>
        </div>
      </div>
    </AdaptiveSheet>

    <TagAddPopup
      v-model:show="showAddTag"
      :tags="allTags"
      :current-tags="recommendation?.tags || []"
      :current-tag-ids="recommendation?.tag_ids || []"
      content-type="comic"
      :bind="bindTagToCurrent"
    />

  </div>
</template>

<script setup>
import { useForeground } from '@/composables/useForeground'
import { useCacheStore } from '@/stores/cache'
import { UiActionSheet, UiButton, UiCell, UiCellGroup, UiCheckbox, UiCheckboxGroup, UiField, UiIcon, UiImage, UiImagePreview, UiLoading, UiNavBar, UiTag } from '@/components/ui'
import { desktopUi } from '@/desktop/desktopUi'
import { showActionMenu } from '@/desktop/ui/overlays'
import ComicEditDialog from '@/desktop/ComicEditDialog.vue'
import ReadingStatusChip from '@/components/common/ReadingStatusChip.vue'
import AdaptiveSheet from '@/components/common/AdaptiveSheet.vue'
import { useComicDetail } from '@/composables/useComicDetail'
import TagAddPopup from '@/components/tag/TagAddPopup.vue'
import MyScoreRate from '@/components/common/MyScoreRate.vue'
import AppIcon from '@/components/common/AppIcon.vue'
import EmptyState from '@/components/common/EmptyState.vue'
import { ref, onMounted, onUnmounted, computed, watch } from 'vue'
import { useRoute, useRouter } from 'vue-router'
import { useRecommendationStore, useTagStore, useListStore } from '@/stores'
import { showSuccessToast, showFailToast, showConfirmDialog } from '@/composables/vantFeedback'
import { detailCoverThumbnail, pagePreviewUrl } from '@/api/image'
import { applyReadingState, getCoverUrl, comicReadingStatus, READING_STATUS_LABELS, READING_ACTION_LABELS, readingAction, formatDateTime, formatRelativeTime } from '@/utils'
import { useCoverTint, tintStyle } from '@/desktop/coverTint'

const route = useRoute()
const router = useRouter()
const recommendationStore = useRecommendationStore()
const tagStore = useTagStore()
const listStore = useListStore()

// ============ State ============
const recommendation = ref(null)

// 与另一个漫画详情页共用的部分
const {
  showListPopup,
  showAddTag,
  allTags,
  selectedListIds,
  favoriteLoading,
  subscribing,
  isSubscribed,
  repairCoverLoading,
  customLists,
  isFavorited,
  progressPercent,
  fetchAllTags,
  recordReadingHistory,
  checkSubscriptionStatus,
  subscribeAuthor,
  filterByTag,
  filterByAuthor,
  handleRepairCover,
  openAddTagPopup,
  bindTagToCurrent,
  handleRemoveTag,
  handleMoveToTrash,
  handleToggleFavorite,
  toggleListItem,
  openListManager,
  addToLists
} = useComicDetail({
  media: recommendation,
  store: recommendationStore,
  source: () => 'preview',
  recordSource: 'preview',
  repairCoverMessage: '将只修复当前预览漫画的封面，可能会联网重新下载封面，确定继续吗？',
  reload: () => fetchDetail(),
  invalidate: () => recommendationStore.clearCache('detail', recommendation.value.id)
})
const isLoading = ref(true)
const showActionSheet = ref(false)

// 桌面版「更多」弹下拉菜单，手机版用底部动作面板
function openMore(event) {
  if (desktopUi.value) showActionMenu(event.currentTarget, actions.value, onActionSelect)
  else showActionSheet.value = true
}
const showPreview = ref(false)
const previewIndex = ref(0)
const scoreValue = ref(null)
const showTagRemove = ref(false)
const updateLoading = ref(false)
const migratingToLocal = ref(false)
const showEditPopup = ref(false)

const savingEdit = ref(false)
const editForm = ref({
  title: '',
  author: '',
  desc: '',
  readingStatus: 'unread'
})

// 来源只能查资料（如 E-Hentai）：取不到正文，改成去来源站看
const canRead = computed(() => recommendation.value?.can_read_online !== false)
const sourcePageUrl = computed(() => String(recommendation.value?.source_page_url || ''))
const sourceLabel = computed(() => recommendation.value?.source_page_label || platformLabel.value || '来源站')

function openSource() {
  if (!sourcePageUrl.value) return
  const link = document.createElement('a')
  link.href = sourcePageUrl.value
  link.target = '_blank'
  link.rel = 'noopener noreferrer'
  link.click()
}

const actions = computed(() => [
  ...(canRead.value ? [{ name: '检查更新', value: 'check_update', loading: updateLoading.value }] : []),
  { name: '修复封面', value: 'repair_cover', loading: repairCoverLoading.value },
  ...(canRead.value ? [{ name: '导入本地库', value: 'migrate_to_local', loading: migratingToLocal.value }] : []),
  { name: '移入回收站', value: 'trash', color: 'var(--danger-500)' }
])

// ============ Computed ============
const recommendationId = computed(() => route.params.id)

const previewImages = computed(() => {
  if (!recommendation.value || !recommendation.value.preview_image_urls) return []
  return recommendation.value.preview_image_urls.map(url => getCoverUrl(url))
})

const recommendationCoverUrl = computed(() => {
  if (!recommendation.value) return ''
  return getCoverUrl(recommendation.value.cover_url || recommendation.value.cover_path)
})
const heroCoverUrl = computed(() => detailCoverThumbnail(recommendation.value) || recommendationCoverUrl.value)

const readButtonText = computed(() => {
  const action = readingAction(recommendation.value)
  const label = READING_ACTION_LABELS[action]
  return action === 'continue' ? `${label} · 第 ${recommendation.value.current_page} 页` : label
})
const readingStatus = computed(() => (recommendation.value ? comicReadingStatus(recommendation.value) : 'unread'))

const platformLabel = computed(() => String(recommendation.value?.plugin_name || recommendation.value?.platform || '').trim())

const subTitle = computed(() => {
  const jp = String(recommendation.value?.title_jp || '').trim()
  return jp && jp !== String(recommendation.value?.title || '').trim() ? jp : ''
})

const sizeLabel = computed(() =>
  Number(recommendation.value?.storage_size_bytes || 0) > 0 ? recommendation.value.storage_size_label || '' : ''
)

const heroStats = computed(() => {
  const item = recommendation.value
  if (!item) return []
  const score = Number(item.score || 0)
  const stats = [
    { label: '页数', value: item.total_page || 0 },
    { label: '评分', value: score > 0 ? (Number.isInteger(score) ? score : score.toFixed(1)) : '—' }
  ]
  if (sizeLabel.value) stats.push({ label: '缓存', value: sizeLabel.value })
  stats.push({ label: '最近阅读', value: item.last_read_time ? formatRelativeTime(item.last_read_time) : '从未' })
  return stats
})

const FAVORITE_LIST_IDS = new Set(['list_favorites_comic', 'list_favorites_video'])
const memberLists = computed(() => {
  const ids = Array.isArray(recommendation.value?.list_ids) ? recommendation.value.list_ids : []
  if (!ids.length) return []
  const byId = new Map((listStore.lists || []).map((list) => [list.id, list]))
  return ids
    .filter((id) => !FAVORITE_LIST_IDS.has(id))
    .map((id) => byId.get(id))
    .filter(Boolean)
    .map((list) => ({ id: list.id, name: list.name }))
})

const infoRows = computed(() => {
  const item = recommendation.value
  if (!item) return []
  const rows = []
  const push = (row) => {
    if (row.kind === 'lists' ? row.lists?.length : String(row.value ?? '').trim()) rows.push(row)
  }
  push({ label: '原标题', value: subTitle.value })
  push({ label: '作者', value: item.author })
  push({ label: '语言', value: item.language })
  push({ label: '上传时间', value: String(item.date || '').slice(0, 10) })
  push({ label: '来源', value: platformLabel.value || '预览库' })
  push({ label: 'ID', value: item.id, mono: true })
  push({ label: '页数', value: item.total_page ? `${item.total_page} 页` : '' })
  push({
    label: '缓存',
    value: [item.storage_file_count ? `${item.storage_file_count} 个文件` : '', sizeLabel.value].filter(Boolean).join(' · ')
  })
  push({
    label: '收录于',
    value: item.create_time ? formatDateTime(item.create_time) : '',
    hint: item.create_time ? formatRelativeTime(item.create_time) : ''
  })
  push({ label: '最近阅读', value: item.last_read_time ? formatDateTime(item.last_read_time) : '从未阅读' })
  push({ label: '清单', kind: 'lists', lists: memberLists.value })
  return rows
})

const coverTint = useCoverTint(() => (desktopUi.value ? heroCoverUrl.value : ''))

// ============ Methods ============

/** 只更新读到哪里：别的设备可能读过，缓存里的是旧的 */
async function refreshReading() {
  const latest = await recommendationStore.fetchRecommendationDetail(recommendationId.value, true)
  if (latest && recommendation.value?.id === latest.id) applyReadingState(recommendation.value, latest)
}
useForeground(refreshReading)

async function fetchDetail() {
  const id = recommendationId.value
  isLoading.value = String(recommendation.value?.id ?? '') !== String(id)

  try {
    const cached = Boolean(useCacheStore().getRecommendationDetailCache(id))
    const detail = await recommendationStore.fetchRecommendationDetail(id)
    if (cached) void refreshReading()
    if (detail) {
      recommendation.value = detail
      recordReadingHistory(detail)
      scoreValue.value = detail.score ?? null
      void checkSubscriptionStatus()
    }
  } catch (error) {
    console.error('获取预览漫画详情失败:', error)
  } finally {
    isLoading.value = false
  }
}

/**
 * 开始阅读
 */
function startReading() {
  // 已经读到底的从第 1 页重新读，不然一打开就是最后一页
  const query = readingAction(recommendation.value) === 'restart' ? { page: '1' } : {}
  router.push({ path: `/recommendation-reader/${recommendation.value.id}`, query })
}

/**
 * 预览图片
 */
function previewImage(index) {
  previewIndex.value = index
  showPreview.value = true
}

/**
 * 预览图片变化
 */
function onPreviewChange(index) {
  previewIndex.value = index
}

/**
 * 评分变化
 */
async function handleScoreChange(value) {
  try {
    const success = await recommendationStore.updateScore(recommendation.value.id, value)
    if (success) {
      recommendation.value.score = value
      showSuccessToast('评分已保存')
    } else {
      showFailToast('评分保存失败')
    }
  } catch (error) {
    console.error('保存评分失败:', error)
    showFailToast('评分保存失败')
  }
}

/**
 * 操作菜单选择
 */
function openEdit() {
  editForm.value = {
    title: recommendation.value.title || '',
    author: recommendation.value.author || '',
    desc: recommendation.value.desc || '',
    readingStatus: readingStatus.value
  }
  showEditPopup.value = true
}

function onActionSelect(action) {
  showActionSheet.value = false
  if (action.value === 'check_update') {
    handleCheckAndDownloadUpdate()
  } else if (action.value === 'repair_cover') {
    handleRepairCover()
  } else if (action.value === 'migrate_to_local') {
    handleMigrateToLocal()
  } else if (action.value === 'trash') {
    handleMoveToTrash()
  }
}

async function changeReadingStatus(status) {
  const data = await recommendationStore.setReadingStatus(recommendation.value.id, status)
  if (!data) {
    showFailToast('阅读状态保存失败')
    return false
  }
  applyReadingState(recommendation.value, data)
  showSuccessToast(`已改为${READING_STATUS_LABELS[status]}`)
  return true
}

async function saveEdit() {
  if (savingEdit.value) return
  savingEdit.value = true
  try {
    const { readingStatus: status, ...meta } = editForm.value
    const response = await recommendationStore.editRecommendation(recommendation.value.id, meta)
    if (response.code === 200) {
      recommendation.value.title = editForm.value.title
      recommendation.value.author = editForm.value.author
      recommendation.value.desc = editForm.value.desc
      if (status && status !== readingStatus.value && !(await changeReadingStatus(status))) return
      showEditPopup.value = false
      showSuccessToast('已保存')
    } else {
      showFailToast(response.msg || '保存失败')
    }
  } catch (error) {
    console.error('保存失败:', error)
    showFailToast('保存失败')
  } finally {
    savingEdit.value = false
  }
}

async function handleCheckAndDownloadUpdate() {
  if (!recommendation.value || updateLoading.value) return

  updateLoading.value = true
  try {
    const checkResponse = await recommendationStore.checkUpdate(recommendation.value.id)
    const checkData = checkResponse?.data || {}

    if (!checkData.can_update) {
      showFailToast(checkData.reason || '当前平台暂不支持在线更新')
      return
    }

    const localPages = checkData.cached_page_count || checkData.db_total_page || 0
    const remotePages = checkData.remote_total_page || localPages
    if (!checkData.has_update) {
      showSuccessToast(`暂无更新（当前 ${localPages} 页 / 远程 ${remotePages} 页）`)
      return
    }

    await showConfirmDialog({
      title: '发现更新',
      message: checkData.update_reason === 'missing_cached_pages'
        ? `当前预览缓存不完整，已缓存 ${localPages}/${checkData.expected_cached_page_count || remotePages} 页，现在补齐吗？`
        : `检测到远程页数 ${remotePages} 大于当前 ${localPages}，现在下载到预览缓存吗？`
    })

    const downloadResponse = await recommendationStore.downloadUpdate(recommendation.value.id)
    if (downloadResponse.code !== 200) {
      showFailToast(downloadResponse.msg || '下载更新失败')
      return
    }

    recommendationStore.clearCache('detail', recommendation.value.id)
    recommendationStore.clearCache('list')
    await fetchDetail()

    const latestPages = downloadResponse?.data?.cached_page_count ?? recommendation.value?.total_page ?? 0
    showSuccessToast(`更新完成，当前缓存 ${latestPages} 页`)
  } catch (error) {
    if (error === 'cancel') return
    console.error('检查更新失败:', error)
    showFailToast(error?.message || '检查更新失败')
  } finally {
    updateLoading.value = false
  }
}

async function handleMigrateToLocal() {
  if (!recommendation.value || migratingToLocal.value) return

  migratingToLocal.value = true
  try {
    const res = await recommendationStore.migrateToLocal([recommendation.value.id])
    if (res.code === 200) {
      showSuccessToast(res.msg || res.data?.message || '导入任务已创建')
    } else {
      showFailToast(res.msg || '创建导入任务失败')
    }
  } catch (error) {
    console.error('导入本地库失败:', error)
    showFailToast(error?.message || '创建导入任务失败')
  } finally {
    migratingToLocal.value = false
  }
}

/**
 * 切换标签选择
 */

/**
 * 保存标签
 */

// ============ Lifecycle ============
// App 的原生阅读器关掉了：进度和阅读状态要刷新
function onReaderClosed(event) {
  if (String(event.detail?.id || '') === String(recommendation.value?.id || '')) setTimeout(refreshReading, 400) // 等阅读器最后一次进度存好
}
window.addEventListener('ulw-reader-closed', onReaderClosed)
onUnmounted(() => window.removeEventListener('ulw-reader-closed', onReaderClosed))

onMounted(async () => {
  await fetchDetail()
  fetchAllTags()
  listStore.fetchLists('comic')
})

watch(() => route.params.id, async (newId) => {
  await fetchDetail()
})

</script>

<style scoped src="@/styles/comic-detail.css"></style>
<style scoped>
.read-note {
  margin: 8px 0 0;
  color: var(--text-secondary);
  font-size: 13px;
  line-height: 1.5;
}
</style>
