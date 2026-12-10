<template>
  <div class="recommendation-detail desktop-page-shell">
    <van-nav-bar title="预览漫画详情" left-text="返回" left-arrow @click-left="$router.back()">
      <template #right>
        <van-icon
          :name="isFavorited ? 'star' : 'star-o'"
          class="nav-icon"
          :class="{ active: isFavorited }"
          @click="handleToggleFavorite"
          :title="isFavorited ? '取消收藏' : '收藏'"
        />
        <van-icon
          name="ellipsis"
          class="nav-icon"
          @click="openMore"
          title="更多操作"
        />
      </template>
    </van-nav-bar>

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
      <div class="cover-section" :style="{ '--hero-cover': recommendationCoverUrl ? `url(&quot;${recommendationCoverUrl}&quot;)` : 'none' }">
        <div class="hero-backdrop" aria-hidden="true" />
        <div class="cover-main">
          <div class="cover-wrapper">
            <van-image
              :src="recommendationCoverUrl"
              fit="cover"
              class="cover"
              lazy-load
              @click="startReading"
            />
            <span class="source-tag">预览库</span>
          </div>
          <div class="info">
            <van-icon name="edit" class="info-edit-btn" @click="openEdit" title="编辑信息" />
            <h1 class="title">{{ recommendation.title }}</h1>
            <div class="author-row">
              <p class="author" v-if="recommendation.author">
                <span class="author-link" @click="filterByAuthor(recommendation.author)">{{ recommendation.author }}</span>
              </p>
              <p class="author" v-else>未知作者</p>
              <van-button
                v-if="recommendation.author && !isSubscribed"
                size="mini"
                type="primary"
                plain
                @click="subscribeAuthor"
                :loading="subscribing"
              >
                订阅作者
              </van-button>
              <van-tag v-else-if="recommendation.author && isSubscribed" type="success" size="medium">
                已订阅
              </van-tag>
            </div>

            <div class="stats">
              <span class="stat-item stat-item--mono">{{ recommendation.id }}</span>
              <span class="stat-item">{{ recommendation.total_page }} 页</span>
              <span class="stat-item">已读 {{ recommendation.current_page }}/{{ recommendation.total_page }}</span>
            </div>

            <div class="hero-progress" :title="`阅读进度 ${progressPercent}%`">
              <div class="hero-progress__track">
                <div class="hero-progress__bar" :style="{ width: `${progressPercent}%` }" />
              </div>
              <span class="hero-progress__text">{{ progressPercent }}%</span>
            </div>
          </div>
        </div>

        <div class="score-section">
          <span class="score-label">评分</span>
          <MyScoreRate v-model="scoreValue" class="score-rate" @change="handleScoreChange" />
        </div>

        <div class="action-section hero-actions">
          <van-button type="primary" size="large" @click="startReading" class="read-button">
            <span class="read-button__inner">
              <AppIcon name="play" :size="14" />
              {{ recommendation.current_page > 1 ? `继续阅读 · 第 ${recommendation.current_page} 页` : '开始阅读' }}
            </span>
          </van-button>
          <div class="detail-action-strip">
            <van-button
              size="small"
              plain
              class="favorite-action"
              :class="{ 'is-active': isFavorited }"
              :icon="isFavorited ? 'star' : 'star-o'"
              :loading="favoriteLoading"
              @click="handleToggleFavorite"
            >
              {{ isFavorited ? '已收藏' : '收藏' }}
            </van-button>
            <van-button size="small" plain icon="records-o" @click="openListManager">
              加入清单
            </van-button>
            <van-button size="small" plain type="danger" icon="delete-o" @click="handleMoveToTrash">
              删除
            </van-button>
          </div>
        </div>
      </div>

      <div class="tags-section">
        <h2 class="section-title">标签</h2>
        <div class="tags-container">
          <van-tag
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
          </van-tag>
          <van-tag
            size="medium"
            type="primary"
            class="tag tag-add"
            @click="openAddTagPopup"
          >
            <van-icon name="plus" size="12" />
          </van-tag>
          <van-tag
            v-if="recommendation.tags && recommendation.tags.length > 0"
            size="medium"
            type="danger"
            :plain="!showTagRemove"
            class="tag tag-remove"
            @click="showTagRemove = !showTagRemove"
          >
            <van-icon name="minus" size="12" />
          </van-tag>
          <van-tag
            v-if="!recommendation.tags || recommendation.tags.length === 0"
            size="medium"
            type="default"
          >
            暂无标签
          </van-tag>
        </div>
      </div>

      <div class="desc-section" v-if="recommendation.desc">
        <h2 class="section-title">简介</h2>
        <p class="desc">{{ recommendation.desc }}</p>
      </div>

      <div class="preview-section" v-if="recommendation.preview_image_urls && recommendation.preview_image_urls.length > 0">
        <h2 class="section-title">内容预览</h2>
        <div class="preview-grid">
          <div
            v-for="(url, index) in recommendation.preview_image_urls"
            :key="index"
            class="preview-item"
            @click="previewImage(index)"
          >
            <img
              :src="resolvePreviewUrl(url)"
              class="preview-image"
            />
            <span class="preview-page">第{{ recommendation.preview_pages[index] }}页</span>
          </div>
        </div>
      </div>

      <!-- 图片预览 -->
      <van-image-preview
        v-model:show="showPreview"
        :images="previewImages"
        :start-position="previewIndex"
        :closeable="true"
        close-icon="close"
        @change="onPreviewChange"
      />

    </div>

    <van-action-sheet
      v-model:show="showActionSheet"
      :actions="actions"
      @select="onActionSelect"
    />

    <AdaptiveSheet
      v-model:show="showEditPopup"
      position="bottom"
      round
      :style="{ height: '60%' }"
      title="编辑漫画信息"
      primary-text="保存"
      @primary="saveEdit"
    >
      <div class="edit-popup">
        <van-nav-bar v-if="!desktopUi" title="编辑漫画信息">
          <template #right>
            <van-button type="primary" size="small" @click="saveEdit">保存</van-button>
          </template>
        </van-nav-bar>

        <van-cell-group inset>
          <van-field v-model="editForm.title" label="标题" placeholder="请输入标题" />
          <van-field v-model="editForm.author" label="作者" placeholder="请输入作者" />
          <van-field
            v-model="editForm.desc"
            label="简介"
            type="textarea"
            rows="3"
            placeholder="请输入简介"
          />
        </van-cell-group>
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
        <van-nav-bar v-if="!desktopUi" title="加入清单" left-text="取消" @click-left="showListPopup = false" />

        <van-checkbox-group v-model="selectedListIds">
          <van-cell-group inset>
            <van-cell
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
                <van-checkbox :name="list.id" />
              </template>
            </van-cell>
          </van-cell-group>
        </van-checkbox-group>

        <div v-if="!desktopUi" class="list-action">
          <van-button type="primary" block @click="addToLists">保存</van-button>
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
import { desktopUi } from '@/desktop/desktopUi'
import { showActionMenu } from '@/desktop/ui/overlays'
import AdaptiveSheet from '@/components/common/AdaptiveSheet.vue'
import { useComicDetail } from '@/composables/useComicDetail'
import TagAddPopup from '@/components/tag/TagAddPopup.vue'
import MyScoreRate from '@/components/common/MyScoreRate.vue'
import AppIcon from '@/components/common/AppIcon.vue'
import EmptyState from '@/components/common/EmptyState.vue'
import { ref, onMounted, computed, watch } from 'vue'
import { useRoute, useRouter } from 'vue-router'
import { useRecommendationStore, useTagStore, useListStore } from '@/stores'
import { showSuccessToast, showFailToast, showConfirmDialog } from '@/composables/vantFeedback'
import {   getCoverUrl } from '@/utils'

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

const editForm = ref({
  title: '',
  author: '',
  desc: ''
})

const actions = computed(() => [
  { name: '检查更新', value: 'check_update', loading: updateLoading.value },
  { name: '修复封面', value: 'repair_cover', loading: repairCoverLoading.value },
  { name: '导入本地库', value: 'migrate_to_local', loading: migratingToLocal.value },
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

// ============ Methods ============

async function fetchDetail() {
  const id = recommendationId.value
  isLoading.value = String(recommendation.value?.id ?? '') !== String(id)

  try {
    const detail = await recommendationStore.fetchRecommendationDetail(id)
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
  router.push(`/recommendation-reader/${recommendation.value.id}`)
}

/**
 * 预览图片
 */
function previewImage(index) {
  previewIndex.value = index
  showPreview.value = true
}

function resolvePreviewUrl(url) {
  return getCoverUrl(url)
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
    desc: recommendation.value.desc || ''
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

async function saveEdit() {
  try {
    const response = await recommendationStore.editRecommendation(recommendation.value.id, editForm.value)
    if (response.code === 200) {
      recommendation.value.title = editForm.value.title
      recommendation.value.author = editForm.value.author
      recommendation.value.desc = editForm.value.desc
      showEditPopup.value = false
      showSuccessToast('已保存')
    } else {
      showFailToast(response.msg || '保存失败')
    }
  } catch (error) {
    console.error('保存失败:', error)
    showFailToast('保存失败')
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
onMounted(async () => {
  await fetchDetail()
  fetchAllTags()
  listStore.fetchLists('comic')
})

watch(() => route.params.id, async (newId) => {
  await fetchDetail()
})

</script>

<style scoped>
.recommendation-detail {
  padding-bottom: 20px;
  background: transparent;
}

.nav-icon {
  font-size: 20px;
  margin-left: 12px;
  color: var(--text-secondary);
  cursor: pointer;
}

.nav-icon.active {
  color: var(--warning-500);
}

.tag-add {
  cursor: pointer;
  opacity: 0.7;
}

.tag-add:hover {
  opacity: 1;
}

.empty {
  padding: 40px 0;
}

.detail-content {
  background: var(--surface-2);
  border: 1px solid var(--border-soft);
  border-radius: var(--radius-lg);
  overflow: hidden;
  box-shadow: 0 16px 30px rgba(2, 8, 18, 0.38);
}

.cover-section {
  display: flex;
  padding: 16px;
  gap: 16px;
  background: linear-gradient(125deg, var(--brand-600) 0%, #1c49ad 65%, #12316f 100%);
  color: #fff;
}

.cover {
  width: 120px;
  height: 160px;
  border-radius: var(--radius-sm);
  overflow: hidden;
  box-shadow: 0 4px 12px rgba(0, 0, 0, 0.3);
  flex-shrink: 0;
  cursor: pointer;
}

.cover-wrapper {
  position: relative;
  width: 120px;
  flex-shrink: 0;
}

.source-tag {
  position: absolute;
  top: 8px;
  left: 8px;
  z-index: 2;
}

.info {
  flex: 1;
  min-width: 0;
  display: flex;
  flex-direction: column;
  position: relative;
}

.info-edit-btn {
  position: absolute;
  top: 0;
  right: 0;
  font-size: 18px;
  color: rgba(255, 255, 255, 0.75);
  cursor: pointer;
  padding: 4px;
  z-index: 1;
  transition: color var(--motion-fast) var(--ease-standard);
}

.info-edit-btn:hover {
  color: #fff;
}

.title {
  margin: 0 0 8px 0;
  font-size: 18px;
  font-weight: 600;
  line-height: 1.3;
  padding-right: 34px;
}

.author-row {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  gap: 8px;
  margin-bottom: 12px;
}

.author {
  margin: 0;
  font-size: 14px;
  opacity: 0.9;
}

.author-link {
  color: #d7e8ff;
  cursor: pointer;
  transition: opacity var(--motion-fast) var(--ease-standard);
}

.author-link:hover {
  opacity: 0.86;
}

.stats {
  display: flex;
  flex-wrap: wrap;
  gap: 8px;
  margin-bottom: 16px;
}

.stat-item {
  font-size: 12px;
  background: rgba(255, 255, 255, 0.18);
  border: 1px solid rgba(255, 255, 255, 0.24);
  padding: 4px 8px;
  border-radius: var(--radius-full);
}

.detail-action-strip {
  display: flex;
  justify-content: center;
  flex-wrap: wrap;
  gap: 10px;
  margin: 14px auto 0;
}

.detail-action-strip :deep(.van-button) {
  min-width: 112px;
  border: 0;
  border-radius: var(--radius-full);
  box-shadow: 0 10px 20px rgba(17, 27, 45, 0.12);
}

.score-section {
  margin-top: auto;
  background: rgba(255, 255, 255, 0.12);
  border: 1px solid rgba(255, 255, 255, 0.2);
  border-radius: var(--radius-md);
  padding: 10px 12px;
}

.score-label {
  font-size: 14px;
  color: rgba(255, 255, 255, 0.9);
}

.score-rate {
  margin: 8px 0;
}

.tags-section,
.desc-section,
.preview-section {
  padding: 16px;
  border-bottom: 1px solid rgba(73, 98, 146, 0.15);
}

.section-title {
  margin: 0 0 12px 0;
  font-size: 16px;
  font-weight: 600;
  color: var(--text-strong);
}

.tags-container {
  display: flex;
  flex-wrap: wrap;
  gap: 8px;
}

.tag {
  cursor: pointer;
}

.desc {
  margin: 0;
  font-size: 14px;
  line-height: 1.6;
  color: var(--text-secondary);
  white-space: pre-wrap;
}

.preview-grid {
  display: grid;
  grid-template-columns: repeat(2, 1fr);
  gap: 8px;
}

@media (min-width: 480px) {
  .preview-grid {
    grid-template-columns: repeat(3, 1fr);
  }
}

@media (min-width: 768px) {
  .preview-grid {
    grid-template-columns: repeat(4, 1fr);
  }
}

@media (min-width: 1200px) {
  .preview-grid {
    grid-template-columns: repeat(5, 1fr);
  }
}

.preview-item {
  position: relative;
  cursor: pointer;
  border-radius: var(--radius-md);
  overflow: hidden;
  background: linear-gradient(145deg, #15243f 0%, #203659 100%);
}

.preview-image {
  width: 100%;
  height: auto;
  display: block;
}

.preview-page {
  position: absolute;
  bottom: 8px;
  left: 8px;
  background: rgba(16, 29, 57, 0.76);
  border: 1px solid rgba(255, 255, 255, 0.22);
  color: #fff;
  font-size: 11px;
  padding: 2px 7px;
  border-radius: var(--radius-full);
}

.action-section {
  padding: 16px;
  text-align: center;
}

.action-buttons {
  display: flex;
  justify-content: center;
  gap: 10px;
  margin-bottom: 12px;
  flex-wrap: wrap;
}

.action-buttons .van-button {
  min-width: 80px;
}

.read-button {
  width: 100%;
}

.list-popup {
  height: 100%;
  display: flex;
  flex-direction: column;
}

.list-count {
  margin-left: 4px;
  color: var(--text-tertiary);
  font-size: 12px;
}

.list-action {
  padding: 12px 16px;
  border-top: 1px solid var(--border-soft);
}

@media (max-width: 767px) {
  .recommendation-detail {
    padding-bottom: 70px;
  }

  .detail-content {
    border-radius: var(--radius-lg);
  }

  .cover-section {
    padding: 14px;
    gap: 12px;
  }

  .cover {
    width: 110px;
    height: 148px;
  }

  .cover-wrapper {
    width: 110px;
  }

  .score-section {
    padding: 8px 10px;
  }

  .detail-action-strip {
    display: grid;
    grid-template-columns: repeat(3, minmax(0, 1fr));
    width: 100%;
    gap: 8px;
  }

  .detail-action-strip :deep(.van-button) {
    width: 100%;
    min-width: 0;
    padding-inline: 6px;
  }
}

@media (min-width: 1024px) {
  .recommendation-detail {
    padding: 16px;
  }

  .detail-content {
    max-width: 1180px;
    margin: 0 auto;
  }
}
/* ============================== 详情页视觉（重设计） ============================== */
.recommendation-detail {
  padding-bottom: 32px;
  border-radius: var(--radius-xl);
}

.detail-content {
  background: transparent;
  border: 0;
  border-radius: 0;
  box-shadow: none;
  animation: detailIn 520ms var(--ease-out) both;
}

@keyframes detailIn {
  from {
    opacity: 0;
    transform: translateY(10px);
  }

  to {
    opacity: 1;
    transform: none;
  }
}

.nav-icon {
  display: inline-grid;
  place-items: center;
  width: 34px;
  height: 34px;
  margin-left: 4px;
  border-radius: var(--radius-md);
  transition: background-color var(--motion-fast) var(--ease-standard), color var(--motion-fast) var(--ease-standard);
}

.nav-icon:hover {
  background: var(--surface-hover);
  color: var(--text-strong);
}

.nav-icon.active {
  color: #ffb020;
}

/* ---------- 封面区 ---------- */
.cover-section {
  position: relative;
  overflow: hidden;
  isolation: isolate;
  gap: 22px;
  padding: 32px 32px 28px;
  background: transparent;
  color: var(--text-primary);
}

.hero-backdrop {
  position: absolute;
  inset: -60px;
  z-index: -1;
  background-image: var(--hero-cover);
  background-position: center;
  background-size: cover;
  filter: blur(48px) saturate(1.5);
  opacity: 0.38;
  transform: scale(1.15);
}

.hero-backdrop::after {
  content: "";
  position: absolute;
  inset: 0;
  background: linear-gradient(180deg, transparent 0%, var(--surface-1) 92%);
}

html[data-theme='dark'] .hero-backdrop {
  opacity: 0.3;
}

.cover-main {
  gap: 28px;
  align-items: flex-end;
}

.cover-wrapper {
  width: 188px;
}

.cover {
  width: 188px;
  height: auto;
  aspect-ratio: 2 / 3;
  border-radius: var(--radius-lg);
  box-shadow: var(--shadow-lg), 0 0 0 1px rgba(0, 0, 0, 0.06);
  transition: transform 420ms var(--ease-out), box-shadow 420ms var(--ease-out);
}

.cover:hover {
  transform: translateY(-3px) scale(1.01);
}

.source-tag {
  top: 10px;
  left: 10px;
  padding: 2px 8px;
  border: 0;
  border-radius: var(--radius-xs);
  background: rgba(10, 10, 14, 0.6) !important;
  color: #fff !important;
  font-size: 11px;
  backdrop-filter: blur(8px);
}

.info {
  padding-bottom: 4px;
}

.info-edit-btn {
  color: var(--text-tertiary);
  border-radius: var(--radius-sm);
}

.info-edit-btn:hover {
  color: var(--text-strong);
  background: var(--surface-hover);
}

.title {
  margin: 0 0 10px;
  padding-right: 40px;
  color: var(--text-strong);
  font-family: var(--font-display);
  font-size: clamp(22px, 2.2vw, 30px);
  font-weight: 750;
  line-height: 1.2;
  letter-spacing: -0.025em;
}

.author {
  opacity: 1;
  color: var(--text-secondary);
}

.author-link {
  color: var(--brand-600);
  font-weight: 600;
}

.author-link:hover {
  opacity: 1;
  text-decoration: underline;
  text-underline-offset: 3px;
}

.author-row {
  gap: 10px;
  margin-bottom: 16px;
}

.stats {
  gap: 6px;
  margin-bottom: 14px;
}

.stat-item {
  padding: 3px 9px;
  border: 1px solid var(--border-soft);
  border-radius: var(--radius-sm);
  background: color-mix(in srgb, var(--surface-3) 72%, transparent);
  color: var(--text-secondary);
  font-size: 12px;
  font-weight: 550;
  font-variant-numeric: tabular-nums;
}

.stat-item--mono {
  font-family: var(--font-mono);
  font-size: 12px;
}

.hero-progress {
  display: flex;
  align-items: center;
  gap: 10px;
  max-width: 360px;
  margin-bottom: 14px;
}

.hero-progress__track {
  flex: 1;
  height: 6px;
  overflow: hidden;
  border-radius: var(--radius-full);
  background: var(--surface-pressed);
}

.hero-progress__bar {
  height: 100%;
  border-radius: inherit;
  background: linear-gradient(90deg, var(--brand-500), var(--brand-600));
  transition: width 700ms var(--ease-out);
}

.hero-progress__text {
  min-width: 36px;
  color: var(--text-secondary);
  font-size: 12px;
  font-weight: 650;
  font-variant-numeric: tabular-nums;
}

/* ---------- 评分 ---------- */
.score-section {
  padding: 10px 16px;
  border: 1px solid var(--border-soft);
  border-radius: var(--radius-lg);
  background: color-mix(in srgb, var(--surface-3) 70%, transparent);
  backdrop-filter: blur(12px);
}

.score-label {
  color: var(--text-secondary);
  font-size: 13px;
  font-weight: 600;
}

/* ---------- 操作 ---------- */
.hero-actions {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  gap: 10px;
  padding: 0;
  text-align: left;
}

.hero-actions .read-button {
  width: auto;
  min-width: 200px;
  height: 46px;
  padding: 0 26px;
  border-radius: var(--radius-lg);
  font-size: 15px;
}

.read-button__inner {
  display: inline-flex;
  align-items: center;
  gap: 9px;
}

.detail-action-strip {
  margin: 0;
  gap: 8px;
}

.detail-action-strip :deep(.van-button) {
  min-width: 0;
  height: 38px;
  padding: 0 14px;
  border-radius: var(--radius-md);
  box-shadow: none;
}

.detail-action-strip :deep(.van-button--plain:not(.van-button--danger)) {
  border-color: var(--border-soft);
  background: color-mix(in srgb, var(--surface-3) 80%, transparent);
  color: var(--text-primary);
}

.detail-action-strip :deep(.favorite-action.is-active) {
  border-color: rgba(255, 176, 32, 0.4);
  background: rgba(255, 176, 32, 0.12);
  color: #d98a00;
}

/* ---------- 内容分区 ---------- */
.tags-section,
.desc-section,
.preview-section {
  padding: 22px 32px;
  border-bottom: 0;
}

.section-title {
  color: var(--text-strong);
  font-size: 15px;
  font-weight: 650;
  letter-spacing: -0.01em;
}

.desc {
  color: var(--text-secondary);
  line-height: 1.75;
}

.preview-item {
  border-radius: var(--radius-md);
  transition: transform 360ms var(--ease-out), box-shadow 360ms var(--ease-out);
}

.preview-item:hover {
  transform: translateY(-3px);
  box-shadow: var(--shadow-md);
}

/* ---------- 加载骨架 ---------- */
.detail-skeleton {
  display: flex;
  gap: 28px;
  padding: 32px;
}

.detail-skeleton__cover {
  width: 188px;
  aspect-ratio: 2 / 3;
  border-radius: var(--radius-lg);
  flex-shrink: 0;
}

.detail-skeleton__lines {
  display: flex;
  flex: 1;
  flex-direction: column;
  justify-content: flex-end;
  gap: 12px;
  padding-bottom: 8px;
}

.detail-skeleton__line {
  height: 14px;
  border-radius: var(--radius-sm);
}

@media (max-width: 767px) {
  .recommendation-detail {
    padding-bottom: 40px;
  }

  .cover-section {
    padding: 20px 16px 18px;
    gap: 16px;
  }

  .cover-main {
    gap: 16px;
  }

  .cover-wrapper,
  .cover {
    width: 116px;
  }

  .cover {
    height: auto;
  }

  .title {
    font-size: 18px;
    padding-right: 30px;
  }

  .author-row {
    margin-bottom: 10px;
  }

  .hero-progress {
    margin-bottom: 8px;
  }

  .hero-actions .read-button {
    width: 100%;
  }

  .detail-action-strip {
    display: flex;
    width: 100%;
    gap: 6px;
  }

  .detail-action-strip :deep(.van-button) {
    flex: 1 1 0;
    min-width: 0;
    height: 38px;
    padding: 0 4px;
    font-size: 13px;
  }

  .detail-action-strip :deep(.van-button__icon) {
    margin-right: 3px;
  }

  .tags-section,
  .desc-section,
  .preview-section {
    padding: 16px;
  }

  .detail-skeleton {
    gap: 16px;
    padding: 20px 16px;
  }

  .detail-skeleton__cover {
    width: 116px;
  }
}

.cover-section {
  flex-direction: column;
}

.cover-main {
  display: flex;
}

.source-tag {
  position: absolute;
  z-index: 2;
  font-weight: 650;
}

.score-section {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  gap: 12px;
  margin: 0;
  width: fit-content;
  max-width: 100%;
}

.score-section :deep(.van-rate) {
  flex-wrap: wrap;
}

@media (min-width: 1024px) {
  .recommendation-detail {
    padding: 0 0 32px;
  }

  .detail-content {
    max-width: none;
  }
}
</style>
