<template>
  <div class="video-detail desktop-page-shell" :class="{ 'video-detail-desktop': isDesktop, 'video-detail-mobile': isMobile }">
    <van-nav-bar
      title="推荐视频详情"
      left-arrow
      @click-left="goBack"
    >
      <template #right>
        <van-icon
          :name="isFavoritedVideo ? 'star' : 'star-o'"
          class="nav-icon"
          :class="{ active: isFavoritedVideo }"
          @click="toggleFavorite"
          :title="isFavoritedVideo ? '取消收藏' : '收藏'"
        />
        <van-icon
          name="delete-o"
          class="nav-icon"
          @click="handleMoveToTrash"
          title="移入回收站"
        />
      </template>
    </van-nav-bar>
    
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
          <video 
            ref="videoPlayer"
            controls
            class="video-element"
            @error="handlePlayerElementError"
          ></video>
        </div>
        <div class="player-controls">
          <div v-if="primarySourceGroups.length > 1" class="source-selector">
            <span class="source-label">播放源</span>
            <van-button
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
            </van-button>
          </div>
          <div v-if="currentProviderGroups.length > 1" class="source-selector">
            <span class="source-label">{{ activePrimarySourceKey === 'remote' ? '远程平台' : '播放平台' }}</span>
            <van-button 
              v-for="group in currentProviderGroups"
              :key="group.key"
              :type="activeProviderKey === group.key ? 'primary' : 'default'"
              size="small"
              class="episode-button"
              @click="switchProviderGroup(group)"
            >
              {{ group.label }}
            </van-button>
          </div>
          <div class="quality-selector" v-if="currentStreams.length > 1">
            <span class="quality-label">画质:</span>
            <van-button size="small" plain @click="showQualityPicker = true">
              {{ qualityOptions[currentQuality]?.name || '选择画质' }}
            </van-button>
          </div>
        </div>
      </div>
      
      <!-- 封面预览 -->
      <div v-else class="video-preview" @click="loadPlayUrls">
        <div class="cover-container">
          <van-image 
            v-if="preferredCoverUrl"
            :src="preferredCoverUrl" 
            fit="cover"
            class="cover-image"
          />
          <div v-else class="cover-placeholder">
            <van-icon name="video-o" />
            <span>暂无封面</span>
          </div>
        </div>
        <div class="play-overlay">
          <span class="play-orb">
            <AppIcon name="play" :size="26" :stroke-width="2" />
          </span>
          <span class="play-text">点击播放</span>
        </div>
      </div>
      </div>

      <div v-if="detailEpisodeList.length > 1" class="episode-section">
        <div class="episode-section-header">
          <span>{{ activePrimarySourceLabel }}选集</span>
          <span>{{ detailEpisodeList.length }} 集</span>
        </div>
        <div class="episode-grid">
          <button
            v-for="episode in detailEpisodeList"
            :key="episode.index"
            type="button"
            class="episode-card"
            :class="{ 'is-active': currentEpisodeIndex === episode.index }"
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
            <span class="eyebrow-chip is-preview">推荐 · 预览库</span>
            <span v-if="recommendation.platform" class="eyebrow-text">{{ recommendation.platform }}</span>
            <span v-if="recommendation.date" class="eyebrow-text">{{ recommendation.date }}</span>
          </div>
          <h1 class="video-title">{{ recommendation.title }}</h1>
          <div class="meta-chips">
            <span class="meta-chip meta-chip--mono" :title="'番号 ' + (recommendation.code || '-')">{{ recommendation.code || '-' }}</span>
            <span v-if="recommendation.series" class="meta-chip">系列 · {{ recommendation.series }}</span>
            <span v-if="recommendation.creator" class="meta-chip">{{ recommendation.creator }}</span>
          </div>
          <van-icon name="edit" class="info-edit-btn" @click="openEdit" title="编辑信息" />
        </header>

        <div class="detail-action-strip">
          <van-button
            size="small"
            plain
            class="favorite-action"
            :class="{ 'is-active': isFavoritedVideo }"
            :icon="isFavoritedVideo ? 'star' : 'star-o'"
            @click="toggleFavorite"
          >
            {{ isFavoritedVideo ? '已收藏' : '收藏' }}
          </van-button>
          <van-button size="small" plain icon="records-o" @click="openListManager">
            加入清单
          </van-button>
          <van-button size="small" plain type="danger" icon="delete-o" @click="handleMoveToTrash">
            删除
          </van-button>
        </div>

        <dl class="info-grid">
          <div v-if="recommendation.actors && recommendation.actors.length > 0" class="info-row">
            <dt class="label">演员</dt>
            <dd class="actor-tags">
              <div v-for="actor in recommendation.actors" :key="actor" class="actor-item">
                <button type="button" class="actor-chip" @click="goToActor(actor)">
                  <span class="actor-avatar">{{ String(actor).slice(0, 1) }}</span>
                  <span class="actor-name">{{ actor }}</span>
                </button>
                <van-button
                  v-if="!isActorSubscribed(actor)"
                  size="mini"
                  type="primary"
                  plain
                  class="subscribe-button"
                  @click="subscribeActor(actor)"
                  :loading="subscribingActors.includes(actor)"
                >
                  订阅
                </van-button>
                <span v-else class="subscribed-tag">已订阅</span>
              </div>
            </dd>
          </div>

          <div class="info-row score-row">
            <dt class="label">评分</dt>
            <dd class="score-controls">
              <van-rate
                v-model="scoreValue"
                :count="12"
                allow-half
                @change="updateScore"
              />
              <span class="score-value">{{ scoreValue ? Number(scoreValue).toFixed(1) : '未评分' }}</span>
            </dd>
          </div>

          <div class="info-row">
            <dt class="label">标签</dt>
            <dd class="tag-list">
              <van-tag
                v-for="tag in recommendation.tags"
                :key="tag.id"
                plain
                class="tag-item"
                :closeable="showTagRemove"
                @click="filterByTag(tag.id)"
                @close="handleRemoveTag(tag)"
              >
                {{ tag.name }}
              </van-tag>
              <button type="button" class="tag-tool" title="添加标签" @click="openAddTagPopup">
                <van-icon name="plus" size="12" />
              </button>
              <button
                v-if="recommendation.tags && recommendation.tags.length"
                type="button"
                class="tag-tool tag-tool--danger"
                :class="{ 'is-active': showTagRemove }"
                :title="showTagRemove ? '完成' : '移除标签'"
                @click="showTagRemove = !showTagRemove"
              >
                <van-icon :name="showTagRemove ? 'success' : 'minus'" size="12" />
              </button>
            </dd>
          </div>
        </dl>
      </section>
      
      <div v-if="recommendation.magnets && recommendation.magnets.length > 0" class="magnets-section">
        <van-cell
          class="magnets-toggle"
          :title="`磁力链接（${recommendation.magnets.length}）`"
          :value="showMagnets ? '收起' : '展开'"
          is-link
          @click="showMagnets = !showMagnets"
        />
        <van-cell-group v-show="showMagnets">
          <van-cell 
            v-for="(magnet, index) in recommendation.magnets" 
            :key="index"
            :title="magnet.size_text || '未知大小'"
            :label="magnet.magnet.substring(0, 50) + '...'"
            clickable
            @click="copyMagnet(magnet.magnet)"
          >
            <template #right-icon>
              <van-icon name="description" />
            </template>
          </van-cell>
        </van-cell-group>
      </div>

      <div v-if="recommendation" class="preview-video-section">
        <van-cell-group title="预览视频">
          <div class="preview-video-actions">
            <van-button
              size="small"
              plain
              type="primary"
              :loading="refreshingPreviewVideo"
              @click="refreshPreviewVideo"
            >
              更新预览视频
            </van-button>
          </div>
          <div v-if="previewAssetList.length > 1" class="preview-video-source-selector">
            <van-button
              v-for="asset in previewAssetList"
              :key="asset.key"
              size="small"
              :type="activePreviewAssetKey === asset.key ? 'primary' : 'default'"
              class="preview-video-source-button"
              @click="selectPreviewAsset(asset.key)"
            >
              {{ asset.label }}
            </van-button>
          </div>
          <div class="preview-video-player-container">
            <video
              v-if="hasPreviewVideo"
              ref="previewVideoPlayer"
              controls
              playsinline
              preload="metadata"
              @error="handlePreviewVideoError"
              class="preview-video-player"
            ></video>
            <div v-else class="preview-video-empty">
              暂无可用预览视频，可点击上方按钮尝试更新
            </div>
          </div>
        </van-cell-group>
      </div>
      
      <div v-if="preferredThumbnailImages.length > 0" class="thumbnails-section">
        <van-cell-group title="预览图">
          <div class="thumbnail-grid">
            <van-image 
              v-for="(img, index) in preferredThumbnailImages" 
              :key="index"
              :src="getCoverUrl(img)"
              fit="cover"
              class="thumbnail-item"
              @click="previewImages(index)"
            />
          </div>
        </van-cell-group>
      </div>
    </div>
    
    <EmptyState
      v-else
      icon="🎬"
      title="视频不存在"
      description="该视频可能已被删除"
    />
    
    <van-action-sheet 
      v-model:show="showActions" 
      :actions="actions" 
      @select="handleAction"
    />

    <van-action-sheet
      v-model:show="showQualityPicker"
      :actions="qualityOptions"
      @select="onQualitySelect"
    />
    
    <!-- 清单选择弹窗 -->
    <van-popup 
      v-model:show="showListPopup" 
      position="bottom" 
      round 
      :style="{ height: '60%' }"
    >
      <div class="list-popup">
        <van-nav-bar title="选择清单">
          <template #right>
            <van-button type="primary" size="small" @click="addToLists">保存</van-button>
          </template>
        </van-nav-bar>
        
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
                <span class="list-count">({{ list.video_count || 0 }})</span>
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

    <!-- 编辑弹窗 -->
    <van-popup 
      v-model:show="showEditPopup" 
      position="bottom" 
      round 
      :style="{ height: '60%' }"
    >
      <div class="edit-popup">
        <van-nav-bar title="编辑视频信息">
          <template #right>
            <van-button type="primary" size="small" @click="saveEdit">保存</van-button>
          </template>
        </van-nav-bar>

        <van-cell-group inset>
          <van-field v-model="editForm.title" label="标题" placeholder="请输入标题" />
          <van-field v-model="editForm.code" label="番号" placeholder="请输入番号" />
          <van-field v-model="editForm.date" label="日期" placeholder="请输入发布日期" />
          <van-field v-model="editForm.series" label="系列" placeholder="请输入系列名称" />
          <van-field
            v-model="editForm.actors"
            label="演员"
            placeholder="多个演员请用逗号分隔"
          />
          <van-field
            v-model="editForm.desc"
            label="简介"
            type="textarea"
            rows="3"
            placeholder="请输入简介"
          />
        </van-cell-group>
      </div>
    </van-popup>

    <!-- 标签弹窗 -->
    <van-popup 
      v-model:show="showTagPopup" 
      position="bottom" 
      round 
      :style="{ height: '60%' }"
    >
      <div class="tag-popup">
        <van-nav-bar title="绑定标签">
          <template #right>
            <van-button type="primary" size="small" @click="saveTags">保存</van-button>
          </template>
        </van-nav-bar>

        <div class="tag-select-list">
          <van-checkbox-group v-model="selectedTagIds">
            <van-cell-group inset>
              <van-cell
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
                  <van-checkbox :name="tag.id" />
                </template>
              </van-cell>
            </van-cell-group>
          </van-checkbox-group>
        </div>
      </div>
    </van-popup>

    <!-- 添加标签弹窗 -->
    <van-popup v-model:show="showAddTag" round position="bottom" :style="{ height: '50%' }">
      <div class="edit-popup">
        <van-nav-bar title="添加标签" left-text="取消" @click-left="showAddTag = false" />
        <div class="tag-add-content">
          <van-search
            v-model="newTagName"
            shape="round"
            placeholder="搜索已有标签，或输入新标签"
            clearable
            @search="handleAddTag"
          />
          <div v-if="filteredAddTagOptions.length > 0" class="tag-option-list">
            <button
              v-for="tag in filteredAddTagOptions"
              :key="tag.id"
              type="button"
              class="tag-option"
              @click="bindExistingTag(tag)"
            >
              <span class="tag-option-name">{{ tag.name }}</span>
              <span class="tag-option-count">{{ tag.video_count || 0 }} 项</span>
            </button>
          </div>
          <div v-else class="tag-option-empty">
            {{ newTagName.trim() ? '没有匹配的已有标签，可直接新建。' : '输入关键词后会实时显示可选标签。' }}
          </div>
          <van-button type="primary" block :loading="tagAdding" @click="handleAddTag" style="margin-top:12px">
            添加
          </van-button>
        </div>
      </div>
    </van-popup>
  </div>
</template>

<script setup>
import { ref, computed, onMounted, onUnmounted, watch } from 'vue'
import { useRoute, useRouter } from 'vue-router'
import { showToast, showSuccessToast, showFailToast, showConfirmDialog, showImagePreview, showLoadingToast, closeToast } from 'vant'
import { useVideoRecommendationStore, useListStore, useActorStore } from '@/stores'
import { tagApi } from '@/api/tag'
import { historyApi } from '@/api/history'
import { EmptyState } from '@/components'
import AppIcon from '@/components/common/AppIcon.vue'
import { useDevice } from '@/composables/useDevice'
import { copyTextToClipboard } from '@/runtime/browser'
import { applyListMembershipChanges, buildListChangeMessage, getCoverUrl } from '@/utils'
import { useVideoPlayback } from '@/composables/useVideoPlayback'
import { usePreviewVideo, hasPendingPreviewAssetDownload } from '@/composables/usePreviewVideo'

const route = useRoute()
const router = useRouter()
const videoRecommendationStore = useVideoRecommendationStore()
const listStore = useListStore()
const actorStore = useActorStore()
const { isDesktop, isMobile } = useDevice()

const recommendation = ref(null)
const loading = ref(true)
const showActions = ref(false)
const showListPopup = ref(false)
const showEditPopup = ref(false)
const showTagPopup = ref(false)
const selectedListIds = ref([])
const selectedTagIds = ref([])
const allTags = ref([])
const scoreValue = ref(0)
const subscribingActors = ref([])
const showMagnets = ref(false)

const showAddTag = ref(false)
const showTagRemove = ref(false)
const newTagName = ref('')
const tagAdding = ref(false)

const refreshingPreviewVideo = ref(false)
const assetRefreshTimer = ref(null)
const assetRefreshAttempts = ref(0)

const MAX_ASSET_REFRESH_ATTEMPTS = 4
const ASSET_REFRESH_DELAY_MS = 2500

const editForm = ref({
  title: '',
  code: '',
  date: '',
  series: '',
  actors: '',
  desc: ''
})

const actions = computed(() => {
  if (recommendation.value?.is_deleted) {
    return [
      { name: '永久删除', value: 'delete', color: '#ee0a24' }
    ]
  }
  return [
    { name: '绑定标签', value: 'tags' },
    { name: '移入回收站', value: 'trash', color: '#ee0a24' }
  ]
})

const recommendationId = computed(() => route.params.id)

// 主播放器与预览视频（与视频详情共用）
const {
  showPlayer,
  showQualityPicker,
  videoPlayer,
  currentStreams,
  currentQuality,
  activePrimarySourceKey,
  activeProviderKey,
  primarySourceGroups,
  activePrimarySourceLabel,
  currentProviderGroups,
  detailEpisodeList,
  qualityOptions,
  currentEpisodeIndex,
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
  canLoad: () => {
    const display = recommendation.value?.display || {}
    const remotePayload = display.remote && typeof display.remote === 'object'
      ? display.remote
      : (display.teledrive && typeof display.teledrive === 'object' ? display.teledrive : null)
    const remoteEpisodeCount = Array.isArray(remotePayload?.episodes) ? remotePayload.episodes.length : 0
    return Boolean(recommendation.value?.code) || detailEpisodeList.value.length > 0 || remoteEpisodeCount > 0
  },
  fetchPlayUrls: (params) => videoRecommendationStore.getPlayUrls(recommendationId.value, params),
  logContext: () => ({ recommendationId: recommendationId.value })
})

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

const isFavoritedVideo = computed(() => {
  return listStore.isFavoritedVideo(recommendation.value)
})

const customLists = computed(() => listStore.lists || [])
const currentTagIdSet = computed(() => {
  const ids = [
    ...(recommendation.value?.tag_ids || []),
    ...((recommendation.value?.tags || []).map(tag => tag?.id))
  ]
  return new Set(ids.filter(Boolean).map(id => String(id)))
})

const filteredAddTagOptions = computed(() => {
  const keyword = newTagName.value.trim().toLowerCase()
  return allTags.value
    .filter(tag => tag?.id && !currentTagIdSet.value.has(String(tag.id)))
    .filter(tag => {
      if (!keyword) return true
      return String(tag.name || '').toLowerCase().includes(keyword)
    })
    .slice(0, 32)
})

const exactExistingAddTag = computed(() => {
  const keyword = newTagName.value.trim().toLowerCase()
  if (!keyword) return null
  return allTags.value.find(tag => {
    return tag?.id &&
      !currentTagIdSet.value.has(String(tag.id)) &&
      String(tag.name || '').trim().toLowerCase() === keyword
  }) || null
})
const preferredCoverPath = computed(() => {
  const localPath = String(recommendation.value?.cover_path_local || '').trim()
  const remotePath = String(recommendation.value?.cover_path || '').trim()
  return localPath || remotePath
})
const preferredCoverUrl = computed(() => getCoverUrl(preferredCoverPath.value))
const preferredThumbnailImages = computed(() => {
  const local = Array.isArray(recommendation.value?.thumbnail_images_local) ? recommendation.value.thumbnail_images_local : []
  const remote = Array.isArray(recommendation.value?.thumbnail_images) ? recommendation.value.thumbnail_images : []
  if (!local.length) {
    return remote
  }

  const maxLen = Math.max(local.length, remote.length)
  const merged = []
  for (let index = 0; index < maxLen; index += 1) {
    const localUrl = String(local[index] || '').trim()
    const remoteUrl = String(remote[index] || '').trim()
    if (localUrl) {
      merged.push(localUrl)
    } else if (remoteUrl) {
      merged.push(remoteUrl)
    }
  }
  return merged
})

function clearAssetRefreshTimer() {
  if (assetRefreshTimer.value) {
    clearTimeout(assetRefreshTimer.value)
    assetRefreshTimer.value = null
  }
}

function schedulePreviewAssetRefresh() {
  clearAssetRefreshTimer()

  if (!recommendationId.value || !recommendation.value || !hasPendingPreviewAssetDownload(recommendation.value)) {
    return
  }

  if (assetRefreshAttempts.value >= MAX_ASSET_REFRESH_ATTEMPTS) {
    return
  }

  assetRefreshAttempts.value += 1
  assetRefreshTimer.value = setTimeout(async () => {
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
    message: '正在更新预览视频...',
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
    showMagnets.value = false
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
  loading.value = true
  clearAssetRefreshTimer()
  assetRefreshAttempts.value = 0
  try {
    const data = await videoRecommendationStore.fetchDetail(recommendationId.value)
    recommendation.value = data
    recordReadingHistory(data)
    showMagnets.value = false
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

  Promise.allSettled([
    listStore.fetchLists('video'),
    actorStore.fetchList()
  ]).catch((error) => {
    console.warn('加载附加数据失败:', error)
  })
}

function recordReadingHistory(detail) {
  const contentId = detail?.id || recommendationId.value
  if (!contentId) return
  historyApi.recordVisit({
    contentType: 'video',
    contentId,
    source: 'preview'
  }).catch((error) => {
    console.warn('写入预览视频阅读记录失败:', error)
  })
}

function isActorSubscribed(actorName) {
  return actorStore.actors.some(actor => actor.name.toLowerCase() === actorName.toLowerCase())
}

function normalizeActorName(actorName) {
  return String(actorName || '').trim().toLocaleLowerCase()
}

function getActorRefForName(actorName) {
  const targetName = normalizeActorName(actorName)
  const actorRefs = Array.isArray(recommendation.value?.actor_refs) ? recommendation.value.actor_refs : []
  return actorRefs.find((ref) => {
    const refName = normalizeActorName(ref?.actor_name || ref?.name)
    return refName && refName === targetName
  })
}

function buildActorSubscribeOptions(actorName) {
  const actorRef = getActorRefForName(actorName)
  return actorRef ? { actorRefs: [actorRef] } : {}
}

async function subscribeActor(actorName) {
  if (subscribingActors.value.includes(actorName)) return
  
  subscribingActors.value.push(actorName)
  try {
    const result = await actorStore.subscribe(actorName, buildActorSubscribeOptions(actorName))
    if (result.success) {
      showSuccessToast(`订阅 ${actorName} 成功`)
    } else {
      showFailToast(result.message || '订阅失败')
    }
  } catch (error) {
    console.error('订阅演员失败:', error)
    showFailToast('订阅失败')
  } finally {
    const index = subscribingActors.value.indexOf(actorName)
    if (index > -1) {
      subscribingActors.value.splice(index, 1)
    }
  }
}

async function toggleFavorite() {
  const result = await listStore.toggleFavoriteVideo(recommendationId.value, 'preview')
  if (result !== null) {
    const FAVORITES_LIST_ID = 'list_favorites_video'
    if (result) {
      recommendation.value.list_ids = recommendation.value.list_ids || []
      if (!recommendation.value.list_ids.includes(FAVORITES_LIST_ID)) {
        recommendation.value.list_ids.push(FAVORITES_LIST_ID)
      }
    } else {
      recommendation.value.list_ids = (recommendation.value.list_ids || []).filter(id => id !== FAVORITES_LIST_ID)
    }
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

function openListManager() {
  selectedListIds.value = [...(recommendation.value?.list_ids || [])]
  showListPopup.value = true
}

async function addToLists() {
  if (selectedListIds.value.length === 0 && (!recommendation.value.list_ids || recommendation.value.list_ids.length === 0)) {
    showFailToast('请选择清单')
    return
  }
  
  try {
    const { addCount, removeCount, unchanged } = await applyListMembershipChanges({
      listStore,
      contentType: 'video',
      selectedListIds: selectedListIds.value,
      currentListIds: recommendation.value.list_ids || [],
      itemId: recommendationId.value,
      source: 'preview'
    })

    if (addCount > 0 || removeCount > 0) {
      showListPopup.value = false
      selectedListIds.value = []
      await loadVideo()
      await listStore.fetchLists('video')

      showSuccessToast(buildListChangeMessage(addCount, removeCount))
    } else if (unchanged) {
      showSuccessToast('清单无变化')
    }
  } catch (error) {
    console.error('addToLists error:', error)
    showFailToast('操作失败')
  }
}

async function updateScore(value) {
  const success = await videoRecommendationStore.updateScore(recommendationId.value, value)
  if (success) {
    showSuccessToast('评分已更新')
  } else {
    showFailToast('评分失败')
  }
}

function goToActor(actorName) {
  router.push({ name: 'Preview', query: { author: actorName } })
}

function filterByTag(tagId) {
  router.push({ name: 'Preview', query: { tagId: tagId } })
}

function copyMagnet(magnet) {
  copyTextToClipboard(magnet).then(() => {
    showSuccessToast('已复制到剪贴板')
  }).catch(() => {
    showFailToast('复制失败')
  })
}

function previewImages(index) {
  showImagePreview({
    images: preferredThumbnailImages.value.map(img => getCoverUrl(img)),
    startPosition: index,
    closeable: true,
    closeIcon: 'close'
  })
}

async function handleMoveToTrash() {
  try {
    await showConfirmDialog({
      title: '确认操作',
      message: '确定将此视频移入回收站吗？'
    })
    
    const success = await videoRecommendationStore.moveToTrash(recommendationId.value)
    if (success) {
      showSuccessToast('已移入回收站')
      router.back()
    } else {
      showFailToast('操作失败')
    }
  } catch (e) {
    // 取消操作
  }
}

async function openEdit() {
  editForm.value = {
    title: recommendation.value.title || '',
    code: recommendation.value.code || '',
    date: recommendation.value.date || '',
    series: recommendation.value.series || '',
    actors: (recommendation.value.actors || []).join(', '),
    desc: recommendation.value.desc || ''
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
    try {
      await showConfirmDialog({
        title: '永久删除',
        message: '确定要永久删除此视频吗？此操作不可恢复！'
      })
      
      const success = await videoRecommendationStore.deletePermanently(recommendationId.value)
      if (success) {
        showSuccessToast('已永久删除')
        router.back()
      } else {
        showFailToast('删除失败')
      }
    } catch (e) {
      // 取消操作
    }
  }
}

async function openAddTagPopup() {
  newTagName.value = ''
  if (allTags.value.length === 0) {
    await fetchAllTags()
  }
  showAddTag.value = true
}

function goBack() {
  router.back()
}

async function handleAddTag() {
  const name = newTagName.value.trim()
  if (!name) { showFailToast('请输入标签名称'); return }
  if ((recommendation.value?.tags || []).some(tag => String(tag.name || '').trim().toLowerCase() === name.toLowerCase())) {
    showFailToast('标签已存在')
    return
  }
  const existing = exactExistingAddTag.value
  if (existing) {
    await bindExistingTag(existing)
    return
  }
  tagAdding.value = true
  try {
    const res = await tagApi.add(name, 'video')
    const tagId = res.data?.tag_id || res.data?.id
    if (res.code === 200 && tagId) {
      await tagApi.batchAddTagsToVideos([recommendationId.value], [tagId])
      await loadVideo()
      await fetchAllTags()
      newTagName.value = ''
      showAddTag.value = false
      showSuccessToast('标签已添加')
    } else {
      showFailToast('添加失败')
    }
  } catch (e) {
    showFailToast('添加失败')
  } finally {
    tagAdding.value = false
  }
}

async function bindExistingTag(tag) {
  if (!tag?.id || currentTagIdSet.value.has(String(tag.id))) return
  tagAdding.value = true
  try {
    await tagApi.batchAddTagsToVideos([recommendationId.value], [tag.id])
    await loadVideo()
    newTagName.value = ''
    showAddTag.value = false
    showSuccessToast('标签已添加')
  } catch (e) {
    showFailToast('添加失败')
  } finally {
    tagAdding.value = false
  }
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
    const response = await videoRecommendationStore.editRecommendation(recommendationId.value, editForm.value)
    if (response.code === 200) {
      recommendation.value.title = editForm.value.title
      recommendation.value.code = editForm.value.code
      recommendation.value.date = editForm.value.date
      recommendation.value.series = editForm.value.series
      recommendation.value.actors = editForm.value.actors.split(',').map(a => a.trim()).filter(a => a)
      recommendation.value.desc = editForm.value.desc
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
      showSuccessToast('标签绑定成功')
    } else {
      showFailToast(response.msg || '标签绑定失败')
    }
  } catch (error) {
    console.error('标签绑定失败:', error)
    showFailToast('标签绑定失败')
  }
}

onMounted(() => {
  loadVideo()
})

watch(showListPopup, async (val) => {
  if (val) {
    await listStore.fetchLists('video')
    if (recommendation.value) {
      selectedListIds.value = [...(recommendation.value.list_ids || [])]
    }
  }
})

onUnmounted(() => {
  clearAssetRefreshTimer()
})
</script>

<style scoped src="@/styles/video-detail.css"></style>

