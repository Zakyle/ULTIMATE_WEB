<template>
  <div class="video-detail desktop-page-shell" :class="{ 'video-detail-desktop': isDesktop, 'video-detail-mobile': isMobile }">
    <van-nav-bar
      title="视频详情"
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
          name="ellipsis"
          class="nav-icon"
          @click="showActions = true"
          title="更多操作"
        />
      </template>
    </van-nav-bar>
    
    <div v-if="loading" class="video-skeleton" aria-busy="true">
      <div class="ui-skeleton video-skeleton__stage" />
      <div class="ui-skeleton video-skeleton__line" style="width: 58%; height: 26px" />
      <div class="ui-skeleton video-skeleton__line" style="width: 32%" />
      <div class="ui-skeleton video-skeleton__line" style="width: 44%" />
    </div>
    
    <div v-else-if="video" class="detail-content">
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
            :media-title="video?.title || ''"
            :media-artist="(video?.actors || []).join(' / ')"
            :media-artwork="preferredCoverUrl || ''"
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
        </div>
      </div>
      
      <!-- 封面预览 -->
      <div v-else class="video-preview" :class="{ 'is-unavailable': !canPlayPrimary }" @click="handleCoverPlayClick">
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
        <div v-if="canPlayPrimary" class="play-overlay">
          <span class="play-orb">
            <AppIcon name="play" :size="26" :stroke-width="2" />
          </span>
          <span class="play-text">点击播放</span>
        </div>
        <div v-else class="play-overlay play-overlay--unavailable">
          <span class="play-text">暂无可播放的正片</span>
          <span class="play-subtext">{{ unavailablePlayHint }}</span>
        </div>
      </div>
      </div>

      <div v-if="detailEpisodeList.length > 1" class="episode-section" :class="{ 'is-editing': editingParts }">
        <div class="episode-section-header">
          <span>{{ isLocalPartsList ? '分P' : `${activePrimarySourceLabel}选集` }}</span>
          <span class="episode-header-side">
            {{ detailEpisodeList.length }} {{ isLocalPartsList ? 'P' : '集' }}
            <button
              v-if="isLocalPartsList"
              type="button"
              class="episode-edit-toggle"
              :title="editingParts ? '完成' : '移除合并错的分P'"
              @click="editingParts = !editingParts"
            >
              {{ editingParts ? '完成' : '整理' }}
            </button>
          </span>
        </div>
        <SegmentTabs
          v-model="episodeSegment"
          :segments="episodeSegments"
          :aria-label="isLocalPartsList ? '分P分段' : '选集分段'"
          class="episode-segments"
        />
        <div class="episode-grid">
          <div
            v-for="episode in pagedEpisodeList"
            :key="episode.index"
            class="episode-card-wrap"
          >
            <button
              type="button"
              class="episode-card"
              :class="{ 'is-active': currentEpisodeIndex === episode.index }"
              :title="episode.name"
              @click="playEpisode(episode)"
            >
              <span class="episode-index">{{ isLocalPartsList ? `P${episode.index}` : episode.index }}</span>
              <span class="episode-name">{{ episode.name }}</span>
            </button>
            <button
              v-if="editingParts"
              type="button"
              class="episode-remove"
              :title="`从本视频移除 P${episode.index}（不删除文件）`"
              @click="removePart(episode)"
            >
              <van-icon name="cross" />
            </button>
          </div>
        </div>
      </div>
      
      <section class="video-info">
        <header class="video-head">
          <div class="video-eyebrow">
            <span class="eyebrow-chip" :class="isLocalVideo ? 'is-local' : 'is-preview'">{{ isLocalVideo ? '本地库' : '预览库' }}</span>
            <span v-if="video.platform" class="eyebrow-text">{{ video.platform }}</span>
            <span v-if="video.date" class="eyebrow-text">{{ video.date }}</span>
          </div>
          <h1 class="video-title">{{ video.title }}</h1>
          <div class="meta-chips">
            <span class="meta-chip meta-chip--mono" :title="'番号 ' + (video.code || '-')">{{ video.code || '-' }}</span>
            <span
              v-for="badge in (video.name_badges || [])"
              :key="badge"
              class="meta-chip meta-chip--badge"
              :class="badge === '无码' ? 'is-uncensored' : 'is-ltx'"
              :title="`本地文件名标记：${badge}`"
            >{{ badge }}</span>
            <a
              v-if="video.source_page?.url"
              class="meta-chip meta-chip--link"
              :href="video.source_page.url"
              target="_blank"
              rel="noopener noreferrer"
              :title="`在 ${video.source_page.label} 打开：${video.source_page.url}`"
            >
              在 {{ video.source_page.label }} 打开
              <van-icon name="share-o" />
            </a>
          </div>
          <van-icon name="edit" class="info-edit-btn" @click="openEdit" title="编辑信息" />
        </header>

        <VideoStats v-if="!isThirdParty" :video="video" />

        <div v-if="!isThirdParty" class="detail-action-strip">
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
          <template v-if="desktopLocalFiles && isLocalVideo">
            <van-button
              size="small"
              plain
              icon="play-circle-o"
              :title="`用${externalPlayerName}播放（mkv、HEVC 等网页放不了的格式也能看）`"
              @click="openLocally('play')"
            >
              外部播放
            </van-button>
            <van-popover
              v-model:show="showPlayerMenu"
              :actions="playerMenuActions"
              placement="bottom-end"
              @select="onPlayerMenuSelect"
            >
              <template #reference>
                <van-button size="small" plain icon="arrow-down" class="player-menu-btn" title="选择外部播放器" />
              </template>
            </van-popover>
          </template>
          <van-button size="small" plain type="danger" icon="delete-o" @click="handleMoveToTrash">
            删除
          </van-button>
        </div>

        <dl class="info-grid">
          <div v-if="compositeScore" class="info-row">
            <dt class="label">综合</dt>
            <dd class="value">
              {{ Number(compositeScore.score).toFixed(2) }} / 5
              <span class="score-hint">{{ compositeScoreHint(video) }}</span>
            </dd>
          </div>

          <div v-if="video.actors && video.actors.length > 0" class="info-row">
            <dt class="label">演员</dt>
            <dd class="actor-tags">
              <div v-for="actor in video.actors" :key="actor" class="actor-item">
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

          <div v-if="video.creator" class="info-row">
            <dt class="label">片商</dt>
            <dd class="actor-tags">
              <div class="actor-item">
                <button type="button" class="actor-chip" :title="'查看片商「' + video.creator + '」的全部视频'" @click="goToMaker(video.creator)">
                  <span class="actor-avatar">{{ String(video.creator).slice(0, 1) }}</span>
                  <span class="actor-name">{{ video.creator }}</span>
                </button>
              </div>
            </dd>
          </div>

          <div v-if="video.series" class="info-row">
            <dt class="label">系列</dt>
            <dd class="actor-tags">
              <div class="actor-item">
                <button type="button" class="actor-chip" :title="'查看系列「' + video.series + '」的全部视频'" @click="goToSeries(video.series)">
                  <span class="actor-avatar">{{ String(video.series).slice(0, 1) }}</span>
                  <span class="actor-name">{{ video.series }}</span>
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
              <van-tag
                v-for="tag in video.tags"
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
              </van-tag>
              <button type="button" class="tag-tool" title="添加标签" @click="openAddTagPopup">
                <van-icon name="plus" size="12" />
              </button>
              <button
                v-if="video.tags && video.tags.length"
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

          <div v-if="videoStoragePath" class="info-row">
            <dt class="label">路径</dt>
            <dd class="value path-value">
              <button
                v-if="desktopLocalFiles && isLocalVideo"
                type="button"
                class="path-link"
                :title="`在资源管理器中打开：${videoStoragePath}`"
                @click="openLocally('reveal')"
              >
                {{ videoStoragePath }}
              </button>
              <template v-else><span :title="videoStoragePath">{{ videoStoragePath }}</span></template>
            </dd>
          </div>
        </dl>

        <div v-if="isThirdParty && preferredThumbnailImages.length > 0" class="thumbnail-actions">
          <van-button
            type="default"
            plain
            size="small"
            @click="showPreviewImages = !showPreviewImages"
          >
            {{ showPreviewImages ? '隐藏预览图' : `显示预览图（${preferredThumbnailImages.length} 张）` }}
          </van-button>
        </div>
      </section>
      
      <div v-if="video.magnets && video.magnets.length > 0" class="magnets-section">
        <van-cell
          class="magnets-toggle"
          @click="showMagnets = !showMagnets"
        >
          <template #title>
            <span>磁力链接（{{ video.magnets.length }}）</span>
          </template>
          <template #right-icon>
            <span class="magnet-toggle-actions">
              <van-button
                size="mini"
                plain
                type="default"
                @click.stop="goToDownloadTasks"
              >
                下载任务
              </van-button>
              <van-icon
                :name="showMagnets ? 'arrow-up' : 'arrow-down'"
                @click.stop="showMagnets = !showMagnets"
              />
            </span>
          </template>
        </van-cell>
        <van-cell-group v-show="showMagnets">
          <van-cell 
            v-for="(magnet, index) in video.magnets" 
            :key="index"
            :title="getMagnetSizeText(magnet)"
            :label="getMagnetPreview(magnet)"
            clickable
            @click="copyMagnet(magnet)"
          >
            <template #right-icon>
              <span class="magnet-actions" @click.stop>
                <van-loading
                  v-if="magnetSendingIndex === index"
                  size="16"
                  class="magnet-send-loading"
                />
                <van-icon
                  v-else
                  name="down"
                  class="magnet-action-icon magnet-send-icon"
                  title="发送到下载器"
                  @click="sendMagnetToDownloader(magnet, index)"
                />
                <van-icon
                  name="description"
                  class="magnet-action-icon magnet-copy-icon"
                  title="复制磁力链接"
                  @click="copyMagnet(magnet)"
                />
              </span>
            </template>
          </van-cell>
        </van-cell-group>
        <van-action-sheet
          v-model:show="showEnginePicker"
          :actions="enginePickerActions"
          cancel-text="取消"
          close-on-click-action
          @select="onEngineSelect"
        />
      </div>

      <div v-if="video" class="preview-video-section">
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
      
      <div
        v-if="(isThirdParty && showPreviewImages && preferredThumbnailImages.length > 0) || (!isThirdParty && (preferredThumbnailImages.length > 0 || (isLocalVideo && localThumbnailCapability.show_generate_action)))"
        class="thumbnails-section"
      >
        <div class="thumbnail-section-heading">
          <span>预览图</span>
          <van-button
            v-if="isLocalVideo && localThumbnailCapability.show_generate_action"
            type="primary"
            plain
            size="small"
            class="thumbnail-heading-action"
            :loading="generatingLocalThumbnails"
            :disabled="!localThumbnailCapability.can_generate"
            :title="!localThumbnailCapability.can_generate ? localThumbnailCapability.reason : ''"
            @click="generateLocalThumbnails"
          >
            {{ localThumbnailImages.length > 0 ? '重新生成缩略图' : '生成缩略图' }}
          </van-button>
        </div>
        <van-cell-group>
          <div v-if="preferredThumbnailImages.length > 0" class="thumbnail-grid">
            <div
              v-for="(img, index) in preferredThumbnailImages"
              :key="index"
              class="thumbnail-card"
              @click="previewImages(index)"
            >
              <van-image
                :src="getCoverUrl(img)"
                fit="cover"
                class="thumbnail-item"
              />
              <span
                v-if="isCurrentLocalCoverThumbnail(index)"
                class="thumbnail-cover-badge"
              >
                当前封面
              </span>
            </div>
          </div>
          <div v-else class="thumbnail-empty">
            暂无本地缩略图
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

    <van-popup
      v-model:show="showThumbnailPicker"
      position="bottom"
      round
      class="thumbnail-picker-popup"
      :style="thumbnailPickerPopupStyle"
    >
      <div class="thumbnail-picker">
        <van-nav-bar title="选择视频封面">
          <template #right>
            <van-button
              type="primary"
              size="small"
              :disabled="!canSubmitThumbnailCover"
              :loading="savingThumbnailCover"
              @click="saveThumbnailCoverSelection"
            >
              设为封面
            </van-button>
          </template>
        </van-nav-bar>

        <div class="thumbnail-picker-hint">
          从已生成的本地缩略图里选择一张，作为这个视频的封面。
        </div>

        <div v-if="localThumbnailImages.length > 0" class="thumbnail-picker-grid">
          <button
            v-for="(img, index) in localThumbnailImages"
            :key="img || index"
            type="button"
            class="thumbnail-picker-card"
            :class="{
              'is-selected': selectedThumbnailCoverIndex === index,
              'is-current': currentLocalCoverIndex === index
            }"
            @click="selectedThumbnailCoverIndex = index"
          >
            <img
              :src="getCoverUrl(img)"
              alt=""
              class="thumbnail-picker-image"
            />
            <span v-if="currentLocalCoverIndex === index" class="thumbnail-picker-badge">
              当前封面
            </span>
            <span v-else-if="selectedThumbnailCoverIndex === index" class="thumbnail-picker-badge is-pending">
              待设为封面
            </span>
          </button>
        </div>

        <div v-else class="thumbnail-picker-empty">
          还没有可用的本地缩略图，请先在右上角菜单里生成。
        </div>
      </div>
    </van-popup>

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
          <van-field v-model="editForm.maker" label="片商" placeholder="请输入片商（制作商）" />
          <VersionBadgeEditor
            v-model="editForm.versionBadges"
            :auto-badges="video.name_badges_auto || []"
          />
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
        <div v-if="isLocalVideo" style="padding: 0 16px 16px;">
          <van-button
            type="primary"
            plain
            block
            :loading="refreshingLocalMetadata"
            @click="refreshLocalMetadata"
          >
            按番号更新信息
          </van-button>
          <p class="metadata-refresh-hint">会用远端数据覆盖标题、演员、标签，并重新下载封面、截图和预览视频。</p>
        </div>
      </div>
    </van-popup>

    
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

    <TagAddPopup
      v-model:show="showAddTag"
      :tags="allTags"
      :current-tags="video?.tags || []"
      :current-tag-ids="video?.tag_ids || []"
      content-type="video"
      :bind="bindTagToCurrent"
    />

    <CoverCropEditor
      v-model:show="showCoverCrop"
      :src="preferredCoverUrl"
      :aspect="cardCoverAspect(video, true)"
      :crop="video?.display?.cover_crop || null"
      :default-align="video?.code ? 'right' : 'center'"
      :saving="coverCropSaving"
      @save="saveCoverCrop"
    />
  </div>
</template>

<script setup>
import TagAddPopup from '@/components/tag/TagAddPopup.vue'
import MyScoreRate from '@/components/common/MyScoreRate.vue'
import VideoStats from '@/components/video/VideoStats.vue'
import { compositeScoreHint, getCompositeScore, mergeActivityScore } from '@/components/video/videoStats'
import VideoPlayer from '@/components/video/VideoPlayer.vue'
import VersionBadgeEditor from '@/components/video/VersionBadgeEditor.vue'
import { ref, computed, onMounted, onUnmounted, watch } from 'vue'
import { useRoute, useRouter } from 'vue-router'
import { showToast, showSuccessToast, showFailToast, showConfirmDialog, showImagePreview, showLoadingToast, closeToast } from 'vant'
import { useVideoStore, useListStore, useActorStore, useTagStore } from '@/stores'
import { videoApi } from '@/api/video'
import { downloadApi } from '@/api/download'
import { historyApi } from '@/api/history'
import { EmptyState } from '@/components'
import AppIcon from '@/components/common/AppIcon.vue'
import CoverCropEditor from '@/components/common/CoverCropEditor.vue'
import { cardCoverAspect } from '@/utils/coverCrop'
import SegmentTabs from '@/components/common/SegmentTabs.vue'
import { useSegmentedList } from '@/composables/useSegmentedList'
import { useDevice } from '@/composables/useDevice'
import { copyTextToClipboard } from '@/runtime/browser'
import { applyListMembershipChanges, buildListChangeMessage, getCoverUrl } from '@/utils'
import { useVideoPlayback } from '@/composables/useVideoPlayback'
import { usePreviewVideo, hasPendingPreviewAssetDownload } from '@/composables/usePreviewVideo'
import { isLocalPreviewAssetPath } from '@/utils/videoStream'
import { desktopCaps, openLocalItem, chooseExternalPlayer, resetExternalPlayer } from '@/runtime/desktopShell'
import { DESKTOP_MAGNET_ENGINE, handOffMagnetToDesktop, withDesktopMagnetEngine } from '@/composables/useMagnetDownload'

const route = useRoute()
const router = useRouter()
const videoStore = useVideoStore()
const listStore = useListStore()
const actorStore = useActorStore()
const tagStore = useTagStore()
const { isDesktop, isMobile } = useDevice()

const video = ref(null)
const loading = ref(true)
const showActions = ref(false)
const showThumbnailPicker = ref(false)
const showEditPopup = ref(false)
const showListPopup = ref(false)
const allTags = ref([])
const selectedListIds = ref([])
const selectedThumbnailCoverIndex = ref(-1)
const scoreValue = ref(0)
const subscribingActors = ref([])
const showMagnets = ref(false)
const showPreviewImages = ref(true)
const showAddTag = ref(false)
const showTagRemove = ref(false)

const editForm = ref({
  title: '',
  code: '',
  date: '',
  series: '',
  maker: '',
  actors: '',
  desc: '',
  versionBadges: { auto: true, badges: [] }
})

const assetRefreshTimer = ref(null)
const assetRefreshAttempts = ref(0)
const refreshingPreviewVideo = ref(false)
const refreshingLocalMetadata = ref(false)
const generatingLocalThumbnails = ref(false)
const savingThumbnailCover = ref(false)

const MAX_ASSET_REFRESH_ATTEMPTS = 4
const ASSET_REFRESH_DELAY_MS = 2500

const videoId = computed(() => route.params.id)
const isLocalVideo = computed(() => video.value?.source !== 'preview')

// ---------- 桌面端：外部播放器 / 在资源管理器中显示
const desktopLocalFiles = computed(() => Boolean(desktopCaps.value?.local_files))
const externalPlayerName = computed(() => desktopCaps.value?.external_player || '系统默认播放器')
const showPlayerMenu = ref(false)
const playerMenuActions = computed(() => [
  { text: '选择播放器程序…', key: 'choose' },
  { text: '改回系统默认播放器', key: 'reset', disabled: !desktopCaps.value?.external_player }
])

async function openLocally(action) {
  const result = await openLocalItem('video', videoId.value, { episode: currentEpisodeIndex.value || 0, action })
  if (!result?.ok) showFailToast(result?.message || '打开失败')
}

async function onPlayerMenuSelect(item) {
  if (item.key === 'choose') {
    const name = await chooseExternalPlayer()
    if (name) showSuccessToast(`外部播放器：${name}`)
  } else if (item.key === 'reset') {
    await resetExternalPlayer()
    showSuccessToast('已改回系统默认播放器')
  }
}
const isThirdParty = computed(() => Boolean(route.query.platform))

// 主播放器与预览视频（与推荐视频详情共用）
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
  changeQuality,
  syncPrimarySourceSelection,
  playEpisode,
  loadPlayUrls,
  switchProviderGroup,
  switchPrimarySourceGroup,
  onQualitySelect,
  handlePlayerElementError
} = useVideoPlayback({
  media: video,
  canLoad: () => canPlayPrimary.value,
  fetchPlayUrls: (params) => {
    // 第三方视频传递 platform 参数
    if (route.query.platform) {
      params.platform = route.query.platform
    }
    return videoStore.getPlayUrls(videoId.value, params)
  },
  logContext: () => ({ videoId: videoId.value })
})

// 分P / 选集太多时按 40 个一段分页，默认停在正在播放的那一段
const {
  segments: episodeSegments,
  activeSegment: episodeSegment,
  pagedItems: pagedEpisodeList
} = useSegmentedList(detailEpisodeList, {
  pageSize: 40,
  activeIndex: () => detailEpisodeList.value.findIndex(episode => episode.index === currentEpisodeIndex.value)
})

// 播放器：断点续播的键（视频 + 集数）与上一集 / 下一集
const playerStorageKey = computed(() => `video:${videoId.value}:${currentEpisodeIndex.value || 1}`)

function adjacentEpisode(step) {
  const list = detailEpisodeList.value
  if (list.length < 2) return null
  const index = list.findIndex(episode => episode.index === currentEpisodeIndex.value)
  if (index < 0) return null
  return list[index + step] || null
}

// 播放器「选集」面板
const playerEpisodes = computed(() => detailEpisodeList.value.map((ep) => ({ index: ep.index, name: ep.name || '', label: isLocalPartsList.value ? `P${ep.index}` : `第${ep.index}集` })))

function playAdjacentEpisode(step) {
  const episode = adjacentEpisode(step)
  if (episode) playEpisode(episode)
}

const {
  previewVideoPlayer,
  activePreviewAssetKey,
  previewAssetList,
  hasPreviewVideo,
  syncPreviewAssetSelection,
  selectPreviewAsset,
  handlePreviewVideoError,
  mountPreviewVideoSource
} = usePreviewVideo({ media: video, loading })

const actions = computed(() => {
  if (video.value?.is_deleted) {
    return [
      { name: '永久删除', value: 'delete', color: '#ee0a24' }
    ]
  }

  const menuActions = []
  if (isLocalVideo.value) {
    if (localThumbnailCapability.value.can_select_cover) {
      menuActions.push({ name: '选择封面', value: 'select_local_thumbnail_cover' })
    }
  }
  if (preferredCoverUrl.value) {
    menuActions.push({ name: '调整封面显示区域', value: 'cover_crop' })
  }
  menuActions.push(
    { name: '移入回收站', value: 'trash', color: '#ee0a24' }
  )
  return menuActions
})

const isFavoritedVideo = computed(() => {
  return listStore.isFavoritedVideo(video.value)
})

const customLists = computed(() => listStore.lists || [])

const preferredCoverPath = computed(() => {
  const localPath = String(video.value?.cover_path_local || '').trim()
  const remotePath = String(video.value?.cover_path || '').trim()
  return localPath || remotePath
})
const preferredCoverUrl = computed(() => getCoverUrl({
  cover_path_local: String(video.value?.cover_path_local || '').trim(),
  cover_path: String(video.value?.cover_path || '').trim() || preferredCoverPath.value,
  cover_url: String(video.value?.cover_url || '').trim(),
  local_cover_asset_version: String(video.value?.local_cover_asset_version || '').trim()
}))
const preferredThumbnailImages = computed(() => {
  const local = Array.isArray(video.value?.thumbnail_images_local) ? video.value.thumbnail_images_local : []
  const remote = Array.isArray(video.value?.thumbnail_images) ? video.value.thumbnail_images : []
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
const previewRefreshSource = computed(() => (video.value?.source === 'preview' ? 'preview' : 'local'))
const hasLocalPlayableSource = computed(() => {
  return Boolean(
    primarySourceGroups.value.length > 0 ||
    detailEpisodeList.value.length > 0 ||
    String(video.value?.local_source_path || video.value?.storage_path || '').trim()
  )
})
// 有本地文件或真实可用的在线播放源时才给「点击播放」；只有番号（如 JavDB 导入）不算
const canPlayPrimary = computed(() => hasLocalPlayableSource.value)
const unavailablePlayHint = computed(() => (
  Array.isArray(video.value?.magnets) && video.value.magnets.length
    ? '可用下方磁力下载，再通过本地导入把文件导进来，会自动挂到这条记录上'
    : '把视频文件通过本地导入导进来（文件名带番号），会自动挂到这条记录上'
))

function handleCoverPlayClick() {
  if (canPlayPrimary.value) {
    loadPlayUrls()
    return
  }
  const magnets = document.querySelector('.magnets-section')
  if (magnets) {
    magnets.scrollIntoView({ behavior: 'smooth', block: 'center' })
  } else {
    showToast(unavailablePlayHint.value)
  }
}

const videoStoragePath = computed(() => {
  const path = String(video.value?.storage_path || video.value?.local_source_path || '').trim()
  return path
})
const localThumbnailCapability = computed(() => {
  const capability = video.value?.local_thumbnail_capability
  if (!capability || typeof capability !== 'object') {
    return {
      supported: false,
      has_local_source: false,
      show_generate_action: false,
      can_generate: false,
      can_select_cover: false,
      generated_count: 0,
      target_count: 20,
      selected_index: -1,
      reason: ''
    }
  }
  return capability
})
const localThumbnailImages = computed(() => {
  const thumbnails = Array.isArray(video.value?.thumbnail_images_local) ? video.value.thumbnail_images_local : []
  return thumbnails.filter((item) => String(item || '').trim())
})
const currentLocalCoverIndex = computed(() => {
  const rawIndex = Number(video.value?.local_cover_thumbnail_index)
  if (!Number.isInteger(rawIndex) || rawIndex < 0 || rawIndex >= localThumbnailImages.value.length) {
    return -1
  }
  return rawIndex
})
const canSubmitThumbnailCover = computed(() => {
  return (
    selectedThumbnailCoverIndex.value >= 0 &&
    selectedThumbnailCoverIndex.value < localThumbnailImages.value.length &&
    selectedThumbnailCoverIndex.value !== currentLocalCoverIndex.value
  )
})
const thumbnailPickerPopupStyle = computed(() => ({
  height: isDesktop.value ? '72%' : '78%'
}))

function syncThumbnailSelectionState(detail = video.value) {
  const thumbnails = Array.isArray(detail?.thumbnail_images_local) ? detail.thumbnail_images_local : []
  const rawIndex = Number(detail?.local_cover_thumbnail_index)
  if (Number.isInteger(rawIndex) && rawIndex >= 0 && rawIndex < thumbnails.length) {
    selectedThumbnailCoverIndex.value = rawIndex
    return
  }
  selectedThumbnailCoverIndex.value = thumbnails.length > 0 ? 0 : -1
}

function openThumbnailPicker() {
  syncThumbnailSelectionState()
  showThumbnailPicker.value = true
}

function isCurrentLocalCoverThumbnail(index) {
  return (
    index >= 0 &&
    index < localThumbnailImages.value.length &&
    currentLocalCoverIndex.value === index
  )
}

function clearAssetRefreshTimer() {
  if (assetRefreshTimer.value) {
    clearTimeout(assetRefreshTimer.value)
    assetRefreshTimer.value = null
  }
}

function hasPendingLocalAssets(detail) {
  if (!detail || typeof detail !== 'object') {
    return false
  }

  const localCover = String(detail.cover_path_local || '').trim()
  const remoteCover = String(detail.cover_path || '').trim()
  const coverPath = localCover || remoteCover

  const localThumbnails = Array.isArray(detail.thumbnail_images_local) ? detail.thumbnail_images_local : []
  const remoteThumbnails = Array.isArray(detail.thumbnail_images) ? detail.thumbnail_images : []
  const thumbnails = localThumbnails.length > 0 ? localThumbnails : remoteThumbnails

  const coverNeedsRefresh = Boolean(coverPath) && !isLocalPreviewAssetPath(coverPath)
  const thumbsNeedRefresh = thumbnails.some((item) => {
    const value = String(item || '').trim()
    return Boolean(value) && !isLocalPreviewAssetPath(value)
  })
  const previewNeedsRefresh = hasPendingPreviewAssetDownload(detail)

  return coverNeedsRefresh || thumbsNeedRefresh || previewNeedsRefresh
}

function scheduleLocalAssetRefresh() {
  clearAssetRefreshTimer()

  if (!isLocalVideo.value || !video.value || !hasPendingLocalAssets(video.value)) {
    return
  }

  if (assetRefreshAttempts.value >= MAX_ASSET_REFRESH_ATTEMPTS) {
    return
  }

  assetRefreshAttempts.value += 1
  assetRefreshTimer.value = setTimeout(async () => {
    try {
      const detail = await videoStore.fetchDetailSnapshot(videoId.value)
      if (detail) {
        video.value = detail
        syncPrimarySourceSelection(detail)
        syncPreviewAssetSelection(detail)
        if (detail?.score) {
          scoreValue.value = detail.score
        }
      }
    } catch (error) {
      console.warn('刷新本地资源失败:', error)
    } finally {
      if (hasPendingLocalAssets(video.value)) {
        scheduleLocalAssetRefresh()
      }
    }
  }, ASSET_REFRESH_DELAY_MS)
}

async function refreshPreviewVideo() {
  if (!videoId.value || refreshingPreviewVideo.value) {
    return
  }

  refreshingPreviewVideo.value = true
  showLoadingToast({
    message: '正在更新预览视频...',
    forbidClick: true
  })

  try {
    const response = await videoStore.refreshPreviewVideo(videoId.value, previewRefreshSource.value)
    closeToast()

    if (response?.code !== 200 || !response?.data) {
      showFailToast(response?.msg || '更新预览视频失败')
      return
    }

    video.value = response.data
    showMagnets.value = false
    syncPrimarySourceSelection(response.data)
    syncPreviewAssetSelection(response.data)
    syncThumbnailSelectionState(response.data)
    if (response.data?.score) {
      scoreValue.value = response.data.score
    }
    scheduleLocalAssetRefresh()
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

async function refreshLocalMetadata() {
  if (!videoId.value || refreshingLocalMetadata.value || !isLocalVideo.value) {
    return
  }

  refreshingLocalMetadata.value = true
  showLoadingToast({
    message: '正在更新详情信息...',
    forbidClick: true
  })

  try {
    const response = await videoStore.refreshLocalMetadata(videoId.value)
    closeToast()

    if (response?.code !== 200 || !response?.data) {
      showFailToast(response?.msg || '更新详情信息失败')
      return
    }

    video.value = response.data
    syncEditFormFromVideo(response.data)
    syncPrimarySourceSelection(response.data)
    syncPreviewAssetSelection(response.data)
    syncThumbnailSelectionState(response.data)
    if (response.data?.score) {
      scoreValue.value = response.data.score
    }
    await fetchAllTags()
    scheduleLocalAssetRefresh()
    await mountPreviewVideoSource()
    showSuccessToast(response?.msg || '详情信息已更新')
  } catch (error) {
    closeToast()
    console.error('更新详情信息失败:', error)
    showFailToast(error?.message || '更新详情信息失败')
  } finally {
    refreshingLocalMetadata.value = false
  }
}

async function generateLocalThumbnails() {
  if (!videoId.value || generatingLocalThumbnails.value) {
    return
  }
  if (!localThumbnailCapability.value.can_generate) {
    showFailToast(localThumbnailCapability.value.reason || '当前环境暂不可生成缩略图')
    return
  }

  generatingLocalThumbnails.value = true
  showLoadingToast({
    message: '正在生成 20 张缩略图...',
    forbidClick: true,
    duration: 0
  })

  try {
    const response = await videoStore.generateLocalThumbnails(videoId.value)
    closeToast()

    if (response?.code !== 200 || !response?.data) {
      showFailToast(response?.msg || '生成缩略图失败')
      return
    }

    video.value = response.data
    syncPrimarySourceSelection(response.data)
    syncPreviewAssetSelection(response.data)
    syncThumbnailSelectionState(response.data)
    showMagnets.value = false
    showThumbnailPicker.value = true
    showSuccessToast(response?.msg || '缩略图生成成功')
  } catch (error) {
    closeToast()
    console.error('生成本地缩略图失败:', error)
    showFailToast(error?.message || '生成缩略图失败')
  } finally {
    generatingLocalThumbnails.value = false
  }
}

async function saveThumbnailCoverSelection() {
  if (!videoId.value || savingThumbnailCover.value || !canSubmitThumbnailCover.value) {
    return
  }

  savingThumbnailCover.value = true
  showLoadingToast({
    message: '正在更新封面...',
    forbidClick: true
  })

  try {
    const response = await videoStore.selectLocalThumbnailCover(
      videoId.value,
      selectedThumbnailCoverIndex.value
    )
    closeToast()

    if (response?.code !== 200 || !response?.data) {
      showFailToast(response?.msg || '设置封面失败')
      return
    }

    video.value = response.data
    syncPrimarySourceSelection(response.data)
    syncPreviewAssetSelection(response.data)
    syncThumbnailSelectionState(response.data)
    showThumbnailPicker.value = false
    showSuccessToast(response?.msg || '封面已更新')
  } catch (error) {
    closeToast()
    console.error('设置本地缩略图封面失败:', error)
    showFailToast(error?.message || '设置封面失败')
  } finally {
    savingThumbnailCover.value = false
  }
}

function syncEditFormFromVideo(detail) {
  if (!detail) {
    return
  }
  editForm.value = {
    title: detail.title || '',
    code: detail.code || '',
    date: detail.date || '',
    series: detail.series || '',
    maker: detail.creator || '',
    actors: Array.isArray(detail.actors) ? detail.actors.join(', ') : '',
    desc: detail.desc || '',
    versionBadges: {
      auto: !detail.name_badges_manual,
      badges: Array.isArray(detail.version_badges) ? [...detail.version_badges] : [...(detail.name_badges || [])]
    }
  }
}

async function fetchAllTags() {
  try {
    const tags = await tagStore.fetchTags('video')
    allTags.value = tags || []
  } catch (error) {
    console.error('获取视频标签失败:', error)
    allTags.value = []
  }
}

// 本地视频的多文件就是「分P」：可以整理（移除合并错的分P，只改库记录）
const editingParts = ref(false)
const isLocalPartsList = computed(() => isLocalVideo.value && activePrimarySourceKey.value === 'local')

async function removePart(episode) {
  try {
    await showConfirmDialog({
      title: '移除分P',
      message: `从本视频移除「P${episode.index} ${episode.name}」？
文件不会被删除；若它在监视文件夹里，下次同步会作为单独视频重新导入。`,
      messageAlign: 'left',
      confirmButtonText: '移除'
    })
  } catch {
    return
  }
  try {
    await videoApi.removeLocalEpisode(videoId.value, episode.index)
    showSuccessToast('已移除')
    showPlayer.value = false
    await loadVideo()
    if (detailEpisodeList.value.length < 2) editingParts.value = false
  } catch (error) {
    showFailToast(error?.message || '移除失败')
  }
}

async function loadVideo() {
  clearAssetRefreshTimer()
  assetRefreshAttempts.value = 0
  loading.value = true
  const platform = route.query.platform
  const isThirdPartyDetail = Boolean(platform)
  try {
    if (isThirdPartyDetail) {
      // 第三方视频：通过第三方 API 获取详情
      try {
        const res = await videoApi.thirdPartyDetail(videoId.value, { platform })
        if (res.code === 200 && res.data) {
          const raw = res.data
          // 标准化 tags：若为字符串数组则转为 {id, name} 对象数组
          if (Array.isArray(raw.tags)) {
            raw.tags = raw.tags
              .map((tag, index) => {
                if (typeof tag === 'string') {
                  const name = tag.trim()
                  if (!name) return null
                  return { id: `tp-${index}`, name }
                }
                if (tag && typeof tag === 'object') {
                  const name = String(tag.name || '').trim()
                  if (!name) return null
                  return { ...tag, name }
                }
                return null
              })
              .filter(Boolean)
          }
          video.value = { ...raw, source: 'preview' }
          if (raw?.score) {
            scoreValue.value = raw.score
          }
          syncEditFormFromVideo(raw)
          syncPrimarySourceSelection(raw)
          syncPreviewAssetSelection(raw)
          syncThumbnailSelectionState(raw)
        } else {
          video.value = null
        }
      } catch {
        video.value = null
      }
    } else {
      const data = await videoStore.fetchDetail(videoId.value)
      video.value = data
      recordReadingHistory(data)
      showMagnets.value = false
      if (data?.score) {
        scoreValue.value = data.score
      }
      if (data?.list_ids) {
        selectedListIds.value = [...data.list_ids]
      }
      syncEditFormFromVideo(data)
      syncPrimarySourceSelection(data)
      syncPreviewAssetSelection(data)
      syncThumbnailSelectionState(data)
      scheduleLocalAssetRefresh()
    }
  } finally {
    loading.value = false
  }

  if (!isThirdPartyDetail) {
    Promise.allSettled([
      listStore.fetchLists('video'),
      actorStore.fetchList()
    ]).catch((error) => {
      console.warn('加载附加数据失败:', error)
    })
  }

  if (route.query.autoplay === '1') {
    // 没有可播放的正片时停在详情页，封面上会说明怎么拿到正片
    if (canPlayPrimary.value) {
      loadPlayUrls()
    } else {
      showToast('这部视频还没有可播放的正片')
    }
  }
}

function recordReadingHistory(detail) {
  const contentId = detail?.id || videoId.value
  if (!contentId || isThirdParty.value) return
  historyApi.recordVisit({
    contentType: 'video',
    contentId,
    source: 'local'
  }).catch((error) => {
    console.warn('写入视频阅读记录失败:', error)
  })
  recordOpenActivity(contentId)
}

// 首页综合评分用：每个视频每次进入详情页只记一次「点开」，播放器攒够的观看秒数随时上报
let lastOpenedActivityId = ''

const compositeScore = computed(() => (isThirdParty.value ? null : getCompositeScore(video.value)))

function recordOpenActivity(contentId) {
  if (!contentId || lastOpenedActivityId === contentId) return
  lastOpenedActivityId = contentId
  videoApi.recordActivity({ videoId: contentId, source: 'local', opened: true }).then((response) => {
    if (video.value?.id === contentId) mergeActivityScore(video.value, response)
  }).catch((error) => {
    console.warn('记录点开次数失败:', error)
  })
}

function recordWatchSeconds(seconds) {
  const contentId = lastOpenedActivityId
  if (!contentId || !(seconds > 0)) return
  videoApi.recordActivity({ videoId: contentId, source: 'local', watchSeconds: seconds }).then((response) => {
    if (video.value?.id === contentId) mergeActivityScore(video.value, response)
  }).catch((error) => {
    console.warn('记录观看时长失败:', error)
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
  const actorRefs = Array.isArray(video.value?.actor_refs) ? video.value.actor_refs : []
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
  const result = await listStore.toggleFavoriteVideo(videoId.value, video.value.source || 'local')
  if (result !== null) {
    const FAVORITES_LIST_ID = 'list_favorites_video'
    if (result) {
      video.value.list_ids = video.value.list_ids || []
      if (!video.value.list_ids.includes(FAVORITES_LIST_ID)) {
        video.value.list_ids.push(FAVORITES_LIST_ID)
      }
    } else {
      video.value.list_ids = (video.value.list_ids || []).filter(id => id !== FAVORITES_LIST_ID)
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
  selectedListIds.value = [...(video.value?.list_ids || [])]
  showListPopup.value = true
}

async function addToLists() {
  if (selectedListIds.value.length === 0 && (!video.value.list_ids || video.value.list_ids.length === 0)) {
    showFailToast('请选择清单')
    return
  }
  
  try {
    const { addCount, removeCount, unchanged } = await applyListMembershipChanges({
      listStore,
      contentType: 'video',
      selectedListIds: selectedListIds.value,
      currentListIds: video.value.list_ids || [],
      itemId: videoId.value,
      source: video.value.source || 'local'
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
  const success = await videoStore.updateScore(videoId.value, value)
  if (success) {
    showSuccessToast('评分已更新')
  } else {
    showFailToast('评分失败')
  }
}

function goToActor(actorName) {
  if (video.value.source === 'preview') {
    router.push({ name: 'Preview', query: { author: actorName } })
  } else {
    router.push({ name: 'Library', query: { author: actorName } })
  }
}

function goToMaker(makerName) {
  const maker = String(makerName || '').trim()
  if (!maker) return
  router.push({ name: video.value.source === 'preview' ? 'Preview' : 'Library', query: { maker } })
}

function goToSeries(seriesName) {
  const series = String(seriesName || '').trim()
  if (!series) return
  router.push({ name: video.value.source === 'preview' ? 'Preview' : 'Library', query: { series } })
}

function filterByTag(tagId) {
  if (video.value.source === 'preview') {
    router.push({ name: 'Preview', query: { tagId: tagId } })
  } else {
    router.push({ name: 'Library', query: { tagId: tagId } })
  }
}

function getMagnetText(magnet) {
  if (typeof magnet === 'string') {
    return magnet
  }
  if (!magnet || typeof magnet !== 'object') {
    return ''
  }
  return magnet.magnet || magnet.url || magnet.link || ''
}

function getMagnetSizeText(magnet) {
  if (magnet && typeof magnet === 'object') {
    return magnet.size_text || magnet.size || '未知大小'
  }
  return '未知大小'
}

function getMagnetPreview(magnet) {
  const text = getMagnetText(magnet)
  if (!text) {
    return '磁力链接为空'
  }
  return text.length > 50 ? `${text.slice(0, 50)}...` : text
}

async function copyMagnet(magnet) {
  const text = getMagnetText(magnet)
  if (!text) {
    showFailToast('磁力链接为空')
    return
  }

  try {
    await copyTextToClipboard(text)
    showSuccessToast('已复制磁力链接')
  } catch (error) {
    console.error('复制磁力链接失败:', error)
    showFailToast('复制失败，请手动复制')
  }
}

const magnetSendingIndex = ref(-1)
const downloadEngines = ref([])
const availableEngines = ref([])
const showEnginePicker = ref(false)
const pendingMagnet = ref(null)

const enginePickerActions = computed(() =>
  availableEngines.value.map(engine => ({ name: engine.name, plugin_id: engine.plugin_id }))
)

function goToDownloadTasks() {
  router.push({ name: 'DownloadTasks' })
}

async function ensureDownloadEngines() {
  if (downloadEngines.value.length > 0) {
    availableEngines.value = withDesktopMagnetEngine(downloadEngines.value.filter(
      engine => engine.status?.configured !== false
    ))
    return downloadEngines.value
  }
  try {
    const res = await downloadApi.listEngines()
    const engines = res?.data?.engines || []
    downloadEngines.value = engines
    availableEngines.value = withDesktopMagnetEngine(engines.filter(
      engine => engine.status?.configured !== false
    ))
    return engines
  } catch (error) {
    console.error('获取下载引擎失败:', error)
    return []
  }
}

async function sendMagnetToDownloader(magnet, index) {
  const text = getMagnetText(magnet)
  if (!text) {
    showFailToast('磁力链接为空')
    return
  }

  await ensureDownloadEngines()
  if (availableEngines.value.length === 0) {
    showFailToast('未配置可用的下载引擎，请到系统设置启用下载引擎')
    return
  }

  // 多个可用引擎时弹出选择，单个引擎直接投递
  if (availableEngines.value.length === 1) {
    await dispatchMagnet(text, availableEngines.value[0], index)
    return
  }
  pendingMagnet.value = { text, index }
  showEnginePicker.value = true
}

async function onEngineSelect(action) {
  const engine = availableEngines.value.find(
    item => item.plugin_id === action.plugin_id
  )
  const pending = pendingMagnet.value
  pendingMagnet.value = null
  if (!engine || !pending) {
    return
  }
  await dispatchMagnet(pending.text, engine, pending.index)
}

async function dispatchMagnet(text, engine, index) {
  if (engine?.plugin_id === DESKTOP_MAGNET_ENGINE.plugin_id) {
    await handOffMagnetToDesktop(text)
    return
  }
  magnetSendingIndex.value = index
  try {
    // 有番号时自动下载到 下载根目录\<番号> 子文件夹，无需下载完再归集。
    // 但引擎可能不支持指定落盘目录（例如链式交接给外部客户端，位置由对方决定）：
    // 这种情况不要发子文件夹，否则等于下了一个对方无法执行的指令。
    const code = (video.value?.code || '').trim()
    const supportsTargetDir = engine?.features?.target_dir !== false
    const res = await downloadApi.addMagnet({
      magnet: text,
      engine: engine.plugin_id,
      dir_subfolder: supportsTargetDir ? (code || undefined) : undefined
    })
    const payload = res?.data || {}
    if (payload.added) {
      if (payload.handoff) {
        // 交接型引擎没有 gid，确认与落盘都由对方管理：如实说明，不假装已排队
        showToast(`已交给 ${engine.name}，请在它里面确认后开始下载`)
      } else {
        showSuccessToast(`已投递到 ${engine.name}（gid: ${payload.gid || '未知'}）`)
      }
      if (payload.warning) {
        showToast(String(payload.warning))
      }
    } else {
      showFailToast(res?.msg || '投递失败')
    }
  } catch (error) {
    console.error('投递磁力链接失败:', error)
    // 后端的 error_response 是「HTTP 200 + body.code」，请求层用 new Error(res.msg)
    // 拒绝，所以消息在 error.message 上；response.data.msg 只在真正的 HTTP 错误时
    // 存在。只读后者会把后端的具体原因吞掉，用户只能看到一句笼统兜底。
    showFailToast(
      error?.response?.data?.msg || error?.message || '投递失败，请检查下载引擎配置'
    )
  } finally {
    magnetSendingIndex.value = -1
  }
}

function previewImages(index) {
  showImagePreview({
    images: preferredThumbnailImages.value.map(img => getCoverUrl(img)),
    startPosition: index,
    closeable: true,
    closeIcon: 'close'
  })
}

async function saveEdit() {
  if (!video.value || !isLocalVideo.value) {
    showFailToast('仅本地库视频支持编辑')
    return
  }

  try {
    const actorList = (editForm.value.actors || '')
      .replace(/，/g, ',')
      .split(',')
      .map(actor => actor.trim())
      .filter(Boolean)

    const payload = {
      title: editForm.value.title?.trim(),
      code: editForm.value.code?.trim(),
      date: editForm.value.date?.trim(),
      series: editForm.value.series?.trim(),
      actors: actorList,
      creator: editForm.value.maker?.trim() || '',
      desc: editForm.value.desc?.trim(),
      // 'auto' = 按文件名自动识别；列表 = 手动设置（空列表 = 不显示）
      version_badges: editForm.value.versionBadges.auto ? 'auto' : [...editForm.value.versionBadges.badges]
    }

    const response = await videoStore.editVideo(videoId.value, payload)
    if (response.code === 200) {
      showEditPopup.value = false
      await loadVideo()
      showSuccessToast('保存成功')
    } else {
      showFailToast(response.msg || '保存失败')
    }
  } catch (error) {
    console.error('保存视频信息失败:', error)
    showFailToast('保存失败')
  }
}

async function handleMoveToTrash() {
  try {
    await showConfirmDialog({
      title: '确认操作',
      message: '确定将此视频移入回收站吗？'
    })
    
    const success = await videoStore.moveToTrash(videoId.value)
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
  syncEditFormFromVideo(video.value)
  showEditPopup.value = true
}

// ---------- 封面显示区域：卡片上显示原图的哪一块
const showCoverCrop = ref(false)
const coverCropSaving = ref(false)

async function saveCoverCrop(crop) {
  if (!videoId.value || coverCropSaving.value) return
  coverCropSaving.value = true
  try {
    const response = await videoStore.editVideo(videoId.value, { cover_crop: crop })
    if (response?.code !== 200) {
      showFailToast(response?.msg || '保存失败')
      return
    }
    if (video.value) video.value.display = response.data?.display || { ...(video.value.display || {}) }
    showCoverCrop.value = false
    showSuccessToast(crop ? '封面显示区域已保存' : '已恢复默认显示')
  } catch (error) {
    console.error('保存封面显示区域失败:', error)
    showFailToast('保存失败')
  } finally {
    coverCropSaving.value = false
  }
}

async function handleAction(action) {
  showActions.value = false
  
  if (action.value === 'select_local_thumbnail_cover') {
    openThumbnailPicker()
  } else if (action.value === 'cover_crop') {
    showCoverCrop.value = true
  } else if (action.value === 'trash') {
    await handleMoveToTrash()
  } else if (action.value === 'delete') {
    try {
      await showConfirmDialog({
        title: '永久删除',
        message: '确定要永久删除此视频吗？此操作不可恢复！'
      })
      
      const success = await videoStore.deletePermanently(videoId.value)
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
  if (allTags.value.length === 0) {
    await fetchAllTags()
  }
  showAddTag.value = true
}

async function bindTagToCurrent(tagId, { created }) {
  // 本地视频的绑定接口是「整体覆盖」，需要带上已有标签
  const existingIds = [
    ...(video.value?.tag_ids || []).map(item => (item && typeof item === 'object' ? item.id : item)),
    ...(video.value?.tags || []).map(tag => tag?.id)
  ].filter(Boolean)
  const response = await videoApi.bindTags(videoId.value, [...new Set([...existingIds, tagId])])
  if (response?.code !== 200) {
    throw new Error(response?.msg || '绑定标签失败')
  }
  await loadVideo()
  if (created) await fetchAllTags()
}

function goBack() {
  router.back()
}

async function handleRemoveTag(tag) {
  try {
    await showConfirmDialog({ title: '移除标签', message: `确定移除「${tag.name}」吗？` })
  } catch { return }
  try {
    const currentTagIds = (video.value?.tag_ids || []).map(t => typeof t === 'object' ? t.id : t)
    const response = await videoApi.bindTags(videoId.value, currentTagIds.filter(id => id !== tag.id))
    if (response.code === 200) {
      await loadVideo()
      showSuccessToast('标签已移除')
    } else {
      showFailToast(response.msg || '移除失败')
    }
  } catch (e) {
    showFailToast('移除失败')
  }
}

onMounted(() => {
  loadVideo()
})

watch(showListPopup, async (val) => {
  if (val) {
    await listStore.fetchLists('video')
    if (video.value) {
      selectedListIds.value = [...(video.value.list_ids || [])]
    }
  }
})

onUnmounted(() => {
  clearAssetRefreshTimer()
})
</script>

<style scoped src="@/styles/video-detail.css"></style>

<style scoped>
.player-menu-btn {
  margin-left: -6px;
  padding: 0 6px;
}

/* 桌面端：点路径在资源管理器中打开 */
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
</style>

