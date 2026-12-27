<template>
  <div class="comic-detail desktop-page-shell f-detail" :class="{ 'has-tint': coverTint }" :style="tintStyle(coverTint)">
    <UiNavBar title="漫画详情" left-text="返回" left-arrow @click-left="$router.back()">
      <template #right>
        <template v-if="isThirdPartyMode">
          <UiButton size="small" type="primary" @click="handleThirdPartyImport" :loading="importing">
            导入
          </UiButton>
        </template>
        <template v-else>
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
            @click="showActionSheet = true"
            title="更多操作"
          />
        </template>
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
    
    <div v-else-if="!comic" class="empty">
      <UiEmpty :description="emptyDescription" />
    </div>
    
    <div v-else class="detail-content">
      <section class="hero" :style="{ '--hero-cover': heroCoverUrl ? `url(&quot;${heroCoverUrl}&quot;)` : 'none' }">
        <div class="hero-backdrop" aria-hidden="true" />

        <div class="hero-cover">
          <UiImage
            :src="heroCoverUrl"
            fit="cover"
            class="cover"
            lazy-load
            @click="isThirdPartyMode ? startThirdPartyReading() : startReading()"
          >
            <template #loading>
              <UiLoading class="loading" />
            </template>
          </UiImage>
          <span class="source-badge" :class="`source-badge--${sourceBadge.tone}`">{{ sourceBadge.label }}</span>
          <div v-if="!isThirdPartyMode && progressPercent > 0" class="cover-progress" aria-hidden="true">
            <i :style="{ width: `${progressPercent}%` }" />
          </div>
        </div>

        <div class="hero-body">
          <div class="hero-eyebrow">
            <span v-if="platformLabel" class="eyebrow-chip">{{ platformLabel }}</span>
            <span
              v-for="badge in nameBadges"
              :key="badge"
              class="eyebrow-chip eyebrow-chip--badge"
              :class="nameBadgeClass(badge)"
              :title="Array.isArray(comic.version_badges) ? `版本标签（手动设置）：${badge}` : `标题标记：${badge}`"
            >{{ badge }}</span>
            <a
              v-if="sourcePageUrl"
              class="eyebrow-chip eyebrow-chip--link"
              :href="sourcePageUrl"
              target="_blank"
              rel="noopener noreferrer"
              :title="`打开${sourceSiteLabel}详情`"
            >
              {{ sourceSiteLabel }}<template v-if="sourceRatingText"> ★ {{ sourceRatingText }}</template>
              <AppIcon name="external" :size="12" :stroke-width="2.2" />
            </a>
            <ReadingStatusChip v-if="!isThirdPartyMode" :status="readingStatus" @change="changeReadingStatus" />
            <UiIcon v-if="!isThirdPartyMode" name="edit" class="info-edit-btn" title="编辑信息" @click="openEdit" />
          </div>

          <h1 class="title">{{ comic.title }}</h1>
          <p v-if="subTitle" class="title-sub">{{ subTitle }}</p>

          <div class="author-row">
            <button v-if="comic.author" type="button" class="author-chip" @click="filterByAuthor(comic.author)">
              <span class="author-avatar">{{ String(comic.author).slice(0, 1) }}</span>
              <span class="author-name">{{ comic.author }}</span>
            </button>
            <span v-if="comic.author && comic.author_alias" class="author-alias" :title="`别名：${comic.author_alias}`">
              别名 {{ comic.author_alias }}
            </span>
            <span v-else-if="!comic.author" class="author-unknown">未知作者</span>
            <UiButton
              v-if="!isThirdPartyMode && comic.author && !isSubscribed"
              size="mini"
              type="primary"
              plain
              :loading="subscribing"
              @click="subscribeAuthor"
            >
              订阅作者
            </UiButton>
            <span v-else-if="!isThirdPartyMode && comic.author && isSubscribed" class="subscribed-tag">已订阅</span>
          </div>

          <div class="stat-row">
            <div v-for="stat in heroStats" :key="stat.label" class="stat">
              <span class="stat-value">{{ stat.value }}</span>
              <span class="stat-label">{{ stat.label }}</span>
            </div>
          </div>

          <div v-if="!isThirdPartyMode" class="hero-progress" :title="`阅读进度 ${progressPercent}%`">
            <div class="hero-progress__head">
              <span>阅读进度</span>
              <span class="hero-progress__text">
                {{ comic.current_page || 0 }} / {{ comic.total_page || 0 }} 页 · {{ progressPercent }}%
              </span>
            </div>
            <div class="hero-progress__track">
              <div class="hero-progress__bar" :style="{ width: `${progressPercent}%` }" />
            </div>
          </div>

          <div class="hero-actions">
            <template v-if="isThirdPartyMode">
              <UiButton
                type="primary"
                class="read-button"
                :disabled="!comic.image_urls || comic.image_urls.length === 0"
                @click="startThirdPartyReading"
              >
                在线阅读
              </UiButton>
              <UiButton plain class="secondary-button" :loading="importing" @click="handleThirdPartyImport">
                导入到本地
              </UiButton>
            </template>
            <template v-else>
              <UiButton type="primary" class="read-button" @click="startReading">
                <span class="read-button__inner">
                  <AppIcon name="play" :size="14" />
                  {{ readButtonText }}
                </span>
              </UiButton>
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
                <UiButton
                  v-if="visionDraftAvailable"
                  size="small"
                  plain
                  icon="photograph"
                  :loading="visionDrafting"
                  @click="handleVisionDraft"
                >
                  识图补全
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
                  @click="openMoreMenu"
                />
              </div>
            </template>
          </div>
        </div>
      </section>

      <div class="detail-body">
        <div class="detail-main">
          <section v-if="comic.desc" class="panel">
            <h2 class="section-title">简介</h2>
            <p class="desc">{{ comic.desc }}</p>
          </section>

          <section v-if="!isThirdPartyMode" class="panel">
            <div class="section-heading">
              <h2 class="section-title">标签</h2>
              <span v-if="comic.tags && comic.tags.length" class="section-hint">{{ comic.tags.length }} 个</span>
            </div>
            <div class="tags-container">
              <UiTag
                v-for="tag in comic.tags"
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
              <span v-if="!comic.tags || comic.tags.length === 0" class="tags-empty">暂无标签</span>
              <button type="button" class="tag-tool" title="添加标签" @click="openAddTagPopup">
                <UiIcon name="plus" />
              </button>
              <button
                v-if="comic.tags && comic.tags.length > 0"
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

          <section v-else-if="thirdPartyTagNames.length" class="panel">
            <h2 class="section-title">标签</h2>
            <div class="tags-container">
              <UiTag v-for="name in thirdPartyTagNames" :key="name" size="medium" type="primary" plain class="tag">
                {{ name }}
              </UiTag>
            </div>
          </section>

          <section v-if="hasChapters" class="panel">
            <div class="section-heading">
              <h2 class="section-title">章节</h2>
              <span class="section-hint">共 {{ chapterCards.length }} 个章节</span>
            </div>
            <SegmentTabs
              v-model="chapterSegment"
              :segments="chapterSegments"
              aria-label="章节分段"
              class="chapter-segments"
            />
            <div class="chapter-list">
              <button
                v-for="chapter in pagedChapterCards"
                :key="chapter.key"
                type="button"
                class="chapter-card"
                :class="{ 'is-current': chapter.isCurrent }"
                @click="openChapter(chapter)"
              >
                <span class="chapter-order">{{ chapter.displayIndex }}</span>
                <span class="chapter-main">
                  <span class="chapter-title-row">
                    <span class="chapter-name">{{ chapter.title }}</span>
                    <UiTag v-if="chapter.isCurrent" size="medium" type="primary" plain class="chapter-current-tag">
                      当前
                    </UiTag>
                  </span>
                  <span class="chapter-meta">{{ chapter.pageRangeLabel }} · 共 {{ chapter.pageCountLabel }}</span>
                </span>
                <span class="chapter-side">
                  <span class="chapter-state">{{ chapter.statusText }}</span>
                  <UiIcon name="arrow" class="chapter-arrow" />
                </span>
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
                v-for="(item, index) in displayedPreviewItems"
                :key="index"
                class="preview-item"
                @click="previewImage(index)"
              >
                <img :src="pagePreviewUrl(item.url)" class="preview-image" loading="lazy" />
                <div class="preview-hover-overlay">
                  <button class="preview-jump-btn" @click.stop="goToPreviewPage(item.pageNum)">
                    跳转到此页
                  </button>
                </div>
                <span class="preview-page">P{{ item.pageNum }}</span>
              </div>
            </div>
            <div v-if="isPreviewLimited" class="preview-actions">
              <button v-if="hasMorePreviews" class="preview-action-btn" @click="expandPreview">
                展开更多 ({{ previewImages.length - previewLimit }})
              </button>
              <button class="preview-action-btn preview-action-btn--primary" @click="showAllPreviews">
                显示全部 ({{ previewImages.length }})
              </button>
            </div>
          </section>
        </div>

        <aside class="detail-side">
          <section v-if="!isThirdPartyMode" class="panel score-panel">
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
                  <template v-if="row.kind === 'series'">
                    <button
                      type="button"
                      class="list-chip"
                      :title="`查看系列「${row.value}」的全部漫画`"
                      @click="goToSeries(row.value)"
                    >
                      {{ row.value }}
                    </button>
                    <span v-if="row.hint" class="info-hint">{{ row.hint }}</span>
                  </template>
                  <template v-else-if="row.kind === 'lists'">
                    <span class="list-chips">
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
                  </template>
                  <template v-else-if="row.reveal && desktopLocalFiles && !isThirdPartyMode && comic.source !== 'preview'">
                    <button
                      type="button"
                      class="info-text path-link"
                      :title="`在资源管理器中打开：${row.value}`"
                      @click="revealComicFolder"
                    >
                      {{ row.value }}
                    </button>
                  </template>
                  <template v-else>
                    <span class="info-text" :title="row.value">{{ row.value }}</span>
                    <span v-if="row.hint" class="info-hint">{{ row.hint }}</span>
                  </template>
                  <button
                    v-if="row.copy"
                    type="button"
                    class="info-copy"
                    :title="`复制${row.label}`"
                    @click="copyValue(row.copy, row.label)"
                  >
                    <UiIcon name="description" />
                  </button>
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
      :comic="comic"
      :cover-url="coverUrl"
      full
      :badges="COMIC_VERSION_BADGES"
      :can-refresh="comic?.source !== 'preview'"
      :refreshing="refreshingLocalMetadata"
      :saving="savingEdit"
      @save="saveEdit"
      @refresh="refreshLocalMetadata"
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
          <UiField v-model="editForm.author_alias" label="作者别名" placeholder="没有可留空" />
          <UiField
            v-model="editForm.series"
            label="系列"
            :placeholder="comic.series_auto ? `留空按标题识别：${comic.series_auto}` : '原作 / 系列名，没有可留空'"
          />
          <VersionBadgeEditor
            v-model="editForm.versionBadges"
            :badges="COMIC_VERSION_BADGES"
            :auto-badges="comic.name_badges_auto || []"
            auto-label="按标题自动识别"
          />
          <UiField 
            v-model="editForm.desc" 
            label="简介" 
            type="textarea" 
            rows="3"
            placeholder="请输入简介" 
          />
        </UiCellGroup>
        <div v-if="comic.source !== 'preview'" class="edit-refresh-row">
          <UiButton
            type="primary"
            plain
            block
            :loading="refreshingLocalMetadata"
            @click="refreshLocalMetadata"
          >
            按标题更新信息
          </UiButton>
        </div>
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
      :current-tags="comic?.tags || []"
      :current-tag-ids="comic?.tag_ids || []"
      content-type="comic"
      :bind="bindTagToCurrent"
    />

    <CoverCropEditor
      v-model:show="showCoverCrop"
      :src="coverUrl"
      :aspect="cardCoverAspect(comic, false)"
      :crop="comic?.display?.cover_crop || null"
      :saving="coverCropSaving"
      @save="saveCoverCrop"
    />

    <ReplaceSourceSheet
      v-model:show="showReplaceSource"
      content-type="comic"
      :item-id="String(comic?.id || '')"
      @replaced="onSourceReplaced"
    />
  </div>
</template>

<script setup>
import { useForeground } from '@/composables/useForeground'
import { useCacheStore } from '@/stores/cache'
import ComicEditDialog from '@/desktop/ComicEditDialog.vue'
import ReadingStatusChip from '@/components/common/ReadingStatusChip.vue'
import AdaptiveSheet from '@/components/common/AdaptiveSheet.vue'
import { useComicDetail } from '@/composables/useComicDetail'
import TagAddPopup from '@/components/tag/TagAddPopup.vue'
import AppIcon from '@/components/common/AppIcon.vue'
import CoverCropEditor from '@/components/common/CoverCropEditor.vue'
import ReplaceSourceSheet from '@/components/library/ReplaceSourceSheet.vue'
import { cardCoverAspect, patchItemDisplay } from '@/utils/coverCrop'
import VersionBadgeEditor from '@/components/video/VersionBadgeEditor.vue'
import MyScoreRate from '@/components/common/MyScoreRate.vue'
import { myScoreNote } from '@/components/video/videoStats'
import SegmentTabs from '@/components/common/SegmentTabs.vue'
import { useSegmentedList } from '@/composables/useSegmentedList'
import { ref, onMounted, onUnmounted, computed, watch } from 'vue'
import { useRoute, useRouter } from 'vue-router'
import { useComicStore, useTagStore, useListStore, useRuntimeStore } from '@/stores'
import { buildCoverUrl, buildImageUrl, detailCoverThumbnail, pagePreviewUrl } from '@/api/image'
import {  comicApi,  semanticApi } from '@/api'
import { showSuccessToast, showFailToast, showConfirmDialog } from '@/composables/vantFeedback'
import { desktopCaps, openLocalItem } from '@/runtime/desktopShell'
import { applyReadingState, comicReadingStatus, READING_STATUS_LABELS, READING_ACTION_LABELS, readingAction, formatDateTime, formatRelativeTime } from '@/utils'
import { copyTextToClipboard } from '@/runtime/browser'
import { desktopUi } from '@/desktop/desktopUi'
import { useCoverTint, tintStyle } from '@/desktop/coverTint'
import { showActionMenu } from '@/desktop/ui/overlays'
import { UiActionSheet, UiButton, UiCell, UiCellGroup, UiCheckbox, UiCheckboxGroup, UiEmpty, UiField, UiIcon, UiImage, UiImagePreview, UiLoading, UiNavBar, UiTag } from '@/components/ui'

const route = useRoute()
const router = useRouter()
const comicStore = useComicStore()
const tagStore = useTagStore()
const listStore = useListStore()
const runtimeStore = useRuntimeStore()

const comic = ref(null)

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
  media: comic,
  store: comicStore,
  source: () => comic.value?.source || 'local',
  recordSource: 'local',
  isRecordable: () => !isThirdPartyMode.value,
  repairCoverMessage: '将只修复当前漫画的封面，可能会联网重新下载封面或从本地第一页生成封面，确定继续吗？',
  reload: () => fetchComicDetail(),
  invalidate: () => invalidateComicCache()
})
const visionDrafting = ref(false)
const visionDraftAvailable = computed(() => !runtimeStore.isMobileCore)

async function handleVisionDraft() {
  const comicId = comic.value?.id || route.params.id
  if (!comicId) {
    showFailToast('缺少漫画 ID')
    return
  }
  visionDrafting.value = true
  try {
    const response = await semanticApi.createDraft(comicId)
    if (response?.code === 200) {
      showSuccessToast('已开始识图补全，完成后到「任务中心」确认写回')
    } else {
      showFailToast(response?.msg || '启动识图补全失败')
    }
  } catch {
    showFailToast('启动识图补全失败')
  } finally {
    visionDrafting.value = false
  }
}
const isLoading = ref(true)
const showActionSheet = ref(false)
const showEditPopup = ref(false)
const showTagRemove = ref(false)
const showPreview = ref(false)
const previewIndex = ref(0)
const previewLimit = ref(0)
const previewColumns = ref(2)
const scoreValue = ref(null)
const downloadLoading = ref(false)
const refreshingLocalMetadata = ref(false)
const isThirdPartyMode = computed(() => {
  return Boolean(route.query.platform)
})

// 桌面端：在资源管理器中显示
const desktopLocalFiles = computed(() => Boolean(desktopCaps.value?.local_files))
async function revealComicFolder() {
  const result = await openLocalItem('comic', comic.value?.id || route.params.id, { action: 'reveal' })
  if (!result?.ok) showFailToast(result?.message || '打开失败')
}
const isLocalImportedComic = computed(() => {
  const id = String(comic.value?.id || '').trim().toUpperCase()
  return !isThirdPartyMode.value && id.startsWith('LOCAL') && comic.value?.source !== 'preview'
})
const importing = ref(false)
const thirdPartyError = ref('')

// [DL版] / [フルカラー] 不算版本标签，后端把它们绑定成普通标签「DL版」「全彩」
const COMIC_VERSION_BADGES = ['汉化', '无修正']

function buildEditForm(detail) {
  const item = detail || {}
  return {
    title: item.title || '',
    author: item.author || '',
    author_alias: item.author_alias || '',
    desc: item.desc || '',
    // 手动填过的系列才放进输入框；留空 = 按标题里的「(原作)」自动识别
    series: String(item.series_stored || '').trim(),
    readingStatus: comicReadingStatus(item),
    versionBadges: {
      auto: !Array.isArray(item.version_badges),
      badges: Array.isArray(item.version_badges) ? [...item.version_badges] : [...(item.name_badges || [])]
    }
  }
}

const editForm = ref(buildEditForm(null))
const savingEdit = ref(false)

const nameBadges = computed(() => (Array.isArray(comic.value?.name_badges) ? comic.value.name_badges : []))

const NAME_BADGE_CLASSES = { 汉化: 'is-chinese', 无修正: 'is-uncensored', DL版: 'is-dl', 全彩: 'is-color' }
function nameBadgeClass(badge) {
  return NAME_BADGE_CLASSES[badge] || ''
}

const sourcePageUrl = computed(() => {
  const url = String(comic.value?.source_page_url || '').trim()
  return /^https?:\/\//i.test(url) ? url : ''
})
const sourceSiteLabel = computed(() => (sourcePageUrl.value.toLowerCase().includes('exhentai.org') ? 'ExHentai' : 'E-Hentai'))
const sourceRatingText = computed(() => {
  const rating = Number(comic.value?.source_rating || 0)
  return rating > 0 ? rating.toFixed(2) : ''
})

function formatReadDuration(seconds) {
  const total = Math.max(0, Math.floor(Number(seconds) || 0))
  if (total < 60) return `${total} 秒`
  const minutes = Math.floor(total / 60)
  if (minutes < 60) return `${minutes} 分钟`
  const hours = Math.floor(minutes / 60)
  return minutes % 60 ? `${hours} 小时 ${minutes % 60} 分钟` : `${hours} 小时`
}

const compositeScore = computed(() => {
  const composite = comic.value?.composite_score
  return composite && Number.isFinite(Number(composite.score)) ? composite : null
})

const actions = computed(() => {
  const menuActions = [
    { name: '下载漫画', value: 'download' },
    { name: '检查更新', value: 'check_update' },
    { name: '修复封面', value: 'repair_cover', loading: repairCoverLoading.value }
  ]
  if (coverUrl.value) menuActions.push({ name: '调整封面显示区域', value: 'cover_crop' })
  if (isLocalImportedComic.value) {
    menuActions.push({
      name: '按标题更新信息',
      value: 'refresh_local_metadata',
      loading: refreshingLocalMetadata.value
    })
  }
  if (isLocalImportedComic.value && (comic.value?.storage_is_soft_ref || comic.value?.storage_mode === 'soft_ref')) {
    menuActions.push({ name: '替换文件', value: 'replace_source' })
  }
  menuActions.push({ name: '移入回收站', value: 'trash', color: 'var(--danger-500)' })
  return menuActions
})
const coverUrl = computed(() => {
  return comic.value ? buildCoverUrl(comic.value.cover_url || comic.value.cover_path) : ''
})
const heroCoverUrl = computed(() => detailCoverThumbnail(comic.value) || coverUrl.value)

const previewImages = computed(() => {
  if (!comic.value) return []
  if (isThirdPartyMode.value) {
    if (comic.value.preview_urls && comic.value.preview_urls.length > 0) {
      return comic.value.preview_urls
    }
    if (!comic.value.preview_pages) return []
    return comic.value.preview_pages.map((page) => {
      return typeof page === 'string' && page.startsWith('http')
        ? page
        : buildImageUrl(comic.value.id, page)
    })
  }
  if (!comic.value.preview_pages) return []
  // 替换过文件的带上版本，不然还显示浏览器缓存的旧图
  const version = comic.value.source_version ? `&v=${comic.value.source_version}` : ''
  return comic.value.preview_pages.map(page => getImageUrl(comic.value.id, page) + version)
})

function updatePreviewColumns() {
  const w = window.innerWidth
  if (w >= 1200) previewColumns.value = 5
  else if (w >= 768) previewColumns.value = 4
  else if (w >= 480) previewColumns.value = 3
  else previewColumns.value = 2
}

const previewItems = computed(() => {
  if (!comic.value) return []
  const urls = previewImages.value
  const pages = comic.value.preview_pages || []
  return urls.map((url, i) => ({
    url,
    pageNum: pages[i] || (i + 1)
  }))
})

const displayedPreviewItems = computed(() => {
  if (previewLimit.value <= 0) return previewItems.value
  return previewItems.value.slice(0, previewLimit.value)
})

const hasMorePreviews = computed(() => {
  return previewImages.value.length > previewColumns.value
})

const isPreviewLimited = computed(() => {
  return previewLimit.value > 0 && previewLimit.value < previewImages.value.length
})

function expandPreview() {
  previewLimit.value = Math.min(previewLimit.value + previewColumns.value, previewImages.value.length)
}

function showAllPreviews() {
  previewLimit.value = previewImages.value.length
}

const readButtonText = computed(() => {
  const action = readingAction(comic.value)
  const label = READING_ACTION_LABELS[action]
  return action === 'continue' ? `${label} · 第 ${comic.value.current_page} 页` : label
})
const readingStatus = computed(() => (comic.value ? comicReadingStatus(comic.value) : 'unread'))

const comicStoragePath = computed(() => {
  const path = String(comic.value?.storage_path || comic.value?.import_source || '').trim()
  return path
})

const FAVORITE_LIST_IDS = new Set(['list_favorites_comic', 'list_favorites_video'])

const sourceBadge = computed(() => {
  if (isThirdPartyMode.value) return { label: String(route.query.platform || '在线'), tone: 'remote' }
  if (comic.value?.source === 'preview') return { label: '预览库', tone: 'preview' }
  return { label: '本地库', tone: 'local' }
})

const platformLabel = computed(() => {
  if (!comic.value) return ''
  if (isThirdPartyMode.value) return ''
  const name = String(comic.value.plugin_name || comic.value.platform || '').trim()
  if (name) return name
  return isLocalImportedComic.value ? '本地导入' : ''
})

const subTitle = computed(() => {
  const jp = String(comic.value?.title_jp || '').trim()
  return jp && jp !== String(comic.value?.title || '').trim() ? jp : ''
})

const chapterCount = computed(() => (Array.isArray(comic.value?.chapters) ? comic.value.chapters.length : 0))


const thirdPartyTagNames = computed(() => {
  if (!isThirdPartyMode.value) return []
  return (comic.value?.tags || [])
    .map((tag) => (typeof tag === 'string' ? tag : tag?.name || ''))
    .map((name) => String(name).trim())
    .filter(Boolean)
})

const heroStats = computed(() => {
  if (!comic.value) return []
  const stats = [{ label: '页数', value: comic.value.total_page || 0 }]
  if (chapterCount.value > 1) stats.push({ label: '章节', value: chapterCount.value })
  if (!isThirdPartyMode.value) {
    if (compositeScore.value) stats.push({ label: '综合', value: Number(compositeScore.value.score).toFixed(2) })
    const score = Number(comic.value.score || 0)
    stats.push({ label: '评分', value: score > 0 ? (Number.isInteger(score) ? score : score.toFixed(1)) : '—' })
    if (sizeLabel.value) stats.push({ label: '大小', value: sizeLabel.value })
    stats.push({
      label: '最近阅读',
      value: comic.value.last_read_time ? formatRelativeTime(comic.value.last_read_time) : '从未'
    })
  }
  return stats
})

// 引用导入的漫画文件在原位置，data 目录里统计为 0；详情接口会单独返回原位置的真实大小
const isSoftRefStorage = computed(() => Boolean(
  comic.value?.storage_is_soft_ref || comic.value?.storage_mode === 'soft_ref' || comic.value?.storage_size_scope === 'external'
))
const sizeLabel = computed(() => {
  if (!comic.value) return ''
  if (isSoftRefStorage.value) return comic.value.storage_source_size_label || ''
  return Number(comic.value.storage_size_bytes || 0) > 0 ? comic.value.storage_size_label || '' : ''
})
const fileCount = computed(() => {
  if (!comic.value) return 0
  return Number(isSoftRefStorage.value ? comic.value.storage_source_file_count : comic.value.storage_file_count) || 0
})

const memberLists = computed(() => {
  const ids = Array.isArray(comic.value?.list_ids) ? comic.value.list_ids : []
  if (!ids.length) return []
  const byId = new Map((listStore.lists || []).map((list) => [list.id, list]))
  return ids
    .filter((id) => !FAVORITE_LIST_IDS.has(id))
    .map((id) => byId.get(id))
    .filter(Boolean)
    .map((list) => ({ id: list.id, name: list.name }))
})

const storageModeLabel = computed(() => {
  if (!comic.value) return ''
  if (isSoftRefStorage.value) return '引用（文件保留在原位置）'
  if (comic.value.source === 'preview') return '预览缓存'
  return '库内存储'
})

const infoRows = computed(() => {
  const item = comic.value
  if (!item) return []
  const rows = []
  const push = (row) => {
    if (row.kind === 'lists' ? row.lists?.length : String(row.value ?? '').trim()) rows.push(row)
  }
  push({ label: '原标题', value: subTitle.value })
  push({ label: '作者', value: item.author })
  if (isThirdPartyMode.value) {
    push({ label: '来源', value: route.query.platform })
    push({ label: '页数', value: item.total_page ? `${item.total_page} 页` : '' })
    if (chapterCount.value > 1) push({ label: '章节', value: `${chapterCount.value} 个` })
    return rows
  }
  push({ label: '来源', value: platformLabel.value || (item.source === 'preview' ? '预览库' : '本地库') })
  push({
    label: '系列',
    kind: 'series',
    value: item.series,
    hint: item.series && !String(item.series_stored || '').trim() ? '按标题识别' : ''
  })
  if (compositeScore.value) {
    const composite = compositeScore.value
    push({
      label: '综合评分',
      value: `${Number(composite.score).toFixed(2)} / 5`,
      hint: [
        myScoreNote(composite),
        composite.source_rating ? `${sourceSiteLabel.value} ${Number(composite.source_rating).toFixed(2)}` : `暂无${sourceSiteLabel.value}评分`,
        `点开 ${composite.view_count || 0} 次`,
        `阅读 ${formatReadDuration(composite.watch_seconds)}`
      ].filter(Boolean).join(' · ')
    })
  }
  push({
    label: '页数',
    value: item.total_page ? `${item.total_page} 页` : '',
    hint: chapterCount.value > 1 ? `${chapterCount.value} 个章节` : ''
  })
  push({
    label: '文件',
    value: [
      fileCount.value ? `${fileCount.value} 个文件` : '',
      sizeLabel.value
    ].filter(Boolean).join(' · '),
    hint: isSoftRefStorage.value && sizeLabel.value ? '原位置' : ''
  })
  push({ label: '存储', value: storageModeLabel.value })
  push({
    label: '收录于',
    value: item.create_time ? formatDateTime(item.create_time) : '',
    hint: item.create_time ? formatRelativeTime(item.create_time) : ''
  })
  push({
    label: '最近阅读',
    value: item.last_read_time ? formatDateTime(item.last_read_time) : '从未阅读'
  })
  push({ label: '清单', kind: 'lists', lists: memberLists.value })
  push({ label: '路径', value: comicStoragePath.value, mono: true, copy: comicStoragePath.value, reveal: true })
  const importSource = String(item.import_source || '').trim()
  if (importSource && importSource !== comicStoragePath.value) {
    push({ label: '导入自', value: importSource, mono: true, copy: importSource })
  }
  return rows
})

async function copyValue(text, label = '') {
  const value = String(text || '').trim()
  if (!value) return
  try {
    await copyTextToClipboard(value)
    showSuccessToast(`已复制${label}`)
  } catch {
    showFailToast('复制失败')
  }
}

const hasChapters = computed(() => {
  return Array.isArray(comic.value?.chapters) && comic.value.chapters.length > 1
})

const emptyDescription = computed(() => {
  if (isThirdPartyMode.value && route.query.platform) {
    if (thirdPartyError.value) {
      return thirdPartyError.value
    }
    return `无法从 ${route.query.platform} 加载漫画详情，请确认该平台插件已启用并配置正确`
  }
  return '漫画不存在'
})

const chapterCards = computed(() => {
  if (!hasChapters.value) return []
  const currentPage = Number(comic.value?.current_page || 1)
  return comic.value.chapters.map((chapter, index) => {
    const startPage = Number(chapter?.start_page || 1)
    const endPage = Number(chapter?.end_page || startPage)
    const pageCount = Number(chapter?.page_count || Math.max(1, endPage - startPage + 1))
    const isCurrent = currentPage >= startPage && currentPage <= endPage
    return {
      key: chapter?.key || `${startPage}-${index}`,
      title: chapter?.title || `第${index + 1}章`,
      displayIndex: String(index + 1).padStart(2, '0'),
      start_page: startPage,
      end_page: endPage,
      page_count: pageCount,
      pageRangeLabel: startPage === endPage ? `第 ${startPage} 页` : `第 ${startPage}-${endPage} 页`,
      pageCountLabel: `${pageCount} 页`,
      isCurrent,
      statusText: isCurrent ? `阅读至第 ${currentPage} 页` : `从第 ${startPage} 页开始`
    }
  })
})

// 章节太多时按 20 个一段分页，默认停在正在读的那一段
const {
  segments: chapterSegments,
  activeSegment: chapterSegment,
  pagedItems: pagedChapterCards
} = useSegmentedList(chapterCards, {
  pageSize: 20,
  activeIndex: () => chapterCards.value.findIndex(chapter => chapter.isCurrent)
})

// 方法
function getImageUrl(comicId, pageNum) {
  return buildImageUrl(comicId, pageNum)
}

let readingRefresh = null

/** 只更新读到哪里：别的设备可能读过，缓存里的是旧的 */
async function refreshReading() {
  const comicId = comic.value?.id || route.params.id
  if (isThirdPartyMode.value) return
  const latest = await comicStore.fetchComicDetail(comicId, true)
  if (latest && comic.value?.id === latest.id) applyReadingState(comic.value, latest)
}
useForeground(refreshReading)

async function fetchComicDetail() {
  const comicId = route.params.id
  // 改标签、修封面之后的重新加载不收起页面，只有换了一本才显示占位
  isLoading.value = String(comic.value?.id ?? '') !== String(comicId)

  if (isThirdPartyMode.value) {
    await fetchThirdPartyDetail(comicId)
    return
  }

  try {
    const cached = Boolean(useCacheStore().getDetailCache(comicId))
    const detail = await comicStore.fetchComicDetail(comicId)
    if (cached) readingRefresh = refreshReading()
    if (detail) {
      comic.value = detail
      recordReadingHistory(detail)
      recordOpenActivity(detail)
      scoreValue.value = detail.score ?? null
      editForm.value = buildEditForm(detail)
      void checkSubscriptionStatus()
    }
  } catch (error) {
    console.error('获取漫画详情失败:', error)
  } finally {
    isLoading.value = false
  }
}

// 首页综合评分用：每本漫画每次进入详情页只记一次「点开」（改标签等操作会重新拉详情，不能重复记）
let lastOpenedActivityId = ''

function recordOpenActivity(detail) {
  const contentId = String(detail?.id || '').trim()
  if (!contentId || detail?.source === 'preview' || lastOpenedActivityId === contentId) return
  lastOpenedActivityId = contentId
  comicApi.recordActivity({ comicId: contentId, opened: true }).catch((error) => {
    console.warn('记录点开次数失败:', error)
  })
}

function goToSeries(seriesName) {
  const series = String(seriesName || '').trim()
  if (!series) return
  router.push({ name: 'Library', query: { series } })
}

async function fetchThirdPartyDetail(comicId) {
  try {
    const response = await comicApi.thirdPartyDetail(comicId, route.query.platform)
    if (response.code === 200 && response.data) {
      const data = response.data
      comic.value = {
        id: data.id || data.album_id || comicId,
        title: data.title || data.name || '',
        author: data.author || data.artist || '',
        desc: data.description || data.desc || '',
        cover_path: data.cover_path || data.cover_url || '',
        total_page: data.total_page || data.page_count || data.pages || 0,
        preview_urls: data.preview_urls || [],
        image_urls: data.image_urls || [],
        preview_pages: data.preview_pages || data.preview_images || [],
        tags: data.tags || [],
        chapters: data.chapters || [],
        score: data.score || 0,
        source: route.query.platform,
      }
    } else {
      thirdPartyError.value = response?.msg || '获取漫画详情失败'
      console.warn('[ThirdParty] 响应异常:', response)
    }
  } catch (error) {
    thirdPartyError.value = error?.message || '获取第三方漫画详情失败'
    console.error('[ThirdParty] 获取第三方漫画详情失败:', error)
  } finally {
    isLoading.value = false
  }
}

async function handleThirdPartyImport() {
  if (!comic.value) return
  importing.value = true
  try {
    const response = await comicApi.onlineImport({
      import_type: 'by_id',
      target: 'home',
      platform: route.query.platform,
      comic_id: route.params.id,
    })
    if (response.code === 200) {
      showSuccessToast('导入成功')
      router.replace({ query: {} })
    } else {
      showFailToast(response.msg || '导入失败')
    }
  } catch {
    showFailToast('导入失败')
  } finally {
    importing.value = false
  }
}

function startReading() {
  // 已经读到底的从第 1 页重新读，不然一打开就是最后一页
  const query = readingAction(comic.value) === 'restart' ? { page: '1' } : {}
  router.push({ path: `/reader/${comic.value.id}`, query })
}

function startThirdPartyReading() {
  if (!comic.value.image_urls || comic.value.image_urls.length === 0) return
  router.push({
    name: 'ComicReader',
    params: { id: route.params.id },
    query: { mode: 'third_party', platform: route.query.platform, title: comic.value.title }
  })
}

function goToPage(page) {
  router.push(`/reader/${comic.value.id}?page=${page}`)
}

function goToPreviewPage(page) {
  if (isThirdPartyMode.value) {
    router.push({
      name: 'ComicReader',
      params: { id: route.params.id },
      query: { mode: 'third_party', platform: route.query.platform, title: comic.value.title, page: String(page) }
    })
  } else {
    router.push(`/reader/${comic.value.id}?page=${page}`)
  }
}

function openChapter(chapter) {
  const startPage = Number(chapter?.start_page || 0)
  if (!Number.isFinite(startPage) || startPage < 1) return
  goToPage(startPage)
}

function previewImage(index) {
  previewIndex.value = index
  showPreview.value = true
}

function onPreviewChange(index) {
  previewIndex.value = index
}

async function handleScoreChange(value) {
  try {
    const result = await comicStore.updateScore(comic.value.id, value)
    if (!result.success) throw new Error(result.message)
    comic.value.score = value
    comic.value.composite_score = result.data?.composite_score ?? null
    showSuccessToast(value ? '评分已保存' : '已清除评分')
  } catch (error) {
    console.error('保存评分失败:', error)
    showFailToast('评分保存失败')
  }
}

function openEdit() {
  editForm.value = buildEditForm(comic.value)
  showEditPopup.value = true
}

// 桌面版：封面主色做页面氛围色；「更多」弹下拉菜单
const coverTint = useCoverTint(() => (desktopUi.value ? heroCoverUrl.value : ''))

function openMoreMenu(event) {
  showActionMenu(event.currentTarget, actions.value, onActionSelect)
}

function onActionSelect(action) {
  showActionSheet.value = false
  if (action.value === 'download') {
    handleDownload()
  } else if (action.value === 'check_update') {
    handleCheckAndDownloadUpdate()
  } else if (action.value === 'repair_cover') {
    handleRepairCover()
  } else if (action.value === 'cover_crop') {
    showCoverCrop.value = true
  } else if (action.value === 'refresh_local_metadata') {
    refreshLocalMetadata()
  } else if (action.value === 'replace_source') {
    showReplaceSource.value = true
  } else if (action.value === 'trash') {
    handleMoveToTrash()
  }
}

// ---------- 封面显示区域：卡片上显示原图的哪一块
const showCoverCrop = ref(false)
const coverCropSaving = ref(false)

async function saveCoverCrop(crop) {
  if (!comic.value?.id || coverCropSaving.value) return
  coverCropSaving.value = true
  try {
    const response = await comicStore.editComic(comic.value.id, { cover_crop: crop })
    if (response.code !== 200) {
      showFailToast(response.msg || '保存失败')
      return
    }
    const display = response.data?.display || { ...(comic.value.display || {}) }
    comic.value.display = display
    patchItemDisplay([comicStore.comics, comicStore.filteredComics], comic.value.id, display)
    showCoverCrop.value = false
    showSuccessToast(crop ? '封面显示区域已保存' : '已恢复默认显示')
  } catch (error) {
    console.error('保存封面显示区域失败:', error)
    showFailToast('保存失败')
  } finally {
    coverCropSaving.value = false
  }
}

// 标签变动后详情和列表缓存都过期了，不清掉会读到旧数据
function invalidateComicCache() {
  comicStore.clearCache('detail', comic.value.id)
  comicStore.clearCache('list')
}

const showReplaceSource = ref(false)

async function onSourceReplaced() {
  comicStore.clearCache('images', comic.value.id)
  invalidateComicCache()
  await fetchComicDetail()
}

async function refreshLocalMetadata() {
  if (!comic.value?.id || comic.value?.source === 'preview' || refreshingLocalMetadata.value) return

  refreshingLocalMetadata.value = true
  try {
    const response = await comicStore.refreshLocalMetadata(comic.value.id)
    if (response?.code !== 200 || !response?.data) {
      showFailToast(response?.msg || '更新详情信息失败')
      return
    }

    comicStore.clearCache('detail', comic.value.id)
    comicStore.clearCache('list')
    comic.value = response.data
    editForm.value = buildEditForm(response.data)
    await fetchAllTags()
    await checkSubscriptionStatus()
    const matched = response.data?.metadata_refresh?.matched_title
    showSuccessToast(matched ? `已匹配：${String(matched).slice(0, 40)}` : (response?.msg || '详情信息已更新'))
  } catch (error) {
    console.error('更新详情信息失败:', error)
    showFailToast(error?.message || '更新详情信息失败')
  } finally {
    refreshingLocalMetadata.value = false
  }
}

async function handleDownload() {
  if (!comic.value) return
  
  downloadLoading.value = true
  try {
    await comicStore.download(comic.value.id, comic.value.title)
    showSuccessToast('下载成功')
  } catch (error) {
    console.error('下载失败:', error)
    showFailToast('下载失败')
  } finally {
    downloadLoading.value = false
  }
}

async function handleCheckAndDownloadUpdate() {
  if (!comic.value) return

  try {
    const checkResponse = await comicStore.checkUpdate(comic.value.id)
    const checkData = checkResponse?.data || {}

    if (!checkData.can_update) {
      showFailToast('当前平台暂不支持在线更新')
      return
    }

    if (!checkData.has_update) {
      const localPages = checkData.local_page_count ?? comic.value.total_page ?? 0
      const remotePages = checkData.remote_total_page ?? localPages
      showSuccessToast(`暂无更新（本地 ${localPages} 页 / 远程 ${remotePages} 页）`)
      return
    }

    const localPages = checkData.local_page_count ?? 0
    const remotePages = checkData.remote_total_page ?? 0

    const { showConfirmDialog } = await import('vant')
    await showConfirmDialog({
      title: '发现更新',
      message: `检测到远程页数 ${remotePages} 大于本地页数 ${localPages}，现在下载更新吗？`
    })

    const downloadResponse = await comicStore.downloadUpdate(comic.value.id)
    if (downloadResponse.code !== 200) {
      showFailToast(downloadResponse.msg || '下载更新失败')
      return
    }

    comicStore.clearCache('detail', comic.value.id)
    comicStore.clearCache('images', comic.value.id)
    comicStore.clearCache('list')
    await fetchComicDetail()

    const latestPages = downloadResponse?.data?.local_page_count ?? comic.value?.total_page ?? 0
    showSuccessToast(`更新完成，当前本地 ${latestPages} 页`)
  } catch (error) {
    if (error === 'cancel') return
    console.error('检查更新失败:', error)
    showFailToast(error?.message || '检查更新失败')
  }
}
async function changeReadingStatus(status) {
  const data = await comicStore.setReadingStatus(comic.value.id, status)
  if (!data) {
    showFailToast('阅读状态保存失败')
    return false
  }
  applyReadingState(comic.value, data)
  showSuccessToast(`已改为${READING_STATUS_LABELS[status]}`)
  return true
}

async function saveEdit() {
  if (savingEdit.value) return
  savingEdit.value = true
  try {
    const form = editForm.value
    const payload = {
      title: form.title,
      author: form.author,
      author_alias: form.author_alias,
      desc: form.desc,
      series: String(form.series || '').trim(),
      version_badges: form.versionBadges?.auto ? 'auto' : [...(form.versionBadges?.badges || [])]
    }
    const response = await comicStore.editComic(comic.value.id, payload)
    if (response.code === 200) {
      const saved = response.data && typeof response.data === 'object' ? response.data : {}
      comic.value.title = form.title
      comic.value.author = form.author
      comic.value.author_alias = form.author_alias
      comic.value.desc = form.desc
      // 系列 / 版本标签以后端算好的为准（含自动识别结果），卡片列表缓存在 store 里已清掉
      for (const key of ['series', 'series_stored', 'series_auto', 'version_badges', 'name_badges', 'name_badges_auto', 'name_badges_manual', 'composite_score']) {
        if (key in saved) comic.value[key] = saved[key]
      }
      if (form.readingStatus !== readingStatus.value && !(await changeReadingStatus(form.readingStatus))) return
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

onMounted(async () => {
  updatePreviewColumns()
  previewLimit.value = previewColumns.value
  window.addEventListener('resize', onWindowResize)
  await fetchComicDetail()
  if (route.query.autoread === '1' && comic.value) {
    // 先 await 清除 autoread 参数（此时没有其他导航竞争），再跳转阅读器
    await router.replace({ query: { ...route.query, autoread: undefined } })
    await readingRefresh
    startReading()
    return
  }
  fetchAllTags()
  listStore.fetchLists('comic')
})

onUnmounted(() => {
  window.removeEventListener('resize', onWindowResize)
  window.removeEventListener('ulw-reader-closed', onReaderClosed)
})

// iOS App 的原生阅读器关掉了：读到哪页要刷新
function onReaderClosed(event) {
  if (String(event.detail?.id || '') === String(comic.value?.id || '')) setTimeout(refreshReading, 400) // 等阅读器最后一次进度存好
}
window.addEventListener('ulw-reader-closed', onReaderClosed)

function onWindowResize() {
  updatePreviewColumns()
}

watch(() => route.params.id, async (newId) => {
  console.log('[Detail] watch id:', newId)
  await fetchComicDetail()
})

</script>

<style scoped src="@/styles/comic-detail.css"></style>
