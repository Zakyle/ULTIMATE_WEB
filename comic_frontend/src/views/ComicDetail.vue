<template>
  <div class="comic-detail desktop-page-shell">
    <van-nav-bar title="漫画详情" left-text="返回" left-arrow @click-left="$router.back()">
      <template #right>
        <template v-if="isThirdPartyMode">
          <van-button size="small" type="primary" @click="handleThirdPartyImport" :loading="importing">
            导入
          </van-button>
        </template>
        <template v-else>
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
            @click="showActionSheet = true"
            title="更多操作"
          />
        </template>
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
    
    <div v-else-if="!comic" class="empty">
      <van-empty :description="emptyDescription" />
    </div>
    
    <div v-else class="detail-content">
      <section class="hero" :style="{ '--hero-cover': coverUrl ? `url(&quot;${coverUrl}&quot;)` : 'none' }">
        <div class="hero-backdrop" aria-hidden="true" />

        <div class="hero-cover">
          <van-image
            :src="coverUrl"
            fit="cover"
            class="cover"
            lazy-load
            @click="isThirdPartyMode ? startThirdPartyReading() : startReading()"
          >
            <template #loading>
              <van-loading class="loading" />
            </template>
          </van-image>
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
            <span
              v-if="!isThirdPartyMode"
              class="eyebrow-chip"
              :class="`eyebrow-chip--${readingStatus}`"
            >{{ READING_STATUS_LABELS[readingStatus] }}</span>
            <van-icon v-if="!isThirdPartyMode" name="edit" class="info-edit-btn" title="编辑信息" @click="openEdit" />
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
            <span v-else class="author-unknown">未知作者</span>
            <van-button
              v-if="!isThirdPartyMode && comic.author && !isSubscribed"
              size="mini"
              type="primary"
              plain
              :loading="subscribing"
              @click="subscribeAuthor"
            >
              订阅作者
            </van-button>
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
              <van-button
                type="primary"
                class="read-button"
                :disabled="!comic.image_urls || comic.image_urls.length === 0"
                @click="startThirdPartyReading"
              >
                在线阅读
              </van-button>
              <van-button plain class="secondary-button" :loading="importing" @click="handleThirdPartyImport">
                导入到本地
              </van-button>
            </template>
            <template v-else>
              <van-button type="primary" class="read-button" @click="startReading">
                <span class="read-button__inner">
                  <AppIcon name="play" :size="14" />
                  {{ comic.current_page > 1 ? `继续阅读 · 第 ${comic.current_page} 页` : '开始阅读' }}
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
                <van-button
                  v-if="visionDraftAvailable"
                  size="small"
                  plain
                  icon="photograph"
                  :loading="visionDrafting"
                  @click="handleVisionDraft"
                >
                  识图补全
                </van-button>
                <van-button size="small" plain type="danger" icon="delete-o" @click="handleMoveToTrash">
                  删除
                </van-button>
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
              <van-tag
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
              </van-tag>
              <span v-if="!comic.tags || comic.tags.length === 0" class="tags-empty">暂无标签</span>
              <button type="button" class="tag-tool" title="添加标签" @click="openAddTagPopup">
                <van-icon name="plus" />
              </button>
              <button
                v-if="comic.tags && comic.tags.length > 0"
                type="button"
                class="tag-tool tag-tool--danger"
                :class="{ 'is-active': showTagRemove }"
                title="移除标签"
                @click="showTagRemove = !showTagRemove"
              >
                <van-icon name="minus" />
              </button>
            </div>
          </section>

          <section v-else-if="thirdPartyTagNames.length" class="panel">
            <h2 class="section-title">标签</h2>
            <div class="tags-container">
              <van-tag v-for="name in thirdPartyTagNames" :key="name" size="medium" type="primary" plain class="tag">
                {{ name }}
              </van-tag>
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
                    <van-tag v-if="chapter.isCurrent" size="medium" type="primary" plain class="chapter-current-tag">
                      当前
                    </van-tag>
                  </span>
                  <span class="chapter-meta">{{ chapter.pageRangeLabel }} · 共 {{ chapter.pageCountLabel }}</span>
                </span>
                <span class="chapter-side">
                  <span class="chapter-state">{{ chapter.statusText }}</span>
                  <van-icon name="arrow" class="chapter-arrow" />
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
                <img :src="item.url" class="preview-image" loading="lazy" />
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
                    <van-icon name="description" />
                  </button>
                </dd>
              </div>
            </dl>
          </section>
        </aside>
      </div>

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
    <van-popup 
      v-model:show="showEditPopup" 
      position="bottom" 
      round 
      :style="{ height: '60%' }"
    >
      <div class="edit-popup">
        <van-nav-bar title="编辑漫画信息">
          <template #right>
            <van-button type="primary" size="small" @click="saveEdit">保存</van-button>
          </template>
        </van-nav-bar>
        
        <van-cell-group inset>
          <van-field v-model="editForm.title" label="标题" placeholder="请输入标题" />
          <van-field v-model="editForm.author" label="作者" placeholder="请输入作者" />
          <van-field v-model="editForm.author_alias" label="作者别名" placeholder="没有可留空" />
          <van-field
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
          <van-field 
            v-model="editForm.desc" 
            label="简介" 
            type="textarea" 
            rows="3"
            placeholder="请输入简介" 
          />
        </van-cell-group>
        <div v-if="comic.source !== 'preview'" style="padding: 0 16px 16px;">
          <van-button
            type="primary"
            plain
            block
            :loading="refreshingLocalMetadata"
            @click="refreshLocalMetadata"
          >
            按标题更新信息
          </van-button>
        </div>
      </div>
    </van-popup>
    
    
    <van-popup 
      v-model:show="showListPopup" 
      position="bottom" 
      round 
      :style="{ height: '50%' }"
    >
      <div class="list-popup">
        <van-nav-bar title="管理清单" left-text="取消" @click-left="showListPopup = false" />
        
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
        
        <div class="list-action">
          <van-button type="primary" block @click="addToLists">保存</van-button>
        </div>
      </div>
    </van-popup>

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
  </div>
</template>

<script setup>
import TagAddPopup from '@/components/tag/TagAddPopup.vue'
import AppIcon from '@/components/common/AppIcon.vue'
import CoverCropEditor from '@/components/common/CoverCropEditor.vue'
import { cardCoverAspect, patchItemDisplay } from '@/utils/coverCrop'
import VersionBadgeEditor from '@/components/video/VersionBadgeEditor.vue'
import MyScoreRate from '@/components/common/MyScoreRate.vue'
import SegmentTabs from '@/components/common/SegmentTabs.vue'
import { useSegmentedList } from '@/composables/useSegmentedList'
import { ref, onMounted, onUnmounted, computed, watch } from 'vue'
import { useRoute, useRouter } from 'vue-router'
import { useComicStore, useTagStore, useListStore, useRuntimeStore } from '@/stores'
import { buildCoverUrl, buildImageUrl } from '@/api/image'
import { authorApi, comicApi, historyApi, semanticApi } from '@/api'
import { tagApi } from '@/api/tag'
import { showSuccessToast, showFailToast, showConfirmDialog } from 'vant'
import { desktopCaps, openLocalItem } from '@/runtime/desktopShell'
import { applyListMembershipChanges, buildListChangeMessage, comicReadingStatus, READING_STATUS_LABELS, formatDateTime, formatRelativeTime } from '@/utils'
import { copyTextToClipboard } from '@/runtime/browser'

const route = useRoute()
const router = useRouter()
const comicStore = useComicStore()
const tagStore = useTagStore()
const listStore = useListStore()
const runtimeStore = useRuntimeStore()

const comic = ref(null)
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
      showSuccessToast('已开始识图补全，完成后到「设置 → 检索方式」确认写回')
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
const showListPopup = ref(false)
const showAddTag = ref(false)
const showTagRemove = ref(false)
const showPreview = ref(false)
const previewIndex = ref(0)
const previewLimit = ref(0)
const previewColumns = ref(2)
const allTags = ref([])
const selectedListIds = ref([])
const scoreValue = ref(null)
const favoriteLoading = ref(false)
const downloadLoading = ref(false)
const subscribing = ref(false)
const isSubscribed = ref(false)
const refreshingLocalMetadata = ref(false)
const repairCoverLoading = ref(false)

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
    versionBadges: {
      auto: !Array.isArray(item.version_badges),
      badges: Array.isArray(item.version_badges) ? [...item.version_badges] : [...(item.name_badges || [])]
    }
  }
}

const editForm = ref(buildEditForm(null))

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
  menuActions.push({ name: '移入回收站', value: 'trash', color: '#ee0a24' })
  return menuActions
})
const coverUrl = computed(() => {
  return comic.value ? buildCoverUrl(comic.value.cover_url || comic.value.cover_path) : ''
})

const progressPercent = computed(() => {
  if (!comic.value || !comic.value.total_page || comic.value.total_page === 0) return 0
  return Math.round((comic.value.current_page / comic.value.total_page) * 100)
})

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
  return comic.value.preview_pages.map(page => getImageUrl(comic.value.id, page))
})

function updatePreviewColumns() {
  const w = window.innerWidth
  if (w >= 1200) previewColumns.value = 5
  else if (w >= 768) previewColumns.value = 4
  else if (w >= 480) previewColumns.value = 3
  else previewColumns.value = 2
}

const displayedPreviews = computed(() => {
  if (previewLimit.value <= 0) return previewImages.value
  return previewImages.value.slice(0, previewLimit.value)
})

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

const isFavorited = computed(() => {
  return listStore.isFavorited(comic.value)
})

const customLists = computed(() => listStore.lists || [])

const readingStatus = computed(() => (comic.value ? comicReadingStatus(comic.value) : 'unread'))
const isRead = computed(() => readingStatus.value === 'read')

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
        composite.source_rating ? `${sourceSiteLabel.value} ${Number(composite.source_rating).toFixed(2)}` : `暂无${sourceSiteLabel.value}评分`,
        `点开 ${composite.view_count || 0} 次`,
        `阅读 ${formatReadDuration(composite.watch_seconds)}`
      ].join(' · ')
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

async function fetchComicDetail() {
  const comicId = route.params.id
  isLoading.value = true

  if (isThirdPartyMode.value) {
    await fetchThirdPartyDetail(comicId)
    return
  }

  try {
    const detail = await comicStore.fetchComicDetail(comicId)
    if (detail) {
      comic.value = detail
      recordReadingHistory(detail)
      recordOpenActivity(detail)
      scoreValue.value = detail.score ?? null
      editForm.value = buildEditForm(detail)
      await checkSubscriptionStatus()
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

function recordReadingHistory(detail) {
  const contentId = detail?.id || route.params.id
  if (!contentId || isThirdPartyMode.value) return
  historyApi.recordVisit({
    contentType: 'comic',
    contentId,
    source: 'local'
  }).catch((error) => {
    console.warn('写入漫画阅读记录失败:', error)
  })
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

async function checkSubscriptionStatus() {
  if (!comic.value?.author) return
  
  try {
    const response = await authorApi.getList()
    if (response.code === 200) {
      isSubscribed.value = response.data.some(
        author => author.name.toLowerCase() === comic.value.author.toLowerCase()
      )
    }
  } catch (error) {
    console.error('检查订阅状态失败:', error)
  }
}

async function subscribeAuthor() {
  if (!comic.value?.author || subscribing.value) return
  
  subscribing.value = true
  try {
    const response = await authorApi.subscribe(comic.value.author)
    if (response.code === 200) {
      isSubscribed.value = true
      showSuccessToast('订阅成功')
    } else {
      showFailToast(response.msg || '订阅失败')
    }
  } catch (error) {
    console.error('订阅作者失败:', error)
    showFailToast('订阅失败')
  } finally {
    subscribing.value = false
  }
}

async function fetchAllTags() {
  try {
    const tags = await tagStore.fetchTags()
    if (tags) {
      allTags.value = tags
    }
  } catch (error) {
    console.error('获取标签列表失败:', error)
  }
}

function startReading() {
  router.push(`/reader/${comic.value.id}`)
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

function filterByTag(tagId) {
  if (comic.value.source === 'preview') {
    router.push({ name: 'Preview', query: { tagId: tagId } })
  } else {
    router.push({ name: 'Library', query: { tagId: tagId } })
  }
}

function filterByAuthor(author) {
  if (comic.value.source === 'preview') {
    router.push({ name: 'Preview', query: { author: author } })
  } else {
    router.push({ name: 'Library', query: { author: author } })
  }
}

async function handleScoreChange(value) {
  try {
    await comicStore.updateScore(comic.value.id, value)
    comic.value.score = value
    showSuccessToast(value ? '评分保存成功' : '已清除评分')
  } catch (error) {
    console.error('保存评分失败:', error)
    showFailToast('评分保存失败')
  }
}

function openEdit() {
  editForm.value = buildEditForm(comic.value)
  showEditPopup.value = true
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

function openListManager() {
  selectedListIds.value = [...(comic.value?.list_ids || [])]
  showListPopup.value = true
}

async function handleRepairCover() {
  if (!comic.value?.id || repairCoverLoading.value) return

  try {
    await showConfirmDialog({
      title: '修复封面',
      message: '将只修复当前漫画的封面，可能会联网重新下载封面或从本地第一页生成封面，是否继续？'
    })
  } catch (error) {
    if (error === 'cancel') return
    showFailToast(error?.message || '修复封面失败')
    return
  }

  repairCoverLoading.value = true
  try {
    const response = await comicStore.repairCover(comic.value.id)
    if (response.code !== 200) {
      showFailToast(response.msg || '修复封面失败')
      return
    }
    await fetchComicDetail()
    showSuccessToast(response.msg || '封面修复完成')
  } catch (error) {
    console.error('修复封面失败:', error)
    showFailToast(error?.message || '修复封面失败')
  } finally {
    repairCoverLoading.value = false
  }
}

async function openAddTagPopup() {
  if (allTags.value.length === 0) {
    await fetchAllTags()
  }
  showAddTag.value = true
}

// 标签变动后详情和列表缓存都过期了，不清掉会读到旧数据
function invalidateComicCache() {
  comicStore.clearCache('detail', comic.value.id)
  comicStore.clearCache('list')
}

async function bindTagToCurrent(tagId, { created }) {
  const response = await tagApi.batchAddTags([{ id: comic.value.id, source: comic.value.source || 'local' }], [tagId])
  if (response?.code !== 200) {
    throw new Error(response?.msg || '绑定标签失败')
  }
  invalidateComicCache()
  await fetchComicDetail()
  if (created) await fetchAllTags()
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
      message: `检测到远程页数 ${remotePages} 大于本地页数 ${localPages}，是否立即下载更新？`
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
async function handleMoveToTrash() {
  if (!comic.value) return
  
  try {
    const { showConfirmDialog } = await import('vant')
    await showConfirmDialog({
      title: '确认操作',
      message: '确定将此漫画移入回收站吗？'
    })
    
    const res = await comicStore.moveToTrash(comic.value.id)
    if (res.code === 200) {
      showSuccessToast('已移入回收站')
      router.back()
    } else {
      showFailToast(res.msg || '操作失败')
    }
  } catch (e) {
    if (e !== 'cancel') {
      showFailToast('操作失败')
    }
  }
}

async function saveEdit() {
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
      showEditPopup.value = false
      showSuccessToast('保存成功')
    } else {
      showFailToast(response.msg || '保存失败')
    }
  } catch (error) {
    console.error('保存失败:', error)
    showFailToast('保存失败')
  }
}

async function handleToggleFavorite() {
  favoriteLoading.value = true
  try {
    const result = await listStore.toggleFavorite(comic.value.id, comic.value.source || 'local')
    if (result !== null) {
      const FAVORITES_LIST_ID = 'list_favorites_comic'
      if (result) {
        if (!comic.value.list_ids) {
          comic.value.list_ids = []
        }
        if (!comic.value.list_ids.includes(FAVORITES_LIST_ID)) {
          comic.value.list_ids.push(FAVORITES_LIST_ID)
        }
      } else {
        if (comic.value.list_ids) {
          comic.value.list_ids = comic.value.list_ids.filter(id => id !== FAVORITES_LIST_ID)
        }
      }
      comicStore.clearCache('detail', comic.value.id)
    }
  } finally {
    favoriteLoading.value = false
  }
}

function toggleListItem(listId) {
  const index = selectedListIds.value.indexOf(listId)
  if (index > -1) {
    selectedListIds.value.splice(index, 1)
  } else {
    selectedListIds.value.push(listId)
  }
}

async function addToLists() {
  if (selectedListIds.value.length === 0 && (!comic.value.list_ids || comic.value.list_ids.length === 0)) {
    showFailToast('请选择清单')
    return
  }
  
  try {
    const { addCount, removeCount, unchanged } = await applyListMembershipChanges({
      listStore,
      contentType: 'comic',
      selectedListIds: selectedListIds.value,
      currentListIds: comic.value.list_ids || [],
      itemId: comic.value.id,
      source: comic.value.source || 'local'
    })

    if (addCount > 0 || removeCount > 0) {
      showListPopup.value = false
      selectedListIds.value = []
      comicStore.clearCache('detail', comic.value.id)
      await fetchComicDetail()
      await listStore.fetchLists('comic')

      showSuccessToast(buildListChangeMessage(addCount, removeCount))
    } else if (unchanged) {
      showSuccessToast('清单无变化')
      showListPopup.value = false
    }
  } catch (error) {
    console.error('addToLists error:', error)
    showFailToast('操作失败')
  }
}

async function markAsRead() {
  try {
    if (isRead.value) {
      await comicStore.saveProgress(comic.value.id, 1)
      comic.value.current_page = 1
      showSuccessToast('已标记为未读')
    } else {
      await comicStore.saveProgress(comic.value.id, comic.value.total_page)
      comic.value.current_page = comic.value.total_page
      showSuccessToast('已标记为已读')
    }
  } catch (error) {
    showFailToast('标记失败')
  }
}

async function handleRemoveTag(tag) {
  try {
    await showConfirmDialog({ title: '移除标签', message: `确定移除「${tag.name}」吗？` })
  } catch { return }
  try {
    const comicData = [{ id: comic.value.id, source: comic.value.source || 'local' }]
    await tagApi.batchRemoveTags(comicData, [tag.id])
    invalidateComicCache()
    await fetchComicDetail()
    showSuccessToast('标签已移除')
  } catch (e) {
    showFailToast('移除失败')
  }
}

onMounted(async () => {
  console.log('[Detail] onMounted, id:', route.params.id)
  await fetchComicDetail()
  if (route.query.autoread === '1' && comic.value) {
    // 先 await 清除 autoread 参数（此时没有其他导航竞争），再跳转阅读器
    await router.replace({ query: { ...route.query, autoread: undefined } })
    startReading()
    return
  }
  await fetchAllTags()
  await listStore.fetchLists('comic')
  updatePreviewColumns()
  previewLimit.value = previewColumns.value
  window.addEventListener('resize', onWindowResize)
})

onUnmounted(() => {
  window.removeEventListener('resize', onWindowResize)
})

function onWindowResize() {
  updatePreviewColumns()
}

watch(() => route.params.id, async (newId) => {
  console.log('[Detail] watch id:', newId)
  await fetchComicDetail()
})

watch(showListPopup, async (val) => {
  console.log('[Detail] showListPopup changed:', val)
  if (val) {
    await listStore.fetchLists('comic')
    console.log('[Detail] listStore.lists:', listStore.lists)
    console.log('[Detail] customLists:', customLists.value)
    if (comic.value) {
      selectedListIds.value = [...(comic.value.list_ids || [])]
      console.log('[Detail] selectedListIds initialized:', selectedListIds.value)
    }
  }
})
</script>

<style scoped>
/* ============================== 漫画详情（重排版） ============================== */
.comic-detail {
  padding-bottom: 32px;
  background: transparent;
}

.nav-icon {
  display: inline-grid;
  place-items: center;
  width: 34px;
  height: 34px;
  margin-left: 4px;
  border-radius: 10px;
  font-size: 20px;
  color: var(--text-secondary);
  cursor: pointer;
  transition: background-color var(--motion-fast) var(--ease-standard), color var(--motion-fast) var(--ease-standard);
}

.nav-icon:hover {
  background: var(--surface-hover);
  color: var(--text-strong);
}

.nav-icon.active {
  color: #ffb020;
}

.detail-content {
  animation: detailIn 420ms var(--ease-out) both;
}

@keyframes detailIn {
  from {
    opacity: 0;
    transform: translateY(8px);
  }

  to {
    opacity: 1;
    transform: none;
  }
}

/* ---------- 头部 ---------- */
.hero {
  position: relative;
  display: grid;
  grid-template-columns: 200px minmax(0, 1fr);
  gap: 28px;
  padding: 32px;
  overflow: hidden;
  isolation: isolate;
  border-radius: 20px;
  color: var(--text-primary);
}

.hero-backdrop {
  position: absolute;
  inset: -60px;
  z-index: -1;
  background-image: var(--hero-cover);
  background-position: center;
  background-size: cover;
  filter: blur(52px) saturate(1.4);
  opacity: 0.34;
  transform: scale(1.15);
}

.hero-backdrop::after {
  content: "";
  position: absolute;
  inset: 0;
  background: linear-gradient(180deg, transparent 0%, var(--surface-1) 94%);
}

html[data-theme='dark'] .hero-backdrop {
  opacity: 0.26;
}

.hero-cover {
  position: relative;
  align-self: start;
  width: 200px;
}

.cover {
  display: block;
  width: 100%;
  aspect-ratio: 2 / 3;
  overflow: hidden;
  border-radius: 14px;
  background: var(--surface-2);
  box-shadow: 0 18px 40px rgba(6, 12, 24, 0.32), 0 0 0 1px rgba(255, 255, 255, 0.06);
  cursor: pointer;
  transition: transform var(--motion-base, 220ms) var(--ease-out), box-shadow var(--motion-base, 220ms) var(--ease-out);
}

.cover:hover {
  transform: translateY(-2px);
  box-shadow: 0 24px 48px rgba(6, 12, 24, 0.38), 0 0 0 1px rgba(255, 255, 255, 0.1);
}

.cover :deep(.van-image__img) {
  width: 100%;
  height: 100%;
}

.loading {
  display: grid;
  place-items: center;
  height: 100%;
}

.source-badge {
  position: absolute;
  top: 10px;
  left: 10px;
  padding: 3px 9px;
  border-radius: 999px;
  font-size: 11px;
  font-weight: 700;
  letter-spacing: 0.02em;
  color: #fff;
  backdrop-filter: blur(6px);
  box-shadow: 0 4px 12px rgba(0, 0, 0, 0.25);
}

.source-badge--local {
  background: rgba(22, 163, 74, 0.88);
}

.source-badge--preview {
  background: rgba(59, 108, 246, 0.88);
}

.source-badge--remote {
  background: rgba(234, 140, 0, 0.9);
}

.cover-progress {
  position: absolute;
  left: 10px;
  right: 10px;
  bottom: 10px;
  height: 4px;
  overflow: hidden;
  border-radius: 999px;
  background: rgba(0, 0, 0, 0.45);
}

.cover-progress i {
  display: block;
  height: 100%;
  border-radius: inherit;
  background: linear-gradient(90deg, #6aa3ff, var(--brand-500));
}

.hero-body {
  display: flex;
  flex-direction: column;
  justify-content: flex-end;
  min-width: 0;
}

.hero-eyebrow {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  gap: 6px;
  margin-bottom: 10px;
}


.eyebrow-chip {
  display: inline-flex;
  align-items: center;
  height: 24px;
  padding: 0 9px;
  border-radius: 8px;
  background: rgb(var(--brand-rgb) / 0.1);
  color: var(--brand-600);
  font-size: 12px;
  font-weight: 600;
}

.eyebrow-chip--ok,
.eyebrow-chip--read {
  background: rgba(22, 163, 74, 0.12);
  color: #16a34a;
}

.eyebrow-chip--reading {
  background: rgba(234, 88, 12, 0.12);
  color: #ea580c;
}

.eyebrow-chip--muted,
.eyebrow-chip--unread {
  background: var(--surface-2);
  color: var(--text-tertiary);
}

.eyebrow-chip--badge {
  color: #fff;
  background: rgba(124, 58, 237, 0.92);
}

.eyebrow-chip--badge.is-chinese {
  background: rgba(37, 99, 235, 0.92);
}

.eyebrow-chip--badge.is-uncensored {
  background: rgba(220, 38, 38, 0.92);
}

.eyebrow-chip--badge.is-dl {
  background: rgba(13, 148, 136, 0.92);
}

.eyebrow-chip--badge.is-color {
  background: rgba(217, 119, 6, 0.92);
}

.eyebrow-chip--link {
  gap: 4px;
  text-decoration: none;
  cursor: pointer;
  transition: background 0.15s ease;
}

.eyebrow-chip--link:hover {
  background: rgb(var(--brand-rgb) / 0.18);
}

.info-edit-btn {
  display: inline-grid;
  place-items: center;
  width: 28px;
  height: 28px;
  margin-left: auto;
  border-radius: 8px;
  color: var(--text-tertiary);
  font-size: 16px;
  cursor: pointer;
  transition: background-color var(--motion-fast) var(--ease-standard), color var(--motion-fast) var(--ease-standard);
}

.info-edit-btn:hover {
  background: var(--surface-hover);
  color: var(--text-strong);
}

.title {
  margin: 0;
  color: var(--text-strong);
  font-size: 26px;
  font-weight: 750;
  line-height: 1.3;
  letter-spacing: -0.01em;
  overflow-wrap: anywhere;
}

.title-sub {
  margin: 6px 0 0;
  color: var(--text-tertiary);
  font-size: 13.5px;
  line-height: 1.5;
  overflow-wrap: anywhere;
}

.author-row {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  gap: 10px;
  margin-top: 14px;
}

.author-chip {
  display: inline-flex;
  align-items: center;
  gap: 8px;
  max-width: 100%;
  padding: 4px 12px 4px 4px;
  border: 1px solid var(--border-soft);
  border-radius: 999px;
  background: var(--surface-2);
  color: var(--text-primary);
  font: inherit;
  cursor: pointer;
  transition: border-color var(--motion-fast) var(--ease-standard), background-color var(--motion-fast) var(--ease-standard);
}

.author-chip:hover {
  border-color: rgb(var(--brand-rgb) / 0.4);
  background: rgb(var(--brand-rgb) / 0.08);
}

.author-avatar {
  display: inline-grid;
  place-items: center;
  width: 26px;
  height: 26px;
  border-radius: 50%;
  background: linear-gradient(135deg, #6aa3ff, var(--brand-600));
  color: #fff;
  font-size: 12px;
  font-weight: 700;
  flex-shrink: 0;
}

.author-alias {
  max-width: 50%;
  overflow: hidden;
  color: var(--text-secondary, #888);
  font-size: 12px;
  white-space: nowrap;
  text-overflow: ellipsis;
}

.author-name {
  overflow: hidden;
  font-size: 14px;
  font-weight: 600;
  white-space: nowrap;
  text-overflow: ellipsis;
}

.author-unknown {
  color: var(--text-tertiary);
  font-size: 14px;
}

.subscribed-tag {
  color: #16a34a;
  font-size: 12px;
  font-weight: 600;
}

.stat-row {
  display: flex;
  flex-wrap: wrap;
  gap: 8px;
  margin-top: 18px;
}

.stat {
  display: flex;
  flex-direction: column;
  gap: 2px;
  min-width: 76px;
  padding: 8px 14px;
  border: 1px solid var(--border-soft);
  border-radius: 12px;
  background: color-mix(in srgb, var(--surface-1) 72%, transparent);
  backdrop-filter: blur(8px);
}

.stat-value {
  color: var(--text-strong);
  font-size: 17px;
  font-weight: 700;
  line-height: 1.2;
  font-variant-numeric: tabular-nums;
  white-space: nowrap;
}

.stat-label {
  color: var(--text-tertiary);
  font-size: 11.5px;
}

.hero-progress {
  max-width: 520px;
  margin-top: 18px;
}

.hero-progress__head {
  display: flex;
  justify-content: space-between;
  gap: 12px;
  margin-bottom: 6px;
  color: var(--text-secondary);
  font-size: 12px;
}

.hero-progress__text {
  font-variant-numeric: tabular-nums;
}

.hero-progress__track {
  height: 6px;
  overflow: hidden;
  border-radius: 999px;
  background: var(--surface-3, rgba(127, 127, 127, 0.18));
}

.hero-progress__bar {
  height: 100%;
  border-radius: inherit;
  background: linear-gradient(90deg, #6aa3ff, var(--brand-500));
  transition: width 400ms var(--ease-out);
}

.hero-actions {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  gap: 10px;
  margin-top: 22px;
}

.read-button {
  min-width: 200px;
  height: 44px;
  padding: 0 22px;
  border-radius: 12px;
  font-size: 15px;
  font-weight: 650;
  box-shadow: 0 10px 22px rgb(var(--brand-rgb) / 0.28);
}

.read-button__inner {
  display: inline-flex;
  align-items: center;
  gap: 8px;
}

.secondary-button {
  height: 44px;
  border-radius: 12px;
}

.detail-action-strip {
  display: flex;
  flex-wrap: wrap;
  gap: 8px;
}

.detail-action-strip :deep(.van-button) {
  height: 44px;
  padding: 0 14px;
  border-radius: 12px;
  font-size: 13.5px;
}

.detail-action-strip :deep(.van-button--plain:not(.van-button--danger)) {
  border-color: var(--border-soft);
  background: var(--surface-1);
  color: var(--text-primary);
}

.detail-action-strip :deep(.favorite-action.is-active) {
  border-color: rgba(255, 176, 32, 0.5);
  background: rgba(255, 176, 32, 0.12);
  color: #e69500;
}

/* ---------- 主体两栏 ---------- */
.detail-body {
  display: grid;
  grid-template-columns: minmax(0, 1fr) 320px;
  align-items: start;
  gap: 16px;
  margin-top: 8px;
}

.detail-main,
.detail-side {
  display: flex;
  flex-direction: column;
  gap: 16px;
  min-width: 0;
}

.detail-side {
  position: sticky;
  top: 12px;
}

.panel {
  padding: 18px 20px;
  border: 1px solid var(--border-soft);
  border-radius: 16px;
  background: var(--surface-1);
}

.section-heading {
  display: flex;
  align-items: baseline;
  justify-content: space-between;
  gap: 12px;
  margin-bottom: 12px;
}

.section-title {
  margin: 0 0 12px;
  color: var(--text-strong);
  font-size: 15px;
  font-weight: 700;
}

.section-heading .section-title {
  margin: 0;
}

.section-hint {
  color: var(--text-tertiary);
  font-size: 12px;
}

.desc {
  margin: 0;
  color: var(--text-secondary);
  font-size: 14px;
  line-height: 1.75;
  white-space: pre-wrap;
  overflow-wrap: anywhere;
}

/* ---------- 标签 ---------- */
.tags-container {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  gap: 8px;
}

.tag {
  cursor: pointer;
}

.tags-empty {
  color: var(--text-tertiary);
  font-size: 13px;
}

.tag-tool {
  display: inline-grid;
  place-items: center;
  width: 28px;
  height: 24px;
  border: 1px dashed var(--border-strong, var(--border-soft));
  border-radius: 6px;
  background: transparent;
  color: var(--text-secondary);
  font-size: 12px;
  cursor: pointer;
  transition: color var(--motion-fast) var(--ease-standard), border-color var(--motion-fast) var(--ease-standard);
}

.tag-tool:hover {
  border-color: var(--brand-500);
  color: var(--brand-600);
}

.tag-tool--danger:hover,
.tag-tool--danger.is-active {
  border-color: #ee0a24;
  border-style: solid;
  color: #ee0a24;
}

/* ---------- 侧栏：评分 & 信息 ---------- */
.score-panel .section-heading {
  margin-bottom: 8px;
}

.score-number {
  color: #f5a21e;
  font-size: 18px;
  font-weight: 750;
  font-variant-numeric: tabular-nums;
}

.score-rate {
  --van-rate-icon-size: 17px;
  --van-rate-icon-gutter: 3px;
  flex-wrap: wrap;
}

.info-grid {
  display: grid;
  margin: 0;
}

.info-row {
  display: grid;
  grid-template-columns: 68px minmax(0, 1fr);
  align-items: start;
  gap: 10px;
  padding: 9px 0;
  border-top: 1px solid var(--border-soft);
}

.info-row:first-child {
  border-top: 0;
  padding-top: 0;
}

.info-label {
  color: var(--text-tertiary);
  font-size: 12.5px;
  font-weight: 600;
  line-height: 20px;
}

.info-value {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  gap: 4px 8px;
  min-width: 0;
  margin: 0;
  color: var(--text-primary);
  font-size: 13px;
  line-height: 20px;
}

.info-text {
  min-width: 0;
  overflow-wrap: anywhere;
}

.info-value--mono .info-text {
  font-family: var(--font-mono, ui-monospace, monospace);
  font-size: 12px;
  word-break: break-all;
}

.info-hint {
  color: var(--text-tertiary);
  font-size: 12px;
}

.info-copy {
  display: inline-grid;
  place-items: center;
  width: 22px;
  height: 22px;
  padding: 0;
  border: 0;
  border-radius: 6px;
  background: transparent;
  color: var(--text-tertiary);
  cursor: pointer;
}

.path-link {
  padding: 0;
  border: 0;
  background: none;
  color: inherit;
  font: inherit;
  text-align: left;
  word-break: break-all;
  cursor: pointer;
  text-decoration: underline dotted;
  text-underline-offset: 3px;
}

.path-link:hover {
  color: var(--brand-600);
  text-decoration-style: solid;
}

.info-copy:hover {
  background: var(--surface-hover);
  color: var(--text-strong);
}

.list-chips {
  display: flex;
  flex-wrap: wrap;
  gap: 6px;
}

.list-chip {
  padding: 1px 9px;
  border: 1px solid rgb(var(--brand-rgb) / 0.25);
  border-radius: 999px;
  background: rgb(var(--brand-rgb) / 0.07);
  color: var(--brand-600);
  font-size: 12px;
  line-height: 20px;
  cursor: pointer;
}

.list-chip:hover {
  background: rgb(var(--brand-rgb) / 0.14);
}

/* ---------- 章节 ---------- */
.chapter-segments {
  margin-bottom: 10px;
}

.chapter-list {
  display: grid;
  grid-template-columns: repeat(auto-fill, minmax(260px, 1fr));
  gap: 10px;
}

.chapter-card {
  position: relative;
  display: grid;
  grid-template-columns: auto minmax(0, 1fr) auto;
  align-items: center;
  gap: 12px;
  width: 100%;
  padding: 12px 14px;
  overflow: hidden;
  border: 1px solid var(--border-soft);
  border-radius: 14px;
  background: var(--surface-2);
  color: var(--text-primary);
  font: inherit;
  text-align: left;
  cursor: pointer;
  appearance: none;
  transition:
    transform var(--motion-fast) var(--ease-standard),
    border-color var(--motion-fast) var(--ease-standard);
}

.chapter-card:hover {
  transform: translateY(-1px);
  border-color: var(--border-strong);
}

.chapter-card.is-current {
  border-color: rgb(var(--brand-rgb) / 0.4);
  background: rgb(var(--brand-rgb) / 0.07);
}

.chapter-order {
  display: inline-grid;
  place-items: center;
  width: 36px;
  height: 36px;
  border-radius: 10px;
  background: rgb(var(--brand-rgb) / 0.1);
  color: var(--brand-600);
  font-size: 12px;
  font-weight: 700;
  flex-shrink: 0;
}

.chapter-main {
  display: flex;
  flex-direction: column;
  gap: 4px;
  min-width: 0;
}

.chapter-title-row {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  gap: 8px;
}

.chapter-name {
  color: var(--text-strong);
  font-size: 14px;
  font-weight: 600;
}

.chapter-meta,
.chapter-state {
  color: var(--text-tertiary);
  font-size: 12px;
}

.chapter-side {
  display: inline-flex;
  align-items: center;
  gap: 6px;
}

.chapter-state {
  white-space: nowrap;
}

.chapter-arrow {
  color: var(--text-tertiary);
}

/* ---------- 预览图 ---------- */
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
  overflow: hidden;
  border-radius: 10px;
  background: var(--surface-2);
  cursor: pointer;
  aspect-ratio: 2 / 3;
}

.preview-image {
  display: block;
  width: 100%;
  height: 100%;
  object-fit: cover;
  transition: transform 260ms var(--ease-out);
}

.preview-item:hover .preview-image {
  transform: scale(1.03);
}

.preview-page {
  position: absolute;
  left: 6px;
  bottom: 6px;
  padding: 1px 7px;
  border-radius: 999px;
  background: rgba(10, 18, 34, 0.72);
  color: #fff;
  font-size: 10.5px;
  font-variant-numeric: tabular-nums;
}

.preview-hover-overlay {
  position: absolute;
  inset: 0;
  display: flex;
  align-items: center;
  justify-content: center;
  background: rgba(0, 0, 0, 0.45);
  opacity: 0;
  transition: opacity 0.2s;
}

.preview-item:hover .preview-hover-overlay {
  opacity: 1;
}

.preview-jump-btn {
  padding: 6px 14px;
  border: none;
  border-radius: 8px;
  background: var(--brand-500);
  color: #fff;
  font-size: 13px;
  white-space: nowrap;
  cursor: pointer;
}

.preview-actions {
  display: flex;
  gap: 10px;
  margin-top: 12px;
}

.preview-action-btn {
  flex: 1;
  height: 38px;
  border: 1px solid var(--border-soft);
  border-radius: 10px;
  background: transparent;
  color: var(--text-secondary);
  font-size: 14px;
  cursor: pointer;
}

.preview-action-btn:hover {
  background: var(--surface-2);
  color: var(--text-primary);
}

.preview-action-btn--primary {
  border-color: transparent;
  background: var(--brand-500);
  color: #fff;
}

.preview-action-btn--primary:hover {
  background: var(--brand-600);
  color: #fff;
}

/* ---------- 弹窗 ---------- */
.edit-popup,
.list-popup {
  display: flex;
  flex-direction: column;
  height: 100%;
}

/* 编辑弹窗内容比弹窗高时整体滚动，标题栏固定，不让表单被压扁裁掉 */
.edit-popup {
  overflow-y: auto;
  overscroll-behavior: contain;
  padding-bottom: calc(16px + env(safe-area-inset-bottom, 0px));
}

.edit-popup > * {
  flex-shrink: 0;
}

.edit-popup > .van-nav-bar {
  position: sticky;
  top: 0;
  z-index: 2;
  background: var(--van-popup-background, var(--surface-1, #fff));
}

.list-count {
  margin-left: 4px;
  color: var(--text-tertiary);
  font-size: 12px;
}

.list-action {
  padding: 16px;
}

/* ---------- 加载骨架 ---------- */
.detail-skeleton {
  display: flex;
  gap: 28px;
  padding: 32px;
}

.detail-skeleton__cover {
  width: 200px;
  aspect-ratio: 2 / 3;
  border-radius: 14px;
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
  border-radius: 7px;
}

/* ---------- 响应式 ---------- */
@media (max-width: 1023px) {
  .detail-body {
    grid-template-columns: minmax(0, 1fr);
  }

  .detail-side {
    position: static;
  }
}

@media (max-width: 767px) {
  .hero {
    grid-template-columns: 112px minmax(0, 1fr);
    gap: 14px 16px;
    padding: 18px 14px 16px;
    border-radius: 0;
  }

  .hero-cover {
    width: 112px;
  }

  .hero-body {
    display: contents;
  }

  .hero-eyebrow,
  .title,
  .title-sub,
  .author-row {
    grid-column: 2;
  }

  .hero-eyebrow {
    grid-row: 1;
    align-self: start;
    margin-bottom: 0;
  }

  .hero-cover {
    grid-row: 1 / span 4;
  }

  .title {
    font-size: 18px;
  }

  .title-sub {
    margin-top: -8px;
    font-size: 12.5px;
  }

  .author-row {
    margin-top: 0;
  }

  .stat-row,
  .hero-progress,
  .hero-actions {
    grid-column: 1 / -1;
    margin-top: 0;
  }

  .stat-row {
    display: grid;
    grid-template-columns: repeat(auto-fit, minmax(64px, 1fr));
    gap: 6px;
  }

  .stat {
    min-width: 0;
    padding: 7px 8px;
    align-items: center;
  }

  .stat-value {
    font-size: 15px;
  }

  .hero-progress {
    max-width: none;
  }

  .read-button {
    width: 100%;
    min-width: 0;
  }

  .secondary-button {
    width: 100%;
  }

  .detail-action-strip {
    width: 100%;
    flex-wrap: nowrap;
    gap: 6px;
  }

  .detail-action-strip :deep(.van-button) {
    flex: 1 1 0;
    min-width: 0;
    height: 38px;
    padding: 0 4px;
    font-size: 12.5px;
  }

  .detail-action-strip :deep(.van-button__icon) {
    margin-right: 3px;
  }

  .detail-body {
    gap: 10px;
    padding: 0 10px;
  }

  .detail-main,
  .detail-side {
    gap: 10px;
  }

  .panel {
    padding: 14px;
    border-radius: 14px;
  }

  .preview-hover-overlay {
    display: none;
  }

  .detail-skeleton {
    gap: 16px;
    padding: 20px 16px;
  }

  .detail-skeleton__cover {
    width: 112px;
  }
}
</style>
