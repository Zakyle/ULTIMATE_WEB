<template>
  <div class="comic-reader" :class="readerClass" :style="readerStyle" ref="readerRoot">
    <ReaderDesktopChrome v-if="desktopUi" :reader="reader" :meta="meta" />
    <UiNavBar 
      v-else
      class="reader-nav"
      v-show="showMenu"
      title="" 
      left-text="返回" 
      left-arrow 
      @click-left="$router.back()"
      :style="{ background: 'transparent' }"
    >
      <template #right>
        <span
          v-if="canBookmark"
          class="bookmark-switch glass-button"
          :class="{ 'is-on': isBookmarked }"
          role="button"
          :aria-label="isBookmarked ? '去掉这一页的书签' : '给这一页加书签'"
          :aria-pressed="isBookmarked"
          @click="toggleBookmark()"
        ><UiIcon :name="isBookmarked ? 'bookmark' : 'bookmark-o'" size="18" /></span>
        <span class="mode-switch glass-button" role="button" :title="isSinglePageBrowsing ? '当前单页浏览，点击切换为多页' : '当前多页浏览，点击切换为单页'" @click="toggleSinglePageBrowsing">
          {{ isSinglePageBrowsing ? '单页' : '多页' }}
        </span>
      </template>
    </UiNavBar>
    
    <div v-if="loading" class="loading">
      <UiLoading type="spinner" color="#fff" />
      <div v-if="statusText" class="download-progress">
        {{ statusText }}
      </div>
    </div>
    
    <div v-else-if="error" class="error">
      <UiEmpty description="加载失败" />
      <UiButton type="primary" @click="loadImages">重试</UiButton>
    </div>
    
    <div v-else class="reader-content" ref="readerContent" @click.self="toggleMenuVisibility">
      <div v-if="statusText" class="download-progress download-progress-inline">
        {{ statusText }}
      </div>
      <!-- 左右翻页模式 -->
      <div 
        v-if="pageMode === 'left_right'" 
        class="left-right-mode" 
        :class="{ 'single-page-mode': isSinglePageBrowsing }"
        ref="leftRightContainer"
        :style="getContainerStyle"
        @scroll="handleScroll"
        @wheel="handleWheel"
        @touchstart="handleReaderTouchStart"
        @touchmove="handleReaderTouchMove"
        @touchend="handleReaderTouchEnd"
        @touchcancel="handleReaderTouchEnd"
        @click="handleImageClick"
      >
        <div class="page-track page-track-horizontal" :style="getContentStyle">
          <div 
            v-for="(slot, index) in displayedSlots" 
            :key="`lr-${slot.join('-')}-${index}`"
            class="page"
            :class="{ 'is-spread': isDoublePage, 'is-pair': slot.length > 1 }"
            :data-display-index="index"
          >
            <img 
              v-for="pageNum in slot"
              :key="pageNum"
              :data-page="pageNum"
              :src="getImageSrc(pageNum) || undefined" 
              class="comic-image"
              :class="{ 'is-placeholder': isPagePlaceholder(pageNum) }"
              :style="getPagePlaceholderStyle(pageNum)"
              decoding="async"
              :loading="getImageLoading(pageNum)"
              draggable="false"
              @load="handlePageImageLoad(pageNum, $event)"
              @mousedown="startDrag($event, index)"
            />
          </div>
        </div>
      </div>
      
      <!-- 上下翻页模式 -->
      <div 
        v-else 
        class="up-down-mode" 
        :class="{ 'single-page-mode': isSinglePageBrowsing }"
        ref="upDownContainer" 
        :style="getContainerStyle"
        @scroll="handleScroll"
        @wheel="handleWheel"
        @touchstart="handleReaderTouchStart"
        @touchmove="handleReaderTouchMove"
        @touchend="handleReaderTouchEnd"
        @touchcancel="handleReaderTouchEnd"
        @click="handleImageClick"
      >
        <div class="page-track page-track-vertical" :style="getContentStyle">
          <div 
            v-for="(pageNum, index) in displayedPageNumbers" 
            :key="`ud-${pageNum}-${index}`" 
            class="up-down-page"
            :data-display-index="index"
          >
            <img 
              :src="getImageSrc(pageNum) || undefined" 
              class="comic-image"
              :class="{ 'is-placeholder': isPagePlaceholder(pageNum) }"
              :style="getPagePlaceholderStyle(pageNum)"
              decoding="async"
              :loading="getImageLoading(pageNum)"
              draggable="false"
              @load="handlePageImageLoad(pageNum, $event)"
              @mousedown="startDrag($event, index)"
            />
          </div>
        </div>
      </div>
      
      <!-- 缩放覆盖层 -->
      <div 
        v-if="supportsTouch && isZoomMode" 
        class="zoom-overlay"
        @wheel="handleZoomWheel"
        @mousedown="startZoomDrag"
        @touchstart="startZoomTouch"
        @touchmove="handleZoomTouchMove"
        @touchend="endZoomTouch"
      >
        <img 
          :src="currentZoomImage" 
          class="zoom-image"
          :style="{ 
            transform: `translate(${panX}px, ${panY}px) scale(${zoomLevel})`,
            cursor: zoomLevel > 1 ? 'grab' : 'default'
          }"
          draggable="false"
        />
        <div class="zoom-close" @click="exitZoomMode">
          <UiIcon name="cross" size="24" />
        </div>
        <div class="zoom-info">
          {{ Math.round(zoomLevel * 100) }}%
        </div>
      </div>
      
      <!-- 电脑端缩放提示 -->
      <div v-if="!isMobile && zoomLevel > 1" class="desktop-zoom-info">
        {{ Math.round(zoomLevel * 100) }}% | Ctrl+滚轮缩放 | 双击重置
      </div>
    </div>
    
    <!-- 底部控制栏 -->
    <div v-if="showMenu && !desktopUi" class="control-bar">
      <div class="progress-section">
        <span class="page-indicator">{{ Math.round(currentPage) }} / {{ totalPage }}</span>
        <div class="progress-slider-container">
          <input 
            type="range" 
            min="1" 
            :max="totalPage" 
            v-model="sliderPage"
            @input="handleSliderChange"
            class="progress-slider"
          />
        </div>
        <div class="progress-bar">
          <div class="progress-fill" :style="{ width: (currentPage / totalPage) * 100 + '%' }"></div>
        </div>
      </div>
      <div class="actions">
        <UiButton size="small" @click="togglePageMode" class="mode-btn">
          {{ pageMode === 'left_right' ? '左右' : '上下' }}
        </UiButton>
        <UiButton size="small" @click="prevPage">上一页</UiButton>
        <UiButton size="small" @click="nextPage">下一页</UiButton>
        <UiButton v-if="canFullscreen" size="small" @click="toggleFullscreen">全屏</UiButton>
        <UiButton size="small" @click="openPanel('thumbs')">缩略图</UiButton>
        <UiButton size="small" @click="toggleAuto">{{ autoPlaying ? '停止自动' : '自动' }}</UiButton>
        <UiButton size="small" @click="openPanel('settings')">设置</UiButton>
      </div>
    </div>

    <ReaderExtras
      v-model:panel="panel"
      :menu-visible="showMenu"
      :auto-playing="autoPlaying"
      :page="Math.round(currentPage)"
      :total="totalPage"
      :animated-loading="isAnimatedLoading(currentPage)"
      :images="images"
      :can-bookmark="canBookmark"
      :bookmarks="bookmarks"
      :bookmarked="isBookmarked"
      @bookmark="toggleBookmark"
      @jump="(page) => jumpToPage(page, false, { reason: 'thumbs' })"
    />
    <ReadDonePrompt :show="donePrompt && !panel" :busy="doneBusy" :raised="showMenu" @confirm="confirmDone" @later="dismissDone" />
  </div>
</template>

<script setup>
import { UiButton, UiEmpty, UiIcon, UiLoading, UiNavBar } from '@/components/ui'
import { supportsFullscreen } from '@/runtime/browser'
import ReaderExtras from '@/components/reader/ReaderExtras.vue'
import ReadDonePrompt from '@/components/reader/ReadDonePrompt.vue'
import ReaderDesktopChrome from '@/components/reader/ReaderDesktopChrome.vue'
import { desktopUi } from '@/desktop/desktopUi'

// 两个阅读器共用的界面。reader 是 useReaderPage() 的返回值（一组 ref 和方法，不会整体替换）
const props = defineProps({
  reader: { type: Object, required: true },
  // 加载时 / 阅读时显示的状态文字，比如预览库正在下载到缓存
  statusText: { type: String, default: '' },
  // 桌面版工具栏用：{ title, chapters }
  meta: { type: Object, default: () => ({}) }
})

const canFullscreen = supportsFullscreen()

const {
  images,
  currentPage,
  totalPage,
  loading,
  error,
  showMenu,
  pageMode,
  readerStyle,
  readerClass,
  panel,
  openPanel,
  autoPlaying,
  toggleAuto,
  readerRoot,
  leftRightContainer,
  upDownContainer,
  readerContent,
  sliderPage,
  zoomLevel,
  panX,
  panY,
  isZoomMode,
  isMobile,
  supportsTouch,
  isSinglePageBrowsing,
  currentZoomImage,
  displayedPageNumbers,
  displayedSlots,
  isDoublePage,
  getContainerStyle,
  getContentStyle,
  getPagePlaceholderStyle,
  isPagePlaceholder,
  getImageLoading,
  handlePageImageLoad,
  jumpToPage,
  prevPage,
  nextPage,
  handleSliderChange,
  handleScroll,
  handleImageClick,
  toggleMenuVisibility,
  togglePageMode,
  toggleSinglePageBrowsing,
  exitZoomMode,
  handleWheel,
  handleReaderTouchStart,
  handleReaderTouchMove,
  handleReaderTouchEnd,
  startDrag,
  startZoomDrag,
  toggleFullscreen,
  startZoomTouch,
  handleZoomTouchMove,
  endZoomTouch,
  handleZoomWheel,
  getImageSrc,
  isAnimatedLoading,
  canBookmark,
  bookmarks,
  isBookmarked,
  toggleBookmark,
  donePrompt,
  doneBusy,
  confirmDone,
  dismissDone,
  loadImages
} = props.reader
</script>

<style scoped src="@/styles/comic-reader.css"></style>
