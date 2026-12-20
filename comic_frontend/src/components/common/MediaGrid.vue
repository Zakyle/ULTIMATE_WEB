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
      :data-select-id="item.id"
      @click="$emit('click', item)"
      @contextmenu="$emit('context-menu', $event, item)"
    >
      <template v-if="!isListMode">
        <div
          class="media-cover"
          :class="{ 'is-loaded': isCoverLoaded(item) || !hasCover(item), 'is-poster': isPosterCover(item) }"
          :style="getGridCoverStyle(item)"
        >
          <UiImage
            v-if="hasCover(item)"
            :src="getGridCoverUrl(item)"
            :fit="resolveCoverFit(item)"
            :position="getCoverPosition(item)"
            v-cover-crop="landscape ? null : item.display?.cover_crop"
            class="cover-image"
            :show-loading="false"
            :lazy-load="shouldLazyLoadCover(renderStartIndex + index)"
            @load="markCoverLoaded(item)"
            @error="markCoverFailed(item)"
          />
          <div v-else class="cover-placeholder" aria-hidden="true">
            <template v-if="splitCode(item)">
              <span class="cover-placeholder__prefix">{{ splitCode(item).prefix }}</span>
              <span class="cover-placeholder__number">{{ splitCode(item).number }}</span>
            </template>
            <AppIcon v-else class="cover-placeholder__icon" :name="isVideoItem(item) ? 'play' : 'book'" :size="34" :stroke-width="1.6" />
            <span class="cover-placeholder__hint">暂无封面</span>
          </div>
          <div class="cover-scrim" aria-hidden="true" />

          <button
            v-if="isVideoItem(item) && item.code"
            type="button"
            class="media-code"
            title="复制番号"
            @click.stop="copyCode(item)"
          >{{ item.code }}</button>
          <div v-else-if="isVideoItem(item) && shouldRenderPlatformBadge(item)" class="media-platform">{{ getPlatformBadgeLabel(item) }}</div>
          <div
            v-else-if="!isVideoItem(item) && (showProgress || shouldRenderPlatformBadge(item) || localPresenceId(item))"
            class="cover-topleft"
          >
            <span
              v-if="showProgress"
              class="read-status"
              :class="`is-${readingStatus(item)}`"
              :title="readingStatusTitle(item)"
            >{{ READING_STATUS_LABELS[readingStatus(item)] }}</span>
            <span v-if="shouldRenderPlatformBadge(item)" class="media-platform is-inline">{{ getPlatformBadgeLabel(item) }}</span>
            <!-- 放上面：桌面版悬停时封面下半部分会被按钮盖住 -->
            <button
              v-if="localPresenceId(item)"
              type="button"
              class="cover-badge is-local"
              title="本地库已有这部作品，点击打开"
              @click="openLocal($event, item)"
            >本地库</button>
          </div>

          <div
            v-if="getNameBadges(item).length || workLanguage(item)"
            class="cover-badges"
            :class="{ 'is-raised': isGeneralVideo(item) }"
          >
            <span
              v-if="workLanguage(item)"
              class="cover-badge"
              :class="workLanguage(item) === '中文' ? 'is-chinese' : 'is-language'"
              title="来源网站上的语言"
            >{{ workLanguage(item) }}</span>
            <span
              v-for="badge in getNameBadges(item)"
              :key="badge"
              class="cover-badge"
              :class="nameBadgeClass(badge)"
              :title="nameBadgeTitle(item, badge)"
            >{{ badge }}</span>
          </div>

          <div v-if="getCompositeScore(item) || (item.score && !isVideoItem(item))" class="cover-scores" :class="{ 'is-raised': isGeneralVideo(item) }">
            <!-- 封面只放综合评分，自评不上封面；没有综合评分的旧数据仍显示评分 -->
            <div
              v-if="item.score && !isVideoItem(item) && !getCompositeScore(item)"
              class="media-score is-own"
              :title="`我的评分 ${formatScore(item.score)} / 5`"
            >
              <span class="media-score__star">★</span>{{ formatScore(item.score) }}
            </div>
            <div
              v-if="getCompositeScore(item)"
              class="media-score is-composite"
              :title="compositeScoreTitle(item)"
            >
              <span class="media-score__star">★</span>{{ getCompositeScore(item).score.toFixed(2) }}
            </div>
          </div>

          <template v-if="isGeneralVideo(item)">
            <span v-if="formatClock(item.media_duration)" class="cover-fact is-left">{{ formatClock(item.media_duration) }}</span>
            <span v-if="formatSize(item.media_size)" class="cover-fact is-right">{{ formatSize(item.media_size) }}</span>
          </template>

          <div v-if="!selectable" class="cover-tools">
            <button
              v-if="showFavorite"
              type="button"
              class="cover-tool favorite-btn"
              :class="{ active: isFavorited(item) }"
              :title="isFavorited(item) ? '取消收藏' : '收藏'"
              :aria-label="isFavorited(item) ? '取消收藏' : '收藏'"
              @click.stop="$emit('toggle-favorite', item)"
            >
              <UiIcon :name="isFavorited(item) ? 'star' : 'star-o'" />
            </button>
            <button
              v-if="isVideoItem(item)"
              type="button"
              class="cover-tool play-btn"
              title="播放"
              aria-label="播放"
              @click.stop="$emit('play', item)"
            >
              <AppIcon name="play" :size="14" />
            </button>
            <button
              v-else
              type="button"
              class="cover-tool read-now-btn"
              :title="READING_ACTION_LABELS[readingAction(item)]"
              :aria-label="READING_ACTION_LABELS[readingAction(item)]"
              @click.stop="$emit('direct-read', item)"
            >
              <AppIcon name="play" :size="14" />
            </button>
          </div>

          <!-- 桌面版：悬停时从底部浮出作者和主按钮，平时封面上只留角标 -->
          <div v-if="desktopUi && !selectable" class="cover-hover">
            <div v-if="hoverWho(item)" class="cover-hover__who">{{ hoverWho(item) }}</div>
            <div class="cover-hover__go">
              <button
                type="button"
                class="cover-hover__main"
                @click.stop="isVideoItem(item) ? $emit('play', item) : $emit('direct-read', item)"
              >
                <span class="f-glyph" aria-hidden="true">&#xE768;</span>{{ isVideoItem(item) ? '播放' : READING_ACTION_LABELS[readingAction(item)] }}
              </button>
              <button
                v-if="showFavorite"
                type="button"
                class="cover-hover__fav"
                :class="{ active: isFavorited(item) }"
                :title="isFavorited(item) ? '取消收藏' : '收藏'"
                :aria-label="isFavorited(item) ? '取消收藏' : '收藏'"
                @click.stop="$emit('toggle-favorite', item)"
              >
                <span class="f-glyph" aria-hidden="true">{{ isFavorited(item) ? '\uE735' : '\uE734' }}</span>
              </button>
            </div>
          </div>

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

          <div v-if="!landscape" class="media-who">
            <div class="media-people">
              <span v-if="isGeneralVideo(item)" class="media-muted" :title="item.library_folder">{{ folderName(item) }}</span>
              <template v-else-if="getPeople(item).names.length">
                <button
                  v-for="name in getPeople(item).names"
                  :key="name"
                  type="button"
                  class="person-chip"
                  :class="{ 'is-static': !personFilter || selectable }"
                  :title="personChipTitle(item, name)"
                  @click.stop="onPersonClick('author', name)"
                >{{ name }}</button>
              </template>
              <span v-else class="media-muted">{{ isVideoItem(item) ? '未知演员' : '未知作者' }}</span>
            </div>
            <span v-if="getPeople(item).more > 0" class="person-more" :title="getPeople(item).all.join('、')">+{{ getPeople(item).more }}</span>
            <span v-if="addedTimeText(item)" class="media-added" :title="`入库时间 ${item.create_time}`">
              <AppIcon name="clock" :size="11" :stroke-width="2.2" />{{ addedTimeText(item) }}
            </span>
          </div>

          <div class="media-subline">
            <template v-if="isGeneralVideo(item)">
              <span v-if="item.date" class="media-date">{{ item.date }}</span>
              <span v-if="item.date && resolutionLabel(item)" class="media-dot">·</span>
              <span class="media-date">{{ resolutionLabel(item) }}</span>
            </template>
            <template v-else-if="isVideoItem(item)">
              <span v-if="item.date" class="media-date">{{ item.date }}</span>
              <span v-if="item.date && item.creator" class="media-dot">·</span>
              <button
                v-if="item.creator"
                type="button"
                class="media-maker"
                :class="{ 'is-static': !personFilter || selectable }"
                :title="personFilter ? `只看 ${item.creator} 的作品` : item.creator"
                @click.stop="onPersonClick('maker', item.creator)"
              >{{ item.creator }}</button>
              <span v-if="!item.date && !item.creator" class="media-muted">暂无发行信息</span>
            </template>
            <template v-else>
              <template v-if="item.date">
                <span class="media-date">上传 {{ String(item.date).slice(0, 10) }}</span>
                <span class="media-dot">·</span>
              </template>
              <span class="media-date">{{ comicPagesText(item) }}</span>
              <template v-if="comicProgressText(item)">
                <span class="media-dot">·</span>
                <span class="media-progress-text">{{ comicProgressText(item) }}</span>
              </template>
            </template>
            <a
              v-if="getSourcePageUrl(item)"
              class="media-source-link"
              :href="getSourcePageUrl(item)"
              target="_blank"
              rel="noopener noreferrer"
              :title="sourceLinkLabel(item)"
              :aria-label="sourceLinkLabel(item)"
              @click.stop
            >
              <AppIcon name="external" :size="13" :stroke-width="2.2" />
            </a>
          </div>

          <div v-if="showCardActions" class="media-actions">
            <button
              v-if="isGeneralVideo(item)"
              type="button"
              class="card-action is-primary is-wide"
              :disabled="selectable"
              @click.stop="$emit('play', item)"
            >
              <AppIcon name="play" :size="11" />
              <span class="card-action__label">播放</span>
            </button>
            <template v-else-if="isVideoItem(item)">
              <button
                type="button"
                class="card-action"
                :disabled="selectable || !getBestMagnet(item)"
                :title="getBestMagnet(item) ? '复制磁力链接（优先 LTX、高清、体积大的）' : '暂无磁力链接'"
                @click.stop="copyMagnet(getBestMagnet(item))"
              >
                <AppIcon name="copy" :size="12" :stroke-width="2.2" />
                <span class="card-action__label">{{ magnetButtonLabel(item) }}</span>
              </button>
              <button
                type="button"
                class="card-action is-primary"
                :disabled="selectable || !getBestMagnet(item) || magnetSendingKey === item.id"
                title="添加到下载"
                @click.stop="sendToDownloader(getBestMagnet(item), { code: item.code, key: item.id })"
              >
                <UiLoading v-if="magnetSendingKey === item.id" size="12" color="currentColor" />
                <AppIcon v-else name="download" :size="13" :stroke-width="2.2" />
                <span class="card-action__label">下载</span>
              </button>
            </template>
            <button
              v-else
              type="button"
              class="card-action is-primary is-wide"
              :disabled="selectable"
              @click.stop="$emit('direct-read', item)"
            >
              <AppIcon name="play" :size="11" />
              <span class="card-action__label">{{ readButtonText(item) }}</span>
            </button>
          </div>
        </div>
      </template>

      <template v-else>
        <div class="list-content">
          <div class="list-thumb" :style="getCoverStyle(item)">
            <UiImage
              v-cover-crop="item.display?.cover_crop"
              :src="getCoverUrl(item)"
              fit="cover"
              :show-loading="false"
              :lazy-load="true"
            />
          </div>
          <div class="list-main">
            <div class="media-title">{{ item.title }}</div>
            <div class="media-subline">
              <button
                v-if="localPresenceId(item)"
                type="button"
                class="list-local"
                title="本地库已有这部作品，点击打开"
                @click="openLocal($event, item)"
              >本地库</button>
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
              <UiIcon :name="isFavorited(item) ? 'star' : 'star-o'" />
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

    <UiActionSheet
      v-model:show="showEnginePicker"
      :actions="enginePickerActions"
      cancel-text="取消"
      title="选择下载引擎"
      teleport="body"
      @select="onEngineSelect"
    />
  </div>
</template>

<script setup>
import { UiActionSheet, UiIcon, UiImage, UiLoading } from '@/components/ui'
import { computed, nextTick, onActivated, onBeforeUnmount, onMounted, reactive, ref, watch } from 'vue'
import { useRouter } from 'vue-router'
import { showFailToast, showSuccessToast } from '@/composables/vantFeedback'
import { useDevice } from '@/composables/useDevice'
import { desktopUi } from '@/desktop/desktopUi'
import {
  formatMagnetSize,
  pickBestMagnet,
  useMagnetDownload
} from '@/composables/useMagnetDownload'
import { copyTextToClipboard } from '@/runtime/browser'
import { useModeStore } from '@/stores'
import AppIcon from '@/components/common/AppIcon.vue'
import { getCoverCrop } from '@/utils/coverCrop'
import { myScoreNote } from '@/components/video/videoStats'
import { folderName, formatClock, formatSize, isGeneralVideo, isPortraitVideo, resolutionLabel } from '@/utils/videoKind'
import {
  buildDisplayCoverStyle,
  getCoverUrl as resolveCoverUrl,
  formatWorkMeta,
  resolveDisplayCoverFit,
  resolvePlatformBadgeLabel,
  shouldShowPlatformBadge,
  comicReadingStatus,
  readingAction,
  READING_ACTION_LABELS,
  READING_STATUS_LABELS,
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
  // 横版封面卡片（普通视频）
  landscape: {
    type: Boolean,
    default: false
  },
  virtualThreshold: {
    type: Number,
    default: 80
  },
  // 卡片上的演员 / 作者 / 片商可点击筛选（触发 filter 事件，由页面决定怎么筛）
  personFilter: {
    type: Boolean,
    default: false
  }
})

const router = useRouter()
const emit = defineEmits(['click', 'toggle-favorite', 'select', 'play', 'direct-read', 'filter', 'context-menu'])
const {
  sendingKey: magnetSendingKey,
  showEnginePicker,
  enginePickerActions,
  copyMagnet,
  sendToDownloader,
  onEngineSelect
} = useMagnetDownload()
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

// 封面加载失败的卡片改成番号 / 标题占位，而不是一块空白
const failedCoverKeys = reactive(new Set())

function markCoverFailed(item) {
  if (failedCoverKeys.size > 2000) failedCoverKeys.clear()
  failedCoverKeys.add(coverKey(item))
}

function hasCover(item) {
  return Boolean(getCoverUrl(item)) && !failedCoverKeys.has(coverKey(item))
}

// ---------- 网格卡片：竖版海报 ----------
// 视频统一用 7:10 竖版海报框。DMM / JavDB 的封面是横版「封底 + 书脊 + 封面」拼图，
// 右半边才是正面封面，所以横版封面 + 有番号时裁右侧；其余（本地截帧等）居中裁。
const POSTER_ASPECT_RATIO = '7 / 10'
const POSTER_THUMBNAIL_WIDTH = 640

function parseAspectRatio(value) {
  const match = String(value || '').match(/^\s*([\d.]+)\s*\/\s*([\d.]+)\s*$/)
  if (!match) return 0
  const width = Number(match[1])
  const height = Number(match[2])
  return width > 0 && height > 0 ? width / height : 0
}

function sourceCoverRatio(item) {
  const ratio = parseAspectRatio(item?.display?.cover?.aspect_ratio)
  if (ratio) return ratio
  return isVideoItem(item) ? 16 / 9 : 0
}

function isPosterCover(item) {
  return isVideoItem(item)
}

function isJacketCover(item) {
  return isVideoItem(item) && Boolean(String(item?.code || '').trim()) && sourceCoverRatio(item) > 1.2
}

function getCoverPosition(item) {
  return isJacketCover(item) ? 'right' : 'center'
}

function getGridCoverStyle(item) {
  if (props.landscape) {
    return { '--media-cover-aspect-ratio': '16 / 9', '--media-cover-aspect-ratio-mobile': '16 / 9' }
  }
  if (!isPosterCover(item)) return getCoverStyle(item)
  return {
    '--media-cover-aspect-ratio': POSTER_ASPECT_RATIO,
    '--media-cover-aspect-ratio-mobile': POSTER_ASPECT_RATIO
  }
}

// 横版封面只显示右半边，360 宽的缩略图放大后会糊，换更宽的一档
function getGridCoverUrl(item) {
  const url = getCoverUrl(item)
  if (!item?.cover_thumbnail_url) return url
  // 框选了显示区域时只显示原图的一部分，缩略图按放大倍数要宽一些，不然会糊
  const crop = getCoverCrop(item)
  if (crop) {
    // 缩略图最宽 640；放大得多（框小于原图一半宽）就直接用原图
    if (crop.w < 0.5) return resolveCoverUrl(item)
    return url.replace(/([?&]w=)\d+/, (_, key) => `${key}${POSTER_THUMBNAIL_WIDTH}`)
  }
  if (!isJacketCover(item)) return url
  return url.replace(/([?&]w=)\d+/, (_, key) => `${key}${POSTER_THUMBNAIL_WIDTH}`)
}

function splitCode(item) {
  const code = String(item?.code || '').trim()
  if (!code) return null
  const match = code.match(/^(.*?)[-_ ]?(\d+)$/)
  if (!match || !match[1]) return { prefix: code, number: '' }
  return { prefix: match[1].replace(/[-_ ]+$/, ''), number: match[2] }
}

async function copyCode(item) {
  const code = String(item?.code || '').trim()
  if (!code) return
  try {
    await copyTextToClipboard(code)
    showSuccessToast(`已复制 ${code}`)
  } catch (error) {
    showFailToast('复制失败')
  }
}

// ---------- 网格卡片：正文 ----------
const MAX_PEOPLE = 2

function getPeople(item) {
  let names = []
  if (isVideoItem(item)) {
    names = Array.isArray(item?.actors) ? item.actors : []
    if (!names.length && item?.actor) names = [item.actor]
  } else {
    names = [item?.author || item?.creator || '']
  }
  const cleaned = [...new Set(names.map(name => String(name || '').trim()).filter(Boolean))]
  return { names: cleaned.slice(0, MAX_PEOPLE), more: Math.max(0, cleaned.length - MAX_PEOPLE), all: cleaned }
}

/** 桌面版悬停层里的一行：作者 / 演员，普通视频是所在文件夹 */
function hoverWho(item) {
  if (isGeneralVideo(item)) return folderName(item)
  const names = getPeople(item).all
  if (!names.length) return ''
  return names.slice(0, 3).join('、') + (names.length > 3 ? ` 等 ${names.length} 人` : '')
}

function personChipTitle(item, name) {
  const alias = !isVideoItem(item) ? String(item?.author_alias || '').trim() : ''
  const label = alias ? `${name}（别名 ${alias}）` : name
  return props.personFilter ? `只看 ${label} 的作品` : label
}

function onPersonClick(field, value) {
  const name = String(value || '').trim()
  if (!props.personFilter || props.selectable || !name) return
  emit('filter', { field, value: name })
}

// 入库时间：一周内显示相对时间（3分钟 / 5小时 / 2天），更早显示日期
function addedTimeText(item) {
  const raw = String(item?.create_time || '').trim()
  if (!raw) return ''
  const time = new Date(raw)
  if (Number.isNaN(time.getTime())) return ''
  const diff = Date.now() - time.getTime()
  const minute = 60 * 1000
  const hour = 60 * minute
  const day = 24 * hour
  if (diff < minute) return '刚刚'
  if (diff < hour) return `${Math.floor(diff / minute)}分钟`
  if (diff < day) return `${Math.floor(diff / hour)}小时`
  if (diff < 7 * day) return `${Math.floor(diff / day)}天`
  const sameYear = time.getFullYear() === new Date().getFullYear()
  const pad = (value) => String(value).padStart(2, '0')
  const monthDay = `${pad(time.getMonth() + 1)}-${pad(time.getDate())}`
  return sameYear ? monthDay : `${time.getFullYear()}-${monthDay}`
}

function comicPagesText(item) {
  const total = Number(item?.total_page) || 0
  return total > 0 ? `${total} 页` : '页数未知'
}

function readingStatus(item) {
  return comicReadingStatus(item)
}

function readingStatusTitle(item) {
  const status = readingStatus(item)
  const current = Number(item?.current_page) || 1
  const total = Number(item?.total_page) || 0
  if (status === 'read') return total > 1 ? `已读完（${Math.min(current, total)} / ${total} 页）` : '已读完'
  if (status === 'reading') return `在读：第 ${current} / ${total} 页`
  return '未读'
}

function comicProgressText(item) {
  const current = Number(item?.current_page) || 0
  const total = Number(item?.total_page) || 0
  const status = readingStatus(item)
  if (status === 'read') return total > 1 ? '已读完' : ''
  if (status !== 'reading' || total <= 0) return ''
  return `读到 ${current}`
}

// 列表接口给的是后端挑好的 card_magnet；详情类数据带完整 magnets 时前端自己挑
function getBestMagnet(item) {
  if (!isVideoItem(item)) return null
  if (item?.card_magnet?.magnet) return item.card_magnet
  return pickBestMagnet(item?.magnets)
}

// 卡片上的 JavDB 跳转：拿过详情的用记下的详情页；JAVDB 前缀 ID 按 /v/{id} 拼；
// 本地导入只有番号的，退回到 JavDB 番号搜索
const JAVDB_ORIGIN = 'https://javdb.com'

function getSourcePageUrl(item) {
  const stored = String(item?.source_page_url || '').trim()
  if (/^https?:\/\//i.test(stored)) return stored
  if (!isVideoItem(item)) return ''
  const idMatch = String(item?.id || '').match(/^JAVDB(.+)$/i)
  if (idMatch) return `${JAVDB_ORIGIN}/v/${encodeURIComponent(idMatch[1])}`
  const code = String(item?.code || '').trim()
  return code ? `${JAVDB_ORIGIN}/search?q=${encodeURIComponent(code)}&f=all` : ''
}

function sourceSiteLabel(item) {
  if (isVideoItem(item)) return 'JavDB'
  const url = String(item?.source_page_url || '').toLowerCase()
  return url.includes('exhentai.org') ? 'ExHentai' : 'E-Hentai'
}

function sourceLinkLabel(item) {
  return `打开${sourceSiteLabel(item)}详情`
}

// 版本标签：视频是文件名里的 [AI去码&LTX] / [无码]；漫画是标题里的 [中国翻訳] / [無修正] / [DL版] / [フルカラー]。
// 后端识别好（或按手动设置）放在 name_badges 里
function getNameBadges(item) {
  return Array.isArray(item?.name_badges) ? item.name_badges : []
}

// 预览库的漫画：来源网站上的语言，以及本地库里有没有同一部作品
function workLanguage(item) {
  return isVideoItem(item) ? '' : String(item?.language || '').trim()
}

function localPresenceId(item) {
  const presence = item?.library_presence
  return !isVideoItem(item) && presence?.source === 'local' ? String(presence.id || '') : ''
}

function openLocal(event, item) {
  // 多选时点哪里都是选中
  if (props.selectable) return
  event.stopPropagation()
  router.push({ name: 'ComicDetail', params: { id: localPresenceId(item) } })
}

const NAME_BADGE_CLASSES = {
  无码: 'is-uncensored',
  无修正: 'is-uncensored',
  汉化: 'is-chinese',
  DL版: 'is-dl',
  全彩: 'is-color'
}

function nameBadgeClass(badge) {
  return NAME_BADGE_CLASSES[badge] || 'is-ltx'
}

function nameBadgeTitle(item, badge) {
  const manual = Array.isArray(item?.version_badges)
  if (isVideoItem(item)) return manual ? `版本标签（手动设置）：${badge}` : `本地文件名标记：${badge}`
  return manual ? `版本标签（手动设置）：${badge}` : `标题标记：${badge}`
}

// 综合评分由后端按「我的评分（占大头）+ 换算后的来源评分 + 看了多少」算好，
// 见 application/composite_score.py
function getCompositeScore(item) {
  const composite = item?.composite_score
  return composite && Number.isFinite(Number(composite.score)) ? composite : null
}

function formatWatchDuration(seconds) {
  const total = Math.max(0, Math.floor(Number(seconds) || 0))
  if (total < 60) return `${total} 秒`
  const minutes = Math.floor(total / 60)
  if (minutes < 60) return `${minutes} 分钟`
  const hours = Math.floor(minutes / 60)
  return minutes % 60 ? `${hours} 小时 ${minutes % 60} 分钟` : `${hours} 小时`
}

function compositeScoreTitle(item) {
  const composite = getCompositeScore(item)
  if (!composite) return ''
  const lines = [`综合评分 ${Number(composite.score).toFixed(2)} / 5`]
  const note = myScoreNote(composite)
  if (note) lines.push(note)
  const site = sourceSiteLabel(item)
  if (composite.source_rating) {
    const votes = composite.source_rating_count ? `，${composite.source_rating_count} 人评价` : ''
    lines.push(`${site} ${Number(composite.source_rating).toFixed(2)}${votes}，换算后 ${Number(composite.source_scaled).toFixed(2)}`)
  } else if (!isGeneralVideo(item)) {
    lines.push(`暂无 ${site} 评分`)
  }
  const timeLabel = isVideoItem(item) ? '观看' : '阅读'
  lines.push(`点开 ${composite.view_count || 0} 次 · ${timeLabel} ${formatWatchDuration(composite.watch_seconds)}`)
  return lines.join('\n')
}

function magnetButtonLabel(item) {
  const magnet = getBestMagnet(item)
  if (!magnet) return '暂无磁力'
  const size = formatMagnetSize(magnet)
  return size ? `磁力 · ${size}` : '复制磁力'
}

function readButtonText(item) {
  const action = readingAction(item)
  const label = READING_ACTION_LABELS[action]
  return action === 'continue' ? `${label} ${item.current_page}/${item.total_page}` : label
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
    if (resolvedViewMode.value === 'small') return 20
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
  'is-landscape': props.landscape,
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
    if (props.landscape) return { large: 1, medium: 2 }[resolvedViewMode.value] || 3
    if (resolvedViewMode.value === 'large') return 2
    return resolvedViewMode.value === 'small' ? 4 : 3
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
  const cardWidth = Math.max(60, usableWidth / columns)
  // 卡片有 1px 边框；视频是 7:10 竖版海报，漫画默认 2:3
  // 桌面版卡片没有边框
  const border = desktopUi.value ? 0 : 2
  const coverHeight = (cardWidth - border) * (props.landscape ? 9 / 16 : props.contentType === 'video' ? 10 / 7 : 1.5)
  const infoHeight = getInfoHeight()
  return Math.ceil(coverHeight + infoHeight + border + (config.rowGap ?? config.gap))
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
  if (props.landscape) return isPortraitVideo(item) ? 'contain' : 'cover'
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
  if (isGeneralVideo(item)) {
    return [folderName(item), formatClock(item.media_duration), formatSize(item.media_size), resolutionLabel(item)].filter(Boolean).join(' · ')
  }
  if (isVideoItem(item)) {
    const actorText = Array.isArray(item.actors) && item.actors.length > 0
      ? item.actors.slice(0, 2).join(', ')
      : String(item.actor || '').trim()
    const code = String(item.code || '').trim()
    if (actorText && code) return `${actorText} · ${code}`
    return actorText || code
  }
  if (item.actors && item.actors.length > 0) {
    return item.actors.slice(0, 2).join(', ')
  }
  return item.author || item.creator || item.actor || ''
}

// 桌面 大/中 与 手机 大 图模式下显示底部操作按钮；小图只留标题、人名和信息行
const showCardActions = computed(() => {
  if (isListMode.value || props.landscape) return false
  if (isMobile.value) return resolvedViewMode.value === 'large'
  return resolvedViewMode.value !== 'small'
})

// 与样式中 .media-info 的固定高度保持一致，虚拟滚动据此估算行高
function getInfoHeight() {
  // 桌面版卡片：封面下面只有标题 + 一行说明，见 desktop/library.css
  if (desktopUi.value) return resolvedViewMode.value === 'small' ? 44 : 50
  if (props.landscape) {
    if (isMobile.value) return { large: 70, small: 42 }[resolvedViewMode.value] || 61
    return resolvedViewMode.value === 'small' ? 67 : 78
  }
  if (isMobile.value) {
    return { large: 132, small: 42 }[resolvedViewMode.value] || 64
  }
  return resolvedViewMode.value === 'small' ? 94 : 146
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
  const workMeta = formatWorkMeta(item)
  if (workMeta) return workMeta
  if (item.total_page) return `${item.total_page}P`
  return ''
}

function getDesktopGridConfig() {
  if (resolvedViewMode.value === 'small') {
    return { minWidth: props.landscape ? 180 : 128, gap: 10, rowGap: 12, padding: 12 }
  }
  if (resolvedViewMode.value === 'medium') {
    return { minWidth: props.landscape ? 280 : 176, gap: 14, rowGap: 16, padding: 16 }
  }
  return { minWidth: props.landscape ? 420 : 280, gap: 16, rowGap: 18, padding: 16 }
}

function getMobileGridConfig() {
  if (resolvedViewMode.value === 'large') {
    return { minWidth: 0, gap: 10, rowGap: 12, padding: 12 }
  }
  return resolvedViewMode.value === 'small'
    ? { minWidth: 0, gap: 6, rowGap: 8, padding: 12 }
    : { minWidth: 0, gap: 8, rowGap: 10, padding: 12 }
}

function updateViewportState() {
  const element = gridRef.value
  // 被 keep-alive 收起时不在页面上，量出来全是 0
  if (!element?.isConnected) {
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

onActivated(() => updateViewportState())

onBeforeUnmount(() => {
  window.removeEventListener('scroll', requestViewportUpdate)
  window.removeEventListener('resize', requestViewportUpdate)
  if (resizeObserver) {
    resizeObserver.disconnect()
    resizeObserver = null
  }
})

watch(
  () => [props.items, resolvedViewMode.value, isMobile.value],
  () => nextTick(updateViewportState)
)
</script>

<style scoped>
.media-grid {
  display: grid;
  gap: 16px 14px;
  padding: 12px;
}

.grid-mobile.mode-large {
  grid-template-columns: repeat(2, 1fr);
}

.grid-mobile.mode-medium {
  grid-template-columns: repeat(3, 1fr);
}

.grid-mobile.mode-small {
  grid-template-columns: repeat(4, 1fr);
}

.grid-mobile.mode-list,
.grid-desktop.mode-list {
  grid-template-columns: 1fr;
  gap: 2px;
}

.grid-desktop.mode-large {
  grid-template-columns: repeat(auto-fill, minmax(280px, 1fr));
  gap: 18px 16px;
  padding: 16px;
}

.grid-desktop.mode-medium {
  grid-template-columns: repeat(auto-fill, minmax(176px, 1fr));
  gap: 16px 14px;
  padding: 16px;
}

.grid-desktop.mode-small {
  grid-template-columns: repeat(auto-fill, minmax(128px, 1fr));
  gap: 12px 10px;
  padding: 12px;
}

.grid-desktop.mode-list {
  max-width: 1100px;
  margin: 0 auto;
  padding: 12px;
}

/* 横版封面（普通视频），尺寸与 getDesktopGridConfig / getInfoHeight 一致 */
.grid-mobile.is-landscape.mode-large {
  grid-template-columns: 1fr;
}

.grid-mobile.is-landscape.mode-medium {
  grid-template-columns: repeat(2, 1fr);
}

.grid-mobile.is-landscape.mode-small {
  grid-template-columns: repeat(3, 1fr);
}

.grid-desktop.is-landscape.mode-large {
  grid-template-columns: repeat(auto-fill, minmax(420px, 1fr));
}

.grid-desktop.is-landscape.mode-medium {
  grid-template-columns: repeat(auto-fill, minmax(280px, 1fr));
}

.grid-desktop.is-landscape.mode-small {
  grid-template-columns: repeat(auto-fill, minmax(180px, 1fr));
}

.grid-desktop.is-landscape .media-info {
  height: 78px;
}

.grid-desktop.is-landscape.mode-small .media-info {
  height: 67px;
}

.grid-mobile.is-landscape.mode-large .media-info {
  height: 70px;
}

.grid-mobile.is-landscape.mode-medium .media-info {
  height: 61px;
}

.grid-mobile.is-landscape.mode-medium .media-info .media-subline {
  display: flex;
}

.grid-mobile.is-landscape.mode-small .media-info {
  height: 42px;
}

.cover-fact {
  position: absolute;
  bottom: 4px;
  z-index: 4;
  padding: 0 4px;
  border-radius: 4px;
  background: rgba(10, 10, 14, 0.65);
  color: #fff;
  font-size: 10px;
  font-variant-numeric: tabular-nums;
  line-height: 15px;
  white-space: nowrap;
  pointer-events: none;
}

.cover-fact.is-left {
  left: 4px;
}

.cover-fact.is-right {
  right: 4px;
}

/* 普通视频的封面底边放时长和大小，标签和评分往上让一行 */
.media-cover .cover-badges.is-raised,
.media-cover .cover-scores.is-raised {
  bottom: 24px;
}

/* ============================== 卡片 ============================== */
.media-card {
  position: relative;
  min-width: 0;
  cursor: pointer;
  animation-delay: var(--card-delay, 0ms);
  -webkit-touch-callout: none;
}

/* 网格卡片：封面 + 信息区一体的面板 */
.media-card:not(.list-mode-card) {
  display: flex;
  flex-direction: column;
  overflow: hidden;
  border: 1px solid var(--border-soft);
  border-radius: var(--radius-md);
  background: var(--surface-3);
  box-shadow: var(--shadow-xs);
  isolation: isolate;
  transition:
    transform 320ms var(--ease-out),
    box-shadow 320ms var(--ease-out),
    border-color var(--motion-base) var(--ease-standard);
}

.media-cover {
  position: relative;
  flex-shrink: 0;
  overflow: hidden;
  aspect-ratio: var(--media-cover-aspect-ratio, 2 / 3);
  background: var(--surface-sunken);
  isolation: isolate;
  transform: translateZ(0);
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

/* 没有封面：大号番号 / 标题占位 */
.cover-placeholder {
  position: absolute;
  inset: 0;
  z-index: 1;
  display: flex;
  flex-direction: column;
  align-items: center;
  justify-content: center;
  gap: 2px;
  padding: 12px;
  background:
    radial-gradient(120% 80% at 50% 0%, rgb(var(--brand-rgb) / 0.14), transparent 70%),
    var(--surface-sunken);
  color: var(--text-secondary);
  text-align: center;
}

.cover-placeholder__prefix {
  max-width: 100%;
  overflow: hidden;
  font-family: var(--font-mono);
  font-size: 20px;
  font-weight: 700;
  letter-spacing: 0.04em;
  text-overflow: ellipsis;
  white-space: nowrap;
}

.cover-placeholder__number {
  color: var(--text-strong);
  font-family: var(--font-mono);
  font-size: 28px;
  font-weight: 800;
  line-height: 1.1;
}

.cover-placeholder__icon {
  color: var(--text-tertiary);
  opacity: 0.8;
}

.cover-placeholder__hint {
  margin-top: 6px;
  color: var(--text-tertiary);
  font-size: 11px;
}

.cover-scrim {
  position: absolute;
  inset: 0;
  z-index: 2;
  background:
    linear-gradient(180deg, rgba(0, 0, 0, 0.32) 0%, transparent 26%),
    linear-gradient(0deg, rgba(0, 0, 0, 0.42) 0%, transparent 30%);
  opacity: 0;
  pointer-events: none;
  transition: opacity 320ms var(--ease-standard);
}

/* ---------- 角标 ---------- */
.media-platform,
.media-code {
  position: absolute;
  top: 8px;
  left: 8px;
  z-index: 4;
  max-width: calc(100% - 52px);
  overflow: hidden;
  padding: 2px 7px;
  border: 0;
  border-radius: var(--radius-xs);
  background: rgba(10, 10, 14, 0.62);
  color: rgba(255, 255, 255, 0.96);
  font: inherit;
  font-size: 11px;
  font-weight: 650;
  letter-spacing: 0.01em;
  line-height: 16px;
  text-overflow: ellipsis;
  white-space: nowrap;
  -webkit-backdrop-filter: blur(8px);
  backdrop-filter: blur(8px);
}

.cover-topleft {
  position: absolute;
  top: 8px;
  left: 8px;
  z-index: 4;
  display: flex;
  align-items: center;
  gap: 4px;
  max-width: calc(100% - 52px);
  pointer-events: none;
}

.media-platform.is-inline {
  position: static;
  min-width: 0;
}

.read-status {
  flex-shrink: 0;
  display: inline-flex;
  align-items: center;
  height: 20px;
  padding: 0 7px;
  border-radius: var(--radius-xs);
  color: #fff;
  font-size: 11px;
  font-weight: 700;
  line-height: 20px;
  pointer-events: auto;
  box-shadow: 0 1px 4px rgba(0, 0, 0, 0.25);
}

.read-status.is-read {
  background: rgba(18, 163, 116, 0.92);
}

.read-status.is-reading {
  background: rgba(234, 88, 12, 0.92);
}

.read-status.is-unread {
  background: rgba(10, 10, 14, 0.62);
}

.media-code {
  font-family: var(--font-mono);
  font-size: 11px;
  cursor: copy;
  transition: background-color var(--motion-fast) var(--ease-standard);
}

.media-code:hover {
  background: var(--brand-600);
}

.cover-badges {
  position: absolute;
  left: 8px;
  bottom: 9px;
  z-index: 4;
  display: flex;
  flex-wrap: wrap;
  gap: 4px;
  max-width: calc(55% - 8px);
  pointer-events: none;
}

.cover-badge {
  display: inline-flex;
  align-items: center;
  height: 20px;
  padding: 0 7px;
  border-radius: var(--radius-xs);
  color: #fff;
  font-size: 11px;
  font-weight: 700;
  line-height: 20px;
  white-space: nowrap;
  box-shadow: 0 1px 4px rgba(0, 0, 0, 0.25);
}

.cover-badge.is-local {
  border: 0;
  background: rgba(21, 128, 61, 0.94);
  font-family: inherit;
  cursor: pointer;
  pointer-events: auto;
}

.cover-badge.is-language {
  background: rgba(10, 10, 14, 0.66);
}

.list-local {
  flex-shrink: 0;
  padding: 0 5px;
  border: 0;
  border-radius: var(--radius-xs);
  background: rgba(21, 128, 61, 0.94);
  color: #fff;
  font: inherit;
  font-size: 11px;
  line-height: 16px;
  cursor: pointer;
}

.cover-badge.is-ltx {
  background: rgba(124, 58, 237, 0.92);
}

.cover-badge.is-uncensored {
  background: rgba(220, 38, 38, 0.92);
}

.cover-badge.is-chinese {
  background: rgba(37, 99, 235, 0.92);
}

.cover-badge.is-dl {
  background: rgba(13, 148, 136, 0.92);
}

.cover-badge.is-color {
  background: rgba(217, 119, 6, 0.92);
}

.cover-scores {
  position: absolute;
  right: 8px;
  bottom: 9px;
  z-index: 4;
  display: flex;
  flex-direction: column;
  align-items: flex-end;
  gap: 4px;
  max-width: calc(100% - 16px);
  pointer-events: none;
}

.media-cover .media-score {
  position: static;
  gap: 3px;
  height: 20px;
  min-width: 0;
  max-width: 100%;
  padding: 0 7px;
  overflow: hidden;
  background: rgba(10, 10, 14, 0.62);
  box-shadow: none;
  color: #fff;
  font-size: 12px;
  font-variant-numeric: tabular-nums;
  white-space: nowrap;
  -webkit-backdrop-filter: blur(8px);
  backdrop-filter: blur(8px);
}

.media-score__star {
  color: #ffc53d;
  font-size: 11px;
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

/* ---------- 悬停工具列（封面右上） ---------- */
.cover-tools {
  position: absolute;
  top: 8px;
  right: 8px;
  z-index: 5;
  display: flex;
  flex-direction: column;
  gap: 6px;
}

.cover-tool {
  display: grid;
  place-items: center;
  width: 30px;
  height: 30px;
  padding: 0;
  border: 0;
  border-radius: 50%;
  background: rgba(10, 10, 14, 0.58);
  color: #fff;
  font: inherit;
  font-size: 15px;
  cursor: pointer;
  opacity: 0;
  transform: translateX(6px);
  -webkit-backdrop-filter: blur(8px);
  backdrop-filter: blur(8px);
  -webkit-tap-highlight-color: transparent;
  transition:
    opacity 220ms var(--ease-standard),
    transform 300ms var(--ease-out),
    background-color var(--motion-fast) var(--ease-standard);
}

.cover-tool:nth-child(2) {
  transition-delay: 30ms;
}

.cover-tool:hover {
  background: var(--brand-600);
}

.cover-tool:active {
  transform: scale(0.9);
}

.cover-tool.play-btn,
.cover-tool.read-now-btn {
  padding-left: 2px;
}

.favorite-btn.active {
  opacity: 1;
  transform: none;
  color: #ffb020;
}

/* ---------- 信息区 ---------- */
.media-info {
  display: flex;
  flex-direction: column;
  box-sizing: border-box;
  height: 146px;
  padding: 10px;
  overflow: hidden;
}

.media-title {
  display: -webkit-box;
  overflow: hidden;
  color: var(--text-strong);
  font-size: 14px;
  font-weight: 600;
  line-height: 1.35;
  letter-spacing: -0.005em;
  -webkit-box-orient: vertical;
  -webkit-line-clamp: 2;
  transition: color var(--motion-base) var(--ease-standard);
}

.media-info .media-title {
  flex-shrink: 0;
  height: 36px;
  line-height: 18px;
}

.media-who {
  display: flex;
  flex-shrink: 0;
  align-items: center;
  gap: 6px;
  height: 22px;
  margin-top: 8px;
  min-width: 0;
}

.media-people {
  display: flex;
  flex: 1;
  align-items: center;
  gap: 4px;
  min-width: 0;
  height: 100%;
  overflow: hidden;
}

/* 第一个人名尽量完整显示，后面的用剩余空间省略；剩余空间太窄就整体被裁掉 */
.person-chip {
  flex: 0 1 auto;
  min-width: 3.2em;
  max-width: 100%;
  height: 22px;
  overflow: hidden;
  padding: 0 8px;
  border: 0;
  border-radius: var(--radius-full);
  background: var(--brand-softer);
  color: var(--brand-600);
  font: inherit;
  font-size: 12px;
  font-weight: 600;
  line-height: 22px;
  text-overflow: ellipsis;
  white-space: nowrap;
  cursor: pointer;
  transition: background-color var(--motion-fast) var(--ease-standard), color var(--motion-fast) var(--ease-standard);
}

.person-chip:first-child {
  flex-shrink: 0;
  min-width: 0;
}

.person-chip:hover {
  background: var(--brand-600);
  color: #fff;
}

.person-chip.is-static {
  background: var(--surface-sunken);
  color: var(--text-secondary);
  cursor: inherit;
}

.person-more {
  flex-shrink: 0;
  color: var(--text-tertiary);
  font-size: 11px;
}

.media-added {
  display: inline-flex;
  flex-shrink: 0;
  align-items: center;
  gap: 3px;
  color: var(--text-tertiary);
  font-size: 11px;
  font-variant-numeric: tabular-nums;
  white-space: nowrap;
}

.media-muted {
  overflow: hidden;
  color: var(--text-tertiary);
  font-size: 12px;
  text-overflow: ellipsis;
  white-space: nowrap;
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

.media-info .media-subline {
  flex-shrink: 0;
  gap: 4px;
  height: 18px;
  margin-top: 4px;
  overflow: hidden;
  line-height: 18px;
  white-space: nowrap;
}

.media-date,
.media-progress-text {
  flex-shrink: 0;
  font-variant-numeric: tabular-nums;
}

.media-progress-text {
  color: var(--brand-600);
}

.media-dot {
  flex-shrink: 0;
  opacity: 0.7;
}

.media-maker {
  min-width: 0;
  overflow: hidden;
  padding: 0;
  border: 0;
  background: none;
  color: var(--text-secondary);
  font: inherit;
  text-overflow: ellipsis;
  white-space: nowrap;
  cursor: pointer;
}

.media-maker:hover {
  color: var(--brand-600);
  text-decoration: underline;
  text-underline-offset: 2px;
}

.media-maker.is-static {
  cursor: inherit;
}

.media-maker.is-static:hover {
  color: var(--text-secondary);
  text-decoration: none;
}

.media-source-link {
  display: inline-grid;
  flex-shrink: 0;
  place-items: center;
  width: 20px;
  height: 18px;
  margin-left: auto;
  border-radius: var(--radius-xs);
  color: var(--text-tertiary);
  text-decoration: none;
  transition: color var(--motion-fast) var(--ease-standard), background-color var(--motion-fast) var(--ease-standard);
}

.media-source-link:hover {
  background: var(--brand-soft);
  color: var(--brand-600);
}

/* 列表模式沿用的副标题 / 元信息 */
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

/* ---------- 底部操作 ---------- */
.media-actions {
  display: flex;
  flex-shrink: 0;
  gap: 6px;
  height: 30px;
  margin-top: auto;
}

.card-action {
  display: inline-flex;
  flex: 1;
  align-items: center;
  justify-content: center;
  gap: 5px;
  min-width: 0;
  height: 100%;
  padding: 0 8px;
  border: 1px solid var(--border-strong);
  border-radius: var(--radius-sm);
  background: transparent;
  color: var(--text-primary);
  font: inherit;
  font-size: 12px;
  font-weight: 600;
  cursor: pointer;
  transition:
    background-color var(--motion-fast) var(--ease-standard),
    border-color var(--motion-fast) var(--ease-standard),
    color var(--motion-fast) var(--ease-standard);
}

.card-action:first-child:not(:last-child) {
  flex: 1.5;
}

.card-action__label {
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}

.card-action:hover:not(:disabled) {
  border-color: var(--brand-500);
  color: var(--brand-600);
}

.card-action.is-primary {
  border-color: transparent;
  background: var(--brand-soft);
  color: var(--brand-600);
}

.card-action.is-primary:hover:not(:disabled) {
  background: var(--brand-600);
  color: #fff;
}

.card-action:disabled {
  opacity: 0.45;
  cursor: not-allowed;
}

.mode-small .media-info {
  height: 94px;
  padding: 8px;
}

.mode-small .media-info .media-title {
  height: 32px;
  font-size: 12px;
  line-height: 16px;
}

.mode-small .media-who {
  height: 20px;
  margin-top: 6px;
}

.mode-small .person-chip {
  height: 20px;
  padding: 0 7px;
  font-size: 11px;
  line-height: 20px;
}

.mode-small .media-info .media-subline {
  height: 16px;
  margin-top: 3px;
  font-size: 11px;
  line-height: 16px;
}

@media (hover: hover) and (pointer: fine) {
  .media-card:not(.list-mode-card):hover {
    border-color: rgb(var(--brand-rgb) / 0.35);
    box-shadow: var(--shadow-md);
    transform: translateY(-3px);
  }

  .media-card:hover .cover-image {
    transform: scale(1.04);
  }

  .media-card:hover .cover-scrim {
    opacity: 1;
  }

  .media-card:hover .cover-tool {
    opacity: 1;
    transform: none;
  }

  .media-card:hover .media-title {
    color: var(--brand-600);
  }
}

/* 触屏：常驻显示收藏按钮，播放 / 阅读交给底部按钮和点卡片 */
@media (hover: none), (pointer: coarse) {
  .cover-tool {
    width: 28px;
    height: 28px;
    font-size: 14px;
    -webkit-backdrop-filter: none;
    backdrop-filter: none;
    background: rgba(10, 10, 14, 0.45);
  }

  .cover-tool.favorite-btn {
    opacity: 1;
    transform: none;
  }

  .cover-tool.play-btn,
  .cover-tool.read-now-btn {
    display: none;
  }

  .media-platform,
  .media-code,
  .media-cover .media-score {
    -webkit-backdrop-filter: none;
    backdrop-filter: none;
  }

  .media-card:not(.list-mode-card):active {
    transform: scale(0.98);
    transition-duration: 160ms;
  }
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

.media-card.is-selected:not(.list-mode-card) {
  border-color: var(--brand-600);
}

/* ============================== 列表模式 ============================== */
.list-mode-card {
  border-radius: var(--radius-md);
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
  border-radius: var(--radius-sm);
  background: var(--surface-sunken);
  box-shadow: var(--shadow-xs);
}

.list-thumb :deep(.van-image),
.list-thumb :deep(.ui-image) {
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
  font-size: 18px;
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
    gap: 12px 10px;
    padding: 10px 12px;
  }

  .grid-mobile.mode-small,
  .grid-mobile.mode-medium {
    gap: 10px 8px;
  }

  .media-card:not(.list-mode-card) {
    border-radius: var(--radius-md);
  }

  .media-cover {
    aspect-ratio: var(--media-cover-aspect-ratio-mobile, var(--media-cover-aspect-ratio, 2 / 3));
  }

  .media-info {
    height: 132px;
    padding: 8px;
  }

  .media-info .media-title {
    height: 34px;
    font-size: 13px;
    line-height: 17px;
  }

  .media-who {
    height: 20px;
    margin-top: 6px;
  }

  .person-chip {
    height: 20px;
    padding: 0 7px;
    font-size: 11px;
    line-height: 20px;
  }

  .media-info .media-subline {
    height: 16px;
    margin-top: 3px;
    font-size: 11px;
    line-height: 16px;
  }

  .media-actions {
    height: 28px;
  }

  .card-action {
    gap: 4px;
    padding: 0 6px;
    font-size: 12px;
  }

  /* 三列小卡片：只留标题和人名 */
  .mode-small .media-info,
  .mode-medium .media-info {
    height: 64px;
    padding: 6px;
  }

  .mode-small .media-info .media-title,
  .mode-medium .media-info .media-title {
    height: 30px;
    font-size: 12px;
    line-height: 15px;
  }

  .mode-small .media-who,
  .mode-medium .media-who {
    height: 18px;
    margin-top: 4px;
  }

  .mode-small .person-chip,
  .mode-medium .person-chip {
    height: 18px;
    padding: 0 6px;
    font-size: 11px;
    line-height: 18px;
  }

  .mode-small .media-added,
  .mode-medium .media-added,
  .mode-small .media-info .media-subline,
  .mode-medium .media-info .media-subline {
    display: none;
  }

  .mode-small .cover-badges,
  .mode-medium .cover-badges {
    left: 5px;
    bottom: 6px;
    gap: 3px;
  }

  .mode-small .cover-badge,
  .mode-medium .cover-badge {
    height: 17px;
    padding: 0 5px;
    font-size: 11px;
    line-height: 17px;
  }

  .mode-small .cover-scores,
  .mode-medium .cover-scores {
    right: 5px;
    bottom: 6px;
    gap: 3px;
  }

  .mode-small .media-cover .media-score,
  .mode-medium .media-cover .media-score {
    height: 17px;
    padding: 0 5px;
    font-size: 11px;
  }

  .mode-small .media-platform,
  .mode-medium .media-platform,
  .mode-small .media-code,
  .mode-medium .media-code {
    top: 5px;
    left: 5px;
    padding: 1px 5px;
    font-size: 11px;
    line-height: 14px;
  }

  .mode-small .cover-tools,
  .mode-medium .cover-tools {
    top: 5px;
    right: 5px;
  }

  .mode-small .cover-tool,
  .mode-medium .cover-tool {
    width: 24px;
    height: 24px;
    font-size: 12px;
  }

  /* 四列：封面只留番号和评分，文字只留标题 */
  .grid-mobile.mode-small {
    gap: 8px 6px;
  }

  .grid-mobile.mode-small .media-info {
    height: 42px;
  }

  .grid-mobile.mode-small .media-who,
  .grid-mobile.mode-small .cover-badges,
  .grid-mobile.mode-small .media-platform {
    display: none;
  }
}

@media (prefers-reduced-motion: reduce) {
  .media-card,
  .media-cover,
  .cover-image,
  .cover-tool {
    transition: none;
    animation: none;
  }
}
</style>
