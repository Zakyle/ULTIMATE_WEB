<template>
  <div
    class="video-detail desktop-page-shell f-detail"
    :class="{ 'video-detail-desktop': isDesktop, 'video-detail-mobile': isMobile, 'has-tint': coverTint }"
    :style="tintStyle(coverTint)"
  >
    <UiNavBar
      title="预览视频详情"
      left-text="返回"
      left-arrow
      @click-left="goBack"
    >
      <template #right>
        <UiIcon
          :name="isFavoritedVideo ? 'star' : 'star-o'"
          class="nav-icon"
          :class="{ active: isFavoritedVideo }"
          @click="toggleFavorite"
          :title="isFavoritedVideo ? '取消收藏' : '收藏'"
        />
        <UiIcon
          name="delete-o"
          class="nav-icon"
          @click="handleMoveToTrash"
          title="移入回收站"
        />
      </template>
    </UiNavBar>
    
    <div v-if="loading" class="video-skeleton" aria-busy="true">
      <div class="ui-skeleton video-skeleton__stage" />
      <div class="ui-skeleton video-skeleton__line" style="width: 58%; height: 26px" />
      <div class="ui-skeleton video-skeleton__line" style="width: 32%" />
      <div class="ui-skeleton video-skeleton__line" style="width: 44%" />
    </div>
    
    <div v-else-if="recommendation" class="detail-content">
      <div class="video-stage" :style="{ '--hero-cover': preferredCoverUrl ? `url(&quot;${preferredCoverUrl}&quot;)` : 'none' }">
        <div class="hero-backdrop" aria-hidden="true" />
      <!-- 视频播放器 -->
      <div class="video-player-section" v-if="showPlayer">
        <div class="video-wrapper">
          <VideoPlayer
            class="video-element"
            :storage-key="playerStorageKey"
            :quality-options="qualityOptions"
            :current-quality="currentQuality"
            :has-prev="adjacentEpisode(-1) !== null"
            :has-next="adjacentEpisode(1) !== null"
            :episodes="playerEpisodes"
            :current-episode="currentEpisodeIndex || 0"
            :video-id="String(recommendationId || '')"
            :media-title="recommendation?.title || ''"
            @element="videoPlayer = $event"
            @error="handlePlayerElementError"
            @change-quality="changeQuality"
            @prev="playAdjacentEpisode(-1)"
            @next="playAdjacentEpisode(1)"
            @select-episode="playEpisode"
            @watch="recordWatchSeconds"
          />
        </div>
        <div v-if="primarySourceGroups.length > 1 || currentProviderGroups.length > 1" class="player-controls">
          <div v-if="primarySourceGroups.length > 1" class="source-selector">
            <span class="source-label">播放源</span>
            <UiButton
              v-for="group in primarySourceGroups"
              :key="group.key"
              :type="activePrimarySourceKey === group.key ? 'primary' : 'default'"
              size="small"
              class="episode-button"
              @click="switchPrimarySourceGroup(group)"
            >
              {{ group.label }}
              <span v-if="!group.available" class="resolution-badge">
                不可用
              </span>
            </UiButton>
          </div>
          <div v-if="currentProviderGroups.length > 1" class="source-selector">
            <span class="source-label">{{ activePrimarySourceKey === 'remote' ? '远程平台' : '播放平台' }}</span>
            <UiButton 
              v-for="group in currentProviderGroups"
              :key="group.key"
              :type="activeProviderKey === group.key ? 'primary' : 'default'"
              size="small"
              class="episode-button"
              @click="switchProviderGroup(group)"
            >
              {{ group.label }}
            </UiButton>
          </div>
        </div>
      </div>
      
      <!-- 封面预览 -->
      <div v-else class="video-preview" :class="{ 'is-unavailable': !canPlayPrimary }" @click="handleCoverPlayClick">
        <div class="cover-container">
          <UiImage 
            v-if="preferredCoverUrl"
            :src="preferredCoverUrl" 
            fit="cover"
            class="cover-image"
          />
          <div v-else class="cover-placeholder">
            <UiIcon name="video-o" />
            <span>暂无封面</span>
          </div>
        </div>
        <div v-if="canPlayPrimary" class="play-overlay">
          <span class="play-orb">
            <AppIcon name="play" :size="26" :stroke-width="2" />
          </span>
          <span class="play-text">{{ playText }}</span>
        </div>
        <div v-else class="play-overlay play-overlay--unavailable">
          <span class="play-text">暂无可播放的正片</span>
          <span class="play-subtext">{{ unavailablePlayHint }}</span>
        </div>
      </div>
      </div>

      <div v-if="detailEpisodeList.length > 1" class="episode-section">
        <div class="episode-section-header">
          <span>{{ activePrimarySourceLabel }}选集</span>
          <span>{{ detailEpisodeList.length }} 集</span>
        </div>
        <SegmentTabs
          v-model="episodeSegment"
          :segments="episodeSegments"
          aria-label="选集分段"
          class="episode-segments"
        />
        <div class="episode-grid">
          <button
            v-for="episode in pagedEpisodeList"
            :key="episode.index"
            type="button"
            class="episode-card"
            :class="{ 'is-active': shownEpisodeIndex === episode.index }"
            @click="playEpisode(episode)"
          >
            <span class="episode-index">{{ episode.index }}</span>
            <span class="episode-name">{{ episode.name }}</span>
          </button>
        </div>
      </div>
      
      <section class="video-info">
        <header class="video-head">
          <div class="video-eyebrow">
            <span class="eyebrow-chip is-preview">预览库</span>
            <span v-if="recommendation.platform" class="eyebrow-text">{{ recommendation.platform }}</span>
            <span v-if="recommendation.date" class="eyebrow-text">{{ recommendation.date }}</span>
          </div>
          <h1 class="video-title">{{ recommendation.title }}</h1>
          <div class="meta-chips">
            <span class="meta-chip meta-chip--mono" :title="'番号 ' + (recommendation.code || '-')">{{ recommendation.code || '-' }}</span>
            <a
              v-if="recommendation.source_page?.url"
              class="meta-chip meta-chip--link"
              :href="recommendation.source_page.url"
              target="_blank"
              rel="noopener noreferrer"
              :title="`在 ${recommendation.source_page.label} 打开：${recommendation.source_page.url}`"
            >
              在 {{ recommendation.source_page.label }} 打开
              <UiIcon name="share-o" />
            </a>
          </div>
          <UiIcon name="edit" class="info-edit-btn" @click="openEdit" title="编辑信息" />
        </header>

        <VideoStats :video="recommendation" />

        <div class="detail-action-strip">
          <UiButton
            size="small"
            plain
            class="favorite-action"
            :class="{ 'is-active': isFavoritedVideo }"
            :icon="isFavoritedVideo ? 'star' : 'star-o'"
            @click="toggleFavorite"
          >
            {{ isFavoritedVideo ? '已收藏' : '收藏' }}
          </UiButton>
          <UiButton size="small" plain icon="records-o" @click="openListManager">
            加入清单
          </UiButton>
          <UiButton size="small" plain type="danger" icon="delete-o" @click="handleMoveToTrash">
            删除
          </UiButton>
        </div>

        <dl class="info-grid">
          <div v-if="compositeScore" class="info-row">
            <dt class="label">综合</dt>
            <dd class="value">
              {{ Number(compositeScore.score).toFixed(2) }} / 5
              <span class="score-hint">{{ compositeScoreHint(recommendation) }}</span>
            </dd>
          </div>

          <div v-if="recommendation.actors && recommendation.actors.length > 0" class="info-row">
            <dt class="label">演员</dt>
            <dd class="actor-tags">
              <div v-for="actor in recommendation.actors" :key="actor" class="actor-item">
                <button type="button" class="actor-chip" @click="goToActor(actor)">
                  <span class="actor-avatar">{{ String(actor).slice(0, 1) }}</span>
                  <span class="actor-name">{{ actor }}</span>
                </button>
                <UiButton
                  v-if="!isActorSubscribed(actor)"
                  size="mini"
                  type="primary"
                  plain
                  class="subscribe-button"
                  @click="subscribeActor(actor)"
                  :loading="subscribingActors.includes(actor)"
                >
                  订阅
                </UiButton>
                <span v-else class="subscribed-tag">已订阅</span>
              </div>
            </dd>
          </div>

          <div v-if="recommendation.creator" class="info-row">
            <dt class="label">片商</dt>
            <dd class="actor-tags">
              <div class="actor-item">
                <button type="button" class="actor-chip" :title="'查看片商「' + recommendation.creator + '」的全部视频'" @click="goToMaker(recommendation.creator)">
                  <span class="actor-avatar">{{ String(recommendation.creator).slice(0, 1) }}</span>
                  <span class="actor-name">{{ recommendation.creator }}</span>
                </button>
              </div>
            </dd>
          </div>

          <div v-if="recommendation.series" class="info-row">
            <dt class="label">系列</dt>
            <dd class="actor-tags">
              <div class="actor-item">
                <button type="button" class="actor-chip" :title="'查看系列「' + recommendation.series + '」的全部视频'" @click="goToSeries(recommendation.series)">
                  <span class="actor-avatar">{{ String(recommendation.series).slice(0, 1) }}</span>
                  <span class="actor-name">{{ recommendation.series }}</span>
                </button>
              </div>
            </dd>
          </div>

          <div class="info-row score-row">
            <dt class="label">评分</dt>
            <dd class="score-controls">
              <MyScoreRate v-model="scoreValue" @change="updateScore" />
            </dd>
          </div>

          <div class="info-row">
            <dt class="label">标签</dt>
            <dd class="tag-list">
              <UiTag
                v-for="tag in recommendation.tags"
                :key="tag.id"
                plain
                class="tag-item tag-filter-link"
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
              <button type="button" class="tag-tool" title="添加标签" @click="openAddTagPopup">
                <UiIcon name="plus" size="12" />
              </button>
              <button
                v-if="recommendation.tags && recommendation.tags.length"
                type="button"
                class="tag-tool tag-tool--danger"
                :class="{ 'is-active': showTagRemove }"
                :title="showTagRemove ? '完成' : '移除标签'"
                @click="showTagRemove = !showTagRemove"
              >
                <UiIcon :name="showTagRemove ? 'success' : 'minus'" size="12" />
              </button>
            </dd>
          </div>
        </dl>
      </section>
      
      <MagnetList :key="`magnets-${recommendation.id}`" :magnets="recommendation.magnets || []" :code="recommendation.code || ''" />

      <div v-if="recommendation && !behindNative" class="preview-video-section">
        <UiCellGroup title="预览视频">
          <div class="preview-video-actions">
            <UiButton
              size="small"
              plain
              type="primary"
              :loading="refreshingPreviewVideo"
              @click="refreshPreviewVideo"
            >
              更新预览视频
            </UiButton>
          </div>
          <div v-if="previewAssetList.length > 1" class="preview-video-source-selector">
            <UiButton
              v-for="asset in previewAssetList"
              :key="asset.key"
              size="small"
              :type="activePreviewAssetKey === asset.key ? 'primary' : 'default'"
              class="preview-video-source-button"
              @click="selectPreviewAsset(asset.key)"
            >
              {{ asset.label }}
            </UiButton>
          </div>
          <div class="preview-video-player-container">
            <video
              v-if="hasPreviewVideo"
              ref="previewVideoPlayer"
              controls
              playsinline
              preload="none"
              :poster="preferredCoverUrl || undefined"
              @error="handlePreviewVideoError"
              class="preview-video-player"
            ></video>
            <div v-else class="preview-video-empty">
              暂无可用预览视频，可点击上方按钮尝试更新
            </div>
          </div>
        </UiCellGroup>
      </div>
      
      <div v-if="preferredThumbnailImages.length > 0 && !behindNative" class="thumbnails-section">
        <UiCellGroup title="预览图">
          <div class="thumbnail-grid">
            <UiImage 
              v-for="(img, index) in preferredThumbnailImages" 
              :key="index"
              :src="getCoverUrl(img)"
              fit="cover"
              class="thumbnail-item"
              @click="previewImages(index)"
            />
          </div>
        </UiCellGroup>
      </div>
    </div>
    
    <EmptyState
      v-else
      icon="🎬"
      title="视频不存在"
      description="该视频可能已被删除"
    />
    
    <UiActionSheet 
      v-model:show="showActions" 
      :actions="actions" 
      @select="handleAction"
    />

    <UiActionSheet
      v-model:show="showQualityPicker"
      :actions="qualityOptions"
      @select="onQualitySelect"
    />
    
    <!-- 清单选择弹窗 -->
    <AdaptiveSheet 
      v-model:show="showListPopup" 
      position="bottom" 
      round 
      :style="{ height: '60%' }"
      title="加入清单"
      primary-text="保存"
      @primary="addToLists"
    >
      <div class="list-popup">
        <UiNavBar v-if="!desktopUi" title="加入清单">
          <template #right>
            <UiButton type="primary" size="small" @click="addToLists">保存</UiButton>
          </template>
        </UiNavBar>
        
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
                <span class="list-count">({{ list.video_count || 0 }})</span>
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

    <!-- 编辑弹窗 -->
    <AdaptiveSheet 
      v-model:show="showEditPopup" 
      position="bottom" 
      round 
      :style="{ height: '60%' }"
      title="编辑视频信息"
      primary-text="保存"
      @primary="saveEdit"
    >
      <div class="edit-popup">
        <UiNavBar v-if="!desktopUi" title="编辑视频信息">
          <template #right>
            <UiButton type="primary" size="small" @click="saveEdit">保存</UiButton>
          </template>
        </UiNavBar>

        <UiCellGroup inset>
          <UiField v-model="editForm.title" label="标题" placeholder="请输入标题" />
          <UiField v-model="editForm.code" label="番号" placeholder="请输入番号" />
          <UiField v-model="editForm.date" label="日期" placeholder="请输入发布日期" />
          <UiField v-model="editForm.series" label="系列" placeholder="请输入系列名称" />
          <VersionBadgeEditor
            v-model="editForm.versionBadges"
            :auto-badges="recommendation.name_badges_auto || []"
            :has-auto-source="(recommendation.name_badges_auto || []).length > 0"
          />
          <UiField
            v-model="editForm.actors"
            label="演员"
            placeholder="多个演员请用逗号分隔"
          />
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

    <!-- 标签弹窗 -->
    <AdaptiveSheet 
      v-model:show="showTagPopup" 
      position="bottom" 
      round 
      :style="{ height: '60%' }"
      title="添加标签"
      primary-text="保存"
      @primary="saveTags"
    >
      <div class="tag-popup">
        <UiNavBar v-if="!desktopUi" title="添加标签">
          <template #right>
            <UiButton type="primary" size="small" @click="saveTags">保存</UiButton>
          </template>
        </UiNavBar>

        <div class="tag-select-list">
          <UiCheckboxGroup v-model="selectedTagIds">
            <UiCellGroup inset>
              <UiCell
                v-for="tag in allTags"
                :key="tag.id"
                clickable
                @click="toggleTag(tag.id)"
              >
                <template #title>
                  <span>{{ tag.name }}</span>
                  <span class="tag-count">({{ tag.video_count || 0 }})</span>
                </template>
                <template #right-icon>
                  <UiCheckbox :name="tag.id" @click.stop />
                </template>
              </UiCell>
            </UiCellGroup>
          </UiCheckboxGroup>
        </div>
      </div>
    </AdaptiveSheet>

    <TagAddPopup
      v-model:show="showAddTag"
      :tags="allTags"
      :current-tags="recommendation?.tags || []"
      :current-tag-ids="recommendation?.tag_ids || []"
      content-type="video"
      :bind="bindTagToCurrent"
    />

  </div>
</template>

<script setup>
import { UiActionSheet, UiButton, UiCell, UiCellGroup, UiCheckbox, UiCheckboxGroup, UiField, UiIcon, UiImage, UiNavBar, UiTag } from '@/components/ui'
import { desktopUi } from '@/desktop/desktopUi'
import AdaptiveSheet from '@/components/common/AdaptiveSheet.vue'
import { useVideoDetail } from '@/composables/useVideoDetail'
import TagAddPopup from '@/components/tag/TagAddPopup.vue'
import MyScoreRate from '@/components/common/MyScoreRate.vue'
import VideoStats from '@/components/video/VideoStats.vue'
import { compositeScoreHint } from '@/components/video/videoStats'
import VideoPlayer from '@/components/video/VideoPlayer.vue'
import VersionBadgeEditor from '@/components/video/VersionBadgeEditor.vue'
import { ref, computed, watch, onMounted, onUnmounted } from 'vue'
import { isNativeRoute, keepPlayingInAddress, nativeUi } from '@/runtime/iosNative'
import { useRoute, useRouter } from 'vue-router'
import {  showSuccessToast, showFailToast, showConfirmDialog,  showLoadingToast, closeToast } from '@/composables/vantFeedback'
import { useVideoRecommendationStore, useListStore, useActorStore } from '@/stores'
import { tagApi } from '@/api/tag'
import { EmptyState } from '@/components'
import AppIcon from '@/components/common/AppIcon.vue'
import SegmentTabs from '@/components/common/SegmentTabs.vue'
import { useSegmentedList } from '@/composables/useSegmentedList'
import { useDevice } from '@/composables/useDevice'
import MagnetList from '@/components/video/MagnetList.vue'
import { getCoverUrl } from '@/utils'
import { useCoverTint, tintStyle } from '@/desktop/coverTint'
import { useVideoPlayback } from '@/composables/useVideoPlayback'
import { usePreviewVideo, hasPendingPreviewAssetDownload } from '@/composables/usePreviewVideo'

const route = useRoute()
// iOS App 的原生详情页盖在上面，这一页只管放视频：看不见的预览视频、预览图不加载
const behindNative = computed(() => nativeUi && isNativeRoute(route))
const router = useRouter()
const videoRecommendationStore = useVideoRecommendationStore()
const listStore = useListStore()
const actorStore = useActorStore()
const { isDesktop, isMobile } = useDevice()

const recommendation = ref(null)
const loading = ref(true)
const showActions = ref(false)
const showEditPopup = ref(false)
const showTagPopup = ref(false)
const selectedTagIds = ref([])
const scoreValue = ref(0)

const showTagRemove = ref(false)

const refreshingPreviewVideo = ref(false)
const assetRefreshAttempts = ref(0)

const MAX_ASSET_REFRESH_ATTEMPTS = 4
const ASSET_REFRESH_DELAY_MS = 2500

const editForm = ref({
  title: '',
  code: '',
  date: '',
  series: '',
  actors: '',
  desc: '',
  versionBadges: { auto: false, badges: [] }
})

const actions = computed(() => {
  if (recommendation.value?.is_deleted) {
    return [
      { name: '永久删除', value: 'delete', color: 'var(--danger-500)' }
    ]
  }
  return [
    { name: '添加标签', value: 'tags' },
    { name: '移入回收站', value: 'trash', color: 'var(--danger-500)' }
  ]
})

const recommendationId = computed(() => route.params.id)

// 主播放器与预览视频（与视频详情共用）
const {
  showPlayer,
  showQualityPicker,
  videoPlayer,
  currentQuality,
  activePrimarySourceKey,
  activeProviderKey,
  primarySourceGroups,
  activePrimarySourceLabel,
  currentProviderGroups,
  detailEpisodeList,
  qualityOptions,
  currentEpisodeIndex,
  changeQuality,
  syncPrimarySourceSelection,
  playEpisode,
  loadPlayUrls,
  switchProviderGroup,
  switchPrimarySourceGroup,
  onQualitySelect,
  handlePlayerElementError
} = useVideoPlayback({
  media: recommendation,
  // 远程源（display.remote / display.teledrive）自带剧集清单，没有番号也能播
  canLoad: () => canPlayPrimary.value,
  fetchPlayUrls: (params) => videoRecommendationStore.getPlayUrls(recommendationId.value, params),
  onEpisode: (index) => rememberEpisode(index),
  logContext: () => ({ recommendationId: recommendationId.value })
})

// 远程源（display.remote / display.teledrive）自带剧集清单，没有番号也能播；
// 只有番号、又没装在线播放源插件时，后端不会给出可用的播放源，这里也不给「点击播放」
const canPlayPrimary = computed(() => {
  const display = recommendation.value?.display || {}
  const remotePayload = display.remote && typeof display.remote === 'object'
    ? display.remote
    : (display.teledrive && typeof display.teledrive === 'object' ? display.teledrive : null)
  const remoteEpisodeCount = Array.isArray(remotePayload?.episodes) ? remotePayload.episodes.length : 0
  return primarySourceGroups.value.length > 0 || detailEpisodeList.value.length > 0 || remoteEpisodeCount > 0
})
const unavailablePlayHint = computed(() => (
  Array.isArray(recommendation.value?.magnets) && recommendation.value.magnets.length
    ? '可先导入本地库，再用下方磁力下载，放进同步文件夹或用一次性导入把文件挂上来'
    : '这里只有信息和预览片段，需要导入视频文件后才能播放正片'
))

const {
  previewVideoPlayer,
  activePreviewAssetKey,
  previewAssetList,
  hasPreviewVideo,
  syncPreviewAssetSelection,
  selectPreviewAsset,
  handlePreviewVideoError,
  mountPreviewVideoSource
} = usePreviewVideo({ media: recommendation, loading })

// 与另一个视频详情页共用的部分
const {
  showListPopup,
  selectedListIds,
  subscribingActors,
  showAddTag,
  allTags,
  episodeSegments,
  episodeSegment,
  pagedEpisodeList,
  shownEpisodeIndex,
  playText,
  rememberEpisode,
  playerStorageKey,
  playerEpisodes,
  adjacentEpisode,
  playAdjacentEpisode,
  handleCoverPlayClick,
  customLists,
  isFavoritedVideo,
  preferredCoverPath,
  preferredThumbnailImages,
  clearAssetRefreshTimer,
  setAssetRefreshTimer,
  compositeScore,
  recordReadingHistory,
  recordWatchSeconds,
  isActorSubscribed,
  subscribeActor,
  toggleFavorite,
  toggleListItem,
  openListManager,
  addToLists,
  updateScore,
  goToActor,
  goToMaker,
  goToSeries,
  filterByTag,
  previewImages,
  handleMoveToTrash,
  handleDeletePermanently,
  openAddTagPopup,
  goBack
} = useVideoDetail({
  media: recommendation,
  mediaId: recommendationId,
  store: videoRecommendationStore,
  source: 'preview',
  storagePrefix: 'video-rec',
  canPlay: () => canPlayPrimary.value,
  unavailableHint: () => unavailablePlayHint.value,
  loadPlayUrls,
  playEpisode,
  detailEpisodeList,
  currentEpisodeIndex,
  reload: () => loadVideo(),
  fetchAllTags: () => fetchAllTags()
})

const preferredCoverUrl = computed(() => getCoverUrl(preferredCoverPath.value))
const coverTint = useCoverTint(() => (desktopUi.value ? preferredCoverUrl.value : ''))
function schedulePreviewAssetRefresh() {
  clearAssetRefreshTimer()

  if (!recommendationId.value || !recommendation.value || !hasPendingPreviewAssetDownload(recommendation.value)) {
    return
  }

  if (assetRefreshAttempts.value >= MAX_ASSET_REFRESH_ATTEMPTS) {
    return
  }

  assetRefreshAttempts.value += 1
  setAssetRefreshTimer(async () => {
    try {
      const detail = await videoRecommendationStore.fetchDetailSnapshot(recommendationId.value)
      if (detail) {
        recommendation.value = detail
        syncPrimarySourceSelection(detail)
        syncPreviewAssetSelection(detail)
        if (detail?.score) {
          scoreValue.value = detail.score
        }
      }
    } catch (error) {
      console.warn('刷新预览资源失败:', error)
    } finally {
      if (hasPendingPreviewAssetDownload(recommendation.value)) {
        schedulePreviewAssetRefresh()
      }
    }
  }, ASSET_REFRESH_DELAY_MS)
}

async function refreshPreviewVideo() {
  if (!recommendationId.value || refreshingPreviewVideo.value) {
    return
  }

  clearAssetRefreshTimer()
  assetRefreshAttempts.value = 0
  refreshingPreviewVideo.value = true
  showLoadingToast({
    message: '正在更新预览视频…',
    forbidClick: true
  })

  try {
    const response = await videoRecommendationStore.refreshPreviewVideo(recommendationId.value, 'preview')
    closeToast()

    if (response?.code !== 200 || !response?.data) {
      showFailToast(response?.msg || '更新预览视频失败')
      return
    }

    recommendation.value = response.data
    syncPrimarySourceSelection(response.data)
    syncPreviewAssetSelection(response.data)
    if (response.data?.score) {
      scoreValue.value = response.data.score
    }
    schedulePreviewAssetRefresh()
    await mountPreviewVideoSource()
    showSuccessToast('预览视频链接已刷新，后台正在重新下载')
  } catch (error) {
    closeToast()
    console.error('更新预览视频失败:', error)
    showFailToast('更新预览视频失败')
  } finally {
    refreshingPreviewVideo.value = false
  }
}

async function loadVideo() {
  loading.value = String(recommendation.value?.id ?? '') !== String(recommendationId.value)
  clearAssetRefreshTimer()
  assetRefreshAttempts.value = 0
  try {
    const data = await videoRecommendationStore.fetchDetail(recommendationId.value)
    recommendation.value = data
    recordReadingHistory(data)
    syncPrimarySourceSelection(data)
    syncPreviewAssetSelection(data)
    if (data?.score) {
      scoreValue.value = data.score
    }
    if (data?.list_ids) {
      selectedListIds.value = [...data.list_ids]
    }
  } finally {
    loading.value = false
  }

  schedulePreviewAssetRefresh()

  // iOS App 的原生预览库详情点了播放：网页静默打开这页（?native=1&autoplay=1）再拉起原生播放器
  if (route.query.autoplay === '1') {
    if (canPlayPrimary.value) {
      const episodeIndex = Number(route.query.ep) || 0
      loadPlayUrls(episodeIndex > 0 ? { episodeIndex } : {})
    } else {
      showFailToast('这部视频还没有可播放的正片')
    }
  }

  Promise.allSettled([
    listStore.fetchLists('video'),
    actorStore.fetchList()
  ]).catch((error) => {
    console.warn('加载附加数据失败:', error)
  })
}

// 原生详情页又点了一次播放
function onNativeReplay() {
  const el = videoPlayer.value
  const episodeIndex = Number(route.query.ep) || 0
  // 点的是另一集（放的时候在播放器里换过集）
  if (showPlayer.value && episodeIndex && episodeIndex !== currentEpisodeIndex.value) playEpisode({ index: episodeIndex })
  else if (showPlayer.value && el?.src) el.play().catch(() => {})
  else if (canPlayPrimary.value) loadPlayUrls(episodeIndex ? { episodeIndex } : {})
}
onMounted(() => window.addEventListener('ulw-native-replay', onNativeReplay))
onUnmounted(() => window.removeEventListener('ulw-native-replay', onNativeReplay))
watch([() => route.params.id, currentEpisodeIndex, showPlayer], () => {
  if (showPlayer.value) keepPlayingInAddress(route, currentEpisodeIndex.value)
}, { flush: 'post' })

async function openEdit() {
  editForm.value = {
    title: recommendation.value.title || '',
    code: recommendation.value.code || '',
    date: recommendation.value.date || '',
    series: recommendation.value.series || '',
    actors: (recommendation.value.actors || []).join(', '),
    desc: recommendation.value.desc || '',
    versionBadges: {
      // 预览库没有本地文件名可识别，只有手动设置
      auto: !recommendation.value.name_badges_manual && (recommendation.value.name_badges_auto || []).length > 0,
      badges: [...(recommendation.value.name_badges || [])]
    }
  }
  showEditPopup.value = true
}

async function handleAction(action) {
  showActions.value = false
  
  if (action.value === 'tags') {
    selectedTagIds.value = [...(recommendation.value.tag_ids || [])]
    await fetchAllTags()
    showTagPopup.value = true
  } else if (action.value === 'trash') {
    await handleMoveToTrash()
  } else if (action.value === 'delete') {
    await handleDeletePermanently()
  }
}

async function bindTagToCurrent(tagId, { created }) {
  const response = await tagApi.batchAddTagsToVideos([recommendationId.value], [tagId])
  if (response?.code !== 200) {
    throw new Error(response?.msg || '绑定标签失败')
  }
  await loadVideo()
  if (created) await fetchAllTags()
}

async function handleRemoveTag(tag) {
  try {
    await showConfirmDialog({ title: '移除标签', message: `确定移除「${tag.name}」吗？` })
  } catch { return }
  try {
    await tagApi.batchRemoveTagsFromVideos([recommendationId.value], [tag.id])
    await loadVideo()
    showSuccessToast('标签已移除')
  } catch (e) {
    showFailToast('移除失败')
  }
}

async function fetchAllTags() {
  try {
    const response = await videoRecommendationStore.fetchTags()
    if (response.code === 200) {
      allTags.value = response.data || []
    }
  } catch (error) {
    console.error('获取标签列表失败:', error)
  }
}

function toggleTag(tagId) {
  const index = selectedTagIds.value.indexOf(tagId)
  if (index > -1) {
    selectedTagIds.value.splice(index, 1)
  } else {
    selectedTagIds.value.push(tagId)
  }
}

async function saveEdit() {
  try {
    const { versionBadges, ...fields } = editForm.value
    const response = await videoRecommendationStore.editRecommendation(recommendationId.value, {
      ...fields,
      version_badges: versionBadges.auto ? 'auto' : [...versionBadges.badges]
    })
    if (response.code === 200) {
      Object.assign(recommendation.value, {
        version_badges: response.data?.version_badges,
        name_badges: response.data?.name_badges || [],
        name_badges_auto: response.data?.name_badges_auto || [],
        name_badges_manual: Boolean(response.data?.name_badges_manual)
      })
      recommendation.value.title = editForm.value.title
      recommendation.value.code = editForm.value.code
      recommendation.value.date = editForm.value.date
      recommendation.value.series = editForm.value.series
      recommendation.value.actors = editForm.value.actors.split(',').map(a => a.trim()).filter(a => a)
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

async function saveTags() {
  try {
    const response = await videoRecommendationStore.bindTags(recommendationId.value, selectedTagIds.value)
    if (response.code === 200) {
      recommendation.value.tag_ids = [...selectedTagIds.value]
      const tagMap = {}
      allTags.value.forEach(tag => {
        tagMap[tag.id] = tag.name
      })
      recommendation.value.tags = selectedTagIds.value.map(id => ({
        id,
        name: tagMap[id] || id
      }))
      showTagPopup.value = false
      showSuccessToast('标签已保存')
    } else {
      showFailToast(response.msg || '标签绑定失败')
    }
  } catch (error) {
    console.error('标签绑定失败:', error)
    showFailToast('标签绑定失败')
  }
}

</script>

<style scoped src="@/styles/video-detail.css"></style>

