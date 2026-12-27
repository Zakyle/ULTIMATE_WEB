<template>
  <div
    class="video-detail desktop-page-shell f-detail"
    :class="{ 'video-detail-desktop': isDesktop, 'video-detail-mobile': isMobile, 'has-tint': coverTint }"
    :style="tintStyle(coverTint)"
  >
    <UiNavBar
      title="视频详情"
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
          name="ellipsis"
          class="nav-icon"
          @click="showActions = true"
          title="更多操作"
        />
      </template>
    </UiNavBar>
    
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
            :has-prev="hasAdjacent(-1)"
            :has-next="hasAdjacent(1)"
            :episodes="inFolderPlaylist ? folderEpisodes : playerEpisodes"
            :current-episode="inFolderPlaylist ? folderIndex + 1 : currentEpisodeIndex || 0"
            :title-suffix="!inFolderPlaylist"
            :file-name="playingFileName"
            :video-id="String(videoId || '')"
            :media-title="video?.title || ''"
            :media-artist="(video?.actors || []).join(' / ')"
            :media-artwork="preferredCoverUrl || ''"
            @element="videoPlayer = $event"
            @error="handlePlayerElementError"
            @change-quality="changeQuality"
            @prev="playAdjacent(-1)"
            @next="playAdjacent(1)"
            @select-episode="selectPlayerEpisode"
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
              :class="{ 'is-active': shownEpisodeIndex === episode.index }"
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
              <UiIcon name="cross" />
            </button>
          </div>
        </div>
      </div>
      
      <div v-if="folderEpisodes.length > 1" class="episode-section">
        <div class="episode-section-header">
          <span class="folder-playlist-name">{{ folderName }}</span>
          <span class="episode-header-side">{{ folderIndex + 1 }} / {{ folderEpisodes.length }}</span>
        </div>
        <SegmentTabs v-model="folderSegment" :segments="folderSegments" aria-label="文件夹内视频分段" class="episode-segments" />
        <div class="episode-grid">
          <div v-for="item in pagedFolderEpisodes" :key="item.id" class="episode-card-wrap">
            <button
              type="button"
              class="episode-card"
              :class="{ 'is-active': item.id === videoId }"
              :title="item.name"
              @click="playFolderItem(item)"
            >
              <span class="episode-index">{{ item.index }}</span>
              <span class="episode-name">{{ item.name }}</span>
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
            <template v-if="isGeneral">
              <span v-if="formatClock(video.media_duration)" class="meta-chip meta-chip--mono">{{ formatClock(video.media_duration) }}</span>
              <span v-if="video.media_width" class="meta-chip meta-chip--mono">{{ video.media_width }}×{{ video.media_height }}</span>
            </template>
            <span v-else class="meta-chip meta-chip--mono" :title="'番号 ' + (video.code || '-')">{{ video.code || '-' }}</span>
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
              <UiIcon name="share-o" />
            </a>
          </div>
          <UiIcon name="edit" class="info-edit-btn" @click="openEdit" title="编辑信息" />
        </header>

        <VideoStats v-if="!isThirdParty" :video="video" />

        <div v-if="!isThirdParty" class="detail-action-strip">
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
          <template v-if="desktopLocalFiles && isLocalVideo">
            <UiButton
              size="small"
              plain
              icon="play-circle-o"
              :title="`用${externalPlayerName}播放（mkv、HEVC 等网页放不了的格式也能看）`"
              @click="openLocally('play')"
            >
              外部播放
            </UiButton>
            <UiButton
              v-if="desktopUi"
              size="small"
              plain
              icon="arrow-down"
              class="player-menu-btn"
              title="选择外部播放器"
              @click="openPlayerMenu"
            />
            <van-popover
              v-else
              v-model:show="showPlayerMenu"
              :actions="playerMenuActions"
              placement="bottom-end"
              @select="onPlayerMenuSelect"
            >
              <template #reference>
                <UiButton size="small" plain icon="arrow-down" class="player-menu-btn" title="选择外部播放器" />
              </template>
            </van-popover>
          </template>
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

        <dl class="info-grid">
          <div v-if="isGeneral && video.library_folder" class="info-row">
            <dt class="label">文件夹</dt>
            <dd class="value">{{ video.library_folder.split('/').join(' / ') }}</dd>
          </div>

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
              <UiTag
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
              </UiTag>
              <button type="button" class="tag-tool" title="添加标签" @click="openAddTagPopup">
                <UiIcon name="plus" size="12" />
              </button>
              <button
                v-if="video.tags && video.tags.length"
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
          <UiButton
            type="default"
            plain
            size="small"
            @click="showPreviewImages = !showPreviewImages"
          >
            {{ showPreviewImages ? '隐藏预览图' : `显示预览图（${preferredThumbnailImages.length} 张）` }}
          </UiButton>
        </div>
      </section>
      
      <MagnetList v-if="!isGeneral" :key="`magnets-${video.id}`" :magnets="video.magnets || []" :code="video.code || ''" />

      <div v-if="!isGeneral && !behindNative" class="preview-video-section">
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
      
      <div
        v-if="!behindNative && ((isThirdParty && showPreviewImages && preferredThumbnailImages.length > 0) || (!isThirdParty && (preferredThumbnailImages.length > 0 || (isLocalVideo && localThumbnailCapability.show_generate_action))))"
        class="thumbnails-section"
      >
        <div class="thumbnail-section-heading">
          <span>预览图</span>
          <UiButton
            v-if="isLocalVideo && localThumbnailCapability.show_generate_action"
            type="primary"
            plain
            size="small"
            class="thumbnail-heading-action"
            :loading="generatingLocalThumbnails || autoThumbnailsFor === videoId"
            :disabled="!localThumbnailCapability.can_generate"
            :title="!localThumbnailCapability.can_generate ? localThumbnailCapability.reason : ''"
            @click="generateLocalThumbnails"
          >
            {{ localThumbnailImages.length > 0 ? '更新预览图' : '获取预览图' }}
          </UiButton>
        </div>
        <UiCellGroup>
          <div v-if="preferredThumbnailImages.length > 0" class="thumbnail-grid">
            <div
              v-for="(img, index) in preferredThumbnailImages"
              :key="index"
              class="thumbnail-card"
              @click="previewImages(index)"
            >
              <UiImage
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
            {{ autoThumbnailsFor === videoId ? '正在截取预览图…' : '暂无预览图' }}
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

    <AdaptiveSheet
      v-model:show="showThumbnailPicker"
      position="bottom"
      round
      class="thumbnail-picker-popup"
      wide
      :style="thumbnailPickerPopupStyle"
      title="选择视频封面"
      primary-text="设为封面"
      :primary-disabled="!canSubmitThumbnailCover"
      :busy="savingThumbnailCover"
      @primary="saveThumbnailCoverSelection"
    >
      <div class="thumbnail-picker">
        <UiNavBar v-if="!desktopUi" title="选择视频封面">
          <template #right>
            <UiButton
              type="primary"
              size="small"
              :disabled="!canSubmitThumbnailCover"
              :loading="savingThumbnailCover"
              @click="saveThumbnailCoverSelection"
            >
              设为封面
            </UiButton>
          </template>
        </UiNavBar>

        <div class="thumbnail-picker-hint">
          选择 JavDB 封面，或从预览图里选一张作为封面。
        </div>

        <div v-if="coverOptions.length > 0" class="thumbnail-picker-grid">
          <button
            v-for="{ img, index } in coverOptions"
            :key="index"
            type="button"
            class="thumbnail-picker-card"
            :class="{
              'is-selected': selectedThumbnailCoverIndex === index,
              'is-current': currentCoverOption === index
            }"
            @click="selectedThumbnailCoverIndex = index"
          >
            <img
              :src="getCoverUrl(img)"
              alt=""
              class="thumbnail-picker-image"
            />
            <span v-if="currentCoverOption === index" class="thumbnail-picker-badge">
              {{ index === SITE_COVER_INDEX ? 'JavDB 封面 · 当前' : '当前封面' }}
            </span>
            <span v-else-if="selectedThumbnailCoverIndex === index" class="thumbnail-picker-badge is-pending">
              {{ index === SITE_COVER_INDEX ? 'JavDB 封面 · 待设' : '待设为封面' }}
            </span>
            <span v-else-if="index === SITE_COVER_INDEX" class="thumbnail-picker-badge">
              JavDB 封面
            </span>
          </button>
        </div>

        <div v-else class="thumbnail-picker-empty">
          还没有预览图，请先点「获取预览图」。
        </div>
      </div>
    </AdaptiveSheet>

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
          <UiField v-if="!isGeneral" v-model="editForm.code" label="番号" placeholder="请输入番号" />
          <UiField v-model="editForm.date" label="日期" :placeholder="isGeneral ? '请输入日期' : '请输入发布日期'" />
          <UiField v-if="!isGeneral" v-model="editForm.series" label="系列" placeholder="请输入系列名称" />
          <UiField v-if="!isGeneral" v-model="editForm.maker" label="片商" placeholder="请输入片商（制作商）" />
          <VersionBadgeEditor
            v-if="!isGeneral"
            v-model="editForm.versionBadges"
            :auto-badges="video.name_badges_auto || []"
          />
          <UiField
            v-if="!isGeneral"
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
        <div v-if="isLocalVideo && !isGeneral" class="edit-refresh-row">
          <UiButton
            type="primary"
            plain
            block
            :loading="refreshingLocalMetadata"
            @click="refreshLocalMetadata"
          >
            按番号更新信息
          </UiButton>
          <p class="metadata-refresh-hint">会用远端数据覆盖标题、演员、标签，并重新下载封面、截图和预览视频。</p>
        </div>
      </div>
    </AdaptiveSheet>

    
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

    <ReplaceSourceSheet
      v-model:show="showReplaceSource"
      content-type="video"
      :item-id="videoId"
      @replaced="onSourceReplaced"
    />
  </div>
</template>

<script setup>
import AdaptiveSheet from '@/components/common/AdaptiveSheet.vue'
import { useVideoDetail } from '@/composables/useVideoDetail'
import TagAddPopup from '@/components/tag/TagAddPopup.vue'
import MyScoreRate from '@/components/common/MyScoreRate.vue'
import VideoStats from '@/components/video/VideoStats.vue'
import { compositeScoreHint } from '@/components/video/videoStats'
import VideoPlayer from '@/components/video/VideoPlayer.vue'
import VersionBadgeEditor from '@/components/video/VersionBadgeEditor.vue'
import { ref, computed, watch, onMounted, onUnmounted } from 'vue'
import { useRoute, useRouter } from 'vue-router'
import { showToast, showSuccessToast, showFailToast, showConfirmDialog,  showLoadingToast, closeToast } from '@/composables/vantFeedback'
import { useVideoStore, useListStore, useActorStore, useTagStore, useConfigStore } from '@/stores'
import { videoApi } from '@/api/video'
import { EmptyState } from '@/components'
import AppIcon from '@/components/common/AppIcon.vue'
import CoverCropEditor from '@/components/common/CoverCropEditor.vue'
import ReplaceSourceSheet from '@/components/library/ReplaceSourceSheet.vue'
import { formatClock, isGeneralVideo } from '@/utils/videoKind'
import { cardCoverAspect } from '@/utils/coverCrop'
import SegmentTabs from '@/components/common/SegmentTabs.vue'
import { useSegmentedList } from '@/composables/useSegmentedList'
import { useDevice } from '@/composables/useDevice'
import MagnetList from '@/components/video/MagnetList.vue'
import { getCoverUrl, isLocalVideoCandidateId } from '@/utils'
import { useVideoPlayback } from '@/composables/useVideoPlayback'
import { usePreviewVideo, hasPendingPreviewAssetDownload } from '@/composables/usePreviewVideo'
import { isLocalPreviewAssetPath } from '@/utils/videoStream'
import { desktopCaps, openLocalItem, chooseExternalPlayer, resetExternalPlayer } from '@/runtime/desktopShell'
import { isNativeRoute, keepPlayingInAddress, nativeUi } from '@/runtime/iosNative'
import { desktopUi } from '@/desktop/desktopUi'
import { useCoverTint, tintStyle } from '@/desktop/coverTint'
import { showActionMenu, showMenu } from '@/desktop/ui/overlays'
import { UiActionSheet, UiButton, UiCell, UiCellGroup, UiCheckbox, UiCheckboxGroup, UiField, UiIcon, UiImage, UiNavBar, UiTag } from '@/components/ui'

const route = useRoute()
// iOS App 的原生详情页盖在上面，这一页只管放视频：看不见的预览视频、预览图不加载
const behindNative = computed(() => nativeUi && isNativeRoute(route))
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
// 选封面时 -1 表示站点（JavDB）封面，-2 表示没有选
const SITE_COVER_INDEX = -1
const NO_COVER_INDEX = -2
const selectedThumbnailCoverIndex = ref(NO_COVER_INDEX)
const scoreValue = ref(0)
const showPreviewImages = ref(true)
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

const assetRefreshAttempts = ref(0)
const refreshingPreviewVideo = ref(false)
const refreshingLocalMetadata = ref(false)
const generatingLocalThumbnails = ref(false)
const savingThumbnailCover = ref(false)

const MAX_ASSET_REFRESH_ATTEMPTS = 4
const ASSET_REFRESH_DELAY_MS = 2500

const videoId = computed(() => route.params.id)
const detailRouteName = route.name
const isLocalVideo = computed(() => video.value?.source !== 'preview')
const isGeneral = computed(() => isGeneralVideo(video.value))

// ---------- 桌面端：外部播放器 / 在资源管理器中显示
const desktopLocalFiles = computed(() => Boolean(desktopCaps.value?.local_files))
const externalPlayerName = computed(() => desktopCaps.value?.external_player || '系统默认播放器')
const showPlayerMenu = ref(false)
const playerMenuActions = computed(() => [
  { text: '选择播放器程序…', key: 'choose' },
  { text: '改回系统默认播放器', key: 'reset', disabled: !desktopCaps.value?.external_player }
])

async function openLocally(action) {
  const result = await openLocalItem('video', videoId.value, { episode: shownEpisodeIndex.value, action })
  if (!result?.ok) showFailToast(result?.message || '打开失败')
}

// 桌面版：外部播放器下拉用 Fluent 菜单（手机版是 van-popover）
function openPlayerMenu(event) {
  showMenu(event.currentTarget, playerMenuActions.value.map((item) => ({
    label: item.text,
    disabled: item.disabled,
    onClick: () => onPlayerMenuSelect(item)
  })))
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
  playSources,
  currentSource,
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
  onEpisode: (index) => rememberEpisode(index),
  logContext: () => ({ videoId: videoId.value })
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
} = usePreviewVideo({ media: video, loading })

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
  media: video,
  mediaId: videoId,
  store: videoStore,
  source: 'local',
  listSource: () => video.value?.source || 'local',
  isRecordable: () => !isThirdParty.value,
  storagePrefix: 'video',
  episodeLabel: (ep) => (isLocalPartsList.value ? `P${ep.index}` : `第${ep.index}集`),
  canPlay: () => canPlayPrimary.value,
  unavailableHint: () => unavailablePlayHint.value,
  loadPlayUrls,
  playEpisode,
  detailEpisodeList,
  currentEpisodeIndex,
  reload: () => loadVideo(),
  fetchAllTags: () => fetchAllTags()
})

const actions = computed(() => {
  if (video.value?.is_deleted) {
    return [
      { name: '永久删除', value: 'delete', color: 'var(--danger-500)' }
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
  if (isLocalVideo.value && isLocalVideoCandidateId(videoId.value)) {
    menuActions.push({ name: '替换文件', value: 'replace_source' })
    menuActions.push({ name: isGeneral.value ? '改为影片' : '改为普通视频', value: 'kind' })
  }
  menuActions.push(
    { name: '移入回收站', value: 'trash', color: 'var(--danger-500)' }
  )
  return menuActions
})

const preferredCoverUrl = computed(() => getCoverUrl({
  cover_path_local: String(video.value?.cover_path_local || '').trim(),
  cover_path: String(video.value?.cover_path || '').trim() || preferredCoverPath.value,
  cover_url: String(video.value?.cover_url || '').trim(),
  local_cover_asset_version: String(video.value?.local_cover_asset_version || '').trim()
}))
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
    ? '可用下方磁力下载，再把文件放进同步文件夹或用一次性导入导进来，会自动挂到这条记录上'
    : '把视频文件（文件名带番号）放进同步文件夹或用一次性导入导进来，会自动挂到这条记录上'
))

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
      target_count: 10,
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
const siteCoverPath = computed(() => String(video.value?.cover_path || '').trim())
const coverOptions = computed(() => [
  ...(siteCoverPath.value ? [{ img: siteCoverPath.value, index: SITE_COVER_INDEX }] : []),
  ...localThumbnailImages.value.map((img, index) => ({ img, index }))
])
const currentCoverOption = computed(() => {
  if (!String(video.value?.cover_path_local || '').trim()) {
    return siteCoverPath.value ? SITE_COVER_INDEX : NO_COVER_INDEX
  }
  return currentLocalCoverIndex.value >= 0 ? currentLocalCoverIndex.value : NO_COVER_INDEX
})
const canSubmitThumbnailCover = computed(() => {
  return (
    coverOptions.value.some((option) => option.index === selectedThumbnailCoverIndex.value) &&
    selectedThumbnailCoverIndex.value !== currentCoverOption.value
  )
})
const thumbnailPickerPopupStyle = computed(() => ({
  height: isDesktop.value ? '72%' : '78%'
}))

function syncThumbnailSelectionState(detail = video.value) {
  const thumbnails = Array.isArray(detail?.thumbnail_images_local) ? detail.thumbnail_images_local : []
  const hasLocalCover = Boolean(String(detail?.cover_path_local || '').trim())
  const rawIndex = Number(detail?.local_cover_thumbnail_index)
  if (hasLocalCover && Number.isInteger(rawIndex) && rawIndex >= 0 && rawIndex < thumbnails.length) {
    selectedThumbnailCoverIndex.value = rawIndex
    return
  }
  if (String(detail?.cover_path || '').trim()) {
    selectedThumbnailCoverIndex.value = SITE_COVER_INDEX
    return
  }
  selectedThumbnailCoverIndex.value = thumbnails.length > 0 ? 0 : NO_COVER_INDEX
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
  setAssetRefreshTimer(async () => {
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
    message: '正在更新预览视频…',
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
    message: '正在更新详情信息…',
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

// 正在自动截预览图的视频
const autoThumbnailsFor = ref('')

/** 打开详情页时没有预览图就截，导入时不截 */
async function autoGenerateThumbnails() {
  const id = videoId.value
  if (
    !isLocalVideo.value || autoThumbnailsFor.value === id ||
    preferredThumbnailImages.value.length > 0 || !localThumbnailCapability.value.can_generate
  ) return
  autoThumbnailsFor.value = id
  try {
    const { data } = await videoApi.generateLocalThumbnails(id, { auto: true })
    if (!data || videoId.value !== id || !video.value) return
    // 只更新图片，不动可能正在编辑的其它内容
    for (const key of [
      'thumbnail_images', 'thumbnail_images_local', 'cover_path_local',
      'local_cover_thumbnail_index', 'local_cover_asset_version', 'local_thumbnail_capability'
    ]) video.value[key] = data[key]
    syncThumbnailSelectionState(video.value)
  } catch (error) {
    console.warn('自动截取预览图失败:', error)
  } finally {
    if (autoThumbnailsFor.value === id) autoThumbnailsFor.value = ''
  }
}

async function generateLocalThumbnails() {
  if (!videoId.value || generatingLocalThumbnails.value) {
    return
  }
  if (!localThumbnailCapability.value.can_generate) {
    showFailToast(localThumbnailCapability.value.reason || '当前环境暂不可获取预览图')
    return
  }

  generatingLocalThumbnails.value = true
  showLoadingToast({
    message: '正在获取预览图，JavDB 没有时从视频截图…',
    forbidClick: true,
    duration: 0
  })

  try {
    const response = await videoStore.generateLocalThumbnails(videoId.value)
    closeToast()

    if (response?.code !== 200 || !response?.data) {
      showFailToast(response?.msg || '获取预览图失败')
      return
    }

    video.value = response.data
    syncPrimarySourceSelection(response.data)
    syncPreviewAssetSelection(response.data)
    syncThumbnailSelectionState(response.data)
    showThumbnailPicker.value = true
    showSuccessToast(response?.msg || '预览图已更新')
  } catch (error) {
    closeToast()
    console.error('生成本地缩略图失败:', error)
    showFailToast(error?.message || '获取预览图失败')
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
    message: '正在更新封面…',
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

// ---------- 普通视频：同一个文件夹里的视频连成播放列表

const folderPlaylist = ref([])
const folderEpisodes = computed(() => folderPlaylist.value.map((item, index) => ({
  index: index + 1, id: item.id, label: String(index + 1), name: item.title || item.id
})))
const folderIndex = computed(() => folderPlaylist.value.findIndex((item) => item.id === videoId.value))
const folderName = computed(() => String(video.value?.library_folder || '').split('/').pop() || '同一文件夹')
const {
  segments: folderSegments,
  activeSegment: folderSegment,
  pagedItems: pagedFolderEpisodes
} = useSegmentedList(folderEpisodes, { pageSize: computed(() => useConfigStore().episodePageSize), activeIndex: () => folderIndex.value })
// 有多个分P的，选集里放分P；上一个 / 下一个走完分P再换视频
const inFolderPlaylist = computed(() => folderEpisodes.value.length > 1 && folderIndex.value >= 0 && detailEpisodeList.value.length < 2)
const playingFileName = computed(() => {
  const list = detailEpisodeList.value
  return (list.find((ep) => ep.index === currentEpisodeIndex.value) || list[0])?.name || ''
})
let switchingTo = ''

function adjacentInFolder(step) {
  return folderIndex.value < 0 ? null : folderEpisodes.value[folderIndex.value + step] || null
}

function hasAdjacent(step) {
  return Boolean(adjacentEpisode(step) || adjacentInFolder(step))
}

function playAdjacent(step) {
  if (adjacentEpisode(step)) return playAdjacentEpisode(step)
  const item = adjacentInFolder(step)
  if (item) return playFolderItem(item)
}

function selectPlayerEpisode(episode) {
  return episode.id ? playFolderItem(episode) : playEpisode(episode)
}

// iOS App 的原生详情页又点了一次播放（这一页就是给它放视频用的）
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
watch([videoId, currentEpisodeIndex, showPlayer], () => {
  if (showPlayer.value) keepPlayingInAddress(route, currentEpisodeIndex.value)
}, { flush: 'post' })

async function playFolderItem(item) {
  if (item.id === videoId.value) {
    if (!showPlayer.value) handleCoverPlayClick()
    return
  }
  videoPlayer.value?.pause()
  const query = { ...route.query }
  delete query.autoplay
  switchingTo = item.id
  await router.replace({ name: route.name, params: { ...route.params, id: item.id }, query })
}

watch(videoId, async (id, previous) => {
  // 离开这一页时 id 也会变
  if (!id || id === previous || route.name !== detailRouteName) return
  const autoplay = switchingTo === id
  switchingTo = ''
  editingParts.value = false
  if (!autoplay) {
    showPlayer.value = false
    playSources.value = []
    currentSource.value = ''
  }
  await loadVideo({ keepPlayer: autoplay && showPlayer.value })
  if (!autoplay || videoId.value !== id) return
  if (canPlayPrimary.value) {
    await loadPlayUrls({ silentLoading: true, playbackSource: activePrimarySourceKey.value, episodeIndex: Number(video.value?.current_unit) || 1 }).catch(() => {})
  } else {
    showPlayer.value = false
    showToast('这部视频还没有可播放的正片')
  }
})

async function loadFolderPlaylist(detail) {
  if (!isGeneralVideo(detail)) {
    folderPlaylist.value = []
    return
  }
  // 换到同一列表里的另一个，不用重新取
  if (folderPlaylist.value.some((item) => item.id === detail.id)) return
  folderPlaylist.value = []
  try {
    const list = (await videoApi.getFolderPlaylist(detail.id))?.data || []
    if (videoId.value === detail.id) folderPlaylist.value = list
  } catch (error) {
    console.warn('读取文件夹播放列表失败:', error)
  }
}

async function loadVideo({ keepPlayer = false } = {}) {
  clearAssetRefreshTimer()
  assetRefreshAttempts.value = 0
  // 加标签、改资料之后的重新加载不收起页面，否则正在播放的视频会被关掉
  loading.value = !keepPlayer && String(video.value?.id ?? '') !== String(videoId.value)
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
      const id = videoId.value
      const data = await videoStore.fetchDetail(id)
      // 连着切了好几个，只认最后一个
      if (id !== videoId.value) return
      video.value = data
      loadFolderPlaylist(data)
      recordReadingHistory(data)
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
      autoGenerateThumbnails()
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
      const episodeIndex = Number(route.query.ep) || 0
      loadPlayUrls(episodeIndex > 0 ? { episodeIndex } : {})
    } else {
      showToast('这部视频还没有可播放的正片')
    }
  }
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
      showSuccessToast('已保存')
    } else {
      showFailToast(response.msg || '保存失败')
    }
  } catch (error) {
    console.error('保存视频信息失败:', error)
    showFailToast('保存失败')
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

// 桌面版：封面主色做页面氛围色；「更多」弹下拉菜单
const coverTint = useCoverTint(() => (desktopUi.value ? preferredCoverUrl.value : ''))

function openMoreMenu(event) {
  showActionMenu(event.currentTarget, actions.value, handleAction)
}

async function handleAction(action) {
  showActions.value = false
  
  if (action.value === 'select_local_thumbnail_cover') {
    openThumbnailPicker()
  } else if (action.value === 'cover_crop') {
    showCoverCrop.value = true
  } else if (action.value === 'replace_source') {
    showReplaceSource.value = true
  } else if (action.value === 'kind') {
    await switchKind()
  } else if (action.value === 'trash') {
    await handleMoveToTrash()
  } else if (action.value === 'delete') {
    await handleDeletePermanently()
  }
}

const showReplaceSource = ref(false)

async function onSourceReplaced() {
  // 正在放的是旧文件
  showPlayer.value = false
  editingParts.value = false
  await loadVideo()
  videoStore.patchCachedVideo(videoId.value, {
    cover_url: video.value?.cover_url,
    cover_thumbnail_url: video.value?.cover_thumbnail_url,
    cover_path_local: video.value?.cover_path_local,
    local_cover_asset_version: video.value?.local_cover_asset_version,
    media_duration: video.value?.media_duration,
    media_width: video.value?.media_width,
    media_height: video.value?.media_height,
    media_size: video.value?.media_size
  })
}

async function switchKind() {
  const kind = isGeneral.value ? 'movie' : 'general'
  try {
    await showConfirmDialog({
      title: kind === 'general' ? '改为普通视频' : '改为影片',
      message: kind === 'general'
        ? '以后不再按番号联网，按文件夹浏览。标题、封面和标签不变。'
        : '能识别出番号的话会按番号补全信息。'
    })
  } catch {
    return
  }
  try {
    const response = await videoApi.setKind([videoId.value], kind)
    await loadVideo()
    videoStore.patchCachedVideo(videoId.value, { video_kind: video.value?.video_kind, code: video.value?.code })
    showSuccessToast(response?.msg || '已修改')
  } catch (error) {
    showFailToast(error?.message || '修改失败')
  }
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

