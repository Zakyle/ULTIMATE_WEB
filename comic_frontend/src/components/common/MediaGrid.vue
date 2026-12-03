<template>
  <div ref="gridRef" class="media-grid" :class="gridClassList" :style="virtualGridStyle">
    <div
      v-for="(item, index) in renderItems"
      :key="item.id"
      class="media-card"
      :class="{
        'list-mode-card': isListMode,
        'video-item': isVideoItem(item),
        'is-selected': selectable && isSelected(item),
        'is-selectable': selectable
      }"
      :style="{ '--card-delay': `${Math.min(index, 12) * 28}ms` }"
      @click="$emit('click', item)"
    >
      <template v-if="!isListMode">
        <div class="media-cover" :class="{ 'is-loaded': isCoverLoaded(item) }" :style="getCoverStyle(item)">
          <van-image
            :src="getCoverUrl(item)"
            :fit="resolveCoverFit(item)"
            class="cover-image"
            :show-loading="false"
            :lazy-load="shouldLazyLoadCover(renderStartIndex + index)"
            @load="markCoverLoaded(item)"
            @error="markCoverLoaded(item)"
          />
          <div class="cover-scrim" aria-hidden="true" />

          <div v-if="shouldRenderPlatformBadge(item)" class="media-platform">{{ getPlatformBadgeLabel(item) }}</div>
          <div v-if="item.score" class="media-score score-badge">{{ formatScore(item.score) }}</div>
          <div v-if="item.code" class="media-code">{{ item.code }}</div>

          <button
            v-if="!isVideoItem(item) && !selectable"
            type="button"
            class="read-now-btn"
            :aria-label="hasProgress(item) ? '继续阅读' : '开始阅读'"
            @click.stop="$emit('direct-read', item)"
          >
            <AppIcon name="play" :size="12" />
            <span>{{ hasProgress(item) ? '继续' : '阅读' }}</span>
          </button>

          <button
            v-if="isVideoItem(item) && !selectable"
            type="button"
            class="play-btn"
            aria-label="播放"
            @click.stop="$emit('play', item)"
          >
            <AppIcon name="play" :size="20" />
          </button>

          <button
            v-if="showFavorite && !selectable"
            type="button"
            class="favorite-btn"
            :class="{ active: isFavorited(item) }"
            :aria-label="isFavorited(item) ? '取消收藏' : '收藏'"
            @click.stop="$emit('toggle-favorite', item)"
          >
            <van-icon :name="isFavorited(item) ? 'star' : 'star-o'" />
          </button>

          <div v-if="showProgress && progressPercent(item) > 0" class="media-progress" aria-hidden="true">
            <div class="media-progress__bar" :style="{ width: `${progressPercent(item)}%` }" />
          </div>

          <div v-if="selectable" class="select-overlay" @click.stop="$emit('select', item)">
            <span class="select-check">
              <AppIcon name="check" :size="14" :stroke-width="3" />
            </span>
          </div>
        </div>

        <div class="media-info">
          <div class="media-title" :title="item.title">{{ item.title }}</div>
          <div class="media-subline">
            <span v-if="displaySubtitle(item)" class="media-subtitle">{{ displaySubtitle(item) }}</span>
            <span v-if="displayMetaText(item)" class="media-meta">{{ displayMetaText(item) }}</span>
          </div>
        </div>
      </template>

      <template v-else>
        <div class="list-content">
          <div class="list-thumb" :style="getCoverStyle(item)">
            <van-image :src="getCoverUrl(item)" fit="cover" :show-loading="false" :lazy-load="true" />
          </div>
          <div class="list-main">
            <div class="media-title">{{ item.title }}</div>
            <div class="media-subline">
              <span v-if="displaySubtitle(item)" class="media-subtitle">{{ displaySubtitle(item) }}</span>
              <span v-if="displayMetaText(item)" class="media-meta">{{ displayMetaText(item) }}</span>
            </div>
          </div>

          <div class="list-side">
            <span v-if="item.score" class="score-badge">{{ formatScore(item.score) }}</span>
            <button
              v-if="showFavorite && !selectable"
              type="button"
              class="list-favorite"
              :class="{ active: isFavorited(item) }"
              @click.stop="$emit('toggle-favorite', item)"
            >
              <van-icon :name="isFavorited(item) ? 'star' : 'star-o'" />
            </button>
            <button
              v-if="selectable"
              type="button"
              class="list-select"
              :class="{ selected: isSelected(item) }"
              @click.stop="$emit('select', item)"
            >
              <AppIcon name="check" :size="13" :stroke-width="3" />
            </button>
          </div>
        </div>
      </template>
    </div>
  </div>
</template>

<script setup>
import { computed, nextTick, onBeforeUnmount, onMounted, reactive, ref, watch } from 'vue'
import { useDevice } from '@/composables/useDevice'
import { useModeStore } from '@/stores'
import AppIcon from '@/components/common/AppIcon.vue'
import {
  buildDisplayCoverStyle,
  getCoverUrl as resolveCoverUrl,
  resolveDisplayCoverFit,
  resolvePlatformBadgeLabel,
  shouldShowPlatformBadge,
} from '@/utils'

const props = defineProps({
  items: {
    type: Array,
    required: true
  },
  showFavorite: {
    type: Boolean,
    default: false
  },
  isFavorited: {
    type: Function,
    default: () => false
  },
  selectable: {
    type: Boolean,
    default: false
  },
  selectedIds: {
    type: Array,
    default: () => []
  },
  showProgress: {
    type: Boolean,
    default: false
  },
  viewMode: {
    type: String,
    default: ''
  },
  contentType: {
    type: String,
    default: '',
    validator: (value) => ['', 'comic', 'video'].includes(String(value || '').trim().toLowerCase())
  },
  virtual: {
    type: Boolean,
    default: false
  },
  virtualThreshold: {
    type: Number,
    default: 80
  }
})

const emit = defineEmits(['click', 'toggle-favorite', 'select', 'play', 'direct-read'])
const { isMobile, isDesktop } = useDevice()

// 已加载完成的封面（用于淡入 + 去掉流光占位）
const loadedCoverKeys = reactive(new Set())
const gridRef = ref(null)
const viewportTop = ref(0)
const viewportHeight = ref(0)
const gridTop = ref(0)
const gridWidth = ref(0)
let resizeObserver = null
let ticking = false

function coverKey(item) {
  return `${item?.id}|${getCoverUrl(item)}`
}

function isCoverLoaded(item) {
  return loadedCoverKeys.has(coverKey(item))
}

function markCoverLoaded(item) {
  if (loadedCoverKeys.size > 2000) loadedCoverKeys.clear()
  loadedCoverKeys.add(coverKey(item))
}

function hasProgress(item) {
  return Number(item?.current_page) > 1
}

function progressPercent(item) {
  const current = Number(item?.current_page) || 0
  const total = Number(item?.total_page) || 0
  if (current <= 1 || total <= 0) return 0
  return Math.max(2, Math.min(100, Math.round((current / total) * 100)))
}

const modeStore = useModeStore()

const resolvedViewMode = computed(() => {
  return props.viewMode || modeStore.mediaViewMode || 'large'
})

const isListMode = computed(() => resolvedViewMode.value === 'list')

const priorityCoverCount = computed(() => {
  if (isListMode.value) return 0
  if (isMobile.value) {
    if (resolvedViewMode.value === 'small') return 12
    if (resolvedViewMode.value === 'medium') return 9
    return 6
  }
  if (resolvedViewMode.value === 'small') return 18
  if (resolvedViewMode.value === 'medium') return 14
  return 10
})

const gridClassList = computed(() => ({
  'grid-mobile': isMobile.value,
  'grid-desktop': isDesktop.value,
  'mode-large': resolvedViewMode.value === 'large',
  'mode-medium': resolvedViewMode.value === 'medium',
  'mode-small': resolvedViewMode.value === 'small',
  'mode-list': resolvedViewMode.value === 'list'
}))

const virtualEnabled = computed(() => {
  return props.virtual && props.items.length > Number(props.virtualThreshold || 0)
})

const columnCount = computed(() => {
  if (isListMode.value) return 1
  if (isMobile.value) {
    if (resolvedViewMode.value === 'large') return 2
    return 3
  }

  const width = Math.max(1, gridWidth.value)
  const config = getDesktopGridConfig()
  const usableWidth = Math.max(1, width - config.padding * 2)
  return Math.max(1, Math.floor((usableWidth + config.gap) / (config.minWidth + config.gap)))
})

const estimatedRowHeight = computed(() => {
  if (isListMode.value) {
    return 68
  }

  const columns = columnCount.value
  const config = isMobile.value ? getMobileGridConfig() : getDesktopGridConfig()
  const usableWidth = Math.max(1, gridWidth.value - config.padding * 2 - config.gap * Math.max(0, columns - 1))
  const cardWidth = Math.max(80, usableWidth / columns)
  const coverHeight = cardWidth * 1.5
  const infoHeight = getInfoHeight()
  return Math.ceil(coverHeight + infoHeight + (config.rowGap ?? config.gap))
})

const virtualWindow = computed(() => {
  if (!virtualEnabled.value) {
    return { start: 0, end: props.items.length, top: 0, bottom: 0 }
  }

  const rowHeight = estimatedRowHeight.value
  const columns = columnCount.value
  const totalRows = Math.ceil(props.items.length / columns)
  const overscanRows = isMobile.value ? 4 : 3
  const relativeTop = Math.max(0, viewportTop.value - gridTop.value)
  const relativeBottom = Math.max(relativeTop, viewportTop.value + viewportHeight.value - gridTop.value)
  const startRow = Math.max(0, Math.floor(relativeTop / rowHeight) - overscanRows)
  const endRow = Math.min(totalRows, Math.ceil(relativeBottom / rowHeight) + overscanRows)
  return {
    start: startRow * columns,
    end: Math.min(props.items.length, endRow * columns),
    top: startRow * rowHeight,
    bottom: Math.max(0, (totalRows - endRow) * rowHeight)
  }
})

const renderItems = computed(() => {
  const windowState = virtualWindow.value
  return props.items.slice(windowState.start, windowState.end)
})

const renderStartIndex = computed(() => virtualWindow.value.start)

const virtualGridStyle = computed(() => {
  if (!virtualEnabled.value) {
    return {}
  }
  return {
    paddingTop: `${virtualWindow.value.top}px`,
    paddingBottom: `${virtualWindow.value.bottom}px`
  }
})

function getCoverUrl(item) {
  if (item?.cover_thumbnail_url) {
    return resolveCoverUrl({
      ...item,
      cover_url: item.cover_thumbnail_url
    })
  }
  return resolveCoverUrl(item)
}

function shouldLazyLoadCover(index) {
  return Number(index) >= priorityCoverCount.value
}

// 选择模式下每张卡片渲染时都会调用 isSelected，用 Set 避免 O(n²) 的 includes 扫描
const selectedIdSet = computed(() => new Set(props.selectedIds || []))

function isSelected(item) {
  return selectedIdSet.value.has(item.id)
}

function isVideoItem(item) {
  const explicitType = String(props.contentType || '').trim().toLowerCase()
  if (explicitType) {
    return explicitType === 'video'
  }
  return String(item?.content_type || '').trim().toLowerCase() === 'video'
}

function resolveCoverFit(item) {
  return resolveDisplayCoverFit(item) || 'cover'
}

function getCoverStyle(item) {
  return buildDisplayCoverStyle(item)
}

function shouldRenderPlatformBadge(item) {
  return shouldShowPlatformBadge(item)
}

function getPlatformBadgeLabel(item) {
  return resolvePlatformBadgeLabel(item)
}

function formatScore(score) {
  const value = Number(score)
  if (!Number.isFinite(value)) {
    return score
  }
  return value % 1 === 0 ? value.toFixed(0) : value.toFixed(1)
}

function displaySubtitle(item) {
  if (isVideoItem(item)) {
    const actorText = Array.isArray(item.actors) && item.actors.length > 0
      ? item.actors.slice(0, 2).join(', ')
      : String(item.actor || item.creator || '').trim()
    const code = String(item.code || '').trim()
    if (actorText && code) return `${actorText} · ${code}`
    return actorText || code
  }
  if (item.actors && item.actors.length > 0) {
    return item.actors.slice(0, 2).join(', ')
  }
  return item.author || item.creator || item.actor || ''
}

// 与样式中 .media-info 的固定高度保持一致，虚拟滚动据此估算行高
function getInfoHeight() {
  if (isMobile.value) {
    return resolvedViewMode.value === 'large' ? 62 : 52
  }
  return resolvedViewMode.value === 'small' ? 56 : 68
}

function displayMetaText(item) {
  if (showProgressText(item)) {
    return `${item.current_page}/${item.total_page}`
  }
  return displayMeta(item)
}

function showProgressText(item) {
  return props.showProgress && hasProgress(item) && Number(item?.total_page) > 0
}

function displayMeta(item) {
  if (isVideoItem(item)) {
    return ''
  }
  if (item.date) return item.date
  if (item.total_page) return `${item.total_page}P`
  return ''
}

function getDesktopGridConfig() {
  if (resolvedViewMode.value === 'small') {
    return { minWidth: 128, gap: 12, rowGap: 18, padding: 12 }
  }
  if (resolvedViewMode.value === 'medium') {
    return { minWidth: 156, gap: 16, rowGap: 24, padding: 16 }
  }
  return { minWidth: 196, gap: 20, rowGap: 28, padding: 16 }
}

function getMobileGridConfig() {
  if (resolvedViewMode.value === 'large') {
    return { minWidth: 0, gap: 10, rowGap: 18, padding: 12 }
  }
  return { minWidth: 0, gap: 8, rowGap: 14, padding: 12 }
}

function updateViewportState() {
  const element = gridRef.value
  if (!element) {
    return
  }
  const rect = element.getBoundingClientRect()
  gridTop.value = rect.top + window.scrollY
  gridWidth.value = rect.width
  viewportTop.value = window.scrollY
  viewportHeight.value = window.innerHeight || document.documentElement.clientHeight || 0
}

function requestViewportUpdate() {
  if (ticking) {
    return
  }
  ticking = true
  window.requestAnimationFrame(() => {
    ticking = false
    updateViewportState()
  })
}

onMounted(() => {
  nextTick(updateViewportState)
  window.addEventListener('scroll', requestViewportUpdate, { passive: true })
  window.addEventListener('resize', requestViewportUpdate, { passive: true })
  if (window.ResizeObserver && gridRef.value) {
    resizeObserver = new ResizeObserver(requestViewportUpdate)
    resizeObserver.observe(gridRef.value)
  }
})

onBeforeUnmount(() => {
  window.removeEventListener('scroll', requestViewportUpdate)
  window.removeEventListener('resize', requestViewportUpdate)
  if (resizeObserver) {
    resizeObserver.disconnect()
    resizeObserver = null
  }
})

watch(
  () => [props.items.length, resolvedViewMode.value, isMobile.value],
  () => nextTick(updateViewportState)
)
</script>

<style scoped>
.media-grid {
  display: grid;
  gap: 22px 16px;
  padding: 12px;
}

.grid-mobile.mode-large {
  grid-template-columns: repeat(2, 1fr);
}

.grid-mobile.mode-medium {
  grid-template-columns: repeat(3, 1fr);
}

.grid-mobile.mode-small {
  grid-template-columns: repeat(3, 1fr);
}

.grid-mobile.mode-list,
.grid-desktop.mode-list {
  grid-template-columns: 1fr;
  gap: 2px;
}

.grid-desktop.mode-large {
  grid-template-columns: repeat(auto-fill, minmax(196px, 1fr));
  gap: 28px 20px;
  padding: 16px;
}

.grid-desktop.mode-medium {
  grid-template-columns: repeat(auto-fill, minmax(156px, 1fr));
  gap: 24px 16px;
  padding: 16px;
}

.grid-desktop.mode-small {
  grid-template-columns: repeat(auto-fill, minmax(128px, 1fr));
  gap: 18px 12px;
  padding: 12px;
}

.grid-desktop.mode-list {
  max-width: 1100px;
  margin: 0 auto;
  padding: 12px;
}

/* ============================== 卡片 ============================== */
.media-card {
  position: relative;
  min-width: 0;
  cursor: pointer;
  animation-delay: var(--card-delay, 0ms);
  -webkit-touch-callout: none;
}

.media-cover {
  position: relative;
  overflow: hidden;
  aspect-ratio: var(--media-cover-aspect-ratio, 2 / 3);
  border-radius: 12px;
  background: var(--surface-sunken);
  box-shadow: var(--shadow-sm);
  isolation: isolate;
  transform: translateZ(0);
  transition:
    transform 420ms var(--ease-out),
    box-shadow 420ms var(--ease-out);
}

/* 封面加载前的流光占位 */
.media-cover::before {
  content: "";
  position: absolute;
  inset: 0;
  z-index: 0;
  background: linear-gradient(100deg, transparent 20%, rgba(255, 255, 255, 0.35) 50%, transparent 80%);
  transform: translateX(-100%);
  animation: coverShimmer 1.5s var(--ease-standard) infinite;
}

html[data-theme='dark'] .media-cover::before {
  background: linear-gradient(100deg, transparent 20%, rgba(255, 255, 255, 0.05) 50%, transparent 80%);
}

.media-cover.is-loaded::before {
  display: none;
}

/* 封面内描边，让浅色封面在浅色背景上也有清晰边界 */
.media-cover::after {
  content: "";
  position: absolute;
  inset: 0;
  z-index: 3;
  border-radius: inherit;
  box-shadow: inset 0 0 0 1px rgba(0, 0, 0, 0.06);
  pointer-events: none;
}

html[data-theme='dark'] .media-cover::after {
  box-shadow: inset 0 0 0 1px rgba(255, 255, 255, 0.06);
}

@keyframes coverShimmer {
  to {
    transform: translateX(100%);
  }
}

.cover-image {
  position: relative;
  z-index: 1;
  width: 100%;
  height: 100%;
  opacity: 0;
  transform: scale(1.02);
  transition:
    opacity 480ms var(--ease-out),
    transform 700ms var(--ease-out);
}

.media-cover.is-loaded .cover-image {
  opacity: 1;
  transform: scale(1);
}

.cover-image :deep(.van-image__error) {
  background: var(--surface-sunken);
}

.cover-scrim {
  position: absolute;
  inset: 45% 0 0;
  z-index: 2;
  background: linear-gradient(180deg, transparent 0%, rgba(0, 0, 0, 0.55) 100%);
  opacity: 0;
  pointer-events: none;
  transition: opacity 320ms var(--ease-standard);
}

/* ---------- 角标 ---------- */
.media-platform,
.media-code {
  position: absolute;
  z-index: 4;
  max-width: calc(100% - 16px);
  overflow: hidden;
  padding: 2px 7px;
  border-radius: 6px;
  background: rgba(10, 10, 14, 0.58);
  color: rgba(255, 255, 255, 0.95);
  font-size: 10.5px;
  font-weight: 600;
  letter-spacing: 0.01em;
  line-height: 16px;
  text-overflow: ellipsis;
  white-space: nowrap;
  backdrop-filter: blur(8px);
  -webkit-backdrop-filter: blur(8px);
}

.media-platform {
  top: 8px;
  left: 8px;
  max-width: calc(100% - 64px);
}

.media-code {
  left: 8px;
  bottom: 8px;
  font-family: var(--font-mono);
  font-size: 10px;
  transition: opacity 240ms var(--ease-standard);
}

.media-score {
  position: absolute;
  top: 8px;
  right: 8px;
  z-index: 4;
}

/* ---------- 进度条 ---------- */
.media-progress {
  position: absolute;
  left: 0;
  right: 0;
  bottom: 0;
  z-index: 4;
  height: 3px;
  background: rgba(0, 0, 0, 0.28);
}

.media-progress__bar {
  height: 100%;
  border-radius: 0 3px 3px 0;
  background: var(--brand-500);
  box-shadow: 0 0 8px rgb(var(--brand-rgb) / 0.6);
}

/* ---------- 悬停操作 ---------- */
.read-now-btn,
.favorite-btn,
.play-btn {
  position: absolute;
  z-index: 5;
  display: inline-flex;
  align-items: center;
  justify-content: center;
  border: 0;
  color: #fff;
  font: inherit;
  cursor: pointer;
  -webkit-tap-highlight-color: transparent;
}

.read-now-btn {
  left: 8px;
  bottom: 10px;
  gap: 5px;
  height: 28px;
  padding: 0 11px 0 9px;
  border-radius: 999px;
  background: rgba(255, 255, 255, 0.94);
  color: #111;
  font-size: 12px;
  font-weight: 650;
  box-shadow: 0 4px 14px rgba(0, 0, 0, 0.25);
  opacity: 0;
  transform: translateY(6px);
  transition:
    opacity 240ms var(--ease-standard),
    transform 320ms var(--ease-out),
    background-color var(--motion-fast) var(--ease-standard);
}

.read-now-btn:hover {
  background: #fff;
}

.read-now-btn:active {
  transform: scale(0.95);
}

.favorite-btn {
  right: 8px;
  bottom: 8px;
  width: 30px;
  height: 30px;
  border-radius: 50%;
  background: rgba(10, 10, 14, 0.5);
  font-size: 15px;
  opacity: 0;
  transform: scale(0.85);
  backdrop-filter: blur(8px);
  -webkit-backdrop-filter: blur(8px);
  transition:
    opacity 240ms var(--ease-standard),
    transform 320ms var(--ease-spring),
    background-color var(--motion-fast) var(--ease-standard);
}

.favorite-btn.active {
  opacity: 1;
  transform: scale(1);
  color: #ffb020;
}

.favorite-btn:hover {
  background: rgba(10, 10, 14, 0.72);
}

.favorite-btn:active {
  transform: scale(0.88);
}

.play-btn {
  top: 50%;
  left: 50%;
  width: 46px;
  height: 46px;
  padding-left: 3px;
  border-radius: 50%;
  background: rgba(10, 10, 14, 0.45);
  box-shadow: 0 8px 24px rgba(0, 0, 0, 0.3);
  transform: translate(-50%, -50%) scale(0.92);
  backdrop-filter: blur(10px);
  -webkit-backdrop-filter: blur(10px);
  transition:
    transform 360ms var(--ease-spring),
    background-color var(--motion-fast) var(--ease-standard);
}

.play-btn:hover {
  background: var(--brand-600);
}

@media (hover: hover) and (pointer: fine) {
  .media-card:hover .media-cover {
    transform: translateY(-4px);
    box-shadow: var(--shadow-lg);
  }

  .media-card:hover .cover-image {
    transform: scale(1.04);
  }

  .media-card:hover .cover-scrim {
    opacity: 1;
  }

  .media-card:hover .read-now-btn {
    opacity: 1;
    transform: translateY(0);
  }

  .media-card:hover .favorite-btn {
    opacity: 1;
    transform: scale(1);
  }

  .media-card:hover .media-code {
    opacity: 0;
  }

  .media-card:hover .play-btn {
    transform: translate(-50%, -50%) scale(1);
  }

  .media-card:hover .media-title {
    color: var(--brand-600);
  }
}

/* 触屏：常驻显示收藏状态，不依赖悬停 */
@media (hover: none), (pointer: coarse) {
  .favorite-btn {
    width: 28px;
    height: 28px;
    font-size: 14px;
    opacity: 1;
    transform: none;
    backdrop-filter: none;
    -webkit-backdrop-filter: none;
    background: rgba(10, 10, 14, 0.42);
  }

  .media-platform,
  .media-code,
  .play-btn {
    backdrop-filter: none;
    -webkit-backdrop-filter: none;
  }

  .media-card:active .media-cover {
    transform: scale(0.97);
    transition-duration: 160ms;
  }
}

/* ---------- 文本 ---------- */
.media-info {
  height: 68px;
  padding: 10px 2px 0;
  overflow: hidden;
}

.mode-small .media-info {
  height: 56px;
  padding-top: 8px;
}

.media-title {
  display: -webkit-box;
  overflow: hidden;
  color: var(--text-strong);
  font-size: 13.5px;
  font-weight: 600;
  line-height: 1.35;
  letter-spacing: -0.005em;
  -webkit-box-orient: vertical;
  -webkit-line-clamp: 2;
  transition: color var(--motion-base) var(--ease-standard);
}

.mode-small .media-title {
  font-size: 12px;
}

.media-subline {
  display: flex;
  align-items: center;
  gap: 6px;
  min-width: 0;
  margin-top: 3px;
  color: var(--text-tertiary);
  font-size: 12px;
  line-height: 17px;
}

.mode-small .media-subline {
  font-size: 10.5px;
  line-height: 15px;
}

.media-subtitle {
  min-width: 0;
  overflow: hidden;
  color: var(--text-secondary);
  text-overflow: ellipsis;
  white-space: nowrap;
}

.media-meta {
  flex-shrink: 0;
  margin-left: auto;
  font-variant-numeric: tabular-nums;
  white-space: nowrap;
}

/* ---------- 多选 ---------- */
.select-overlay {
  position: absolute;
  inset: 0;
  z-index: 6;
  display: flex;
  align-items: flex-start;
  justify-content: flex-end;
  padding: 8px;
  border-radius: inherit;
  background: transparent;
  transition: background-color var(--motion-base) var(--ease-standard), box-shadow var(--motion-base) var(--ease-standard);
}

.select-check {
  display: grid;
  place-items: center;
  width: 24px;
  height: 24px;
  border: 2px solid rgba(255, 255, 255, 0.9);
  border-radius: 50%;
  background: rgba(0, 0, 0, 0.25);
  color: transparent;
  box-shadow: 0 2px 8px rgba(0, 0, 0, 0.25);
  transition:
    background-color var(--motion-fast) var(--ease-standard),
    border-color var(--motion-fast) var(--ease-standard),
    transform 320ms var(--ease-spring),
    color var(--motion-fast) var(--ease-standard);
}

.media-card.is-selected .select-overlay {
  background: rgb(var(--brand-rgb) / 0.18);
  box-shadow: inset 0 0 0 3px var(--brand-600);
}

.media-card.is-selected .select-check {
  border-color: var(--brand-600);
  background: var(--brand-600);
  color: #fff;
  transform: scale(1.08);
}

.media-card.is-selectable .media-cover {
  transform: none;
}

.media-card.is-selected .media-cover {
  transform: scale(0.96);
}

/* ============================== 列表模式 ============================== */
.list-mode-card {
  border-radius: 12px;
  transition: background-color var(--motion-fast) var(--ease-standard);
}

.list-mode-card:hover {
  background: var(--surface-hover);
}

.list-mode-card.is-selected {
  background: var(--brand-soft);
}

.list-content {
  display: flex;
  align-items: center;
  gap: 14px;
  padding: 8px 10px;
}

.list-thumb {
  flex-shrink: 0;
  width: 44px;
  aspect-ratio: var(--media-cover-aspect-ratio, 2 / 3);
  max-height: 66px;
  overflow: hidden;
  border-radius: 7px;
  background: var(--surface-sunken);
  box-shadow: var(--shadow-xs);
}

.list-thumb :deep(.van-image) {
  width: 100%;
  height: 100%;
}

.list-main {
  flex: 1;
  min-width: 0;
}

.list-main .media-title {
  -webkit-line-clamp: 1;
}

.list-side {
  display: flex;
  align-items: center;
  gap: 8px;
}

.list-favorite,
.list-select {
  display: grid;
  place-items: center;
  width: 30px;
  height: 30px;
  padding: 0;
  border: 0;
  border-radius: 50%;
  background: transparent;
  color: var(--text-tertiary);
  font-size: 17px;
  cursor: pointer;
  transition: background-color var(--motion-fast) var(--ease-standard), color var(--motion-fast) var(--ease-standard);
}

.list-favorite:hover {
  background: var(--surface-hover);
}

.list-favorite.active {
  color: #ffb020;
}

.list-select {
  width: 24px;
  height: 24px;
  border: 2px solid var(--border-strong);
  color: transparent;
}

.list-select.selected {
  border-color: var(--brand-600);
  background: var(--brand-600);
  color: #fff;
}

@media (max-width: 767px) {
  .media-grid {
    gap: 18px 10px;
    padding: 10px 12px;
  }

  .grid-mobile.mode-small,
  .grid-mobile.mode-medium {
    gap: 14px 8px;
  }

  .media-cover {
    aspect-ratio: var(--media-cover-aspect-ratio-mobile, var(--media-cover-aspect-ratio, 2 / 3));
    border-radius: 10px;
  }

  .media-info {
    height: 62px;
    padding-top: 8px;
  }

  .mode-small .media-info,
  .mode-medium .media-info {
    height: 52px;
    padding-top: 6px;
  }

  .media-title {
    font-size: 13px;
  }

  .mode-small .media-title,
  .mode-medium .media-title {
    font-size: 11.5px;
  }

  .mode-small .media-subline,
  .mode-medium .media-subline {
    font-size: 10px;
    line-height: 14px;
  }

  .mode-small .media-score,
  .mode-medium .media-score {
    top: 5px;
    right: 5px;
    min-width: 22px;
    height: 17px;
    padding: 0 5px;
    font-size: 10px;
  }

  .mode-small .media-platform,
  .mode-medium .media-platform,
  .mode-small .media-code,
  .mode-medium .media-code {
    padding: 1px 5px;
    font-size: 9px;
    line-height: 14px;
  }

  .mode-small .favorite-btn,
  .mode-medium .favorite-btn {
    width: 24px;
    height: 24px;
    right: 5px;
    bottom: 5px;
    font-size: 12px;
  }
}

@media (prefers-reduced-motion: reduce) {
  .media-card,
  .media-cover,
  .cover-image,
  .read-now-btn,
  .favorite-btn,
  .play-btn {
    transition: none;
    animation: none;
  }
}
</style>
