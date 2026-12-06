<template>
  <div
    ref="rootRef"
    class="vp"
    :class="{
      'vp--idle': idle && playing && !menu,
      'vp--fullscreen': fullscreen,
      'vp--paused': !playing
    }"
    tabindex="0"
    @pointermove="wake"
    @pointerleave="onPointerLeave"
  >
    <video
      ref="videoRef"
      class="vp-video"
      playsinline
      preload="metadata"
      @play="playing = true"
      @pause="onPause"
      @ended="onEnded"
      @timeupdate="onTimeUpdate"
      @durationchange="duration = videoRef?.duration || 0"
      @loadstart="onLoadStart"
      @emptied="onEmptied"
      @loadedmetadata="onLoadedMetadata"
      @progress="updateBuffered"
      @waiting="onBuffering"
      @stalled="onBuffering"
      @suspend="onSuspend"
      @playing="loading = false"
      @canplay="loading = false"
      @seeked="loading = false"
      @volumechange="onVolumeChange"
      @ratechange="rate = videoRef?.playbackRate || 1"
      @enterpictureinpicture="pip = true"
      @leavepictureinpicture="pip = false"
      @error="emit('error', $event)"
    ></video>

    <!-- 点击层：鼠标单击播放/暂停、双击全屏；触屏单击切换控制栏。
         用 click 而不是 pointerup：iOS Safari 只把 click/touchend 算作用户手势，pointerup 里调 play() 会被拦 -->
    <div
      class="vp-surface"
      @pointerdown="lastPointerType = $event.pointerType || ''"
      @click="onSurfaceClick"
      @dblclick="toggleFullscreen"
    ></div>

    <div v-if="loading && hasSource" class="vp-spinner" aria-hidden="true"></div>

    <button
      v-if="!playing && !loading && hasSource"
      type="button"
      class="vp-big-play"
      aria-label="播放"
      @click="togglePlay"
    >
      <svg viewBox="0 0 24 24"><path d="M8 5.5v13l11-6.5z" fill="currentColor" /></svg>
    </button>

    <transition name="vp-fade">
      <div v-if="feedback" :key="feedbackKey" class="vp-feedback">{{ feedback }}</div>
    </transition>

    <div class="vp-gradient" aria-hidden="true"></div>

    <div class="vp-controls" @pointerup.stop @dblclick.stop>
      <!-- 进度条 -->
      <div
        ref="trackRef"
        class="vp-progress"
        :class="{ 'vp-progress--drag': scrubbing }"
        @pointerdown="onScrubStart"
        @pointermove="onTrackHover"
        @pointerleave="hoverRatio = -1"
      >
        <div class="vp-progress-rail">
          <div class="vp-progress-buffer" :style="{ width: `${bufferedRatio * 100}%` }"></div>
          <div class="vp-progress-played" :style="{ width: `${playedRatio * 100}%` }"></div>
          <div class="vp-progress-thumb" :style="{ left: `${playedRatio * 100}%` }"></div>
        </div>
        <!-- 悬停缩略图：本地视频优先用后端预生成的雪碧图（即时切换）；还没生成好时退回第二个 video 跳帧 -->
        <div
          v-show="previewVisible"
          class="vp-preview"
          :style="{ left: `${previewLeft}px` }"
          aria-hidden="true"
        >
          <div
            v-if="storyboardReady"
            class="vp-preview-sprite"
            :style="storyboardStyle"
          ></div>
          <video
            v-show="!storyboardReady"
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
          <span class="vp-preview-time">{{ formatTime(hoverRatio * duration) }}</span>
        </div>
        <div
          v-if="hoverRatio >= 0 && duration && !previewVisible"
          class="vp-progress-tip"
          :style="{ left: `${hoverRatio * 100}%` }"
        >
          {{ formatTime(hoverRatio * duration) }}
        </div>
      </div>

      <div class="vp-bar">
        <div class="vp-group">
          <button v-if="hasPrev" type="button" class="vp-btn" title="上一集" @click="emit('prev')">
            <svg viewBox="0 0 24 24"><path d="M7 6v12M18 6l-9 6 9 6z" fill="currentColor" stroke="currentColor" stroke-width="1.6" stroke-linejoin="round" /></svg>
          </button>
          <button type="button" class="vp-btn vp-btn--main" :title="playing ? '暂停 (空格)' : '播放 (空格)'" @click="togglePlay">
            <svg v-if="playing" viewBox="0 0 24 24"><rect x="6.5" y="5" width="3.8" height="14" rx="1.2" fill="currentColor" /><rect x="13.7" y="5" width="3.8" height="14" rx="1.2" fill="currentColor" /></svg>
            <svg v-else viewBox="0 0 24 24"><path d="M8 5.5v13l11-6.5z" fill="currentColor" /></svg>
          </button>
          <button v-if="hasNext" type="button" class="vp-btn" title="下一集" @click="emit('next')">
            <svg viewBox="0 0 24 24"><path d="M17 6v12M6 6l9 6-9 6z" fill="currentColor" stroke="currentColor" stroke-width="1.6" stroke-linejoin="round" /></svg>
          </button>

          <div class="vp-volume">
            <button type="button" class="vp-btn" :title="muted ? '取消静音 (M)' : '静音 (M)'" @click="toggleMute">
              <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round">
                <path d="M4 9.5h3.5L12 5.5v13l-4.5-4H4z" fill="currentColor" />
                <template v-if="muted || volume === 0"><path d="M16 9.5l5 5M21 9.5l-5 5" /></template>
                <template v-else>
                  <path d="M15.5 9a4 4 0 0 1 0 6" />
                  <path v-if="volume > 0.5" d="M18.5 6.5a7.5 7.5 0 0 1 0 11" />
                </template>
              </svg>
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

          <span class="vp-time">{{ formatTime(currentTime) }} <i>/</i> {{ formatTime(duration) }}</span>
        </div>

        <div class="vp-group">
          <div class="vp-menu-anchor">
            <button type="button" class="vp-btn vp-btn--text" title="倍速" @click="toggleMenu('rate')">
              {{ rate === 1 ? '倍速' : `${rate}x` }}
            </button>
            <div v-if="menu === 'rate'" class="vp-menu">
              <button
                v-for="item in RATES"
                :key="item"
                type="button"
                :class="{ active: item === rate }"
                @click="setRate(item); menu = ''"
              >
                {{ item }}x
              </button>
            </div>
          </div>

          <div v-if="qualityOptions.length > 1" class="vp-menu-anchor">
            <button type="button" class="vp-btn vp-btn--text" title="画质" @click="toggleMenu('quality')">
              {{ qualityOptions[currentQuality]?.name || '画质' }}
            </button>
            <div v-if="menu === 'quality'" class="vp-menu">
              <button
                v-for="option in qualityOptions"
                :key="option.value"
                type="button"
                :class="{ active: option.value === currentQuality }"
                @click="emit('change-quality', option.value); menu = ''"
              >
                {{ option.name }}
              </button>
            </div>
          </div>

          <div class="vp-menu-anchor">
            <button
              type="button"
              class="vp-btn"
              :class="{ 'vp-btn--on': menu === 'settings' }"
              title="播放器设置"
              @click="toggleMenu('settings')"
            >
              <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round">
                <circle cx="12" cy="12" r="3" />
                <path d="M19.4 15a1.7 1.7 0 0 0 .3 1.8l.1.1a2 2 0 1 1-2.8 2.8l-.1-.1a1.7 1.7 0 0 0-1.8-.3 1.7 1.7 0 0 0-1 1.5V21a2 2 0 1 1-4 0v-.1a1.7 1.7 0 0 0-1.1-1.5 1.7 1.7 0 0 0-1.8.3l-.1.1a2 2 0 1 1-2.8-2.8l.1-.1a1.7 1.7 0 0 0 .3-1.8 1.7 1.7 0 0 0-1.5-1H3a2 2 0 1 1 0-4h.1a1.7 1.7 0 0 0 1.5-1.1 1.7 1.7 0 0 0-.3-1.8l-.1-.1a2 2 0 1 1 2.8-2.8l.1.1a1.7 1.7 0 0 0 1.8.3H9a1.7 1.7 0 0 0 1-1.5V3a2 2 0 1 1 4 0v.1a1.7 1.7 0 0 0 1 1.5 1.7 1.7 0 0 0 1.8-.3l.1-.1a2 2 0 1 1 2.8 2.8l-.1.1a1.7 1.7 0 0 0-.3 1.8V9a1.7 1.7 0 0 0 1.5 1H21a2 2 0 1 1 0 4h-.1a1.7 1.7 0 0 0-1.5 1z" />
              </svg>
            </button>
            <div v-if="menu === 'settings'" class="vp-menu vp-menu--settings">
              <button type="button" class="vp-setting" role="switch" :aria-checked="hoverPreview" @click="toggleHoverPreview">
                <span class="vp-setting-text">
                  <span>进度条预览图</span>
                  <small>鼠标悬停进度条时显示画面，会额外读取视频</small>
                </span>
                <span class="vp-switch" :class="{ 'vp-switch--on': hoverPreview }"><i></i></span>
              </button>
              <button type="button" class="vp-setting" role="switch" :aria-checked="autoNext" @click="toggleAutoNext">
                <span class="vp-setting-text">
                  <span>自动连播</span>
                  <small>播完自动播放下一集</small>
                </span>
                <span class="vp-switch" :class="{ 'vp-switch--on': autoNext }"><i></i></span>
              </button>
            </div>
          </div>

          <button
            type="button"
            class="vp-btn"
            :class="{ 'vp-btn--on': autoNext }"
            :title="autoNext ? '自动连播：开' : '自动连播：关'"
            @click="toggleAutoNext"
          >
            <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round">
              <path d="M17 2.5l3.5 3.5-3.5 3.5" /><path d="M3.5 11V9.5a3.5 3.5 0 0 1 3.5-3.5h13.5" />
              <path d="M7 21.5L3.5 18 7 14.5" /><path d="M20.5 13v1.5a3.5 3.5 0 0 1-3.5 3.5H3.5" />
            </svg>
          </button>

          <button type="button" class="vp-btn" title="截图" @click="captureFrame">
            <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round">
              <path d="M4 8.5A2.5 2.5 0 0 1 6.5 6h1.8l1.4-2h4.6l1.4 2h1.8A2.5 2.5 0 0 1 20 8.5v8a2.5 2.5 0 0 1-2.5 2.5h-11A2.5 2.5 0 0 1 4 16.5z" />
              <circle cx="12" cy="12.5" r="3.2" />
            </svg>
          </button>

          <button v-if="pipSupported" type="button" class="vp-btn" :class="{ 'vp-btn--on': pip }" title="画中画 (P)" @click="togglePip">
            <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round">
              <rect x="2.5" y="4.5" width="19" height="15" rx="2.5" />
              <rect x="12" y="11.5" width="7" height="5.5" rx="1" fill="currentColor" stroke="none" />
            </svg>
          </button>

          <button v-if="miniAvailable" type="button" class="vp-btn" title="置顶小窗：在单独的置顶窗口里接着播放" @click="openMiniWindow">
            <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round">
              <rect x="3" y="5" width="13" height="10" rx="2" />
              <path d="M13 19h6a2 2 0 0 0 2-2v-5" />
              <path d="M18 3.5l2.5 2.5M20.5 3.5L18 6" />
            </svg>
          </button>

          <button type="button" class="vp-btn" :title="fullscreen ? '退出全屏 (F)' : '全屏 (F)'" @click="toggleFullscreen">
            <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round">
              <template v-if="fullscreen">
                <path d="M9 4v5H4M15 4v5h5M9 20v-5H4M15 20v-5h5" />
              </template>
              <template v-else>
                <path d="M4 9V4h5M20 9V4h-5M4 15v5h5M20 15v5h-5" />
              </template>
            </svg>
          </button>
        </div>
      </div>
    </div>
  </div>
</template>

<script setup>
/**
 * 自定义视频播放器（替代原生 controls）。
 *
 * 播放源的装载（hls.js / 直链）仍由 useVideoPlayback 负责：组件挂载后通过 element 事件
 * 把内部 <video> 交给页面，页面再赋给 useVideoPlayback 的 videoPlayer。
 *
 * 功能：进度条（缓冲/悬停时间/拖动）、音量、倍速、画质、上一集/下一集、自动连播、
 * 截图、画中画、全屏、快捷键、断点续播（按 storageKey 记忆）。
 */
import { computed, onBeforeUnmount, onMounted, ref, watch } from 'vue'
import { desktopReady, openDesktopMiniPlayer } from '@/runtime/desktopShell'

const props = defineProps({
  /** 断点续播的存储键（区分视频与集数）；为空则不记忆进度 */
  storageKey: { type: String, default: '' },
  qualityOptions: { type: Array, default: () => [] },
  currentQuality: { type: Number, default: 0 },
  hasPrev: { type: Boolean, default: false },
  hasNext: { type: Boolean, default: false },
  /** 系统媒体控制（媒体键、Win11 音量弹窗）里显示的标题 / 演员 / 封面 */
  mediaTitle: { type: String, default: '' },
  mediaArtist: { type: String, default: '' },
  mediaArtwork: { type: String, default: '' },
  /** 桌面端置顶小窗里使用：不再显示「置顶小窗」按钮 */
  miniMode: { type: Boolean, default: false }
})

const emit = defineEmits(['element', 'error', 'change-quality', 'prev', 'next', 'watch'])

const RATES = [0.5, 0.75, 1, 1.25, 1.5, 2, 3]
const PREF_KEY = 'ultimate.player.prefs'
const PROGRESS_PREFIX = 'ultimate.player.progress:'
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
const trackRef = ref(null)

const playing = ref(false)
const loading = ref(false)
const currentTime = ref(0)
const duration = ref(0)
const bufferedEnd = ref(0)
const volume = ref(1)
const muted = ref(false)
const rate = ref(1)
const autoNext = ref(true)
/** 进度条悬停缩略图（播放器设置里可关，省流量/性能） */
const hoverPreview = ref(true)
const fullscreen = ref(false)
const pip = ref(false)
const idle = ref(false)
const menu = ref('')
const scrubbing = ref(false)
const hoverRatio = ref(-1)
const feedback = ref('')
const feedbackKey = ref(0)
const hasSource = ref(false)

const pipSupported = typeof document !== 'undefined' && document.pictureInPictureEnabled === true

const playedRatio = computed(() => (duration.value ? Math.min(1, currentTime.value / duration.value) : 0))
const bufferedRatio = computed(() => (duration.value ? Math.min(1, bufferedEnd.value / duration.value) : 0))

let idleTimer = 0
let feedbackTimer = 0
let lastSavedAt = 0
let lastKnownTime = 0
let lastLoadedKey = ''
let lastPointerType = ''

// ---------- 偏好（音量 / 倍速 / 连播）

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
      autoNext: autoNext.value,
      hoverPreview: hoverPreview.value
    }))
  } catch (_) {
    // 存储不可用时忽略
  }
}

// ---------- 断点续播

function progressKey() {
  return props.storageKey ? PROGRESS_PREFIX + props.storageKey : ''
}

function readProgress() {
  const key = progressKey()
  if (!key) return 0
  const value = Number(localStorage.getItem(key))
  return Number.isFinite(value) ? value : 0
}

function saveProgress(force = false) {
  const key = progressKey()
  const el = videoRef.value
  if (!key || !el || !duration.value) return
  const now = Date.now()
  if (!force && now - lastSavedAt < 3000) return
  lastSavedAt = now
  try {
    if (el.currentTime < RESUME_MIN_SECONDS || el.currentTime > duration.value - RESUME_TAIL_SECONDS) {
      localStorage.removeItem(key)
    } else {
      localStorage.setItem(key, String(Math.floor(el.currentTime)))
    }
  } catch (_) {
    // 忽略
  }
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
  feedback.value = text
  feedbackKey.value += 1
  clearTimeout(feedbackTimer)
  feedbackTimer = setTimeout(() => { feedback.value = '' }, 900)
}

function wake() {
  idle.value = false
  clearTimeout(idleTimer)
  idleTimer = setTimeout(() => { idle.value = true }, IDLE_MS)
}

function onPointerLeave(event) {
  // 触屏/触控笔抬起手指时浏览器也会发 pointerleave，若当作“鼠标移出”立即隐藏控制栏，
  // 平板上控制栏一出现就消失且不可点击。只有真正的鼠标移出才立即隐藏，触屏交给空闲计时器。
  if (event && event.pointerType && event.pointerType !== 'mouse') return
  if (!scrubbing.value) {
    clearTimeout(idleTimer)
    idle.value = true
  }
}

// ---------- 播放控制

function elementHasSource(el) {
  return Boolean(el && (el.currentSrc || el.getAttribute('src') || el.srcObject))
}

function togglePlay() {
  const el = videoRef.value
  // iOS 不预载元数据，loadedmetadata 要等开始播放才来，所以按「设置了播放源」判断
  if (!el || !(hasSource.value || elementHasSource(el))) return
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
  el.currentTime = target
  currentTime.value = target
  if (showFeedback) flash(formatTime(target))
}

function seekBy(delta) {
  const el = videoRef.value
  if (!el) return
  seekTo(el.currentTime + delta)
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
  if (el) el.playbackRate = value
  writePrefs()
  flash(`${value}x 倍速`)
}

function stepRate(direction) {
  const index = RATES.indexOf(rate.value)
  const next = RATES[Math.max(0, Math.min(RATES.length - 1, (index < 0 ? 2 : index) + direction))]
  setRate(next)
}

function toggleAutoNext() {
  autoNext.value = !autoNext.value
  writePrefs()
  flash(autoNext.value ? '自动连播已开启' : '自动连播已关闭')
}

function toggleHoverPreview() {
  hoverPreview.value = !hoverPreview.value
  writePrefs()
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

function toggleMenu(name) {
  menu.value = menu.value === name ? '' : name
  wake()
}

async function toggleFullscreen() {
  const root = rootRef.value
  if (!root) return
  try {
    if (document.fullscreenElement) {
      await document.exitFullscreen()
    } else {
      await root.requestFullscreen()
    }
  } catch (_) {
    // 部分 WebView 不支持全屏 API，退回到原生视频全屏
    videoRef.value?.webkitEnterFullscreen?.()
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

// ---------- 进度条悬停缩略图

const PREVIEW_WIDTH = 168
const previewRef = ref(null)
const previewSrc = ref('')
const previewReady = ref(false)
const previewFailed = ref(false)
const trackWidth = ref(0)
// 只给鼠标悬停用：触屏拖动时第二个 video 在 iOS 上不会加载画面，也白白耗流量
const previewByMouse = ref(false)
let previewLoadedSrc = ''
let previewSeeking = false
let previewPending = -1

const previewVisible = computed(() => (
  hoverPreview.value && previewByMouse.value &&
  hoverRatio.value >= 0 && duration.value > 0 && !!previewSrc.value &&
  (storyboardReady.value || !previewFailed.value)
))

// 缩略图框居中对准悬停位置，但不超出进度条两端
const previewLeft = computed(() => {
  const width = trackWidth.value
  const half = PREVIEW_WIDTH / 2
  const x = hoverRatio.value * width
  if (width <= PREVIEW_WIDTH) return width / 2
  return Math.max(half, Math.min(width - half, x))
})

function syncPreviewSource() {
  const src = String(videoRef.value?.currentSrc || videoRef.value?.src || '')
  // hls.js 走 MediaSource（blob:），第二个 video 无法复用，只显示时间
  const usable = src && !src.startsWith('blob:') && !src.startsWith('mediasource:')
  const next = usable ? src : ''
  if (next !== previewSrc.value) {
    previewSrc.value = next
    loadStoryboard(next)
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
  if (storyboardReady.value) return
  if (previewFailed.value) return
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

// ---------- 进度条预览雪碧图（本地视频）

const storyboard = ref(null)
const storyboardReady = ref(false)
let storyboardToken = 0
let storyboardTimer = 0
let storyboardImages = []

function storyboardEndpoint(src) {
  try {
    const url = new URL(src, window.location.href)
    const match = url.pathname.match(/^(.*\/video)\/local-stream\/([^/]+)$/)
    if (!match) return null
    const episode = url.searchParams.get('episode')
    const query = episode ? `?episode=${encodeURIComponent(episode)}` : ''
    return { url: `${url.origin}${match[1]}/local-storyboard/${match[2]}${query}`, origin: url.origin }
  } catch (_) {
    return null
  }
}

function resetStoryboard() {
  storyboardToken += 1
  clearTimeout(storyboardTimer)
  storyboard.value = null
  storyboardReady.value = false
  storyboardImages = []
}

async function loadStoryboard(src, attempt = 0) {
  if (attempt === 0) resetStoryboard()
  const endpoint = src && hoverPreview.value ? storyboardEndpoint(src) : null
  if (!endpoint) return
  const token = storyboardToken
  let data = null
  try {
    const resp = await fetch(endpoint.url, { credentials: 'include' })
    data = resp.ok ? (await resp.json())?.data : null
  } catch (_) {
    data = null
  }
  if (token !== storyboardToken || !data) return
  if (data.status === 'pending') {
    // 后台生成中：长片要读完整个文件，逐步放慢轮询，最多等几分钟
    if (attempt < 40) storyboardTimer = setTimeout(() => loadStoryboard(src, attempt + 1), Math.min(2000 + attempt * 500, 8000))
    return
  }
  if (data.status !== 'ready' || !data.sheet_urls?.length || !data.tile_width || !data.tile_height) return
  const urls = data.sheet_urls.map((path) => new URL(path, endpoint.origin).href)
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

const storyboardStyle = computed(() => {
  const sb = storyboard.value
  if (!sb) return {}
  const width = PREVIEW_WIDTH - 6
  const height = width * sb.tile_height / sb.tile_width
  const perSheet = sb.columns * sb.rows
  const time = Math.max(0, hoverRatio.value * duration.value)
  const index = Math.min(sb.count - 1, Math.floor(time / sb.interval))
  const sheet = Math.min(sb.urls.length - 1, Math.floor(index / perSheet))
  const cell = index - sheet * perSheet
  const col = cell % sb.columns
  const row = Math.floor(cell / sb.columns)
  return {
    height: `${height}px`,
    backgroundImage: `url("${sb.urls[sheet]}")`,
    backgroundSize: `${width * sb.columns}px ${height * sb.rows}px`,
    backgroundPosition: `${-col * width}px ${-row * height}px`
  }
})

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
  setMediaAction('seekbackward', (details) => seekBy(-(details?.seekOffset || 10)))
  setMediaAction('seekforward', (details) => seekBy(details?.seekOffset || 10))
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

watch(() => [props.mediaTitle, props.mediaArtist, props.mediaArtwork], updateMediaMetadata)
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

function onPreviewError() {
  if (!previewLoadedSrc) return
  previewFailed.value = true
  previewSeeking = false
}

function onScrubStart(event) {
  if (!duration.value || event.button > 0) return
  scrubbing.value = true
  trackRef.value?.setPointerCapture?.(event.pointerId)
  currentTime.value = ratioFromEvent(event) * duration.value
  const finish = (endEvent) => {
    scrubbing.value = false
    seekTo(ratioFromEvent(endEvent) * duration.value)
    trackRef.value?.removeEventListener('pointerup', finish)
    trackRef.value?.removeEventListener('pointercancel', finish)
    if (endEvent.pointerType !== 'mouse') hoverRatio.value = -1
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

// ---------- 媒体事件

function onTimeUpdate() {
  const el = videoRef.value
  if (!el) return
  if (!scrubbing.value) currentTime.value = el.currentTime
  if (el.currentTime > 0) lastKnownTime = el.currentTime
  updateBuffered()
  saveProgress()
  tickWatch()
}

function onLoadStart() {
  // 设置了新的播放源就显示播放按钮；iOS 上页面异步取到地址后自动 play() 会被拦，需要用户再点一次
  if (elementHasSource(videoRef.value)) hasSource.value = true
}

function onEmptied() {
  hasSource.value = elementHasSource(videoRef.value)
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
  duration.value = el.duration || 0
  el.playbackRate = rate.value
  syncPreviewSource()
  // 同一集换画质：接着刚才的位置；换了一集/一个视频：读记忆的进度
  const key = props.storageKey
  const resumeAt = key && key === lastLoadedKey && lastKnownTime > 1 ? lastKnownTime : readProgress()
  lastLoadedKey = key
  lastKnownTime = 0
  if (resumeAt > 1 && resumeAt < (el.duration || Infinity) - RESUME_TAIL_SECONDS) {
    el.currentTime = resumeAt
    currentTime.value = resumeAt
    if (resumeAt >= RESUME_MIN_SECONDS) flash(`从 ${formatTime(resumeAt)} 继续播放`)
  }
}

function onPause() {
  playing.value = false
  idle.value = false
  saveProgress(true)
  tickWatch()
  watchLastTick = 0
  flushWatch()
}

function onEnded() {
  playing.value = false
  const key = progressKey()
  if (key) {
    try { localStorage.removeItem(key) } catch (_) { /* 忽略 */ }
  }
  if (autoNext.value && props.hasNext) {
    flash('播放下一集')
    emit('next')
  }
}

function onSurfaceClick(event) {
  if (menu.value) {
    menu.value = ''
    return
  }
  // Chrome 的 click 是 PointerEvent 带 pointerType；Safari 的 click 是 MouseEvent，用按下时记的类型
  const pointerType = event.pointerType || lastPointerType
  if (pointerType === 'touch' || pointerType === 'pen') {
    // 触屏：第一次点亮控制栏，控制栏可见时再点才切换播放
    if (idle.value && playing.value) {
      wake()
    } else {
      togglePlay()
    }
    return
  }
  if (event.button === 0) togglePlay()
}

// ---------- 快捷键

function isEditableTarget(target) {
  if (!target || !(target instanceof Element)) return false
  if (target.isContentEditable) return true
  return Boolean(target.closest('input, textarea, select, [contenteditable="true"]')) && !target.closest('.vp')
}

function onKeydown(event) {
  if (event.defaultPrevented || event.ctrlKey || event.metaKey || event.altKey) return
  if (isEditableTarget(event.target)) return
  if (document.querySelector('.van-overlay:not([style*="display: none"])')) return
  if (!hasSource.value) return

  const key = event.key
  const handlers = {
    ' ': togglePlay,
    k: togglePlay,
    ArrowLeft: () => seekBy(-5),
    ArrowRight: () => seekBy(5),
    j: () => seekBy(-10),
    l: () => seekBy(10),
    ArrowUp: () => changeVolumeBy(0.05),
    ArrowDown: () => changeVolumeBy(-0.05),
    m: toggleMute,
    f: toggleFullscreen,
    p: togglePip,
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

function onFullscreenChange() {
  fullscreen.value = document.fullscreenElement === rootRef.value
}

function onDocumentPointerDown(event) {
  if (menu.value && !event.target.closest?.('.vp-menu-anchor')) menu.value = ''
}

watch(() => props.storageKey, (next, prev) => {
  if (prev && next !== prev) {
    saveProgress(true)
    watchLastTick = 0
    flushWatch()
  }
})

onMounted(() => {
  bindMediaSession()
  window.addEventListener('ulw-mini-player-closed', onMiniPlayerClosed)
  // 小窗直接关窗口时组件来不及卸载，靠 pagehide 存进度
  window.addEventListener('pagehide', onPageHide)
  const prefs = readPrefs()
  const el = videoRef.value
  if (Number.isFinite(prefs.volume)) volume.value = Math.max(0, Math.min(1, prefs.volume))
  muted.value = Boolean(prefs.muted)
  if (RATES.includes(prefs.rate)) rate.value = prefs.rate
  if (typeof prefs.autoNext === 'boolean') autoNext.value = prefs.autoNext
  if (typeof prefs.hoverPreview === 'boolean') hoverPreview.value = prefs.hoverPreview
  if (el) {
    el.volume = volume.value
    el.muted = muted.value
    el.playbackRate = rate.value
  }
  emit('element', el)
  window.addEventListener('keydown', onKeydown)
  document.addEventListener('fullscreenchange', onFullscreenChange)
  document.addEventListener('pointerdown', onDocumentPointerDown, true)
  wake()
})

function onPageHide() {
  saveProgress(true)
}

onBeforeUnmount(() => {
  saveProgress(true)
  unbindMediaSession()
  window.removeEventListener('ulw-mini-player-closed', onMiniPlayerClosed)
  window.removeEventListener('pagehide', onPageHide)
  tickWatch()
  flushWatch()
  clearTimeout(idleTimer)
  clearTimeout(feedbackTimer)
  resetStoryboard()
  // 停掉缩略图用的第二个 video 的下载
  if (previewRef.value) {
    previewRef.value.removeAttribute('src')
    previewRef.value.load()
  }
  window.removeEventListener('keydown', onKeydown)
  document.removeEventListener('fullscreenchange', onFullscreenChange)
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
  --vp-accent: rgb(var(--brand-rgb, 99 102 241));
}

.vp-video {
  width: 100%;
  height: 100%;
  display: block;
  object-fit: contain;
  background: #000;
}

.vp-surface {
  position: absolute;
  inset: 0;
  cursor: pointer;
}

.vp--idle,
.vp--idle .vp-surface {
  cursor: none;
}

.vp-gradient {
  position: absolute;
  left: 0;
  right: 0;
  bottom: 0;
  height: 120px;
  background: linear-gradient(180deg, transparent, rgba(0, 0, 0, 0.72));
  pointer-events: none;
  transition: opacity 260ms ease;
}

.vp-controls {
  position: absolute;
  left: 0;
  right: 0;
  bottom: 0;
  padding: 0 14px 8px;
  transition: opacity 260ms ease, transform 260ms ease;
}

.vp--idle .vp-controls,
.vp--idle .vp-gradient {
  opacity: 0;
  pointer-events: none;
}

.vp--idle .vp-controls {
  transform: translateY(6px);
}

/* 进度条 */
.vp-progress {
  position: relative;
  height: 18px;
  display: flex;
  align-items: center;
  cursor: pointer;
  touch-action: none;
}

.vp-progress-rail {
  position: relative;
  width: 100%;
  height: 4px;
  border-radius: 999px;
  background: rgba(255, 255, 255, 0.22);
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

.vp-progress-buffer {
  background: rgba(255, 255, 255, 0.38);
}

.vp-progress-played {
  background: var(--vp-accent);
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

.vp-progress:hover .vp-progress-thumb,
.vp-progress--drag .vp-progress-thumb {
  transform: translate(-50%, -50%) scale(1);
}

.vp-progress-tip {
  position: absolute;
  bottom: 20px;
  padding: 3px 7px;
  border-radius: 6px;
  background: rgba(0, 0, 0, 0.78);
  font-size: 12px;
  font-variant-numeric: tabular-nums;
  transform: translateX(-50%);
  pointer-events: none;
  white-space: nowrap;
}

.vp-preview {
  position: absolute;
  bottom: 22px;
  width: 168px;
  padding: 3px;
  border-radius: 8px;
  background: rgba(0, 0, 0, 0.82);
  box-shadow: 0 6px 20px rgba(0, 0, 0, 0.45);
  transform: translateX(-50%);
  pointer-events: none;
  display: flex;
  flex-direction: column;
  align-items: center;
  gap: 3px;
}

.vp-preview-video {
  display: block;
  width: 100%;
  aspect-ratio: 16 / 9;
  object-fit: contain;
  border-radius: 5px;
  background: #000;
  opacity: 0;
  transition: opacity 0.12s ease;
}

.vp-preview-sprite {
  width: 100%;
  border-radius: 5px;
  background-color: #000;
  background-repeat: no-repeat;
}

.vp-preview-video--ready {
  opacity: 1;
}

.vp-preview-time {
  font-size: 12px;
  line-height: 1.3;
  font-variant-numeric: tabular-nums;
  white-space: nowrap;
}

/* 控制栏 */
.vp-bar {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 8px;
}

.vp-group {
  display: flex;
  align-items: center;
  gap: 2px;
  min-width: 0;
}

.vp-btn {
  appearance: none;
  display: inline-flex;
  align-items: center;
  justify-content: center;
  height: 36px;
  min-width: 36px;
  padding: 0 7px;
  border: 0;
  border-radius: 8px;
  background: transparent;
  color: rgba(255, 255, 255, 0.92);
  font: inherit;
  font-size: 13px;
  font-weight: 600;
  cursor: pointer;
  transition: background-color 140ms ease, color 140ms ease;
}

.vp-btn svg {
  width: 21px;
  height: 21px;
}

.vp-btn--main svg {
  width: 24px;
  height: 24px;
}

.vp-btn:hover {
  background: rgba(255, 255, 255, 0.14);
  color: #fff;
}

.vp-btn--on {
  color: var(--vp-accent);
}

.vp-btn--text {
  padding: 0 10px;
}

.vp-time {
  margin-left: 6px;
  font-size: 13px;
  font-variant-numeric: tabular-nums;
  color: rgba(255, 255, 255, 0.9);
  white-space: nowrap;
}

.vp-time i {
  font-style: normal;
  opacity: 0.55;
  margin: 0 2px;
}

/* 音量 */
.vp-volume {
  display: flex;
  align-items: center;
}

.vp-volume-slider {
  appearance: none;
  -webkit-appearance: none;
  width: 0;
  height: 4px;
  margin: 0;
  border-radius: 999px;
  background: linear-gradient(90deg, #fff var(--vp-fill), rgba(255, 255, 255, 0.28) var(--vp-fill));
  opacity: 0;
  cursor: pointer;
  transition: width 180ms ease, opacity 180ms ease, margin 180ms ease;
}

.vp-volume:hover .vp-volume-slider,
.vp-volume-slider:focus-visible {
  width: 72px;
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

/* 菜单 */
.vp-menu-anchor {
  position: relative;
}

.vp-menu {
  position: absolute;
  right: 0;
  bottom: calc(100% + 8px);
  min-width: 96px;
  max-height: 260px;
  overflow-y: auto;
  padding: 6px;
  border-radius: 12px;
  background: rgba(22, 22, 28, 0.94);
  border: 1px solid rgba(255, 255, 255, 0.1);
  box-shadow: 0 12px 32px rgba(0, 0, 0, 0.45);
  backdrop-filter: blur(12px);
  display: grid;
  gap: 2px;
  z-index: 3;
}

.vp-menu button {
  appearance: none;
  border: 0;
  border-radius: 8px;
  padding: 7px 12px;
  background: transparent;
  color: rgba(255, 255, 255, 0.86);
  font: inherit;
  font-size: 13px;
  text-align: center;
  white-space: nowrap;
  cursor: pointer;
}

.vp-menu button:hover {
  background: rgba(255, 255, 255, 0.12);
  color: #fff;
}

.vp-menu button.active {
  color: var(--vp-accent);
  font-weight: 700;
}

.vp-menu--settings {
  width: 248px;
  max-width: calc(100vw - 32px);
}

.vp-menu button.vp-setting {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 12px;
  padding: 8px 10px;
  text-align: left;
  white-space: normal;
}

.vp-setting-text {
  display: grid;
  gap: 2px;
  min-width: 0;
}

.vp-setting-text small {
  font-size: 11px;
  line-height: 1.35;
  color: rgba(255, 255, 255, 0.5);
}

.vp-switch {
  flex-shrink: 0;
  position: relative;
  width: 34px;
  height: 20px;
  border-radius: 999px;
  background: rgba(255, 255, 255, 0.22);
  transition: background 0.18s ease;
}

.vp-switch i {
  position: absolute;
  top: 2px;
  left: 2px;
  width: 16px;
  height: 16px;
  border-radius: 50%;
  background: #fff;
  transition: transform 0.18s ease;
}

.vp-switch--on {
  background: var(--vp-accent);
}

.vp-switch--on i {
  transform: translateX(14px);
}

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
  background: rgba(0, 0, 0, 0.38);
  color: #fff;
  backdrop-filter: blur(10px);
  transform: translate(-50%, -50%);
  cursor: pointer;
  display: grid;
  place-items: center;
  transition: transform 220ms ease, background-color 220ms ease;
}

.vp-big-play svg {
  width: 32px;
  height: 32px;
}

.vp-big-play:hover {
  background: rgb(var(--brand-rgb, 99 102 241) / 0.75);
  transform: translate(-50%, -50%) scale(1.06);
}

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
  top: 16%;
  left: 50%;
  padding: 8px 16px;
  border-radius: 10px;
  background: rgba(0, 0, 0, 0.62);
  font-size: 14px;
  font-weight: 600;
  transform: translateX(-50%);
  pointer-events: none;
  white-space: nowrap;
}

.vp-fade-enter-active,
.vp-fade-leave-active {
  transition: opacity 200ms ease;
}

.vp-fade-enter-from,
.vp-fade-leave-to {
  opacity: 0;
}

@media (max-width: 640px) {
  .vp-controls {
    padding: 0 8px 4px;
  }

  .vp-btn {
    height: 32px;
    min-width: 32px;
    padding: 0 5px;
  }

  .vp-volume-slider,
  .vp-time i,
  .vp-btn[title='截图'] {
    display: none;
  }

  .vp-time {
    font-size: 12px;
  }
}
</style>
