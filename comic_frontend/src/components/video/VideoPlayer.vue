<template>
  <div
    ref="rootRef"
    class="vp"
    :class="rootClasses"
    tabindex="0"
    @pointermove="onRootPointerMove"
    @pointerleave="onPointerLeave"
    @wheel="onWheel"
  >
    <video
      ref="videoRef"
      class="vp-video"
      :style="videoStyle"
      playsinline
      preload="metadata"
      @play="onPlay"
      @pause="onPause"
      @ended="onEnded"
      @timeupdate="onTimeUpdate"
      @durationchange="onDurationChange"
      @loadstart="onLoadStart"
      @emptied="onEmptied"
      @loadedmetadata="onLoadedMetadata"
      @progress="updateBuffered"
      @waiting="onBuffering"
      @stalled="onBuffering"
      @suspend="onSuspend"
      @playing="onPlaying"
      @canplay="loading = false"
      @seeked="onSeeked"
      @volumechange="onVolumeChange"
      @ratechange="onRateChange"
      @enterpictureinpicture="pip = true"
      @leavepictureinpicture="pip = false"
      @error="onVideoError"
    ></video>

    <!-- 实时 HDR、插帧：盖在视频上重画一遍（画好第一帧才显示），比例 / 旋转 / 镜像跟视频一样 -->
    <canvas v-if="hdrActive || smoothActive" v-show="canvasShown" ref="canvasRef" class="vp-canvas" :style="videoStyle" aria-hidden="true"></canvas>

    <!-- 网页里没法改屏幕亮度：调暗用一层黑色蒙版 -->
    <div v-if="darkness > 0" class="vp-dim" :style="{ opacity: darkness }" aria-hidden="true"></div>

    <div v-if="shownSubLines.length" class="vp-subs" :class="[`vp-subs--edge-${subPrefs.subEdge}`, { 'vp-subs--tuning': panel === 'subtitleStyle' }]" :style="subStyle" aria-live="off">
      <div v-for="(line, i) in shownSubLines" :key="i" class="vp-sub-line">{{ line }}</div>
    </div>

    <!-- 点击层：鼠标单击播放 / 暂停、双击全屏；触屏手势交给 useTouchGestures。
         鼠标用 click 而不是 pointerup：iOS Safari 只把 click/touchend 算作用户手势 -->
    <div
      class="vp-surface"
      @pointerdown="onSurfacePointerDown"
      @pointermove="gestures.onPointerMove"
      @pointerup="gestures.onPointerUp"
      @pointercancel="gestures.onPointerCancel"
      @click="onSurfaceClick"
      @dblclick="onSurfaceDblClick"
      @contextmenu="onSurfaceContextMenu"
    ></div>

    <div v-if="loading && hasSource && !hud" class="vp-spinner" aria-hidden="true"></div>

    <button
      v-if="!playing && !loading && hasSource && !locked && !hud && !scrubbing"
      type="button"
      class="vp-big-play"
      aria-label="播放"
      @click="togglePlay"
    >
      <PlayerIcon name="play" />
    </button>

    <transition name="vp-fade">
      <div v-if="feedback && !hud" :key="feedbackKey" class="vp-feedback">{{ feedback }}</div>
    </transition>

    <!-- 手势 / 长按倍速的中央提示 -->
    <div v-if="hud" class="vp-hud" :class="`vp-hud--${hud.type}`" aria-hidden="true">
      <template v-if="hud.type === 'seek'">
        <!-- 缩略图用进度条上的那张 -->
        <div class="vp-hud-time">{{ formatTime(hud.time) }} / {{ formatTime(hud.duration) }}</div>
        <div class="vp-hud-delta">{{ hud.delta >= 0 ? '+' : '-' }}{{ formatTime(Math.abs(hud.delta)) }}</div>
      </template>
      <template v-else-if="hud.type === 'press'">
        <div class="vp-hud-press"><PlayerIcon name="forward" /> {{ hud.rate }}x 倍速播放中</div>
        <div v-if="hud.rates" class="vp-hud-rates">
          <span v-for="r in hud.rates" :key="r" :class="{ on: r === hud.rate }">{{ r }}x</span>
        </div>
      </template>
      <template v-else>
        <PlayerIcon :name="hud.type === 'brightness' ? 'brightness' : hud.value === 0 ? 'mute' : hud.value < 0.5 ? 'volumeLow' : 'volume'" class="vp-hud-icon" />
        <div class="vp-hud-bar"><i :style="{ width: `${hud.value * 100}%` }"></i></div>
        <span class="vp-hud-value">{{ Math.round(hud.value * 100) }}</span>
      </template>
    </div>

    <div class="vp-shade vp-shade--top" aria-hidden="true"></div>
    <div class="vp-shade vp-shade--bottom" aria-hidden="true"></div>

    <!-- 顶部：全屏时的状态栏（时间 / 标题 / 电量）+ 工具按钮 -->
    <div class="vp-top" @pointerdown="wake" @dblclick.stop>
      <div v-if="fullscreen" class="vp-status">
        <span class="vp-status-clock">{{ clock }}<em v-if="netSpeed">{{ netSpeed }}</em></span>
        <span class="vp-status-title">{{ displayTitle }}</span>
        <span v-if="battery" class="vp-status-battery" :class="{ 'vp-status-battery--low': battery.level < 0.2 && !battery.charging }">
          {{ Math.round(battery.level * 100) }}%
          <i :style="{ '--level': `${battery.level * 100}%` }"></i>
        </span>
        <span v-else></span>
      </div>
      <div class="vp-toolbar">
        <div class="vp-group">
          <button v-if="fullscreen" type="button" class="vp-btn" title="退出全屏" @click="toggleFullscreen"><PlayerIcon name="close" /></button>
          <button v-if="castAvailable" type="button" class="vp-btn" title="投屏" @click="startCast"><PlayerIcon name="cast" /></button>
          <button type="button" class="vp-btn" :title="`画面比例：${aspectLabel}`" @click="cycleAspect"><PlayerIcon name="aspect" /></button>
          <button type="button" class="vp-btn" :title="rotateTitle" @click="rotateAction"><PlayerIcon name="rotate" /></button>
          <span v-if="!fullscreen && displayTitle && !compact" class="vp-inline-title">{{ displayTitle }}</span>
        </div>
        <div class="vp-group">
          <button v-if="pipAvailable" type="button" class="vp-btn" :class="{ 'vp-btn--on': pip }" title="小窗播放 (P)" @click="pipAction"><PlayerIcon name="pip" /></button>
          <button v-if="miniAvailable" type="button" class="vp-btn" title="置顶小窗：在单独的置顶窗口里接着播放" @click="openMiniWindow"><PlayerIcon name="mini" /></button>
          <button type="button" class="vp-btn" title="截图" @click="captureFrame"><PlayerIcon name="camera" /></button>
          <button type="button" class="vp-btn vp-btn--speed" :class="{ 'vp-btn--on': panel === 'speed' }" title="倍速" @click="openPanel('speed')">
            <PlayerIcon name="speed" />
            <small v-if="rate !== 1">{{ rate }}x</small>
          </button>
        </div>
      </div>
    </div>

    <!-- 底部控制区 -->
    <div class="vp-controls" @pointerdown="wake" @pointerup.stop @dblclick.stop>
      <div class="vp-row vp-row--meta">
        <div class="vp-chips">
          <span v-for="chip in infoChips" :key="chip">{{ chip }}</span>
        </div>
        <div class="vp-group">
          <button type="button" class="vp-btn" :class="{ 'vp-btn--on': panel === 'audio' }" title="音轨" @click="openPanel('audio')"><PlayerIcon name="music" /></button>
          <button type="button" class="vp-btn" :class="{ 'vp-btn--on': panel === 'subtitle' || panel === 'subtitleStyle' || Boolean(activeSub) }" title="字幕（C 键开关）" @click="openPanel('subtitle')"><PlayerIcon name="subtitle" /></button>
          <button type="button" class="vp-btn" :class="{ 'vp-btn--on': panel === 'mode' }" :title="`播放模式：${modeLabel}`" @click="openPanel('mode')"><PlayerIcon :name="modeIcon" /></button>
          <button type="button" class="vp-btn" :class="{ 'vp-btn--on': panel && !['speed', 'playlist', 'quality', 'audio', 'subtitle', 'subtitleStyle', 'mode'].includes(panel) }" title="更多" @click="openPanel('more')"><PlayerIcon name="more" /></button>
        </div>
      </div>

      <div class="vp-row vp-row--progress">
        <span class="vp-time">{{ formatTime(shownTime) }}</span>
        <div
          ref="trackRef"
          class="vp-progress"
          :class="{ 'vp-progress--drag': scrubbing }"
          @pointerdown="onScrubStart"
          @pointermove="onTrackHover"
          @pointerleave="onTrackLeave"
        >
          <div class="vp-progress-rail">
            <div class="vp-progress-buffer" :style="{ width: `${bufferedRatio * 100}%` }"></div>
            <div class="vp-progress-played" :style="{ width: `${playedRatio * 100}%` }"></div>
            <i v-if="skipMarks.intro" class="vp-progress-mark" :style="{ left: `${skipMarks.intro}%` }"></i>
            <i v-if="skipMarks.outro" class="vp-progress-mark" :style="{ left: `${skipMarks.outro}%` }"></i>
            <div class="vp-progress-thumb" :style="{ left: `${playedRatio * 100}%` }"></div>
          </div>
          <!-- 预览图：本地视频用后端截的图（以前生成过雪碧图的用雪碧图）；其它来源鼠标悬停时用第二个 video 跳帧 -->
          <div v-show="previewVisible" class="vp-preview" :style="{ left: `${previewLeft}px`, width: `${previewBox.w}px`, height: `${previewBox.h}px`, '--preview-font': `${previewFont}px` }" aria-hidden="true">
            <div v-if="storyboardReady" class="vp-preview-sprite" :style="storyboardStyleAt(previewRatio * duration, previewBox.w)"></div>
            <img v-else-if="shownFrame" class="vp-preview-frame" :src="shownFrame.url" alt="">
            <video
              v-show="!storyboardReady && !framesMode"
              ref="previewRef"
              class="vp-preview-video"
              :class="{ 'vp-preview-video--ready': previewReady }"
              muted
              playsinline
              preload="metadata"
              disablepictureinpicture
              @loadedmetadata="onPreviewLoaded"
              @seeked="onPreviewSeeked"
              @error="onPreviewError"
            ></video>
            <span class="vp-preview-time">{{ formatTime(previewRatio * duration) }}</span>
          </div>
          <div
            v-if="hoverRatio >= 0 && duration && !previewVisible"
            class="vp-progress-tip"
            :style="{ left: `${hoverRatio * 100}%` }"
          >
            {{ formatTime(hoverRatio * duration) }}
          </div>
        </div>
        <span class="vp-time">{{ formatTime(duration) }}</span>
      </div>

      <div class="vp-row vp-row--main">
        <div class="vp-group vp-group--side">
          <button v-if="isTouch" type="button" class="vp-btn" title="锁定" @click="toggleLock"><PlayerIcon name="lock" /></button>
          <div v-else class="vp-volume">
            <button type="button" class="vp-btn" :title="muted ? '取消静音 (M)' : '静音 (M)'" @click="toggleMute">
              <PlayerIcon :name="muted || volume === 0 ? 'mute' : volume < 0.5 ? 'volumeLow' : 'volume'" />
            </button>
            <input
              class="vp-volume-slider"
              type="range"
              min="0"
              max="1"
              step="0.02"
              :value="muted ? 0 : volume"
              :style="{ '--vp-fill': `${(muted ? 0 : volume) * 100}%` }"
              aria-label="音量"
              @input="setVolume(Number($event.target.value))"
            />
          </div>
          <span class="vp-compact-time">{{ formatTime(shownTime) }} / {{ formatTime(duration) }}</span>
        </div>

        <div class="vp-group vp-group--center">
          <button type="button" class="vp-btn vp-btn--transport" :disabled="!hasPrev" title="上一集" @click="emit('prev')"><PlayerIcon name="prev" /></button>
          <button type="button" class="vp-btn vp-btn--transport vp-btn--step" :title="`快退 ${seekStep} 秒 (←)`" @click="seekBy(-seekStep)">
            <PlayerIcon name="back10" />
          </button>
          <button type="button" class="vp-btn vp-btn--main" :title="playing ? '暂停 (空格)' : '播放 (空格)'" @click="togglePlay">
            <PlayerIcon :name="playing ? 'pause' : 'play'" />
          </button>
          <button type="button" class="vp-btn vp-btn--transport vp-btn--step" :title="`快进 ${seekStep} 秒 (→)`" @click="seekBy(seekStep)">
            <PlayerIcon name="fwd10" />
          </button>
          <button type="button" class="vp-btn vp-btn--transport" :disabled="!hasNext" title="下一集" @click="emit('next')"><PlayerIcon name="next" /></button>
        </div>

        <div class="vp-group vp-group--side vp-group--end">
          <button v-if="qualityOptions.length > 1" type="button" class="vp-btn vp-btn--text" title="画质" @click="openPanel('quality')">
            {{ qualityOptions[currentQuality]?.name || '画质' }}
          </button>
          <button v-if="episodes.length > 1" type="button" class="vp-btn" :class="{ 'vp-btn--on': panel === 'playlist' }" title="选集" @click="openPanel('playlist')"><PlayerIcon name="playlist" /></button>
          <template v-if="compact && !extrasInMore">
          <button type="button" class="vp-btn" :class="{ 'vp-btn--on': panel === 'audio' }" title="音轨" @click="openPanel('audio')"><PlayerIcon name="music" /></button>
          <button type="button" class="vp-btn" :class="{ 'vp-btn--on': panel === 'subtitle' || panel === 'subtitleStyle' || Boolean(activeSub) }" title="字幕（C 键开关）" @click="openPanel('subtitle')"><PlayerIcon name="subtitle" /></button>
          <button type="button" class="vp-btn" :class="{ 'vp-btn--on': panel === 'mode' }" :title="`播放模式：${modeLabel}`" @click="openPanel('mode')"><PlayerIcon :name="modeIcon" /></button>
          </template>
          <button type="button" class="vp-btn vp-compact-only" title="更多" @click="openPanel('more')"><PlayerIcon name="more" /></button>
          <button type="button" class="vp-btn" :title="fullscreen ? '退出全屏 (F)' : '全屏 (F)'" @click="toggleFullscreen">
            <PlayerIcon :name="fullscreen ? 'exitFullscreen' : 'fullscreen'" />
          </button>
        </div>
      </div>
    </div>

    <!-- 锁定后只留一个解锁按钮 -->
    <button v-if="locked" type="button" class="vp-lock-float" title="解锁" @click.stop="toggleLock" @pointerup.stop>
      <PlayerIcon name="unlock" />
    </button>

    <transition name="vp-panel">
      <div v-if="panel" class="vp-panel-wrap" :class="{ 'vp-panel-wrap--top': panel === 'speed' }" @pointerdown.self="closePanel" @click.self="closePanel">
        <PlayerPanel />
      </div>
    </transition>

    <input ref="subFileRef" type="file" accept=".srt,.vtt,.ass,.ssa,text/vtt" hidden @change="onSubFileChosen">
  </div>
</template>

<script setup>
/**
 * 自定义视频播放器（替代原生 controls）。
 *
 * 播放源的装载（hls.js / 直链）仍由 useVideoPlayback 负责：组件挂载后通过 element 事件
 * 把内部 <video> 交给页面，页面再赋给 useVideoPlayback 的 videoPlayer。
 *
 * 版式参考常见的安卓本地播放器：顶部工具（投屏 / 比例 / 旋转 / 小窗 / 截图 / 倍速），
 * 底部左侧视频参数、右侧音轨 / 字幕 / 更多，进度条两侧时间，下排锁定 + 上一集 / 快退 / 播放 / 快进 / 下一集 + 选集 / 全屏。
 * 「更多」里：视频信息、播放模式、片头片尾、画质增强（HDR、插帧）、画面（比例 / 旋转 / 镜像）、字幕、音轨、定时关闭、更多设置。
 * 触屏手势见 player/useTouchGestures.js；在安卓版外壳里亮度 / 音量 / 方向 / 小窗走原生接口。
 */
import { BUFFER_OPTIONS, PLAYER_PREF_KEY, PLAYER_PREFS_EVENT, SUBTITLE_DEFAULTS, pickSubtitlePrefs } from './player/playerPrefs'
import { computed, onBeforeUnmount, onDeactivated, onMounted, provide, reactive, ref, shallowRef, watch } from 'vue'
import { hidesMedia } from '@/runtime/appLock'
import { desktopReady, openDesktopMiniPlayer, openLocalItem, openNvidiaApp, openWindowsDisplaySettings } from '@/runtime/desktopShell'
import { androidPlayer, isAndroidShell } from '@/runtime/androidShell'
// 原生播放器：iOS App 或安卓外壳（两边同一套消息）
import { hasNativePlayer, nativePost, onHostEvent } from '@/runtime/nativeHost'
import { readPosition, savePosition, syncPositions } from '@/runtime/playbackPositions'
import { useForeground } from '@/composables/useForeground'
import PlayerIcon from './player/PlayerIcon.vue'
import PlayerPanel from './player/PlayerPanel.vue'
import { HDR_LEVELS, hdrAvailable, hdrUnavailableReason } from './player/hdrVideo'
import { smoothAvailable, smoothUnavailableReason } from './player/smoothVideo'
import { useVideoCanvas } from './player/videoCanvas'
import { hdrScreen, rtxGpuName, rtxStatus, srSwitch } from './player/rtxVideo'
import { useNativeInline } from './player/nativeInline'
import { useTouchGestures } from './player/useTouchGestures'
import { activeCues, assFonts, cueText, parseSubtitles, pickDefaultSubtitle, readSubtitleFile } from './player/subtitles'

const props = defineProps({
  /** 断点续播的存储键（区分视频与集数）；为空则不记忆进度 */
  storageKey: { type: String, default: '' },
  /** 片头片尾等「整部视频共用」设置的键，默认取 storageKey 去掉最后一段（集数） */
  seriesKey: { type: String, default: '' },
  qualityOptions: { type: Array, default: () => [] },
  currentQuality: { type: Number, default: 0 },
  hasPrev: { type: Boolean, default: false },
  hasNext: { type: Boolean, default: false },
  /** 选集面板：[{ index, name, label? }] */
  episodes: { type: Array, default: () => [] },
  // 标题后面要不要带上第几集；播放列表里每个视频有自己的标题，不用带
  titleSuffix: { type: Boolean, default: true },
  // 正在放的文件名，iOS App 按它选播放内核
  fileName: { type: String, default: '' },
  /** 正在放的视频，原生详情页据此跟着换 */
  videoId: { type: String, default: '' },
  currentEpisode: { type: Number, default: 0 },
  /** 系统媒体控制（媒体键、Win11 音量弹窗）里显示的标题 / 演员 / 封面；全屏时顶部也显示标题 */
  mediaTitle: { type: String, default: '' },
  mediaArtist: { type: String, default: '' },
  mediaArtwork: { type: String, default: '' },
  /** 桌面端置顶小窗里使用：精简版式，不再显示「置顶小窗」按钮 */
  miniMode: { type: Boolean, default: false }
})

const emit = defineEmits(['element', 'error', 'change-quality', 'prev', 'next', 'watch', 'select-episode'])

const RATES = [0.5, 0.75, 1, 1.25, 1.5, 2, 3, 4]
const PRESS_RATES = [1.5, 2, 3, 4]
const ASPECTS = [
  { value: 'fit', label: '适应' },
  { value: 'fill', label: '填充' },
  { value: 'stretch', label: '拉伸' },
  { value: '16:9', label: '16:9' },
  { value: '4:3', label: '4:3' },
  { value: '21:9', label: '21:9' },
  { value: '1:1', label: '1:1' }
]
const PREF_KEY = PLAYER_PREF_KEY
const SKIP_PREFIX = 'ultimate.player.skip:'
const IDLE_MS = 2600
const RESUME_MIN_SECONDS = 10
const RESUME_TAIL_SECONDS = 15
// 观看时长：按真实经过的时间累计（倍速不多算、拖进度不算），攒够一段就通过 watch 事件交给页面上报
const WATCH_FLUSH_SECONDS = 20
const WATCH_MAX_TICK_SECONDS = 2
let watchAccum = 0
let watchLastTick = 0

function tickWatch() {
  const el = videoRef.value
  const now = performance.now()
  if (el && !el.paused && !el.ended && !scrubbing.value && watchLastTick) {
    const delta = (now - watchLastTick) / 1000
    if (delta > 0 && delta <= WATCH_MAX_TICK_SECONDS) watchAccum += delta
  }
  watchLastTick = now
  if (watchAccum >= WATCH_FLUSH_SECONDS) flushWatch()
}

function flushWatch() {
  const seconds = Math.floor(watchAccum)
  if (seconds < 1) return
  watchAccum -= seconds
  emit('watch', seconds)
}

const rootRef = ref(null)
const videoRef = ref(null)
const canvasRef = ref(null)
const trackRef = ref(null)
const subFileRef = ref(null)

const playing = ref(false)
const loading = ref(false)
const currentTime = ref(0)
const duration = ref(0)
const bufferedEnd = ref(0)
const volume = ref(1)
const muted = ref(false)
const rate = ref(1)
const tempRate = ref(null)
const fullscreen = ref(false)
const pip = ref(false)
const idle = ref(false)
const panel = ref('')
const panelFromMore = ref(false)
const scrubbing = ref(false)
const hoverRatio = ref(-1)
const feedback = ref('')
const feedbackKey = ref(0)
const hasSource = ref(false)
const locked = ref(false)
const rootSize = ref({ w: 0, h: 0 })
const naturalSize = ref({ w: 0, h: 0 })

// 偏好（localStorage 记住）
const playMode = ref('next')
const hoverPreview = ref(true)
const showInfo = ref(true)
const gesturesOn = ref(true)
// 在设置页里改，只有 App 的原生播放器用
const bufferAhead = ref('auto')
const meteredFollow = ref(false)
const pressRate = ref(2)
const seekStep = ref(10)
const aspect = ref('fit')
const hdrOn = ref(false)
const hdrLevel = ref('standard')
const smoothOn = ref(false)
const subPrefs = ref({ ...SUBTITLE_DEFAULTS })

// 当前视频的临时设置
const rotation = ref(0)
const mirror = ref(false)
const webBrightness = ref(1)

const isTouch = typeof window !== 'undefined' && (window.matchMedia?.('(pointer: coarse)').matches || isAndroidShell)
const pipSupported = typeof document !== 'undefined' && document.pictureInPictureEnabled === true
const androidPip = androidPlayer.available && androidPlayer.pipSupported()
const pipAvailable = (pipSupported && !isAndroidShell) || androidPip

// 左右滑拖进度时，进度条和时间跟着手指走（松手才真正跳）
const swipeSeek = computed(() => (gestures.hud.value?.type === 'seek' ? gestures.hud.value : null))
const shownTime = computed(() => swipeSeek.value?.time ?? currentTime.value)
const playedRatio = computed(() => (duration.value ? Math.min(1, shownTime.value / duration.value) : 0))
const bufferedRatio = computed(() => (duration.value ? Math.min(1, bufferedEnd.value / duration.value) : 0))
const compact = computed(() => props.miniMode || (!fullscreen.value && rootSize.value.w > 0 && rootSize.value.w < 600))
// 音轨 / 字幕 / 播放模式直接放在右下角；播放器窄到放不下时才收进「更多」
const extrasInMore = computed(() => compact.value
  && rootSize.value.w < 340 + (props.qualityOptions.length > 1 ? 64 : 0))
const modeIcon = computed(() => ({ next: 'order', loop: 'loopOne', pause: 'playOnce' }[playMode.value]))
const modeLabel = computed(() => ({ next: '顺序播放', loop: '单集循环', pause: '播完暂停' }[playMode.value]))
const displayTitle = computed(() => {
  const ep = props.episodes.find((item) => item.index === props.currentEpisode)
  const suffix = ep && props.titleSuffix && props.episodes.length > 1 ? ` · ${ep.label || `P${ep.index}`}` : ''
  return `${props.mediaTitle || ''}${suffix}`
})

let idleTimer = 0
let feedbackTimer = 0
let lastSavedAt = 0
let lastKnownTime = 0
let lastLoadedKey = ''
// iOS App：正在用原生播放器放，以及放到了哪
let nativeOn = false
// 原生播放器正盖在这个位置上：网页这边的画面和按钮都收起来
const nativeShown = ref(false)
const inline = useNativeInline(rootRef)
let nativeTime = 0
let nativeKey = ''
// 交给原生播放器后从 <video> 上拿下来的地址（见 parkSource）
let parkedSrc = ''
// 原生播放器关了以后放回去的地址：还没加载，再点播放才会下（见 restoreSource）
let restingSrc = ''
let lastPointerType = ''
let lastTouchAt = 0

// ---------- 偏好

function readPrefs() {
  try {
    return JSON.parse(localStorage.getItem(PREF_KEY) || '{}') || {}
  } catch (_) {
    return {}
  }
}

function writePrefs() {
  try {
    localStorage.setItem(PREF_KEY, JSON.stringify({
      volume: volume.value,
      muted: muted.value,
      rate: rate.value,
      playMode: playMode.value,
      hoverPreview: hoverPreview.value,
      showInfo: showInfo.value,
      gestures: gesturesOn.value,
      pressRate: pressRate.value,
      seekStep: seekStep.value,
      aspect: aspect.value,
      hdr: hdrOn.value,
      hdrLevel: hdrLevel.value,
      smooth: smoothOn.value,
      bufferAhead: bufferAhead.value,
      meteredFollow: meteredFollow.value,
      ...subPrefs.value
    }))
  } catch (_) {
    // 存储不可用时忽略
  }
}

function applyPrefs() {
  const prefs = readPrefs()
  if (Number.isFinite(prefs.volume)) volume.value = Math.max(0, Math.min(1, prefs.volume))
  muted.value = Boolean(prefs.muted)
  if (RATES.includes(prefs.rate)) rate.value = prefs.rate
  if (['next', 'loop', 'pause'].includes(prefs.playMode)) playMode.value = prefs.playMode
  else if (prefs.autoNext === false) playMode.value = 'pause' // 旧版「自动连播」开关
  if (typeof prefs.hoverPreview === 'boolean') hoverPreview.value = prefs.hoverPreview
  if (typeof prefs.showInfo === 'boolean') showInfo.value = prefs.showInfo
  if (typeof prefs.gestures === 'boolean') gesturesOn.value = prefs.gestures
  if (PRESS_RATES.includes(prefs.pressRate)) pressRate.value = prefs.pressRate
  if ([5, 10, 15, 30].includes(prefs.seekStep)) seekStep.value = prefs.seekStep
  if (ASPECTS.some((a) => a.value === prefs.aspect)) aspect.value = prefs.aspect
  hdrOn.value = Boolean(prefs.hdr)
  if (HDR_LEVELS[prefs.hdrLevel]) hdrLevel.value = prefs.hdrLevel
  smoothOn.value = Boolean(prefs.smooth)
  bufferAhead.value = BUFFER_OPTIONS.some((o) => o.value === prefs.bufferAhead) ? prefs.bufferAhead : 'auto'
  meteredFollow.value = prefs.meteredFollow === true
  subPrefs.value = pickSubtitlePrefs(prefs)
}

// 系统设置页改了播放器偏好
function onPrefsChanged() {
  applyPrefs()
  const el = videoRef.value
  if (el) el.playbackRate = rate.value
}

function setPref(key, value) {
  const refs = { pressRate, seekStep, aspect, playMode }
  if (refs[key]) refs[key].value = value
  writePrefs()
}

function togglePref(key) {
  const refs = { hoverPreview, showInfo, gestures: gesturesOn }
  const target = refs[key]
  if (!target) return
  target.value = !target.value
  writePrefs()
  if (key === 'hoverPreview') onHoverPreviewToggled()
}

// ---------- 断点续播

/** 存进度用：换集途中放的还是上一集，位置要记在上一集上 */
function progressKey() {
  return props.storageKey && (nativeOn ? nativeKey : lastLoadedKey || props.storageKey)
}

function readProgress() {
  return readPosition(props.storageKey)
}

// 正在从电脑取别的设备看到哪里：取到之前不存，免得用旧位置盖掉
let pullingKey = ''
let pulling = null

function pullProgress() {
  const key = props.storageKey
  if (!key || pullingKey === key) return
  const before = readPosition(key)
  pullingKey = key
  const task = syncPositions([key]).finally(() => {
    if (pulling !== task) return
    pullingKey = ''
    applyPulled(key, before)
  })
  pulling = task
}

/** 别的设备看到了别处：这边还停在原来的位置（没接着放、没拖动过）就跟过去 */
function applyPulled(key, before) {
  const el = videoRef.value
  const now = readPosition(key)
  if (!el || now === before || props.storageKey !== key || !duration.value) return
  if (nativeOn ? nativeKey !== key : (lastLoadedKey !== key || el.readyState < 1)) return
  const at = nativeOn ? nativeTime : el.currentTime
  if (Math.abs(at - before) > 5 && Math.abs(at - (skip.value.enabled ? skip.value.intro : 0)) > 5) return
  seekTo(now)
  if (now) flash(`从 ${formatTime(now)} 继续播放`)
}

function saveProgress(force = false) {
  const key = progressKey()
  const el = videoRef.value
  if (!key || key === pullingKey || !el || !duration.value) return
  // 正在换成另一个视频，位置已经清零了
  if (!nativeOn && el.readyState < 1) return
  const now = Date.now()
  if (!force && now - lastSavedAt < 3000) return
  lastSavedAt = now
  const time = nativeOn ? nativeTime : el.currentTime
  savePosition(key, time < RESUME_MIN_SECONDS || time > duration.value - RESUME_TAIL_SECONDS ? 0 : time, force)
}

// ---------- 工具

function formatTime(value) {
  const total = Math.max(0, Math.floor(Number(value) || 0))
  const h = Math.floor(total / 3600)
  const m = Math.floor((total % 3600) / 60)
  const s = total % 60
  const mm = String(m).padStart(h ? 2 : 1, '0')
  return `${h ? `${h}:` : ''}${mm}:${String(s).padStart(2, '0')}`
}

function flash(text) {
  if (nativeOn) nativePost('player.flash', { text })
  feedback.value = text
  feedbackKey.value += 1
  clearTimeout(feedbackTimer)
  feedbackTimer = setTimeout(() => { feedback.value = '' }, 1000)
}

function wake() {
  idle.value = false
  clearTimeout(idleTimer)
  idleTimer = setTimeout(() => { idle.value = true }, IDLE_MS)
}

function hideControls() {
  clearTimeout(idleTimer)
  idle.value = true
}

// iOS 点一下之后会补发假的鼠标事件，不能当成鼠标移动 / 移出
const isGhostMouse = () => Date.now() - lastTouchAt < 1500

function onRootPointerMove(event) {
  if (event.pointerType === 'mouse' && !isGhostMouse()) wake()
}

function onPointerLeave(event) {
  // 触屏抬起手指时浏览器也会发 pointerleave：只有真正的鼠标移出才立即隐藏，触屏交给空闲计时器
  if (event && event.pointerType && event.pointerType !== 'mouse') return
  if (isGhostMouse()) return
  if (!scrubbing.value && !panel.value) hideControls()
}

const rootClasses = computed(() => ({
  'vp--idle': idle.value && (playing.value || isTouch) && !panel.value && !scrubbing.value && !hud.value,
  'vp--fullscreen': fullscreen.value,
  'vp--paused': !playing.value,
  'vp--compact': compact.value,
  'vp--touch': isTouch,
  'vp--locked': locked.value,
  'vp--native': nativeShown.value
}))

// ---------- 播放控制

function elementHasSource(el) {
  return Boolean(el && (el.currentSrc || el.getAttribute('src') || el.srcObject))
}

function togglePlay() {
  const el = videoRef.value
  // iOS 不预载元数据，loadedmetadata 要等开始播放才来，所以按「设置了播放源」判断
  if (!el || !(hasSource.value || elementHasSource(el))) return
  // App 里直接交给原生播放器：网页放不了 mkv 等格式，先 play() 会失败
  if ((el.paused || el.ended) && openNative()) return
  if (el.paused || el.ended) {
    loading.value = true
    el.play().catch((error) => {
      loading.value = false
      if (error?.name === 'NotAllowedError') flash('点击播放按钮开始播放')
    })
  } else {
    el.pause()
  }
  wake()
}

function seekTo(time, showFeedback = false) {
  const el = videoRef.value
  if (!el || !duration.value) return
  const target = Math.max(0, Math.min(duration.value - 0.1, time))
  // 源还没加载（原生播放器刚关）：记下来，再点播放从这里开始
  if (el.readyState) el.currentTime = target
  else nativeTime = target
  currentTime.value = target
  if (showFeedback) flash(formatTime(target))
}

function seekBy(delta) {
  const el = videoRef.value
  if (!el) return
  seekTo((el.readyState ? el.currentTime : currentTime.value) + delta)
  flash(`${delta > 0 ? '快进' : '快退'} ${Math.abs(delta)} 秒`)
}

function setVolume(value) {
  const el = videoRef.value
  const next = Math.max(0, Math.min(1, value))
  if (el) {
    el.volume = next
    el.muted = next === 0
  }
  volume.value = next
  muted.value = next === 0
}

function changeVolumeBy(delta) {
  setVolume((muted.value ? 0 : volume.value) + delta)
  flash(`音量 ${Math.round(volume.value * 100)}%`)
}

function toggleMute() {
  const el = videoRef.value
  if (!el) return
  if (el.muted || el.volume === 0) {
    el.muted = false
    if (el.volume === 0) el.volume = 0.5
  } else {
    el.muted = true
  }
  flash(el.muted ? '已静音' : `音量 ${Math.round(el.volume * 100)}%`)
}

function onVolumeChange() {
  const el = videoRef.value
  if (!el) return
  volume.value = el.volume
  muted.value = el.muted
  writePrefs()
}

function setRate(value) {
  const el = videoRef.value
  rate.value = value
  if (el && tempRate.value == null) el.playbackRate = value
  writePrefs()
  flash(`${value}x 倍速`)
}

function onRateChange() {
  // 长按临时倍速期间不改记住的倍速
  if (tempRate.value == null) rate.value = videoRef.value?.playbackRate || 1
}

/** 长按 / 按住 → 键：临时倍速；传 null 恢复。 */
function setTempRate(value) {
  const el = videoRef.value
  if (!el) return
  if (value == null) {
    tempRate.value = null
    el.playbackRate = rate.value
    return
  }
  tempRate.value = value
  el.playbackRate = value
}

function stepRate(direction) {
  const index = RATES.indexOf(rate.value)
  const next = RATES[Math.max(0, Math.min(RATES.length - 1, (index < 0 ? 2 : index) + direction))]
  setRate(next)
}

function setPlayMode(value) {
  playMode.value = value
  writePrefs()
  flash(modeLabel.value)
}

function openPanel(name, fromMore = false) {
  if (panel.value === name && !fromMore) {
    closePanel()
    return
  }
  panel.value = name
  panelFromMore.value = fromMore
  if (name === 'info' || name === 'audio' || name === 'subtitle') loadMediaInfo(previewSrc.value)
  wake()
}

function closePanel() {
  panel.value = ''
  wake()
}

let pageFullscreen = false

function setPageFullscreen(on) {
  const root = rootRef.value
  if (!root || pageFullscreen === on) return
  if (on) {
    root.setAttribute('popover', 'manual')
    try {
      root.showPopover()
    } catch (_) {
      root.removeAttribute('popover')
      videoRef.value?.webkitEnterFullscreen?.()
      return
    }
  } else {
    // 去掉属性时浏览器会自动收起 popover
    root.removeAttribute('popover')
  }
  pageFullscreen = on
  onFullscreenChange()
}

// 页面被缓存（右滑返回）时播放器已离开文档，不收起的话再进来会是隐藏的
onDeactivated(() => setPageFullscreen(false))

async function enterFullscreen() {
  const root = rootRef.value
  if (!root || document.fullscreenElement || pageFullscreen) return
  // iPhone 没有元素全屏：用 popover 把播放器放到最顶层铺满页面，自己的控制栏和手势都还在
  if (typeof root.requestFullscreen !== 'function' && typeof root.showPopover === 'function') {
    setPageFullscreen(true)
    return
  }
  try {
    await root.requestFullscreen({ navigationUI: 'hide' })
  } catch (_) {
    // 部分 WebView 不支持全屏 API，退回到原生视频全屏
    videoRef.value?.webkitEnterFullscreen?.()
  }
}

// ---------- 手机横过来进全屏，转回来退出。平板常横着用，不跟着转；安卓 / iOS App 的原生播放器自己处理

const isPhone = isTouch && typeof screen !== 'undefined' && Math.min(screen.width, screen.height) < 600
const screenOrientation = typeof screen !== 'undefined' && screen.orientation?.addEventListener ? screen.orientation : null
/** 这次全屏是转屏进来的：不锁方向，转回来才收得到 */
let rotatedIn = false

function screenIsLandscape() {
  if (screenOrientation) return String(screenOrientation.type).startsWith('landscape')
  return Math.abs(Number(window.orientation) || 0) === 90
}

async function onScreenRotate() {
  if (nativeOn || props.miniMode) return
  if (!screenIsLandscape()) {
    if (rotatedIn && fullscreen.value) await toggleFullscreen()
    return
  }
  if (fullscreen.value || !playing.value || !rootRef.value?.getClientRects().length) return
  rotatedIn = true
  await enterFullscreen()
  if (!pageFullscreen && !document.fullscreenElement) rotatedIn = false
}

async function toggleFullscreen() {
  if (pageFullscreen) {
    setPageFullscreen(false)
  } else if (document.fullscreenElement) {
    try { await document.exitFullscreen() } catch (_) { /* 忽略 */ }
  } else {
    await enterFullscreen()
  }
}

// ---------- 画面：比例 / 旋转 / 镜像

const aspectLabel = computed(() => ASPECTS.find((a) => a.value === aspect.value)?.label || '适应')

function setAspect(value) {
  aspect.value = value
  writePrefs()
  flash(`画面比例：${aspectLabel.value}`)
}

function cycleAspect() {
  const order = ['fit', 'fill', 'stretch', '16:9', '4:3']
  const index = order.indexOf(aspect.value)
  setAspect(order[(index + 1) % order.length])
}

function rotatePicture(step) {
  rotation.value = ((rotation.value + step) % 360 + 360) % 360
  flash(rotation.value ? `画面旋转 ${rotation.value}°` : '画面已复原')
}

function toggleMirror() {
  mirror.value = !mirror.value
  flash(mirror.value ? '左右镜像' : '取消镜像')
}

function resetPicture() {
  rotation.value = 0
  mirror.value = false
}

function parseRatio(value) {
  const match = String(value).match(/^(\d+):(\d+)$/)
  return match ? Number(match[1]) / Number(match[2]) : 0
}

// 视频框（旋转前）的尺寸和缩放方式
const pictureBox = computed(() => {
  const { w: W, h: H } = rootSize.value
  const rotated = rotation.value % 180 !== 0
  const fw = rotated ? H : W
  const fh = rotated ? W : H
  let bw = fw
  let bh = fh
  let fit = 'contain'
  const ratio = parseRatio(aspect.value)
  if (aspect.value === 'fill') fit = 'cover'
  else if (aspect.value === 'stretch') fit = 'fill'
  else if (ratio) {
    fit = 'fill'
    if (fw / fh > ratio) bw = fh * ratio
    else bh = fw / ratio
  }
  return { bw, bh, fit, rotated }
})

// 画面实际占多少屏幕像素（旋转前）
const shownSize = computed(() => {
  const { w, h } = naturalSize.value
  const { bw, bh, fit } = pictureBox.value
  if (!w || !h || !bw || !bh) return { w: 0, h: 0 }
  const dpr = window.devicePixelRatio || 1
  if (fit === 'fill') return { w: bw * dpr, h: bh * dpr }
  const scale = (fit === 'cover' ? Math.max : Math.min)(bw / w, bh / h) * dpr
  return { w: w * scale, h: h * scale }
})

const videoStyle = computed(() => {
  const { w: W, h: H } = rootSize.value
  if (!W || !H || (aspect.value === 'fit' && !rotation.value && !mirror.value)) return {}
  const { bw, bh, fit } = pictureBox.value
  return {
    position: 'absolute',
    width: `${bw}px`,
    height: `${bh}px`,
    left: `${(W - bw) / 2}px`,
    top: `${(H - bh) / 2}px`,
    objectFit: fit,
    transform: `rotate(${rotation.value}deg)${mirror.value ? ' scaleX(-1)' : ''}`
  }
})

// ---------- RTX 超分 / HDR（只看条件，开关在 NVIDIA App 里）

const rtx = computed(() => {
  const gpu = rtxGpuName()
  if (!gpu) return null
  return {
    gpu,
    desktop: desktopReady.value,
    ...rtxStatus({
      natural: naturalSize.value,
      shown: shownSize.value,
      rotated: pictureBox.value.rotated,
      srOn: srSwitch.value,
      hdrSource: hdrSource.value,
      hdrOn: hdrScreen.value
    })
  }
})

async function openRtxTool(open) {
  const result = await open()
  if (!result?.ok) flash(result?.message || '打不开，请手动打开')
}

// ---------- 旋转屏幕 / 小窗 / 投屏

const rotateTitle = computed(() => (isTouch ? '旋转屏幕' : '画面向右旋转 90°'))

async function rotateAction() {
  if (androidPlayer.available) {
    if (!fullscreen.value) {
      await enterFullscreen()
      androidPlayer.setOrientation('landscape')
      return
    }
    androidPlayer.setOrientation(androidPlayer.getOrientation() === 'landscape' ? 'portrait' : 'landscape')
    return
  }
  const orientation = typeof screen !== 'undefined' ? screen.orientation : null
  if (isTouch && orientation?.lock) {
    try {
      if (!fullscreen.value) await enterFullscreen()
      await orientation.lock(orientation.type.startsWith('landscape') ? 'portrait' : 'landscape')
    } catch (_) {
      flash('当前浏览器不支持旋转屏幕')
    }
    return
  }
  rotatePicture(90)
}

let pipViaFullscreen = false

async function pipAction() {
  if (androidPip) {
    if (!fullscreen.value) {
      pipViaFullscreen = true
      await enterFullscreen()
    }
    setTimeout(() => androidPlayer.enterPip(), 250)
    return
  }
  await togglePip()
}

function onAndroidPip(event) {
  pip.value = Boolean(event.detail)
  if (!event.detail && pipViaFullscreen) {
    pipViaFullscreen = false
    if (document.fullscreenElement) document.exitFullscreen().catch(() => {})
  }
}

async function togglePip() {
  const el = videoRef.value
  if (!el || !pipSupported) return
  try {
    if (document.pictureInPictureElement) {
      await document.exitPictureInPicture()
    } else {
      await el.requestPictureInPicture()
    }
  } catch (_) {
    flash('当前视频无法开启画中画')
  }
}

const castAvailable = ref(false)
let castWatchId = null

function watchCast() {
  const remote = videoRef.value?.remote
  if (!remote?.watchAvailability) return
  remote.watchAvailability((available) => { castAvailable.value = available })
    .then((id) => { castWatchId = id })
    .catch(() => { castAvailable.value = false })
}

function startCast() {
  videoRef.value?.remote?.prompt?.().catch(() => {})
}

function captureFrame() {
  const el = videoRef.value
  if (!el || !el.videoWidth) {
    flash('视频尚未加载')
    return
  }
  try {
    const canvas = document.createElement('canvas')
    canvas.width = el.videoWidth
    canvas.height = el.videoHeight
    canvas.getContext('2d').drawImage(el, 0, 0, canvas.width, canvas.height)
    canvas.toBlob((blob) => {
      if (!blob) {
        flash('截图失败')
        return
      }
      const url = URL.createObjectURL(blob)
      const link = document.createElement('a')
      link.href = url
      link.download = `screenshot-${formatTime(el.currentTime).replace(/:/g, '-')}.png`
      link.click()
      setTimeout(() => URL.revokeObjectURL(url), 1000)
      flash('截图已保存')
    }, 'image/png')
  } catch (_) {
    // 跨域视频会污染画布
    flash('该播放源不允许截图')
  }
}

// ---------- 锁定

function toggleLock() {
  locked.value = !locked.value
  if (locked.value) {
    panel.value = ''
    flash('已锁定，点左侧锁图标解锁')
    hideControls()
  } else {
    flash('已解锁')
    wake()
  }
}

// ---------- 亮度 / 音量（手势）

const darkness = computed(() => (androidPlayer.available ? 0 : Math.max(0, (1 - webBrightness.value) * 0.8)))
let androidBrightnessTouched = false

const brightnessControl = {
  get() {
    if (androidPlayer.available) return Number(androidPlayer.getBrightness() ?? 0.5)
    return webBrightness.value
  },
  set(value) {
    if (androidPlayer.available) {
      androidBrightnessTouched = true
      androidPlayer.setBrightness(value)
    } else {
      webBrightness.value = value
    }
  }
}

const volumeControl = {
  get() {
    if (androidPlayer.available) return Number(androidPlayer.getVolume() ?? 1)
    return muted.value ? 0 : volume.value
  },
  set(value) {
    if (androidPlayer.available) androidPlayer.setVolume(value)
    else setVolume(value)
  }
}

// ---------- 触屏手势

const gestures = useTouchGestures({
  getRect: () => rootRef.value?.getBoundingClientRect(),
  locked: () => locked.value,
  canSeek: () => gesturesOn.value && duration.value > 0,
  canVertical: () => gesturesOn.value && fullscreen.value,
  canPress: () => hasSource.value && playing.value,
  duration: () => duration.value,
  currentTime: () => videoRef.value?.currentTime || 0,
  pressRates: () => PRESS_RATES,
  pressRate: () => pressRate.value,
  setTempRate,
  brightness: brightnessControl,
  volume: volumeControl,
  commitSeek: (time) => seekTo(time),
  onSeekPreview: () => { trackWidth.value = trackRef.value?.getBoundingClientRect().width || 0 },
  onTap() {
    if (panel.value) {
      closePanel()
      return
    }
    if (idle.value || locked.value) {
      if (idle.value) wake()
      else hideControls()
    } else {
      hideControls()
    }
  },
  onDoubleTap(zone) {
    if (zone === 'left') seekBy(-seekStep.value)
    else if (zone === 'right') seekBy(seekStep.value)
    else togglePlay()
  }
})

const keyHud = ref(null)
const hud = computed(() => gestures.hud.value || keyHud.value)

function onSurfacePointerDown(event) {
  lastPointerType = event.pointerType || ''
  if (lastPointerType !== 'mouse') lastTouchAt = Date.now()
  gestures.onPointerDown(event)
}

function onSurfaceClick(event) {
  // 以按下时记的类型为准：iOS 18.2 起手指点击的 click 也报 pointerType 'mouse'（WebKit bug 282988）
  const pointerType = lastPointerType || event.pointerType
  if (pointerType && pointerType !== 'mouse') return // 触屏交给手势
  if (panel.value) {
    closePanel()
    return
  }
  if (event.button === 0) togglePlay()
}

function onSurfaceDblClick(event) {
  const pointerType = lastPointerType || event.pointerType
  if (pointerType && pointerType !== 'mouse') return
  toggleFullscreen()
}

function onSurfaceContextMenu(event) {
  // 触屏长按会触发系统右键菜单，打断长按倍速
  const pointerType = lastPointerType || event.pointerType
  if (pointerType && pointerType !== 'mouse') event.preventDefault()
}

function onWheel(event) {
  // 全屏时滚轮调音量；平时让页面正常滚动
  if (!fullscreen.value || panel.value || event.ctrlKey) return
  event.preventDefault()
  changeVolumeBy(event.deltaY < 0 ? 0.05 : -0.05)
  wake()
}

// ---------- 进度条

function ratioFromEvent(event) {
  const rect = trackRef.value?.getBoundingClientRect()
  if (!rect || !rect.width) return 0
  return Math.max(0, Math.min(1, (event.clientX - rect.left) / rect.width))
}

function onTrackHover(event) {
  hoverRatio.value = ratioFromEvent(event)
  trackWidth.value = trackRef.value?.getBoundingClientRect().width || 0
  if (scrubbing.value) {
    currentTime.value = hoverRatio.value * duration.value
  }
  previewByMouse.value = event.pointerType === 'mouse'
  if (previewByMouse.value) requestPreview(hoverRatio.value * duration.value)
}

function onTrackLeave(event) {
  if (event.pointerType === 'mouse' || !scrubbing.value) hoverRatio.value = -1
}

function onScrubStart(event) {
  if (!duration.value || event.button > 0) return
  scrubbing.value = true
  trackRef.value?.setPointerCapture?.(event.pointerId)
  hoverRatio.value = ratioFromEvent(event)
  trackWidth.value = trackRef.value?.getBoundingClientRect().width || 0
  currentTime.value = hoverRatio.value * duration.value
  const finish = (endEvent) => {
    scrubbing.value = false
    // 手势被系统打断时坐标不可信，保持原来的位置
    if (endEvent.type === 'pointerup') seekTo(ratioFromEvent(endEvent) * duration.value)
    else currentTime.value = videoRef.value?.currentTime || 0
    trackRef.value?.removeEventListener('pointerup', finish)
    trackRef.value?.removeEventListener('pointercancel', finish)
    if (endEvent.pointerType !== 'mouse') hoverRatio.value = -1
    wake()
  }
  trackRef.value?.addEventListener('pointerup', finish)
  trackRef.value?.addEventListener('pointercancel', finish)
}

function updateBuffered() {
  const el = videoRef.value
  if (!el) return
  const { buffered } = el
  let end = 0
  for (let i = 0; i < buffered.length; i += 1) {
    if (buffered.start(i) <= el.currentTime + 0.5) end = Math.max(end, buffered.end(i))
  }
  bufferedEnd.value = end
}

// ---------- 进度条预览（鼠标悬停时的第二个 video 兜底）

// 缩略图跟着播放窗口变大变小：手机竖屏约 100 宽，全屏最宽 300，高度不超过窗口的三成
const PREVIEW_MIN_W = 84
const PREVIEW_MAX_W = 300
const previewRef = ref(null)
const previewSrc = ref('')
const previewReady = ref(false)
const previewFailed = ref(false)
const trackWidth = ref(0)
// 第二个 video 只给鼠标悬停用：触屏拖动时 iOS 上不会加载画面，也白白耗流量
const previewByMouse = ref(false)
let previewLoadedSrc = ''
let previewSeeking = false
let previewPending = -1

const previewRatio = computed(() => (swipeSeek.value && duration.value ? swipeSeek.value.time / duration.value : hoverRatio.value))

const previewBox = computed(() => {
  const sb = storyboardReady.value ? storyboard.value : null
  const { w, h } = naturalSize.value
  const ratio = sb ? sb.tile_width / sb.tile_height : (w && h ? w / h : 16 / 9)
  const rootW = rootSize.value.w || 640
  const maxH = (rootSize.value.h || 360) * 0.3
  const maxW = Math.max(PREVIEW_MIN_W, Math.min(PREVIEW_MAX_W, rootW * 0.14 + 46))
  const width = Math.min(maxW, maxH * ratio)
  return { w: Math.round(width), h: Math.round(width / ratio) }
})

const previewFont = computed(() => Math.max(11, Math.min(16, Math.round(previewBox.value.w / 20))))

const previewVisible = computed(() => (
  hoverPreview.value && previewRatio.value >= 0 && duration.value > 0 && !!previewSrc.value &&
  (storyboardReady.value || (framesMode.value ? !!shownFrame.value : !swipeSeek.value && previewByMouse.value && !previewFailed.value))
))

// 缩略图框居中对准悬停位置，但不超出进度条两端
const previewLeft = computed(() => {
  const width = trackWidth.value
  const half = previewBox.value.w / 2
  const x = previewRatio.value * width
  if (width <= previewBox.value.w) return width / 2
  return Math.max(half, Math.min(width - half, x))
})

function syncPreviewSource() {
  const src = sourceUrl()
  // hls.js 走 MediaSource（blob:），第二个 video 无法复用，只显示时间
  const usable = src && !src.startsWith('blob:') && !src.startsWith('mediasource:')
  const next = usable ? src : ''
  if (next !== previewSrc.value) {
    previewSrc.value = next
    loadStoryboard(next)
    loadMediaInfo(next)
    previewReady.value = false
    previewFailed.value = false
    previewLoadedSrc = ''
    previewSeeking = false
    previewPending = -1
    const el = previewRef.value
    if (el && !next) {
      el.removeAttribute('src')
      el.load()
    }
  }
}

function requestPreview(time) {
  if (!hoverPreview.value || !previewSrc.value || !(time >= 0)) return
  if (storyboardReady.value || framesMode.value || previewFailed.value) return
  const el = previewRef.value
  if (!el) return
  // 粒度：长视频按 1/400 总时长取整，短视频按 1 秒，减少无意义的 seek
  const step = Math.max(1, duration.value / 400)
  previewPending = Math.min(Math.max(0, duration.value - 0.5), Math.floor(time / step) * step)
  if (previewLoadedSrc !== previewSrc.value) {
    // 第一次悬停才开始加载，避免每次打开页面都多拉一份视频
    previewLoadedSrc = previewSrc.value
    el.src = previewSrc.value
    return
  }
  if (el.readyState >= 1 && !previewSeeking) runPreviewSeek()
}

function runPreviewSeek() {
  const el = previewRef.value
  if (!el || previewPending < 0) return
  if (Math.abs(el.currentTime - previewPending) < 0.05 && previewReady.value) {
    previewPending = -1
    return
  }
  previewSeeking = true
  try {
    el.currentTime = previewPending
  } catch (_) {
    previewSeeking = false
  }
  previewPending = -1
}

function onPreviewLoaded() {
  if (previewPending >= 0) runPreviewSeek()
}

function onPreviewSeeked() {
  previewSeeking = false
  previewReady.value = true
  // 鼠标移动期间只保留最新的目标时间，上一次 seek 完成后再跳过去
  if (previewPending >= 0) runPreviewSeek()
}

function onPreviewError() {
  if (!previewLoadedSrc) return
  previewFailed.value = true
  previewSeeking = false
}

function onHoverPreviewToggled() {
  flash(hoverPreview.value ? '进度条预览图：开' : '进度条预览图：关')
  if (hoverPreview.value) loadStoryboard(previewSrc.value)
  else resetStoryboard()
  if (!hoverPreview.value && previewRef.value && previewLoadedSrc) {
    // 关掉时顺便停止已加载的预览视频，下次打开再重新加载
    previewRef.value.removeAttribute('src')
    previewRef.value.load()
    previewLoadedSrc = ''
    previewReady.value = false
  }
}

// ---------- 本地视频接口（进度条截图 / 视频信息 / 外挂字幕 / 外部播放器）

function localStreamInfo(src) {
  try {
    const url = new URL(src, window.location.href)
    const match = url.pathname.match(/^(.*\/video)\/local-stream\/([^/]+)$/)
    if (!match) return null
    const episode = url.searchParams.get('episode')
    return {
      base: `${url.origin}${match[1]}`,
      id: decodeURIComponent(match[2]),
      rawId: match[2],
      episode: Number(episode) || 0,
      query: episode ? `?episode=${encodeURIComponent(episode)}` : '',
      origin: url.origin
    }
  } catch (_) {
    return null
  }
}

const storyboard = ref(null)
const storyboardReady = ref(false)
let storyboardToken = 0
let storyboardImages = []

function resetStoryboard() {
  storyboardToken += 1
  resetFrames()
  storyboard.value = null
  storyboardReady.value = false
  storyboardImages = []
}

async function loadStoryboard(src) {
  resetStoryboard()
  const local = src && hoverPreview.value ? localStreamInfo(src) : null
  if (!local) return
  const token = storyboardToken
  let data = null
  try {
    const resp = await fetch(`${local.base}/local-storyboard/${local.rawId}${local.query}`, { credentials: 'include' })
    data = resp.ok ? (await resp.json())?.data : null
  } catch (_) {
    data = null
  }
  if (token !== storyboardToken || !data) return
  if (data.status === 'frames') {
    framesInfo = {
      base: new URL(data.frame_base, local.origin).href,
      query: local.episode ? `&episode=${local.episode}` : '',
      count: data.count,
      batch: data.batch_base ? new URL(data.batch_base, local.origin).href : '',
      batchSize: data.batch_size || 0
    }
    framesMode.value = true
    if (nativeOn) pushNativeInfo()
    else if (playing.value) startFrames()
    return
  }
  if (data.status !== 'ready' || !data.sheet_urls?.length || !data.tile_width || !data.tile_height) return
  const urls = data.sheet_urls.map((path) => new URL(path, local.origin).href)
  // 先把每一页都下好再切换，悬停时不会闪白
  const loaded = await Promise.all(urls.map((url) => new Promise((resolve) => {
    const img = new Image()
    img.onload = () => resolve(true)
    img.onerror = () => resolve(false)
    img.src = url
    storyboardImages.push(img)
  })))
  if (token !== storyboardToken || loaded.some((ok) => !ok)) return
  storyboard.value = { ...data, urls }
  storyboardReady.value = true
}

function storyboardStyleAt(time, width) {
  const sb = storyboard.value
  if (!sb) return {}
  const height = width * sb.tile_height / sb.tile_width
  const perSheet = sb.columns * sb.rows
  const index = Math.min(sb.count - 1, Math.floor(Math.max(0, time) / sb.interval))
  const sheet = Math.min(sb.urls.length - 1, Math.floor(index / perSheet))
  const cell = index - sheet * perSheet
  const col = cell % sb.columns
  const row = Math.floor(cell / sb.columns)
  return {
    width: `${width}px`,
    height: `${height}px`,
    backgroundImage: `url("${sb.urls[sheet]}")`,
    backgroundSize: `${width * sb.columns}px ${height * sb.rows}px`,
    backgroundPosition: `${-col * width}px ${-row * height}px`
  }
}

// ---------- 按需截图：开始播放后均匀截几十张，指针停下来再补当前位置的那一张

// 短视频可能整段只有一两个关键帧，每张都要精确到帧
const EXACT_FRAME_MAX_DURATION = 120
const FRAME_REST_MS = 100
// 铺底的张数：至少后端说的 30 张；能一批批截时，长片按 30 秒一张加密，最多 120 张（和安卓、iOS 一样）
const SPREAD_INTERVAL = 30
const SPREAD_MAX = 120
const framesMode = ref(false)
// 已经下好的截图，按时间排好
const frames = ref([])
let framesInfo = null
let framesStarted = false
let frameRestTimer = 0
let exactLoading = false
let exactPending = -1
let frameImages = []
const exactTried = new Set()

const previewTime = computed(() => (previewRatio.value >= 0 ? previewRatio.value * duration.value : -1))

const shownFrame = computed(() => {
  const time = previewTime.value
  if (time < 0) return null
  let best = null
  for (const frame of frames.value) {
    if (!best || Math.abs(frame.time - time) < Math.abs(best.time - time)) best = frame
  }
  return best
})

function resetFrames() {
  clearTimeout(frameRestTimer)
  framesMode.value = false
  frames.value = []
  framesInfo = null
  framesStarted = false
  exactLoading = false
  exactPending = -1
  frameImages = []
  exactTried.clear()
}

function onPlaying() {
  loading.value = false
  startFrames()
}

function loadFrame(time, exact) {
  const token = storyboardToken
  const url = `${framesInfo.base}/${Math.round(time * 1000)}.jpg?exact=${exact ? 1 : 0}${framesInfo.query}`
  return new Promise((resolve) => {
    const img = new Image()
    img.onload = () => {
      if (token === storyboardToken) {
        // 留着引用，切换时直接用内存里的
        frameImages.push(img)
        frames.value = [...frames.value, { time, url }]
      }
      resolve(true)
    }
    img.onerror = () => resolve(false)
    img.src = url
  })
}

/** 0..count-1 按「先两头中间、再逐步加密」排，刚开始截就能覆盖全片 */
function spreadOrder(count) {
  const order = []
  for (let step = 2 ** Math.ceil(Math.log2(count)); step >= 1; step /= 2) {
    for (let index = 0; index < count; index += step) {
      if (!order.includes(index)) order.push(index)
    }
  }
  return order
}

async function startFrames() {
  if (!framesInfo || framesStarted || !(duration.value > 0) || !Number.isFinite(duration.value)) return
  framesStarted = true
  const token = storyboardToken
  const total = duration.value
  const { batch, batchSize } = framesInfo
  const dense = batch && batchSize > 1 ? Math.min(SPREAD_MAX, Math.floor(total / SPREAD_INTERVAL)) : 0
  const count = Math.max(1, Math.min(Math.max(framesInfo.count, dense), Math.floor(total)))
  const exact = total <= EXACT_FRAME_MAX_DURATION
  const times = spreadOrder(count).map((index) => (index + 0.5) * total / count)
  for (const [order, time] of times.entries()) {
    // 一张一张来：视频多半在机械硬盘上，不能抢正在播放的视频；指针停着要看的那张先截
    while (exactLoading && token === storyboardToken) await new Promise((resolve) => setTimeout(resolve, 100))
    if (token !== storyboardToken) return
    if (batch && batchSize > 1 && order % batchSize === 0) {
      // 让电脑先把接下来几张一起截好，比一张张截快几倍；没成功也不要紧，下面会单独取
      const at = times.slice(order, order + batchSize).map((t) => Math.round(t * 1000)).join(',')
      await fetch(`${batch}?at=${at}&exact=${exact ? 1 : 0}&data=0${framesInfo.query}`, { credentials: 'include' }).catch(() => {})
      if (token !== storyboardToken) return
    }
    await loadFrame(time, exact)
    if (token !== storyboardToken) return
  }
}

async function loadExactFrame(time) {
  if (exactLoading) {
    exactPending = time
    return
  }
  // 挨得很近的位置共用一张
  const step = Math.max(0.5, duration.value / 600)
  const snapped = Math.round(Math.min(time, Math.max(0, duration.value - 0.2)) / step) * step
  if (exactTried.has(snapped)) return
  exactTried.add(snapped)
  const token = storyboardToken
  exactLoading = true
  const found = await loadFrame(snapped, true)
  if (token !== storyboardToken) return
  exactLoading = false
  // 没取到（网络断了一下、硬盘太忙）：下次停在这里再要，真截不出来的电脑那边记着，不会重复截
  if (!found) exactTried.delete(snapped)
  if (exactPending >= 0) {
    const next = exactPending
    exactPending = -1
    loadExactFrame(next)
  }
}

watch(previewTime, (time) => {
  clearTimeout(frameRestTimer)
  exactPending = -1
  if (!framesMode.value || time < 0) return
  frameRestTimer = setTimeout(() => {
    if (framesInfo) loadExactFrame(time)
  }, FRAME_REST_MS)
})

const mediaInfo = ref(null)
let mediaInfoFor = ''

async function loadMediaInfo(src) {
  const local = src ? localStreamInfo(src) : null
  const key = local ? `${local.rawId}${local.query}` : ''
  if (key === mediaInfoFor && (mediaInfo.value || !key)) return
  // 换了视频 / 换了一集：上一个的字幕不能留着
  const changed = key !== mediaInfoFor
  mediaInfoFor = key
  if (changed) {
    mediaInfo.value = null
    localSubs = []
    subOffset.value = 0
    selectSub('', { silent: true })
    rebuildSubSources()
  }
  if (!local) return
  try {
    const resp = await fetch(`${local.base}/local-media-info/${local.rawId}${local.query}`, { credentials: 'include' })
    const data = resp.ok ? (await resp.json())?.data : null
    if (mediaInfoFor !== key) return
    mediaInfo.value = data || null
  } catch (_) {
    if (mediaInfoFor === key) mediaInfo.value = null
  }
  rebuildSubSources()
  restoreSub()
}

const RES_LABEL = (w, h) => {
  const short = Math.min(w, h)
  if (short >= 2000) return '4K'
  if (short >= 1400) return '2K'
  return short ? `${short}P` : ''
}

const infoChips = computed(() => {
  if (!showInfo.value) return []
  const v = mediaInfo.value?.video
  const chips = []
  if (v?.codec) chips.push(v.codec.toUpperCase().replace('HEVC', 'H265'))
  const w = v?.width || naturalSize.value.w
  const h = v?.height || naturalSize.value.h
  // 超分、插帧生效时，显示处理后的分辨率和帧率
  if (srSwitch.value && rtx.value?.sr.ok) chips.push(RES_LABEL(Math.round(shownSize.value.w), Math.round(shownSize.value.h)))
  else if (w && h) chips.push(RES_LABEL(w, h))
  const { state, to } = smoothState.value
  const fps = smoothActive.value && canvasShown.value && state === 'on' ? to : v?.fps
  if (fps) chips.push(`${Math.round(fps)}FPS`)
  if (v?.hdr) chips.push('HDR')
  const kbps = v?.bitrate || mediaInfo.value?.bitrate
  if (kbps) chips.push(`${kbps}kbps`)
  return chips
})

const infoBrief = computed(() => infoChips.value.slice(0, 2).join(' · '))

function playerStats() {
  const el = videoRef.value
  const quality = el?.getVideoPlaybackQuality?.()
  return {
    width: el?.videoWidth || 0,
    height: el?.videoHeight || 0,
    displayWidth: Math.round(el?.clientWidth || 0),
    displayHeight: Math.round(el?.clientHeight || 0),
    bufferedAhead: Math.max(0, bufferedEnd.value - (el?.currentTime || 0)),
    droppedFrames: quality?.droppedVideoFrames || 0,
    totalFrames: quality?.totalVideoFrames || 0
  }
}

// ---------- 实时 HDR、插帧（iPhone / iPad，默认关）

const hdrSource = computed(() => Boolean(mediaInfo.value?.video?.hdr))
const hdrActive = computed(() => hdrAvailable && hdrOn.value && hasSource.value && !hdrSource.value && !hdrUnavailableReason())
const smoothActive = computed(() => smoothAvailable && smoothOn.value && hasSource.value && !hdrSource.value && !smoothUnavailableReason())
const { shown: canvasShown, hdrError, smoothError, smoothState } = useVideoCanvas({
  video: videoRef,
  canvas: canvasRef,
  hdr: hdrActive,
  smooth: smoothActive,
  level: hdrLevel
})

const hdr = computed(() => {
  if (!hdrAvailable) return null
  const reason = hdrUnavailableReason()
  let text = '提亮高光、加深色彩，更耗电'
  if (reason) text = reason
  else if (hdrOn.value && hdrSource.value) text = '视频本身就是 HDR，不需要转换'
  else if (hdrError.value) text = hdrError.value
  else if (hdrActive.value && canvasShown.value) text = '已生效'
  return { on: hdrOn.value && !reason, disabled: Boolean(reason), level: hdrLevel.value, text }
})

const smooth = computed(() => {
  if (!smoothAvailable) return null
  const reason = smoothUnavailableReason()
  const { state, from, to } = smoothState.value
  let text = '30 帧补到 60 帧、24 帧补到 48 帧，动作更顺，更耗电'
  if (reason) text = reason
  else if (smoothOn.value && hdrSource.value) text = '视频是 HDR，补帧会丢掉 HDR 效果，不处理'
  else if (smoothError.value) text = smoothError.value
  else if (state === 'loading') text = '正在准备…'
  else if (state === 'on') text = `已生效，${from} 帧补到 ${to} 帧`
  else if (state === 'enough') text = `现在是 ${from} 帧，不用补`
  else if (state === 'slow') text = '系统限制了刷新率（低电量模式或发热），暂时没有补帧'
  return { on: smoothOn.value && !reason, disabled: Boolean(reason), text }
})

function toggleSmooth() {
  smoothOn.value = !smoothOn.value
  writePrefs()
}

function toggleHdr() {
  hdrOn.value = !hdrOn.value
  writePrefs()
}

function setHdrLevel(value) {
  hdrLevel.value = value
  writePrefs()
}

// ---------- 外部播放器

const canExternal = computed(() => desktopReady.value && Boolean(localStreamInfo(previewSrc.value)))

async function openExternal() {
  const local = localStreamInfo(previewSrc.value)
  if (!local) return
  videoRef.value?.pause()
  const result = await openLocalItem('video', local.id, { episode: local.episode, action: 'play' })
  flash(result?.ok ? '已用外部播放器打开' : (result?.message || '打开失败'))
}

// ---------- 音轨

const audioTracks = ref([])

function refreshAudioTracks() {
  const list = videoRef.value?.audioTracks
  if (!list || list.length < 2) {
    audioTracks.value = []
    return
  }
  audioTracks.value = Array.from(list).map((track, i) => ({
    id: track.id || String(i),
    label: [track.label, track.language].filter(Boolean).join(' · ') || `音轨 ${i + 1}`,
    enabled: track.enabled
  }))
}

function selectAudio(id) {
  const list = videoRef.value?.audioTracks
  if (!list) return
  Array.from(list).forEach((track, i) => { track.enabled = (track.id || String(i)) === id })
  refreshAudioTracks()
}

const audioSummary = computed(() => {
  const n = audioTracks.value.length || mediaInfo.value?.audio?.length || 0
  return n ? `${n} 条` : ''
})

// ---------- 字幕

const subSources = ref([])
const activeSub = ref('')
const subOffset = ref(0)
const subLines = ref([])
let localSubs = []
let subCues = []
let subTimer = 0
// 特效字幕：{ key, text, fonts, defaultFont }；没有特效的字幕是 null
const subAss = shallowRef(null)
let subAssKey = 0

function embeddedLabel(sub, number) {
  return [sub.language, sub.title].filter((part, i, all) => part && all.indexOf(part) === i).join(' · ') || `内嵌字幕 ${number}`
}

function rebuildSubSources() {
  const list = []
  for (const sub of mediaInfo.value?.external_subtitles || []) {
    list.push({ id: `ext:${sub.index}`, kind: 'external', label: sub.label, detail: sub.name, url: sub.url, assUrl: sub.ass_url })
  }
  const embedded = mediaInfo.value?.subtitles || []
  embedded.forEach((sub, i) => {
    list.push({
      id: `emb:${sub.index}`,
      kind: 'embedded',
      label: embeddedLabel(sub, i + 1),
      detail: sub.url ? `视频内嵌 · ${String(sub.codec || '').toUpperCase()}` : '图片字幕，播放器显示不了，可用外部播放器打开',
      lang: sub.lang,
      url: sub.url,
      assUrl: sub.ass_url,
      disabled: !sub.url,
      isDefault: Boolean(sub.default),
      forced: Boolean(sub.forced)
    })
  })
  // 浏览器自己认出来的字幕轨（Safari、在线视频）；后端已经列出内嵌字幕时是同一批，不重复列
  const tracks = videoRef.value?.textTracks
  if (tracks) {
    Array.from(tracks).forEach((track, i) => {
      if (track.kind !== 'subtitles' && track.kind !== 'captions') return
      if (embedded.length) {
        if (track.mode === 'showing') track.mode = 'disabled'
        return
      }
      list.push({ id: `track:${i}`, kind: 'track', label: track.label || track.language || `内嵌字幕 ${i + 1}`, detail: '视频内的字幕轨' })
    })
  }
  for (const sub of localSubs) list.push(sub)
  subSources.value = list
  pushNativeSubs()
  if (activeSub.value && !list.some((s) => s.id === activeSub.value)) selectSub('', { silent: true })
}

// ---- 每个视频记住选了哪条字幕、时间调了多少（最多记 200 个）

const SUB_CHOICE_KEY = 'ultimate.player.subtitles'
const SUB_CHOICE_LIMIT = 200

function readSubChoices() {
  try {
    return JSON.parse(localStorage.getItem(SUB_CHOICE_KEY) || '{}') || {}
  } catch (_) {
    return {}
  }
}

function saveSubChoice(patch) {
  // 手动打开的本地文件下次不在了，不记
  if (!mediaInfoFor || patch.id?.startsWith('local:')) return
  const all = readSubChoices()
  const value = { ...all[mediaInfoFor], ...patch }
  delete all[mediaInfoFor]
  all[mediaInfoFor] = value
  const keys = Object.keys(all)
  keys.slice(0, Math.max(0, keys.length - SUB_CHOICE_LIMIT)).forEach((key) => delete all[key])
  try {
    localStorage.setItem(SUB_CHOICE_KEY, JSON.stringify(all))
  } catch (_) {
    // 存储不可用时忽略
  }
}

function restoreSub() {
  const choice = readSubChoices()[mediaInfoFor]
  if (Number.isFinite(choice?.offset)) subOffset.value = choice.offset
  if (activeSub.value || choice?.id === '') return
  const remembered = choice?.id && subSources.value.find((s) => s.id === choice.id && !s.disabled)
  const target = remembered || (subPrefs.value.subAuto ? pickDefaultSubtitle(subSources.value, subPrefs.value.subLang) : null)
  if (target) selectSub(target.id, { silent: true })
}

const SUB_POLL_MS = 1500
const subLoading = ref('')
let subToken = 0

async function fetchSubCues(source, token) {
  subLoading.value = source.id
  try {
    for (;;) {
      const resp = await fetch(source.assUrl || source.url, { credentials: 'include' })
      const text = resp.ok ? await resp.text() : ''
      if (token !== subToken) return
      if (!resp.ok) throw new Error(`HTTP ${resp.status}`)
      subCues = parseSubtitles(text, source.assUrl ? 'ass' : 'vtt')
      if (source.assUrl && subCues.length) loadSubAss(text, token)
      pushNativeSubs()
      updateSubLines()
      // 202：内嵌字幕还在提取，先用已经出来的部分
      if (resp.status !== 202) break
      await new Promise((resolve) => setTimeout(resolve, SUB_POLL_MS))
      if (token !== subToken) return
    }
    if (!subCues.length) flash('这条字幕没有内容')
  } catch (_) {
    if (token !== subToken) return
    activeSub.value = ''
    stopSubTimer()
    flash('字幕加载失败')
  } finally {
    if (token === subToken) {
      subLoading.value = ''
      pushNativeSubs()
    }
  }
}

let subFontsFor = ''
let subFonts = null

/** 找齐字体再显示特效；找的时候先显示普通文字。 */
async function loadSubAss(text, token) {
  if (!hasNativePlayer) return
  const wanted = assFonts(text)
  const local = localStreamInfo(previewSrc.value)
  const body = JSON.stringify({ ...wanted, video_id: local?.id || '', episode: local?.episode || 0 })
  try {
    if (body !== subFontsFor) {
      const resp = await fetch('/api/v1/video/subtitle-fonts', {
        method: 'POST', credentials: 'include', headers: { 'Content-Type': 'application/json' }, body
      })
      const data = resp.ok ? (await resp.json())?.data : null
      if (!data) throw new Error(`HTTP ${resp.status}`)
      subFonts = data
      subFontsFor = body
    }
    if (token !== subToken) return
    subAssKey += 1
    subAss.value = { key: subAssKey, text, fonts: subFonts.fonts.map((f) => absoluteUrl(f.url)), defaultFont: subFonts.default }
    pushNativeSubs()
  } catch (err) {
    console.warn('特效字幕的字体没有取到，按普通字幕显示:', err)
  }
}

function selectSub(id, { silent = false } = {}) {
  subToken += 1
  subAss.value = null
  // 先关掉之前打开的内嵌轨
  const tracks = videoRef.value?.textTracks
  if (tracks) Array.from(tracks).forEach((t) => { if (t.mode !== 'disabled') t.mode = 'disabled' })
  const source = id ? subSources.value.find((s) => s.id === id && !s.disabled) : null
  activeSub.value = source ? id : ''
  subLoading.value = ''
  subCues = []
  subLines.value = []
  stopSubTimer()
  if (!silent) saveSubChoice({ id: activeSub.value })
  pushNativeSubs()
  if (!source) {
    if (!silent) flash('字幕：关')
    return
  }
  if (source.url) fetchSubCues(source, subToken)
  else if (source.kind === 'local') {
    subCues = source.cues
    if (source.ass) loadSubAss(source.ass, subToken)
  }
  else if (source.kind === 'track') {
    const track = tracks?.[Number(id.split(':')[1])]
    if (track) track.mode = 'hidden'
  }
  if (!silent) flash(`字幕：${source.label}`)
  startSubTimer()
}

function toggleSub() {
  if (activeSub.value) {
    selectSub('')
    return
  }
  const usable = subSources.value.filter((s) => !s.disabled)
  const target = pickDefaultSubtitle(usable, subPrefs.value.subLang) || usable[0]
  if (target) selectSub(target.id)
  else flash('没有字幕')
}

// ---- 字幕样式

const SUB_FONTS = {
  default: 'inherit',
  serif: '"Songti SC", "Noto Serif CJK SC", SimSun, "Noto Serif", serif',
  kai: '"Kaiti SC", STKaiti, KaiTi, "楷体", serif'
}

const subStyle = computed(() => {
  const s = subPrefs.value
  // 跟着播放器大小走：手机竖屏约 15px，1080p 全屏约 33px
  const base = Math.max(15, Math.min(48, (rootSize.value.w || 640) * 0.0125 + 9.5))
  return {
    '--sub-size': `${Math.round(base * s.subScale) / 100}px`,
    '--sub-pos': `${s.subPos}%`,
    '--sub-color': s.subColor,
    '--sub-bg': `rgba(0, 0, 0, ${s.subBg / 100})`,
    '--sub-weight': s.subBold ? 700 : 500,
    '--sub-font': SUB_FONTS[s.subFont] || SUB_FONTS.default
  }
})

// 调样式时没有台词也显示一句，能看到效果
const shownSubLines = computed(() => (
  subLines.value.length || panel.value !== 'subtitleStyle' ? subLines.value : ['字幕预览 Subtitle']
))

function setSubPref(key, value) {
  subPrefs.value = { ...subPrefs.value, [key]: value }
  writePrefs()
}

function resetSubPrefs() {
  subPrefs.value = { ...SUBTITLE_DEFAULTS }
  writePrefs()
}

// ASS 常用几层叠同一句做特效，只留一句
function toLines(cues) {
  return [...new Set(cues.map(cueText))]
}

function currentSubLines() {
  const el = videoRef.value
  if (!el || !activeSub.value) return []
  const time = el.currentTime - subOffset.value
  if (activeSub.value.startsWith('track:')) {
    const track = el.textTracks?.[Number(activeSub.value.split(':')[1])]
    // 内嵌轨的偏移：直接用 activeCues 不好平移，按 cues 自己算
    const cues = track?.cues ? Array.from(track.cues).map((c) => ({ start: c.startTime, end: c.endTime, text: c.text })) : []
    return toLines(activeCues(cues, time))
  }
  return toLines(activeCues(subCues, time))
}

function updateSubLines() {
  const next = currentSubLines()
  if (next.join('\n') !== subLines.value.join('\n')) subLines.value = next
}

function startSubTimer() {
  stopSubTimer()
  updateSubLines()
  subTimer = setInterval(updateSubLines, 120)
}

function stopSubTimer() {
  clearInterval(subTimer)
  subTimer = 0
}

function setSubOffset(value) {
  subOffset.value = Math.round(value * 10) / 10
  saveSubChoice({ offset: subOffset.value })
  updateSubLines()
}

function loadSubFile() {
  subFileRef.value?.click()
}

function onSubFileChosen(event) {
  const file = event.target.files?.[0]
  event.target.value = ''
  if (file) addSubFile(file)
}

async function addSubFile(file) {
  try {
    const { cues, ass } = await readSubtitleFile(file)
    if (!cues.length) {
      flash('没有读到字幕内容')
      return
    }
    const id = `local:${Date.now()}`
    localSubs = [...localSubs, { id, kind: 'local', label: file.name.replace(/\.[^.]+$/, ''), detail: `本地文件 · ${cues.length} 条`, cues, ass }]
    rebuildSubSources()
    selectSub(id)
  } catch (_) {
    flash('字幕文件读取失败')
  }
}

// ---------- 片头片尾（整部视频共用）

const skip = ref({ enabled: true, intro: 0, outro: 0 })
let finishedHandled = false
const effectiveSeriesKey = computed(() => props.seriesKey || String(props.storageKey || '').replace(/:[^:]*$/, ''))

function loadSkip() {
  const key = effectiveSeriesKey.value
  let value = null
  try {
    value = key ? JSON.parse(localStorage.getItem(SKIP_PREFIX + key) || 'null') : null
  } catch (_) {
    value = null
  }
  skip.value = { enabled: true, intro: 0, outro: 0, ...(value || {}) }
}

function setSkip(patch) {
  skip.value = { ...skip.value, ...patch }
  skip.value.intro = Math.max(0, Math.round(skip.value.intro))
  skip.value.outro = Math.max(0, Math.round(skip.value.outro))
  const key = effectiveSeriesKey.value
  if (!key) return
  try {
    if (!skip.value.intro && !skip.value.outro && skip.value.enabled) localStorage.removeItem(SKIP_PREFIX + key)
    else localStorage.setItem(SKIP_PREFIX + key, JSON.stringify(skip.value))
  } catch (_) {
    // 忽略
  }
}

function markSkip(part) {
  const t = videoRef.value?.currentTime || 0
  if (part === 'intro') setSkip({ intro: Math.floor(t) })
  else setSkip({ outro: Math.ceil(Math.max(0, duration.value - t)) })
  flash(part === 'intro' ? `片头：${formatTime(skip.value.intro)}` : `片尾：最后 ${formatTime(skip.value.outro)}`)
}

const skipMarks = computed(() => {
  if (!skip.value.enabled || !duration.value) return {}
  return {
    intro: skip.value.intro ? (skip.value.intro / duration.value) * 100 : 0,
    outro: skip.value.outro ? (1 - skip.value.outro / duration.value) * 100 : 0
  }
})

function outroReached(el) {
  const s = skip.value
  return s.enabled && s.outro > 0 && duration.value > s.outro + 10 && el.currentTime >= duration.value - s.outro
}

// ---------- 定时关闭

const sleepMode = ref('off')
const sleepRemaining = ref('')
let sleepTimer = 0
let sleepEndsAt = 0

function setSleep(value) {
  sleepMode.value = value
  clearInterval(sleepTimer)
  sleepRemaining.value = ''
  if (typeof value === 'number') {
    sleepEndsAt = Date.now() + value * 60_000
    const tick = () => {
      const left = Math.max(0, sleepEndsAt - Date.now())
      sleepRemaining.value = formatTime(left / 1000)
      if (left <= 0) {
        clearInterval(sleepTimer)
        sleepMode.value = 'off'
        sleepRemaining.value = ''
        videoRef.value?.pause()
        if (nativeOn) nativePost('player.pause')
        flash('定时关闭：已暂停')
      }
    }
    tick()
    sleepTimer = setInterval(tick, 1000)
    flash(`${value} 分钟后暂停`)
  } else if (value === 'episode') {
    flash('播完这集后暂停')
  } else {
    flash('定时关闭：关')
  }
}

// ---------- 播放完

function handleFinished() {
  const el = videoRef.value
  if (sleepMode.value === 'episode') {
    el?.pause()
    sleepMode.value = 'off'
    if (nativeOn) {
      nativePost('player.pause')
      nativePost('player.update', { sleep: 'off' })
    }
    flash('定时关闭：已暂停')
    return
  }
  if (playMode.value === 'loop' && nativeOn) {
    nativePost('player.seek', { time: 0 })
    nativePost('player.play')
    return
  }
  if (playMode.value === 'loop') {
    seekTo(0)
    el?.play().catch(() => {})
    return
  }
  if (playMode.value === 'next' && props.hasNext) {
    flash('播放下一集')
    emit('next')
    return
  }
  if (nativeOn) nativePost('player.pause')
  else if (!el?.ended) el?.pause()
}

// ---------- 系统媒体控制（媒体键 / Win11 音量弹窗 / 浏览器媒体中心）

const mediaSession = typeof navigator !== 'undefined' && 'mediaSession' in navigator ? navigator.mediaSession : null

function absoluteUrl(url) {
  try {
    return url ? new URL(url, window.location.href).href : ''
  } catch (_) {
    return ''
  }
}

function updateMediaMetadata() {
  if (!mediaSession || typeof MediaMetadata === 'undefined' || !props.mediaTitle) return
  if (hidesMedia.value) {
    mediaSession.metadata = new MediaMetadata({ title: 'Ultimate' })
    return
  }
  const artwork = absoluteUrl(props.mediaArtwork)
  mediaSession.metadata = new MediaMetadata({
    title: props.mediaTitle,
    artist: props.mediaArtist || '',
    artwork: artwork ? [{ src: artwork }] : []
  })
}

function setMediaAction(action, handler) {
  try {
    mediaSession.setActionHandler(action, handler)
  } catch (_) {
    // 旧内核不支持某个动作
  }
}

function bindMediaSession() {
  if (!mediaSession) return
  updateMediaMetadata()
  setMediaAction('play', () => { if (videoRef.value?.paused) togglePlay() })
  setMediaAction('pause', () => { if (videoRef.value && !videoRef.value.paused) togglePlay() })
  setMediaAction('stop', () => videoRef.value?.pause())
  setMediaAction('seekbackward', () => seekBy(-seekStep.value))
  setMediaAction('seekforward', () => seekBy(seekStep.value))
  setMediaAction('seekto', (details) => { if (Number.isFinite(details?.seekTime)) seekTo(details.seekTime) })
  bindTrackActions()
}

function bindTrackActions() {
  if (!mediaSession) return
  setMediaAction('previoustrack', props.hasPrev ? () => emit('prev') : null)
  setMediaAction('nexttrack', props.hasNext ? () => emit('next') : null)
}

function unbindMediaSession() {
  if (!mediaSession) return
  for (const action of ['play', 'pause', 'stop', 'seekbackward', 'seekforward', 'seekto', 'previoustrack', 'nexttrack']) {
    setMediaAction(action, null)
  }
  mediaSession.metadata = null
}

watch(() => [props.mediaTitle, props.mediaArtist, props.mediaArtwork, hidesMedia.value], updateMediaMetadata)
watch(() => [props.hasPrev, props.hasNext], bindTrackActions)

// ---------- 桌面端置顶小窗

// 只给能被另一个窗口直接打开的源用（站内直链）；hls.js 的 blob 源不行
const miniSourcePath = computed(() => {
  if (!previewSrc.value) return ''
  try {
    const url = new URL(previewSrc.value, window.location.href)
    return url.origin === window.location.origin ? `${url.pathname}${url.search}` : ''
  } catch (_) {
    return ''
  }
})
const miniAvailable = computed(() => desktopReady.value && !props.miniMode && Boolean(miniSourcePath.value))

function openMiniWindow() {
  const el = videoRef.value
  if (!el || !miniSourcePath.value) return
  const time = Math.floor(el.currentTime || 0)
  el.pause()
  saveProgress(true)
  const query = new URLSearchParams({
    src: miniSourcePath.value,
    key: props.storageKey || '',
    t: String(time),
    title: props.mediaTitle || ''
  })
  openDesktopMiniPlayer(`/mini-player?${query}`, props.mediaTitle)
}

// 小窗关掉后，主窗口的播放器按小窗最后的进度接着放（进度存在同源的 localStorage 里）
function onMiniPlayerClosed() {
  if (props.miniMode) return
  const resumeAt = readProgress()
  if (resumeAt > 0 && duration.value) seekTo(resumeAt)
}

// ---------- iOS App：开始播放时交给原生播放器（插帧、超分、HDR 都在那边）；它放不了的再由网页播放

const nativeFailed = new Set()
let nativeSubTimer = 0
let nativeAssKey = 0
let openWaiting = null

function onPlay() {
  if (openNative()) return
  playing.value = true
}

function onVideoError(event) {
  const el = videoRef.value
  // 有原生播放器在，网页放不了不要紧
  if (hasNativePlayer && el && !nativeFailed.has(sourceUrl())) {
    loading.value = false
    return
  }
  emit('error', event)
}

/** 正在放的地址：拿下来了的也算 */
function sourceUrl() {
  const el = videoRef.value
  if (parkedSrc && !el?.getAttribute('src')) return parkedSrc
  return String(el?.src || el?.currentSrc || '')
}

/**
 * 原生播放器在放，网页的 <video> 要把视频源整个放掉，光暂停不够：安卓上每次会白下 8MB 左右；
 * iOS 更糟，WebKit 放 mkv / webm 时会不停地把整个文件读进内存，几 GB 的片子十几秒就让系统杀掉网页进程，
 * 网页跟着重新打开、又自动播放，看起来就是隔一会儿黑一下。
 */
function parkSource() {
  const el = videoRef.value
  if (!hasNativePlayer || !el?.getAttribute('src')) return
  parkedSrc = el.src
  restingSrc = ''
  el.removeAttribute('poster')
  el.removeAttribute('src')
  el.load()
}

/** 原生播放器关了：放回去，等点了播放再加载 */
function restoreSource() {
  const el = videoRef.value
  if (!parkedSrc) return
  if (el && !el.getAttribute('src')) {
    // 不加载就没有画面，先用封面垫着
    const artwork = absoluteUrl(props.mediaArtwork)
    if (artwork) el.poster = artwork
    el.preload = 'none'
    el.src = restingSrc = parkedSrc
  }
  parkedSrc = ''
}

function openNative() {
  const el = videoRef.value
  const url = sourceUrl()
  if (!hasNativePlayer || !/^https?:/.test(url) || nativeFailed.has(url)) return false
  const key = props.storageKey || url
  if (pullingKey && pullingKey === key && nativeKey !== key) {
    // 先等一下别的设备看到哪里（最多 3 秒），再从那里开始放
    el.pause()
    parkSource()
    if (openWaiting !== pulling) {
      const task = openWaiting = pulling
      task.finally(() => {
        if (openWaiting === task) openWaiting = null
        if (videoRef.value && props.storageKey === key) openNative()
      })
    }
    return true
  }
  let start = nativeKey === key ? (el.readyState ? el.currentTime : nativeTime) : readProgress()
  if (nativeKey !== key && skip.value.enabled && start < skip.value.intro) start = skip.value.intro
  if (nativeKey !== key) duration.value = 0
  nativeOn = true
  const slot = inline.start()
  nativeShown.value = Boolean(slot)
  nativeKey = key
  nativeTime = start
  lastLoadedKey = key
  lastKnownTime = start
  nativeAssKey = 0
  finishedHandled = false
  el.pause()
  syncPreviewSource()
  // 系统播放器放不了的格式（mkv / avi 等），App 会改用这个地址：电脑实时换封装
  const local = localStreamInfo(url)
  const fallback = local ? `${local.base}/local-hls/${local.rawId}/index.m3u8${local.query}` : ''
  nativePost('player.open', { ...nativeInfo(), ...(slot ? { inline: slot } : {}), url, fallback, videoKey: effectiveSeriesKey.value || key, start, file: props.fileName, rate: rate.value, artwork: absoluteUrl(props.mediaArtwork) })
  parkSource()
  pushNativeSubs()
  return true
}

function nativeInfo() {
  return {
    title: displayTitle.value,
    videoId: props.videoId,
    artist: props.mediaArtist,
    hasPrev: props.hasPrev,
    hasNext: props.hasNext,
    episodes: props.episodes.map((ep) => ({ index: ep.index, label: String(ep.label || ep.index), name: ep.name || '' })),
    currentEpisode: props.currentEpisode,
    qualities: props.qualityOptions.map((option) => ({ value: option.value, name: option.name })),
    quality: props.currentQuality,
    playMode: playMode.value,
    skip: skip.value,
    seekStep: seekStep.value,
    pressRate: pressRate.value,
    aspect: aspect.value,
    hoverPreview: hoverPreview.value,
    showInfo: showInfo.value,
    gestures: gesturesOn.value,
    bufferAhead: bufferAhead.value,
    meteredFollow: meteredFollow.value,
    subPrefs: subPrefs.value,
    // 主题色（设置里选的强调色），原生界面跟着用
    accent: getComputedStyle(document.documentElement).getPropertyValue('--brand-rgb').trim(),
    ...nativeMediaInfo(),
    // 以前生成过整张预览图的用整张的，没有的一张一张取
    ...(storyboard.value
      ? { storyboard: storyboard.value }
      : framesInfo ? {
          thumbBase: framesInfo.base,
          thumbQuery: framesInfo.query,
          thumbBatch: framesInfo.batch,
          thumbBatchSize: framesInfo.batchSize
        } : {})
  }
}

/** 视频参数：左下角的小字、「视频信息」面板、要不要横屏 */
function nativeMediaInfo() {
  const info = mediaInfo.value
  if (!info) return {}
  const v = info.video || {}
  return {
    container: info.container || '',
    codec: v.codec || '',
    width: v.width || 0,
    height: v.height || 0,
    fps: v.fps || 0,
    hdr: Boolean(v.hdr),
    kbps: v.bitrate || info.bitrate || 0,
    fileName: info.file_name || '',
    fileSize: info.size || 0,
    audio: (info.audio || []).map((a) => [a.title, a.language, a.codec?.toUpperCase(), a.channels].filter(Boolean).join(' · '))
  }
}

function pushNativeInfo() {
  if (nativeOn) nativePost('player.update', nativeInfo())
}

function pushNativeSubs() {
  if (!hasNativePlayer) return
  clearTimeout(nativeSubTimer)
  nativeSubTimer = setTimeout(() => {
    if (!nativeOn) return
    const ass = subPrefs.value.subEffects ? subAss.value : null
    // 特效字幕可能有好几 MB，只发一次
    if (ass && ass.key !== nativeAssKey) {
      nativeAssKey = ass.key
      nativePost('player.ass', ass)
    }
    nativePost('player.subtitles', {
      list: subSources.value.filter((s) => s.kind !== 'track').map((s) => ({ id: s.id, label: s.label, detail: s.detail || '', disabled: Boolean(s.disabled) })),
      active: activeSub.value,
      loading: subLoading.value,
      offset: subOffset.value,
      ass: ass?.key || 0,
      // 特效字幕也给纯文字：App 的小窗里用
      cues: activeSub.value ? subCues.map((cue) => ({ start: cue.start, end: cue.end, text: cueText(cue) })) : []
    })
  }, 100)
}

function closeNative() {
  if (nativeOn) nativePost('player.close')
  leaveInline()
}

function leaveInline() {
  inline.stop()
  nativeShown.value = false
}

function onNativeEvent(type, data) {
  if (!nativeOn) return
  const el = videoRef.value
  switch (type) {
    case 'player.time':
      nativeTime = data.time
      currentTime.value = data.time
      lastKnownTime = data.time
      if (data.duration > 0) duration.value = data.duration
      playing.value = data.playing
      saveProgress(!data.playing)
      watchAccum += data.watched
      if (!data.playing || watchAccum >= WATCH_FLUSH_SECONDS) flushWatch()
      // App 里正在 A-B 循环：区间在片尾里也不换集
      if (!data.loop && outroReached({ currentTime: data.time })) {
        if (!finishedHandled && data.playing) {
          finishedHandled = true
          handleFinished()
        }
      } else if (data.time < data.duration - 1) {
        finishedHandled = false
      }
      break
    case 'player.ended':
      onEnded()
      break
    case 'player.prev':
      emit('prev')
      break
    case 'player.next':
      emit('next')
      break
    case 'player.episode': {
      const episode = props.episodes.find((ep) => ep.index === data.index)
      if (episode) emit('select-episode', episode)
      break
    }
    case 'player.rate':
      setRate(data.rate)
      break
    case 'player.set':
      onNativeSet(data.key, data.value)
      break
    case 'player.subfile':
      addSubFile(new File([Uint8Array.from(atob(data.data), (c) => c.charCodeAt(0))], data.name))
      break
    case 'player.subtitle':
      selectSub(data.id)
      break
    case 'player.error':
      // 原生放不了这个视频：网页接着放
      nativeFailed.add(sourceUrl())
      nativeOn = false
      restoreSource()
      leaveInline()
      console.warn('原生播放器放不了，改用网页播放:', data.message)
      if (el && nativeTime > 1) el.currentTime = nativeTime
      el?.play().catch(() => {})
      break
    case 'player.close':
      nativeOn = false
      restoreSource()
      leaveInline()
      playing.value = false
      loading.value = false
      nativeTime = data.time
      flushWatch()
      if (el?.readyState) el.currentTime = data.time
      break
  }
}

/** 在原生播放器的面板里改了设置：那边已经生效，这里记下来。 */
function onNativeSet(key, value) {
  switch (key) {
    case 'skip':
      setSkip(value)
      break
    case 'sleep':
      sleepMode.value = value
      break
    case 'quality':
      emit('change-quality', value)
      break
    case 'subOffset':
      setSubOffset(value)
      break
    case 'subPrefs':
      subPrefs.value = pickSubtitlePrefs(value)
      writePrefs()
      pushNativeSubs()
      break
    case 'hoverPreview':
    case 'showInfo':
    case 'gestures':
      if ({ hoverPreview, showInfo, gestures: gesturesOn }[key].value !== value) togglePref(key)
      break
    default:
      setPref(key, value)
  }
}

watch(() => [
  props.mediaTitle, props.videoId, props.hasPrev, props.hasNext, props.currentEpisode, props.episodes,
  props.qualityOptions, props.currentQuality, mediaInfo.value, storyboard.value
], pushNativeInfo)
onDeactivated(closeNative)

// ---------- 媒体事件

function onTimeUpdate() {
  const el = videoRef.value
  if (!el || nativeOn) return
  if (!scrubbing.value) currentTime.value = el.currentTime
  if (el.currentTime > 0) lastKnownTime = el.currentTime
  updateBuffered()
  saveProgress()
  tickWatch()
  if (!finishedHandled && outroReached(el)) {
    finishedHandled = true
    flash('已跳过片尾')
    handleFinished()
  }
}

function onSeeked() {
  loading.value = false
  const el = videoRef.value
  // 往回拖出片尾区间后，允许再次触发跳过片尾
  if (el && finishedHandled && !outroReached(el) && !el.ended) finishedHandled = false
  updateSubLines()
}

function onLoadStart() {
  // 设置了新的播放源就显示播放按钮；iOS 上页面异步取到地址后自动 play() 会被拦，需要用户再点一次
  if (elementHasSource(videoRef.value)) hasSource.value = true
}

function onDurationChange() {
  // 源拿下来以后、放回去还没加载时，时长以原生播放器报的为准
  const el = videoRef.value
  if (!parkedSrc && !(restingSrc && el?.src === restingSrc && !el.readyState)) duration.value = el?.duration || 0
}

function onEmptied() {
  hasSource.value = Boolean(parkedSrc) || elementHasSource(videoRef.value)
  loading.value = false
}

function onBuffering() {
  // 暂停状态下的 stalled/waiting（iOS 不预载时常见）不转圈，否则会挡住播放按钮
  if (videoRef.value && !videoRef.value.paused) loading.value = true
}

function onSuspend() {
  if (videoRef.value?.paused) loading.value = false
}

function onLoadedMetadata() {
  const el = videoRef.value
  if (!el) return
  hasSource.value = true
  restingSrc = ''
  duration.value = el.duration || 0
  naturalSize.value = { w: el.videoWidth || 0, h: el.videoHeight || 0 }
  if (el.videoWidth && el.videoHeight) androidPlayer.setVideoSize(el.videoWidth, el.videoHeight)
  el.playbackRate = tempRate.value ?? rate.value
  // 正用原生播放器放：进度以那边为准
  if (nativeOn) {
    lastLoadedKey = props.storageKey
    return
  }
  finishedHandled = false
  syncPreviewSource()
  refreshAudioTracks()
  rebuildSubSources()
  // 同一集换画质：接着刚才的位置；换了一集/一个视频：读记忆的进度
  const key = props.storageKey
  const sameEpisode = key && key === lastLoadedKey && lastKnownTime > 1
  let resumeAt = sameEpisode ? lastKnownTime : readProgress()
  lastLoadedKey = key
  lastKnownTime = 0
  let skipped = false
  if (!sameEpisode && skip.value.enabled && skip.value.intro > 0 && resumeAt < skip.value.intro && skip.value.intro < (el.duration || 0) - 10) {
    resumeAt = skip.value.intro
    skipped = true
  }
  if (resumeAt > 1 && resumeAt < (el.duration || Infinity) - RESUME_TAIL_SECONDS) {
    el.currentTime = resumeAt
    currentTime.value = resumeAt
    if (skipped) flash('已跳过片头')
    else if (resumeAt >= RESUME_MIN_SECONDS) flash(`从 ${formatTime(resumeAt)} 继续播放`)
  }
}

function onPause() {
  if (nativeOn) return
  playing.value = false
  idle.value = false
  saveProgress(true)
  tickWatch()
  watchLastTick = 0
  flushWatch()
}

function onEnded() {
  playing.value = false
  savePosition(progressKey(), 0, true)
  if (!finishedHandled) {
    finishedHandled = true
    handleFinished()
  }
}

// ---------- 快捷键

function isEditableTarget(target) {
  if (!target || !(target instanceof Element)) return false
  if (target.isContentEditable) return true
  return Boolean(target.closest('input, textarea, select, [contenteditable="true"]')) && !target.closest('.vp')
}

let arrowTimer = 0
let arrowHeld = false
let arrowRateActive = false

function keyShortcutAllowed(event) {
  if (event.defaultPrevented || event.ctrlKey || event.metaKey || event.altKey) return false
  if (isEditableTarget(event.target)) return false
  if (document.querySelector('.van-overlay:not([style*="display: none"])')) return false
  return hasSource.value
}

function onKeydown(event) {
  if (!keyShortcutAllowed(event)) return
  const key = event.key
  if (key === 'Escape' && panel.value) {
    event.preventDefault()
    closePanel()
    return
  }
  // → 键：点按快进，按住临时倍速（松开恢复）
  if (key === 'ArrowRight') {
    event.preventDefault()
    if (!event.repeat && !arrowHeld) {
      arrowHeld = true
      arrowTimer = setTimeout(() => {
        if (!playing.value) return
        arrowRateActive = true
        setTempRate(pressRate.value)
        keyHud.value = { type: 'press', rate: pressRate.value }
      }, 350)
    }
    return
  }
  const handlers = {
    ' ': togglePlay,
    k: togglePlay,
    ArrowLeft: () => seekBy(-seekStep.value),
    j: () => seekBy(-seekStep.value),
    l: () => seekBy(seekStep.value),
    ArrowUp: () => changeVolumeBy(0.05),
    ArrowDown: () => changeVolumeBy(-0.05),
    m: toggleMute,
    f: toggleFullscreen,
    c: toggleSub,
    p: () => (pipAvailable ? pipAction() : null),
    '<': () => stepRate(-1),
    '>': () => stepRate(1)
  }
  const handler = handlers[key] || handlers[key.toLowerCase()]
  if (!handler) {
    if (/^[0-9]$/.test(key) && duration.value) {
      event.preventDefault()
      seekTo((Number(key) / 10) * duration.value, true)
    }
    return
  }
  event.preventDefault()
  handler()
  wake()
}

function onKeyup(event) {
  if (event.key !== 'ArrowRight' || !arrowHeld) return
  arrowHeld = false
  clearTimeout(arrowTimer)
  if (arrowRateActive) {
    arrowRateActive = false
    setTempRate(null)
    keyHud.value = null
  } else if (keyShortcutAllowed(event)) {
    seekBy(seekStep.value)
    wake()
  }
}

// 按住 → 时切走窗口收不到 keyup，避免一直停在倍速
function onWindowBlur() {
  arrowHeld = false
  clearTimeout(arrowTimer)
  if (!arrowRateActive) return
  arrowRateActive = false
  setTempRate(null)
  keyHud.value = null
}

// ---------- 全屏 / 状态栏

const clock = ref('')
const battery = ref(null)
let clockTimer = 0

function updateClock() {
  const now = new Date()
  clock.value = `${String(now.getHours()).padStart(2, '0')}:${String(now.getMinutes()).padStart(2, '0')}`
}

// 安卓版：每秒读一次本应用的累计下载量算网速（网页里拿不到，旧版外壳没有这个接口就不显示）
const netSpeed = ref('')
let netTimer = 0
let netLast = null

function formatSpeed(bytes) {
  if (bytes >= 1024 * 1024) return `${(bytes / 1024 / 1024).toFixed(1)} MB/s`
  return `${Math.round(bytes / 1024)} KB/s`
}

function updateNetSpeed() {
  const total = Number(androidPlayer.getRxBytes() ?? -1)
  const now = performance.now()
  if (!(total >= 0)) {
    netSpeed.value = ''
    return
  }
  const seconds = netLast ? (now - netLast.now) / 1000 : 0
  netSpeed.value = formatSpeed(seconds > 0 ? Math.max(0, total - netLast.total) / seconds : 0)
  netLast = { total, now }
}

function stopNetSpeed() {
  clearInterval(netTimer)
  netLast = null
  netSpeed.value = ''
}

async function initBattery() {
  try {
    const manager = await navigator.getBattery?.()
    if (!manager) return
    const sync = () => { battery.value = { level: manager.level, charging: manager.charging } }
    sync()
    manager.addEventListener('levelchange', sync)
    manager.addEventListener('chargingchange', sync)
  } catch (_) {
    battery.value = null
  }
}

function onFullscreenChange() {
  fullscreen.value = pageFullscreen || document.fullscreenElement === rootRef.value
  clearInterval(clockTimer)
  if (fullscreen.value) {
    updateClock()
    clockTimer = setInterval(updateClock, 15_000)
    stopNetSpeed()
    if (androidPlayer.available) {
      updateNetSpeed()
      netTimer = setInterval(updateNetSpeed, 1000)
    }
    // 手机浏览器里横版视频全屏时转横屏（安卓版外壳由原生处理）
    const { w, h } = naturalSize.value
    if (isTouch && !isAndroidShell && !rotatedIn && w > h * 1.1) screen.orientation?.lock?.('landscape').catch(() => {})
  } else {
    stopNetSpeed()
    rotatedIn = false
    if (isTouch && !isAndroidShell) screen.orientation?.unlock?.()
    locked.value = false
  }
  wake()
}

function onDocumentPointerDown(event) {
  if (panel.value && !event.target.closest?.('.vp-panel-wrap, .vp-btn')) closePanel()
}

watch(() => props.storageKey, (next, prev) => {
  if (prev && next !== prev) {
    saveProgress(true)
    watchLastTick = 0
    flushWatch()
  }
})
// 放在上面那个后面：先存好上一集的，再取这一集的
watch(() => props.storageKey, pullProgress, { immediate: true })
useForeground(() => {
  if (!playing.value) pullProgress()
})

watch(effectiveSeriesKey, loadSkip, { immediate: true })

// ---------- 给设置面板用的上下文

provide('vpPanel', reactive({
  page: panel,
  fromMore: panelFromMore,
  go: (page, fromMore = false) => openPanel(page, fromMore),
  RATES,
  PRESS_RATES,
  ASPECTS,
  rate,
  setRate,
  playMode,
  setPlayMode,
  skip,
  setSkip,
  markSkip,
  skipScopeLabel: '对这个视频的所有分集生效，进度条上会标出位置',
  duration,
  formatTime,
  hdr,
  toggleHdr,
  setHdrLevel,
  smooth,
  toggleSmooth,
  rtx,
  openNvidiaApp: () => openRtxTool(openNvidiaApp),
  openDisplaySettings: () => openRtxTool(openWindowsDisplaySettings),
  aspect,
  setAspect,
  rotation,
  mirror,
  rotatePicture,
  toggleMirror,
  resetPicture,
  subSources,
  activeSub,
  selectSub: (id) => selectSub(id),
  loadSubFile,
  subLoading,
  subPrefs,
  subStyle,
  compact,
  setSubPref,
  resetSubPrefs,
  subOffset,
  setSubOffset,
  audioTracks,
  selectAudio,
  audioSummary,
  extrasInMore,
  modeIcon,
  mediaInfo,
  infoBrief,
  canExternal,
  openExternal,
  sleepMode,
  sleepRemaining,
  setSleep,
  stats: playerStats,
  episodes: computed(() => props.episodes),
  currentEpisode: computed(() => props.currentEpisode),
  selectEpisode: (ep) => {
    closePanel()
    emit('select-episode', ep)
  },
  qualityOptions: computed(() => props.qualityOptions),
  currentQuality: computed(() => props.currentQuality),
  selectQuality: (value) => {
    closePanel()
    emit('change-quality', value)
  },
  hoverPreview,
  showInfo,
  gestures: gesturesOn,
  pressRate,
  seekStep,
  isTouch,
  toggle: togglePref,
  setPref
}))

// ---------- 生命周期

let resizeObserver = null
const stopNativeEvents = onHostEvent(onNativeEvent)

onMounted(() => {
  applyPrefs()
  bindMediaSession()
  window.addEventListener('ulw-mini-player-closed', onMiniPlayerClosed)
  // 小窗直接关窗口时组件来不及卸载，靠 pagehide 存进度
  window.addEventListener('pagehide', onPageHide)
  window.addEventListener('ulw-pip', onAndroidPip)
  window.addEventListener(PLAYER_PREFS_EVENT, onPrefsChanged)
  const el = videoRef.value
  if (el) {
    el.volume = volume.value
    el.muted = muted.value
    el.playbackRate = rate.value
    el.textTracks?.addEventListener?.('addtrack', rebuildSubSources)
    el.audioTracks?.addEventListener?.('addtrack', refreshAudioTracks)
  }
  if (typeof ResizeObserver !== 'undefined' && rootRef.value) {
    resizeObserver = new ResizeObserver(([entry]) => {
      const box = entry.contentRect
      rootSize.value = { w: box.width, h: box.height }
    })
    resizeObserver.observe(rootRef.value)
  }
  emit('element', el)
  watchCast()
  initBattery()
  window.addEventListener('keydown', onKeydown)
  window.addEventListener('keyup', onKeyup)
  window.addEventListener('blur', onWindowBlur)
  document.addEventListener('fullscreenchange', onFullscreenChange)
  if (isPhone) (screenOrientation || window).addEventListener(screenOrientation ? 'change' : 'orientationchange', onScreenRotate)
  document.addEventListener('pointerdown', onDocumentPointerDown, true)
  wake()
})

function onPageHide() {
  saveProgress(true)
}

onBeforeUnmount(() => {
  saveProgress(true)
  closeNative()
  stopNativeEvents()
  clearTimeout(nativeSubTimer)
  unbindMediaSession()
  window.removeEventListener('ulw-mini-player-closed', onMiniPlayerClosed)
  window.removeEventListener('pagehide', onPageHide)
  window.removeEventListener('ulw-pip', onAndroidPip)
  window.removeEventListener(PLAYER_PREFS_EVENT, onPrefsChanged)
  tickWatch()
  flushWatch()
  clearTimeout(idleTimer)
  clearTimeout(feedbackTimer)
  clearTimeout(arrowTimer)
  clearInterval(clockTimer)
  stopNetSpeed()
  clearInterval(sleepTimer)
  stopSubTimer()
  gestures.dispose()
  resetStoryboard()
  resizeObserver?.disconnect()
  if (castWatchId != null) videoRef.value?.remote?.cancelWatchAvailability?.(castWatchId).catch(() => {})
  // 离开播放器时把亮度交还系统
  if (androidBrightnessTouched) androidPlayer.setBrightness(-1)
  // 停掉缩略图用的第二个 video 的下载
  if (previewRef.value) {
    previewRef.value.removeAttribute('src')
    previewRef.value.load()
  }
  window.removeEventListener('keydown', onKeydown)
  window.removeEventListener('keyup', onKeyup)
  window.removeEventListener('blur', onWindowBlur)
  document.removeEventListener('fullscreenchange', onFullscreenChange)
  if (isPhone) (screenOrientation || window).removeEventListener(screenOrientation ? 'change' : 'orientationchange', onScreenRotate)
  document.removeEventListener('pointerdown', onDocumentPointerDown, true)
  emit('element', null)
})
</script>

<style scoped>
.vp {
  position: relative;
  width: 100%;
  height: 100%;
  background: #000;
  color: #fff;
  overflow: hidden;
  outline: none;
  user-select: none;
  -webkit-user-select: none;
  -webkit-tap-highlight-color: transparent;
  --vp-accent: rgb(var(--brand-rgb, 99 102 241));
  --vp-pad: 14px;
  --vp-text-shadow: 0 0 2px rgba(0, 0, 0, 0.45), 0 1px 8px rgba(0, 0, 0, 0.55);
}

.vp--fullscreen {
  --vp-pad: max(22px, env(safe-area-inset-left, 0px), env(safe-area-inset-right, 0px));
}

/* iPhone 的页内全屏（popover 顶层），覆盖浏览器给 popover 的默认外观 */
.vp[popover] {
  position: fixed;
  inset: 0;
  width: 100%;
  height: 100%;
  max-width: none;
  max-height: none;
  margin: 0;
  padding: 0;
  border: 0;
  border-radius: 0;
}

/* 安卓 App 的原生播放器盖在上面：网页这边只留一块黑底，手指的滑动用来滚页面 */
.vp--native > * {
  visibility: hidden;
  pointer-events: none;
}

.vp--fullscreen .vp-top { padding-top: max(6px, env(safe-area-inset-top, 0px)); }

.vp-video {
  width: 100%;
  height: 100%;
  display: block;
  object-fit: contain;
  background: #000;
}

.vp-canvas {
  position: absolute;
  inset: 0;
  width: 100%;
  height: 100%;
  object-fit: contain;
  pointer-events: none;
}

.vp-dim {
  position: absolute;
  inset: 0;
  background: #000;
  pointer-events: none;
}

.vp-surface {
  position: absolute;
  inset: 0;
  cursor: pointer;
}

/* 触屏：非全屏时竖向滑动留给页面滚动，横向留给拖进度；全屏时手势全归播放器 */
.vp--touch .vp-surface { touch-action: pan-y; }
.vp--touch.vp--fullscreen .vp-surface { touch-action: none; }

.vp--idle,
.vp--idle .vp-surface {
  cursor: none;
}

.vp--touch.vp--idle,
.vp--touch.vp--idle .vp-surface {
  cursor: auto;
}

/* 上下渐变 */
.vp-shade {
  position: absolute;
  left: 0;
  right: 0;
  pointer-events: none;
  transition: opacity 260ms ease;
}

.vp-shade--top {
  top: 0;
  height: 110px;
  background: linear-gradient(0deg, transparent, rgba(0, 0, 0, 0.6));
}

.vp-shade--bottom {
  bottom: 0;
  height: 190px;
  background: linear-gradient(180deg, transparent, rgba(0, 0, 0, 0.78));
}

/* 顶部 */
.vp-top {
  position: absolute;
  top: 0;
  left: 0;
  right: 0;
  padding: 6px var(--vp-pad) 0;
  transition: opacity 260ms ease, transform 260ms ease;
}

.vp-status {
  display: grid;
  grid-template-columns: 1fr auto 1fr;
  align-items: center;
  gap: 12px;
  padding: 8px 4px 2px;
  font-size: 13px;
  font-variant-numeric: tabular-nums;
}

.vp-status-clock em {
  margin-left: 12px;
  font-style: normal;
  opacity: 0.85;
}

.vp-status-title {
  max-width: 50vw;
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
  font-size: 14px;
}

.vp-status-battery {
  justify-self: end;
  display: inline-flex;
  align-items: center;
  gap: 6px;
}

.vp-status-battery i {
  position: relative;
  width: 22px;
  height: 11px;
  border: 1.5px solid rgba(255, 255, 255, 0.85);
  border-radius: 3px;
}

.vp-status-battery i::before {
  content: '';
  position: absolute;
  inset: 1px;
  width: calc(var(--level) - 2px);
  max-width: calc(100% - 2px);
  border-radius: 1px;
  background: #4ade80;
}

.vp-status-battery i::after {
  content: '';
  position: absolute;
  top: 2.5px;
  right: -4px;
  width: 2px;
  height: 4px;
  border-radius: 0 1px 1px 0;
  background: rgba(255, 255, 255, 0.85);
}

.vp-status-battery--low i::before { background: #f87171; }

.vp-toolbar {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 8px;
  padding-top: 4px;
}

.vp-inline-title {
  margin-left: 6px;
  max-width: 36vw;
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
  font-size: 13px;
  opacity: 0.85;
}

/* 底部 */
.vp-controls {
  position: absolute;
  left: 0;
  right: 0;
  bottom: 0;
  padding: 0 var(--vp-pad) 8px;
  transition: opacity 260ms ease, transform 260ms ease;
}

.vp--fullscreen .vp-controls { padding-bottom: max(14px, env(safe-area-inset-bottom, 0px)); }

.vp-row {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 8px;
}

.vp-chips {
  display: flex;
  flex-wrap: wrap;
  gap: 16px;
  min-width: 0;
  padding-left: 4px;
  font-size: 13px;
  letter-spacing: 0.02em;
  color: rgba(255, 255, 255, 0.9);
  font-variant-numeric: tabular-nums;
}

.vp-row--progress {
  gap: 14px;
  padding: 2px 4px;
}

.vp-time {
  flex: none;
  min-width: 42px;
  font-size: 13px;
  font-variant-numeric: tabular-nums;
  color: rgba(255, 255, 255, 0.92);
}

.vp-time:last-child { text-align: right; }

.vp-row--main {
  position: relative;
  min-height: 52px;
}

.vp-group {
  display: flex;
  align-items: center;
  gap: 4px;
  min-width: 0;
}

.vp-group--side { flex: 1 1 0; }
.vp-group--end { justify-content: flex-end; }
.vp-group--center { flex: none; gap: 14px; }

.vp--idle .vp-controls,
.vp--idle .vp-top,
.vp--idle .vp-shade,
.vp--locked .vp-controls,
.vp--locked .vp-top,
.vp--locked .vp-shade {
  opacity: 0;
  pointer-events: none;
}

.vp--idle .vp-controls { transform: translateY(8px); }
.vp--idle .vp-top { transform: translateY(-8px); }

/* 进度条 */
.vp-progress {
  position: relative;
  flex: 1;
  height: 22px;
  display: flex;
  align-items: center;
  cursor: pointer;
  touch-action: none;
}

.vp-progress-rail {
  position: relative;
  width: 100%;
  height: 4px;
  border-radius: var(--radius-full);
  background: rgba(255, 255, 255, 0.25);
  transition: height 140ms ease;
}

.vp-progress:hover .vp-progress-rail,
.vp-progress--drag .vp-progress-rail {
  height: 6px;
}

.vp-progress-buffer,
.vp-progress-played {
  position: absolute;
  top: 0;
  left: 0;
  bottom: 0;
  border-radius: inherit;
}

.vp-progress-buffer { background: rgba(255, 255, 255, 0.38); }
.vp-progress-played { background: var(--vp-accent); }

.vp-progress-mark {
  position: absolute;
  top: -1px;
  bottom: -1px;
  width: 3px;
  border-radius: 2px;
  background: #fbbf24;
  transform: translateX(-50%);
}

.vp-progress-thumb {
  position: absolute;
  top: 50%;
  width: 14px;
  height: 14px;
  border-radius: 50%;
  background: #fff;
  box-shadow: 0 0 0 4px rgb(var(--brand-rgb, 99 102 241) / 0.35);
  transform: translate(-50%, -50%) scale(0);
  transition: transform 140ms ease;
}

.vp--touch .vp-progress-thumb { transform: translate(-50%, -50%) scale(0.8); }

.vp-progress:hover .vp-progress-thumb,
.vp-progress--drag .vp-progress-thumb {
  transform: translate(-50%, -50%) scale(1);
}

.vp-progress-tip {
  position: absolute;
  bottom: 24px;
  padding: 3px 7px;
  border-radius: var(--radius-xs);
  background: rgba(0, 0, 0, 0.78);
  font-size: 12px;
  font-variant-numeric: tabular-nums;
  transform: translateX(-50%);
  pointer-events: none;
  white-space: nowrap;
}

.vp-preview {
  position: absolute;
  bottom: 28px;
  border-radius: var(--radius-sm);
  overflow: hidden;
  box-shadow: 0 6px 20px rgba(0, 0, 0, 0.45);
  transform: translateX(-50%);
  pointer-events: none;
  z-index: 2;
}

.vp-preview-video {
  display: block;
  width: 100%;
  height: 100%;
  object-fit: cover;
  opacity: 0;
  transition: opacity 0.12s ease;
}

.vp-preview-video--ready { opacity: 1; }

.vp-preview-frame {
  display: block;
  width: 100%;
  height: 100%;
  object-fit: cover;
}

.vp-preview-sprite {
  background-repeat: no-repeat;
}

.vp-preview-time {
  position: absolute;
  left: 50%;
  bottom: 5px;
  padding: 1px 7px;
  border-radius: var(--radius-full);
  background: rgba(0, 0, 0, 0.55);
  transform: translateX(-50%);
  font-size: var(--preview-font, 12px);
  line-height: 1.3;
  font-variant-numeric: tabular-nums;
  white-space: nowrap;
}

/* 按钮 */
.vp-btn {
  appearance: none;
  position: relative;
  display: inline-flex;
  align-items: center;
  justify-content: center;
  height: 40px;
  min-width: 40px;
  padding: 0 8px;
  border: 0;
  border-radius: var(--radius-md);
  background: transparent;
  color: rgba(255, 255, 255, 0.95);
  font: inherit;
  font-size: 13px;
  font-weight: 600;
  cursor: pointer;
  transition: background-color 140ms ease, color 140ms ease, opacity 140ms ease;
}

.vp-btn svg { width: 24px; height: 24px; }
.vp-btn:hover { background: rgba(255, 255, 255, 0.14); color: #fff; }
.vp-btn:disabled { opacity: 0.35; cursor: default; background: none; }
.vp-btn--on { color: var(--vp-accent); }
.vp-btn--text { padding: 0 10px; }

.vp-btn--main { width: 52px; height: 52px; border-radius: 50%; }
.vp-btn--main svg { width: 32px; height: 32px; }

.vp-btn--speed small {
  position: absolute;
  font-size: 11px;
  font-weight: 700;
  pointer-events: none;
}

.vp-btn--speed small { right: 1px; bottom: 3px; font-size: 11px; color: var(--vp-accent); }

.vp-compact-time,
.vp-compact-only { display: none; }

/* 音量 */
.vp-volume { display: flex; align-items: center; }

.vp-volume-slider {
  appearance: none;
  -webkit-appearance: none;
  width: 0;
  height: 4px;
  margin: 0;
  border-radius: var(--radius-full);
  background: linear-gradient(90deg, #fff var(--vp-fill), rgba(255, 255, 255, 0.28) var(--vp-fill));
  opacity: 0;
  cursor: pointer;
  transition: width 180ms ease, opacity 180ms ease, margin 180ms ease;
}

.vp-volume:hover .vp-volume-slider,
.vp-volume-slider:focus-visible {
  width: 80px;
  margin: 0 6px 0 2px;
  opacity: 1;
}

.vp-volume-slider::-webkit-slider-thumb {
  -webkit-appearance: none;
  width: 12px;
  height: 12px;
  border-radius: 50%;
  background: #fff;
}

.vp-volume-slider::-moz-range-thumb {
  width: 12px;
  height: 12px;
  border: 0;
  border-radius: 50%;
  background: #fff;
}

/* 设置面板：右下角浮出，点空白处关闭 */
.vp-panel-wrap {
  position: absolute;
  inset: 0;
  display: flex;
  align-items: flex-end;
  justify-content: flex-end;
  padding: 56px var(--vp-pad) 112px;
  z-index: 5;
}

/* 倍速按钮在右上角，菜单也从右上角弹出 */
.vp-panel-wrap--top {
  --vp-panel-shift: -8px;
  align-items: flex-start;
  padding-bottom: 12px;
}

.vp--fullscreen .vp-panel-wrap--top { padding-top: 88px; }

.vp--compact .vp-panel-wrap {
  align-items: stretch;
  padding: 8px;
}

.vp-panel-enter-active,
.vp-panel-leave-active { transition: opacity 180ms ease, transform 180ms ease; }
.vp-panel-enter-from,
.vp-panel-leave-to { opacity: 0; transform: translateY(var(--vp-panel-shift, 8px)); }

/* 锁定 */
.vp-lock-float {
  position: absolute;
  left: var(--vp-pad);
  top: 50%;
  display: grid;
  place-items: center;
  width: 46px;
  height: 46px;
  margin-top: -23px;
  border: 0;
  border-radius: 50%;
  background: rgba(0, 0, 0, 0.45);
  color: #fff;
  transition: opacity 260ms ease;
  z-index: 4;
}

.vp-lock-float svg { width: 24px; height: 24px; }
.vp--idle .vp-lock-float { opacity: 0; pointer-events: none; }

/* 字幕：控制栏出现时上移，避免被挡 */
.vp-subs {
  position: absolute;
  left: 6%;
  right: 6%;
  bottom: var(--sub-pos, 7%);
  display: flex;
  flex-direction: column;
  align-items: center;
  gap: 2px;
  pointer-events: none;
  transition: bottom 260ms ease;
}

.vp:not(.vp--idle):not(.vp--locked) .vp-subs { bottom: max(var(--sub-pos, 7%), 150px); }
.vp.vp--compact:not(.vp--idle):not(.vp--locked) .vp-subs { bottom: max(var(--sub-pos, 7%), 76px); }
/* 正在调字幕设置：按真实位置显示，不让控制栏顶上去 */
.vp.vp:not(.vp--idle):not(.vp--locked) .vp-subs--tuning { bottom: var(--sub-pos, 7%); z-index: 3; }

.vp-sub-line {
  max-width: 100%;
  padding: 1px 8px;
  border-radius: 4px;
  background: var(--sub-bg);
  color: var(--sub-color, #fff);
  font-family: var(--sub-font, inherit);
  font-size: var(--sub-size, 18px);
  font-weight: var(--sub-weight, 500);
  line-height: 1.35;
  text-align: center;
  white-space: pre-line;
}

.vp-subs--edge-shadow .vp-sub-line { text-shadow: 0 0 3px #000, 0 0 3px #000, 0 1px 2px #000; }
/* 描边画在文字下面，不吃掉笔画 */
.vp-subs--edge-thin .vp-sub-line,
.vp-subs--edge-thick .vp-sub-line { -webkit-text-stroke: 0.1em #000; paint-order: stroke fill; }
.vp-subs--edge-thick .vp-sub-line { -webkit-text-stroke-width: 0.2em; }

/* 中央播放键 / 加载 / 提示 */
.vp-big-play {
  position: absolute;
  top: 50%;
  left: 50%;
  width: 72px;
  height: 72px;
  padding-left: 4px;
  border: 1px solid rgba(255, 255, 255, 0.3);
  border-radius: 50%;
  background: rgba(0, 0, 0, 0.5); /* 画面上不用毛玻璃：会让 RTX 超分 / HDR 失效 */
  color: #fff;
  transform: translate(-50%, -50%);
  cursor: pointer;
  display: grid;
  place-items: center;
  transition: transform 220ms ease, background-color 220ms ease;
}

.vp-big-play svg { width: 32px; height: 32px; }

.vp-big-play:hover {
  background: rgb(var(--brand-rgb, 99 102 241) / 0.75);
  transform: translate(-50%, -50%) scale(1.06);
}

/* 非紧凑版式下中间已经有播放键，暂停时不再盖一个大按钮 */
.vp:not(.vp--compact):not(.vp--idle) .vp-big-play { opacity: 0; pointer-events: none; }

.vp-spinner {
  position: absolute;
  top: 50%;
  left: 50%;
  width: 46px;
  height: 46px;
  margin: -23px 0 0 -23px;
  border: 3px solid rgba(255, 255, 255, 0.2);
  border-top-color: #fff;
  border-radius: 50%;
  animation: vp-spin 0.8s linear infinite;
  pointer-events: none;
}

@keyframes vp-spin {
  to { transform: rotate(360deg); }
}

.vp-feedback {
  position: absolute;
  top: 12px;
  left: 50%;
  font-size: 20px;
  font-weight: 600;
  line-height: 1.3;
  text-shadow: var(--vp-text-shadow);
  transform: translateX(-50%);
  pointer-events: none;
  white-space: nowrap;
  z-index: 3;
}

.vp-hud {
  position: absolute;
  top: 50%;
  left: 50%;
  display: flex;
  flex-direction: column;
  align-items: center;
  gap: 6px;
  padding: 12px 18px;
  border-radius: var(--radius-lg);
  background: rgba(0, 0, 0, 0.62);
  transform: translate(-50%, -50%);
  pointer-events: none;
  font-variant-numeric: tabular-nums;
  z-index: 3;
}

.vp-hud--brightness,
.vp-hud--volume {
  flex-direction: row;
  gap: 10px;
  padding: 10px 16px;
  border-radius: var(--radius-full);
}

.vp-hud--press {
  top: 12px;
  padding: 0;
  background: none;
  text-shadow: var(--vp-text-shadow);
  transform: translateX(-50%);
  white-space: nowrap;
}

/* 拖进度：时间在视频上方正中间，缩略图在进度条上 */
.vp-hud--seek {
  top: 12px;
  gap: 2px;
  padding: 0;
  background: none;
  font-size: 20px;
  font-weight: 600;
  line-height: 1.3;
  text-shadow: var(--vp-text-shadow);
  transform: translateX(-50%);
  white-space: nowrap;
}

.vp--fullscreen .vp-hud--seek,
.vp--fullscreen .vp-hud--press,
.vp--fullscreen .vp-feedback { top: 46px; }
.vp--compact .vp-hud--press,
.vp--compact .vp-feedback { top: 6px; font-size: 15px; }
.vp--compact .vp-hud--seek { top: 6px; gap: 0; font-size: 15px; }

.vp-hud-icon { width: 22px; height: 22px; }

.vp-hud-bar {
  width: 140px;
  height: 4px;
  border-radius: var(--radius-full);
  background: rgba(255, 255, 255, 0.25);
  overflow: hidden;
}

.vp-hud-bar i { display: block; height: 100%; background: #fff; }
.vp-hud-value { min-width: 26px; font-size: 13px; text-align: right; }

.vp-hud-press {
  display: flex;
  align-items: center;
  gap: 6px;
  font-size: 20px;
  font-weight: 600;
  line-height: 1.3;
}

.vp--compact .vp-hud-press { font-size: 15px; }
.vp-hud-press svg { width: 20px; height: 20px; filter: drop-shadow(0 1px 4px rgba(0, 0, 0, 0.55)); }

.vp-hud-rates {
  display: flex;
  gap: 4px;
  font-size: 12px;
}

.vp-hud-rates span {
  padding: 2px 8px;
  border-radius: var(--radius-full);
  color: rgba(255, 255, 255, 0.9);
}

.vp-hud-rates span.on {
  background: var(--vp-accent);
  color: #fff;
  font-weight: 700;
}

.vp-fade-enter-active,
.vp-fade-leave-active { transition: opacity 200ms ease; }
.vp-fade-enter-from,
.vp-fade-leave-to { opacity: 0; }

/* 紧凑版式（页面里的小播放器、手机竖屏、小窗）：一排控制 */
.vp--compact { --vp-pad: 8px; }
.vp--compact .vp-top { display: none; }
.vp--compact .vp-row--meta { display: none; }
.vp--compact .vp-shade--bottom { height: 110px; }
.vp--compact .vp-row--progress { gap: 0; padding: 0 2px; }
.vp--compact .vp-row--progress .vp-time { display: none; }
.vp--compact .vp-row--main { min-height: 40px; }
.vp--compact .vp-group--center { position: absolute; left: 0; gap: 2px; }
.vp--compact .vp-btn--transport { display: none; }
.vp--compact .vp-btn--main { width: 40px; height: 40px; }
.vp--compact .vp-btn--main svg { width: 26px; height: 26px; }
.vp--compact .vp-group--side:first-child { padding-left: 44px; }
.vp--compact .vp-group--side:first-child .vp-btn,
.vp--compact .vp-volume { display: none; }
.vp--compact .vp-compact-time { display: inline; font-size: 12px; font-variant-numeric: tabular-nums; white-space: nowrap; }
.vp--compact .vp-compact-only { display: inline-flex; }
.vp--compact .vp-btn { height: 36px; min-width: 36px; padding: 0 6px; }
.vp--compact .vp-group--end { gap: 0; }
.vp--compact .vp-group--end .vp-btn { min-width: 33px; padding: 0 5px; }
.vp--compact .vp-btn svg { width: 22px; height: 22px; }

@media (max-width: 480px) {
  .vp--fullscreen .vp-group--center { gap: 4px; }
  .vp--fullscreen .vp-chips { gap: 10px; font-size: 12px; }
}

/* 竖屏全屏太窄，收起快进快退按钮（双击左右两侧等效），避免和右侧按钮重叠 */
@media (max-width: 480px) {
  .vp--fullscreen .vp-btn--step { display: none; }
}
</style>
