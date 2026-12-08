<template>
  <div class="pp" :class="`pp--${p.page}`" @pointerdown.stop @click.stop @dblclick.stop>
    <!-- 滚动放在没有圆角的内层：圆角 + 滚动会让底下的画面退出硬件视频层，RTX 超分 / HDR 失效 -->
    <div class="pp-scroll">
      <div v-if="title" class="pp-head">
        <button v-if="p.fromMore || p.page === 'subtitleStyle'" type="button" class="pp-back" aria-label="返回" @click="goBack">
          <PlayerIcon name="arrowLeft" />
        </button>
        <span>{{ title }}</span>
        <!-- 竖屏时面板会盖住画面里的字幕，标题旁放一句示例 -->
        <span v-if="p.page === 'subtitleStyle' && p.compact" class="pp-sub-sample" :class="`vp-subs--edge-${p.subPrefs.subEdge}`" :style="p.subStyle"><i class="vp-sub-line">字幕示例</i></span>
      </div>

      <!-- 根菜单（⋯） -->
      <template v-if="p.page === 'more'">
        <button v-for="item in rootItems" :key="item.page" type="button" class="pp-row pp-row--link" @click="p.go(item.page, true)">
          <PlayerIcon :name="item.icon" class="pp-row-icon" />
          <span class="pp-row-label">{{ item.label }}</span>
          <span class="pp-row-value">{{ item.value }}</span>
          <PlayerIcon name="chevron" class="pp-chevron" />
        </button>
      </template>

      <!-- 倍速 -->
      <template v-else-if="p.page === 'speed'">
        <div class="pp-chips pp-chips--grid">
          <button v-for="r in p.RATES" :key="r" type="button" class="pp-chip" :class="{ on: r === p.rate }" @click="p.setRate(r)">
            {{ r }}x
          </button>
        </div>
        <p class="pp-note">触屏长按画面临时倍速，按住左右移动换倍数；键盘按住 → 键</p>
      </template>

      <!-- 剧集 -->
      <template v-else-if="p.page === 'playlist'">
        <div class="pp-list">
          <button
            v-for="ep in p.episodes"
            :key="ep.index"
            type="button"
            class="pp-episode"
            :class="{ on: ep.index === p.currentEpisode }"
            @click="p.selectEpisode(ep)"
          >
            <span class="pp-episode-index">{{ ep.label || ep.index }}</span>
            <span class="pp-episode-name">{{ ep.name }}</span>
          </button>
        </div>
      </template>

      <!-- 画质 -->
      <template v-else-if="p.page === 'quality'">
        <button
          v-for="option in p.qualityOptions"
          :key="option.value"
          type="button"
          class="pp-row pp-row--option"
          :class="{ on: option.value === p.currentQuality }"
          @click="p.selectQuality(option.value)"
        >
          <span class="pp-row-label">{{ option.name }}</span>
          <PlayerIcon v-if="option.value === p.currentQuality" name="check" class="pp-check" />
        </button>
      </template>

      <!-- 播放模式 -->
      <template v-else-if="p.page === 'mode'">
        <button
          v-for="mode in PLAY_MODES"
          :key="mode.value"
          type="button"
          class="pp-row pp-row--option"
          :class="{ on: mode.value === p.playMode }"
          @click="p.setPlayMode(mode.value)"
        >
          <span class="pp-row-text">
            <span class="pp-row-label">{{ mode.label }}</span>
            <small>{{ mode.desc }}</small>
          </span>
          <PlayerIcon v-if="mode.value === p.playMode" name="check" class="pp-check" />
        </button>
      </template>

      <!-- 片头片尾 -->
      <template v-else-if="p.page === 'skip'">
        <div class="pp-row">
          <span class="pp-row-text">
            <span class="pp-row-label">跳过片头片尾</span>
            <small>{{ p.skipScopeLabel }}</small>
          </span>
          <button type="button" class="pp-switch" :class="{ on: p.skip.enabled }" role="switch" :aria-checked="p.skip.enabled" @click="p.setSkip({ enabled: !p.skip.enabled })"><i /></button>
        </div>
        <div v-for="part in SKIP_PARTS" :key="part.key" class="pp-skip">
          <div class="pp-skip-head">
            <span>{{ part.label }}</span>
            <b>{{ p.skip[part.key] ? p.formatTime(p.skip[part.key]) : '未设置' }}</b>
          </div>
          <div class="pp-chips">
            <button type="button" class="pp-chip" @click="p.setSkip({ [part.key]: Math.max(0, p.skip[part.key] - 5) })">-5 秒</button>
            <button type="button" class="pp-chip" @click="p.setSkip({ [part.key]: p.skip[part.key] + 5 })">+5 秒</button>
            <button type="button" class="pp-chip pp-chip--accent" @click="p.markSkip(part.key)">{{ part.mark }}</button>
            <button v-if="p.skip[part.key]" type="button" class="pp-chip" @click="p.setSkip({ [part.key]: 0 })">清除</button>
          </div>
        </div>
        <p class="pp-note">片头：从开头跳到这里；片尾：剩这么多时直接按「播放完」处理（连播下一集）。</p>
      </template>

      <!-- 画质增强 -->
      <template v-else-if="p.page === 'enhance'">
        <template v-if="p.rtx">
          <div class="pp-section-label">{{ p.rtx.gpu }} 显卡增强</div>
          <div v-for="item in RTX_ITEMS" :key="item.key" class="pp-row">
            <i class="pp-dot" :class="{ on: p.rtx[item.key].ok }" aria-hidden="true"></i>
            <span class="pp-row-text">
              <span class="pp-row-label">{{ item.label }}</span>
              <small>{{ p.rtx[item.key].text }}</small>
            </span>
          </div>
          <p class="pp-note">开关在 NVIDIA App 的「系统 → 视频」里，打开后满足条件就自动生效。</p>
          <div v-if="p.rtx.desktop" class="pp-chips">
            <button type="button" class="pp-chip" @click="p.openNvidiaApp()">NVIDIA App</button>
            <button type="button" class="pp-chip" @click="p.openDisplaySettings()">Windows HDR 设置</button>
          </div>
        </template>
        <template v-if="p.hdr">
          <div class="pp-row">
            <span class="pp-row-text">
              <span class="pp-row-label">实时 HDR</span>
              <small>{{ p.hdr.text }}</small>
            </span>
            <button type="button" class="pp-switch" :class="{ on: p.hdr.on }" role="switch" aria-label="实时 HDR" :aria-checked="p.hdr.on" :disabled="p.hdr.disabled" @click="p.toggleHdr()"><i /></button>
          </div>
          <div v-if="p.hdr.on" class="pp-chips">
            <button v-for="(item, key) in HDR_LEVELS" :key="key" type="button" class="pp-chip" :class="{ on: key === p.hdr.level }" @click="p.setHdrLevel(key)">{{ item.label }}</button>
          </div>
        </template>
        <div v-if="p.smooth" class="pp-row">
          <span class="pp-row-text">
            <span class="pp-row-label">插帧</span>
            <small>{{ p.smooth.text }}</small>
          </span>
          <button type="button" class="pp-switch" :class="{ on: p.smooth.on }" role="switch" aria-label="插帧" :aria-checked="p.smooth.on" :disabled="p.smooth.disabled" @click="p.toggleSmooth()"><i /></button>
        </div>
      </template>

      <!-- 画面 -->
      <template v-else-if="p.page === 'picture'">
        <div class="pp-section-label">画面比例</div>
        <div class="pp-chips pp-chips--grid">
          <button v-for="a in p.ASPECTS" :key="a.value" type="button" class="pp-chip" :class="{ on: a.value === p.aspect }" @click="p.setAspect(a.value)">
            {{ a.label }}
          </button>
        </div>
        <div class="pp-section-label">旋转 / 镜像</div>
        <div class="pp-chips">
          <button type="button" class="pp-chip" @click="p.rotatePicture(-90)">向左转</button>
          <button type="button" class="pp-chip" @click="p.rotatePicture(90)">向右转</button>
          <button type="button" class="pp-chip" :class="{ on: p.mirror }" @click="p.toggleMirror()">左右镜像</button>
          <button v-if="p.rotation || p.mirror" type="button" class="pp-chip" @click="p.resetPicture()">复原</button>
        </div>
      </template>

      <!-- 字幕 -->
      <template v-else-if="p.page === 'subtitle'">
        <button type="button" class="pp-row pp-row--option" :class="{ on: !p.activeSub }" @click="p.selectSub('')">
          <span class="pp-row-label">关闭字幕</span>
          <PlayerIcon v-if="!p.activeSub" name="check" class="pp-check" />
        </button>
        <button
          v-for="sub in p.subSources"
          :key="sub.id"
          type="button"
          class="pp-row pp-row--option"
          :class="{ on: sub.id === p.activeSub }"
          :disabled="sub.disabled"
          @click="p.selectSub(sub.id)"
        >
          <span class="pp-row-text">
            <span class="pp-row-label">{{ sub.label }}</span>
            <small>{{ sub.id === p.subLoading ? '正在读取字幕，大文件要等一会儿…' : sub.detail }}</small>
          </span>
          <PlayerIcon v-if="sub.id === p.activeSub" name="check" class="pp-check" />
        </button>
        <button type="button" class="pp-row pp-row--link" @click="p.loadSubFile()">
          <PlayerIcon name="file" class="pp-row-icon" />
          <span class="pp-row-label">打开本地字幕文件…</span>
        </button>
        <button type="button" class="pp-row pp-row--link" @click="p.go('subtitleStyle', p.fromMore)">
          <PlayerIcon name="settings" class="pp-row-icon" />
          <span class="pp-row-label">字幕设置</span>
          <span class="pp-row-value">{{ p.subPrefs.subScale }}%</span>
          <PlayerIcon name="chevron" class="pp-chevron" />
        </button>
        <template v-if="p.activeSub">
          <div class="pp-section-label">字幕时间 <b class="pp-inline-value">{{ p.subOffset > 0 ? '+' : '' }}{{ p.subOffset.toFixed(1) }} 秒</b></div>
          <div class="pp-chips">
            <button type="button" class="pp-chip" @click="p.setSubOffset(p.subOffset - 0.5)">提前 0.5 秒</button>
            <button type="button" class="pp-chip" @click="p.setSubOffset(p.subOffset + 0.5)">延后 0.5 秒</button>
            <button v-if="p.subOffset" type="button" class="pp-chip" @click="p.setSubOffset(0)">归零</button>
          </div>
        </template>
        <p v-if="!p.subSources.length" class="pp-note">这个视频没有可选的字幕（印在画面上的字幕关不掉，也不会列在这里）。把 .srt / .ass / .vtt 字幕放在视频同目录、文件名和视频一样（可以带 .chs 之类的后缀），这里会自动列出来。</p>
      </template>

      <!-- 字幕设置 -->
      <template v-else-if="p.page === 'subtitleStyle'">
        <template v-for="item in SUBTITLE_ITEMS" :key="item.key">
          <div v-if="item.type === 'switch'" class="pp-row">
            <span class="pp-row-text">
              <span class="pp-row-label">{{ item.label }}</span>
              <small v-if="item.desc">{{ item.desc }}</small>
            </span>
            <button
              type="button"
              class="pp-switch"
              :class="{ on: p.subPrefs[item.key] }"
              role="switch"
              :aria-label="item.label"
              :aria-checked="p.subPrefs[item.key]"
              @click="p.setSubPref(item.key, !p.subPrefs[item.key])"
            ><i /></button>
          </div>
          <label v-else-if="item.type === 'range'" class="pp-slider">
            <span class="pp-slider-head"><span>{{ item.label }}</span><b>{{ p.subPrefs[item.key] }}{{ item.unit }}</b></span>
            <input
              type="range"
              :min="item.min"
              :max="item.max"
              :step="item.step"
              :value="p.subPrefs[item.key]"
              :style="{ '--fill': `${((p.subPrefs[item.key] - item.min) / (item.max - item.min)) * 100}%` }"
              @input="p.setSubPref(item.key, Number($event.target.value))"
            >
          </label>
          <template v-else>
            <div class="pp-section-label">{{ item.label }}</div>
            <div class="pp-chips">
              <button
                v-for="o in item.options"
                :key="o.value"
                type="button"
                class="pp-chip"
                :class="{ on: o.value === p.subPrefs[item.key] }"
                @click="p.setSubPref(item.key, o.value)"
              ><i v-if="item.color" class="pp-swatch" :style="{ background: o.value }" />{{ o.label }}</button>
            </div>
          </template>
        </template>
        <div class="pp-actions"><button type="button" class="pp-chip" @click="p.resetSubPrefs()">恢复默认</button></div>
      </template>

      <!-- 音轨 -->
      <template v-else-if="p.page === 'audio'">
        <template v-if="p.audioTracks.length">
          <button
            v-for="track in p.audioTracks"
            :key="track.id"
            type="button"
            class="pp-row pp-row--option"
            :class="{ on: track.enabled }"
            @click="p.selectAudio(track.id)"
          >
            <span class="pp-row-label">{{ track.label }}</span>
            <PlayerIcon v-if="track.enabled" name="check" class="pp-check" />
          </button>
        </template>
        <template v-else-if="p.mediaInfo?.audio?.length">
          <div v-for="track in p.mediaInfo.audio" :key="track.index" class="pp-row">
            <span class="pp-row-text">
              <span class="pp-row-label">{{ audioLabel(track) }}</span>
              <small>{{ [track.codec?.toUpperCase(), track.channels, track.bitrate ? `${track.bitrate} kbps` : ''].filter(Boolean).join(' · ') }}</small>
            </span>
            <span v-if="track.default" class="pp-tag">默认</span>
          </div>
          <p v-if="p.mediaInfo.audio.length > 1" class="pp-note">浏览器内核只能播放默认音轨。需要切换时用外部播放器打开。</p>
          <button v-if="p.canExternal && p.mediaInfo.audio.length > 1" type="button" class="pp-row pp-row--link" @click="p.openExternal()">
            <PlayerIcon name="external" class="pp-row-icon" />
            <span class="pp-row-label">用外部播放器打开</span>
          </button>
        </template>
        <p v-else class="pp-note">没有音轨信息（只有本地视频能读取）。</p>
      </template>

      <!-- 定时关闭 -->
      <template v-else-if="p.page === 'sleep'">
        <button
          v-for="opt in SLEEP_OPTIONS"
          :key="opt.value"
          type="button"
          class="pp-row pp-row--option"
          :class="{ on: opt.value === p.sleepMode }"
          @click="p.setSleep(opt.value)"
        >
          <span class="pp-row-label">{{ opt.label }}</span>
          <span v-if="opt.value === p.sleepMode && p.sleepRemaining" class="pp-row-value">剩 {{ p.sleepRemaining }}</span>
          <PlayerIcon v-if="opt.value === p.sleepMode" name="check" class="pp-check" />
        </button>
      </template>

      <!-- 视频信息 -->
      <template v-else-if="p.page === 'info'">
        <dl class="pp-info">
          <template v-for="row in infoRows" :key="row[0]">
            <dt>{{ row[0] }}</dt>
            <dd>{{ row[1] }}</dd>
          </template>
        </dl>
      </template>

      <!-- 更多设置 -->
      <template v-else-if="p.page === 'settings'">
        <div v-for="item in switchItems" :key="item.key" class="pp-row">
          <span class="pp-row-text">
            <span class="pp-row-label">{{ item.label }}</span>
            <small>{{ item.desc }}</small>
          </span>
          <button type="button" class="pp-switch" :class="{ on: p[item.key] }" role="switch" :aria-checked="p[item.key]" @click="p.toggle(item.key)"><i /></button>
        </div>
        <div class="pp-section-label">长按倍速（默认倍数）</div>
        <div class="pp-chips">
          <button v-for="r in p.PRESS_RATES" :key="r" type="button" class="pp-chip" :class="{ on: r === p.pressRate }" @click="p.setPref('pressRate', r)">{{ r }}x</button>
        </div>
        <div class="pp-section-label">快进 / 快退步长</div>
        <div class="pp-chips">
          <button v-for="s in SEEK_STEPS" :key="s" type="button" class="pp-chip" :class="{ on: s === p.seekStep }" @click="p.setPref('seekStep', s)">{{ s }} 秒</button>
        </div>
      </template>
    </div>
  </div>
</template>

<script setup>
import { computed, inject } from 'vue'
import PlayerIcon from './PlayerIcon.vue'
import { HDR_LEVELS } from './hdrVideo'
import { SUBTITLE_ITEMS } from './playerPrefs'

const p = inject('vpPanel')

const PLAY_MODES = [
  { value: 'next', label: '顺序播放', desc: '播完自动播放下一集' },
  { value: 'loop', label: '单集循环', desc: '播完从头重播这一集' },
  { value: 'pause', label: '播完暂停', desc: '播完停在最后' }
]
const SKIP_PARTS = [
  { key: 'intro', label: '片头', mark: '当前位置设为片头结束' },
  { key: 'outro', label: '片尾', mark: '从当前位置开始算片尾' }
]
const RTX_ITEMS = [
  { key: 'sr', label: 'RTX 视频超分辨率' },
  { key: 'hdr', label: 'RTX 视频 HDR（SDR 转 HDR）' }
]
const SLEEP_OPTIONS = [
  { value: 'off', label: '不开启' },
  { value: 'episode', label: '播完当前这集' },
  { value: 15, label: '15 分钟后' },
  { value: 30, label: '30 分钟后' },
  { value: 45, label: '45 分钟后' },
  { value: 60, label: '60 分钟后' },
  { value: 90, label: '90 分钟后' }
]
const SEEK_STEPS = [5, 10, 15, 30]

const TITLES = {
  speed: '倍速',
  playlist: '选集',
  quality: '画质',
  mode: '播放模式',
  skip: '片头片尾',
  enhance: '画质增强',
  picture: '画面',
  subtitle: '字幕',
  subtitleStyle: '字幕设置',
  audio: '音轨',
  sleep: '定时关闭',
  info: '视频信息',
  settings: '更多设置'
}
function goBack() {
  if (p.page === 'subtitleStyle') p.go('subtitle', p.fromMore)
  else p.go('more')
}

const title = computed(() => TITLES[p.page] || '')

const rootItems = computed(() => [
  { page: 'info', icon: 'info', label: '视频信息', value: p.infoBrief },
  // 播放器太窄、外面放不下时，音轨 / 字幕 / 播放模式才收进这里
  ...(p.extrasInMore ? [{ page: 'mode', icon: p.modeIcon, label: '播放模式', value: PLAY_MODES.find((m) => m.value === p.playMode)?.label }] : []),
  { page: 'skip', icon: 'skip', label: '片头片尾', value: p.skip.enabled && (p.skip.intro || p.skip.outro) ? '已开启' : '' },
  ...(p.rtx || p.hdr || p.smooth ? [{ page: 'enhance', icon: 'enhance', label: '画质增强', value: [p.hdr?.on && 'HDR', p.smooth?.on && '插帧'].filter(Boolean).join(' · ') }] : []),
  { page: 'picture', icon: 'picture', label: '画面', value: p.ASPECTS.find((a) => a.value === p.aspect)?.label },
  ...(p.extrasInMore ? [{ page: 'subtitle', icon: 'subtitle', label: '字幕', value: p.subSources.find((s) => s.id === p.activeSub)?.label || '关' },
  { page: 'audio', icon: 'music', label: '音轨', value: p.audioSummary }] : []),
  { page: 'sleep', icon: 'timer', label: '定时关闭', value: p.sleepRemaining || (p.sleepMode === 'episode' ? '播完这集' : '') },
  { page: 'settings', icon: 'settings', label: '更多设置', value: '' }
])

const switchItems = computed(() => [
  { key: 'hoverPreview', label: '进度条预览图', desc: '拖动 / 悬停进度条时显示画面' },
  { key: 'showInfo', label: '显示视频参数', desc: '全屏时左下角显示编码、分辨率、帧率、码率' },
  ...(p.isTouch ? [{ key: 'gestures', label: '滑动手势', desc: '全屏时左侧调亮度、右侧调音量，左右滑拖进度' }] : [])
])

function audioLabel(track) {
  return [track.title, track.language].filter(Boolean).join(' · ') || `音轨 ${track.index}`
}

function formatBytes(bytes) {
  if (!bytes) return ''
  const units = ['B', 'KB', 'MB', 'GB', 'TB']
  let value = bytes
  let i = 0
  while (value >= 1024 && i < units.length - 1) {
    value /= 1024
    i += 1
  }
  return `${value.toFixed(i >= 3 ? 2 : 1)} ${units[i]}`
}

const infoRows = computed(() => {
  const info = p.mediaInfo || {}
  const v = info.video || {}
  const stats = p.stats()
  const rows = []
  if (info.file_name) rows.push(['文件', info.file_name])
  if (info.size) rows.push(['大小', formatBytes(info.size)])
  if (info.container) rows.push(['封装', info.container.split(',')[0].toUpperCase()])
  rows.push(['时长', p.formatTime(p.duration)])
  if (v.codec) rows.push(['视频编码', `${v.codec.toUpperCase()}${v.hdr ? ' · HDR' : ''}`])
  rows.push(['分辨率', v.width ? `${v.width} × ${v.height}` : (stats.width ? `${stats.width} × ${stats.height}` : '—')])
  if (v.fps) rows.push(['帧率', `${v.fps} fps`])
  if (v.bitrate || info.bitrate) rows.push(['码率', `${v.bitrate || info.bitrate} kbps`])
  for (const a of info.audio || []) {
    rows.push([`音轨 ${a.index}`, [a.codec?.toUpperCase(), a.language, a.channels, a.sample_rate ? `${a.sample_rate / 1000} kHz` : ''].filter(Boolean).join(' · ')])
  }
  rows.push(['显示尺寸', `${stats.displayWidth} × ${stats.displayHeight}`])
  rows.push(['已缓冲', `${stats.bufferedAhead.toFixed(1)} 秒`])
  if (stats.totalFrames) rows.push(['丢帧', `${stats.droppedFrames} / ${stats.totalFrames}`])
  return rows
})
</script>

<style scoped>
.pp {
  width: 300px;
  max-width: calc(100vw - 24px);
  max-height: 100%;
  display: flex;
  flex-direction: column;
  padding: 8px;
  border-radius: var(--radius-lg);
  background: rgba(28, 28, 32, 0.95); /* 画面上不用毛玻璃：会让 RTX 超分 / HDR 失效 */
  border: 1px solid rgba(255, 255, 255, 0.08);
  box-shadow: 0 16px 40px rgba(0, 0, 0, 0.5);
  color: #fff;
  font-size: 14px;
}

.pp-scroll {
  min-height: 0;
  overflow-y: auto;
  overscroll-behavior: contain;
  scrollbar-width: none;
}

.pp-scroll::-webkit-scrollbar { display: none; }

.pp--info { width: 340px; }
.pp--playlist { width: 320px; }

.pp-head {
  display: flex;
  align-items: center;
  gap: 4px;
  padding: 6px 8px 8px;
  font-size: 15px;
  font-weight: 650;
}

.pp-back {
  display: inline-grid;
  place-items: center;
  width: 28px;
  height: 28px;
  margin-left: -6px;
  border: 0;
  border-radius: var(--radius-sm);
  background: none;
  color: #fff;
  cursor: pointer;
}

.pp-back svg { width: 18px; height: 18px; }

.pp-row {
  display: flex;
  align-items: center;
  gap: 12px;
  width: 100%;
  min-height: 46px;
  padding: 8px 10px;
  border: 0;
  border-radius: var(--radius-md);
  background: none;
  color: rgba(255, 255, 255, 0.92);
  font: inherit;
  font-size: 15px;
  text-align: left;
  letter-spacing: 0.04em;
}

.pp-row--link,
.pp-row--option {
  cursor: pointer;
}

.pp-row--link:hover,
.pp-row--option:hover {
  background: rgba(255, 255, 255, 0.08);
}

.pp-row.on .pp-row-label { color: var(--vp-accent); font-weight: 650; }

.pp-row:disabled { opacity: 0.5; cursor: default; }
.pp-sub-sample { flex: 1; min-width: 0; overflow: hidden; text-align: center; background: linear-gradient(90deg, #4a6fa5, #d9d2c3); border-radius: var(--radius-sm); }
.pp-sub-sample .vp-sub-line {
  display: inline-block;
  padding: 0 6px;
  background: var(--sub-bg);
  color: var(--sub-color);
  font-family: var(--sub-font);
  font-size: var(--sub-size);
  font-style: normal;
  font-weight: var(--sub-weight);
  line-height: 1.35;
  white-space: nowrap;
}
.pp-sub-sample.vp-subs--edge-shadow .vp-sub-line { text-shadow: 0 0 3px #000, 0 0 3px #000, 0 1px 2px #000; }
.pp-sub-sample.vp-subs--edge-thin .vp-sub-line { -webkit-text-stroke: 0.1em #000; paint-order: stroke fill; }
.pp-sub-sample.vp-subs--edge-thick .vp-sub-line { -webkit-text-stroke: 0.2em #000; paint-order: stroke fill; }
.pp--subtitleStyle .pp-head { position: sticky; top: -8px; z-index: 1; background: #1c1c22; }
.pp-swatch { display: inline-block; width: 11px; height: 11px; margin-right: 6px; border-radius: 50%; vertical-align: -1px; }

.pp-row-icon { width: 19px; height: 19px; flex: none; opacity: 0.85; }
.pp-row-label { flex: 1; min-width: 0; }
.pp-row-text { flex: 1; min-width: 0; display: grid; gap: 2px; }
.pp-row-text small { color: rgba(255, 255, 255, 0.5); font-size: 12px; letter-spacing: 0; line-height: 1.4; }
.pp-row-value { color: rgba(255, 255, 255, 0.5); font-size: 13px; letter-spacing: 0; white-space: nowrap; max-width: 110px; overflow: hidden; text-overflow: ellipsis; }
.pp-dot { flex: none; width: 8px; height: 8px; border-radius: 50%; background: rgba(255, 255, 255, 0.3); }
.pp-dot.on { background: #76b900; }
.pp-chevron { width: 17px; height: 17px; flex: none; opacity: 0.85; }
.pp-check { width: 18px; height: 18px; flex: none; color: var(--vp-accent); }
.pp-tag { font-size: 11px; padding: 1px 6px; border-radius: var(--radius-xs); background: rgba(255, 255, 255, 0.12); }

.pp-section-label {
  padding: 12px 10px 6px;
  color: rgba(255, 255, 255, 0.55);
  font-size: 12px;
}

.pp-inline-value { margin-left: 6px; color: #fff; font-weight: 600; }

.pp-chips {
  display: flex;
  flex-wrap: wrap;
  gap: 8px;
  padding: 4px 8px 8px;
}

.pp-chips--grid {
  display: grid;
  grid-template-columns: repeat(4, 1fr);
}

.pp-chip {
  min-height: 34px;
  padding: 0 12px;
  border: 1px solid rgba(255, 255, 255, 0.12);
  border-radius: var(--radius-md);
  background: rgba(255, 255, 255, 0.06);
  color: rgba(255, 255, 255, 0.9);
  font: inherit;
  font-size: 13px;
  cursor: pointer;
  white-space: nowrap;
}

.pp-chip:hover { background: rgba(255, 255, 255, 0.12); }
.pp-chip.on { border-color: var(--vp-accent); background: rgb(var(--brand-rgb, 99 102 241) / 0.22); color: #fff; font-weight: 650; }
.pp-chip--accent { border-color: rgb(var(--brand-rgb, 99 102 241) / 0.6); }

.pp-note {
  margin: 4px 10px 6px;
  color: rgba(255, 255, 255, 0.5);
  font-size: 12px;
  line-height: 1.55;
}

.pp-switch:disabled { opacity: 0.4; cursor: default; }
.pp-switch {
  flex: none;
  position: relative;
  width: 40px;
  height: 23px;
  padding: 0;
  border: 0;
  border-radius: var(--radius-full);
  background: rgba(255, 255, 255, 0.22);
  cursor: pointer;
  transition: background 0.18s ease;
}

.pp-switch i {
  position: absolute;
  top: 2.5px;
  left: 2.5px;
  width: 18px;
  height: 18px;
  border-radius: 50%;
  background: #fff;
  transition: transform 0.18s ease;
}

.pp-switch.on { background: var(--vp-accent); }
.pp-switch.on i { transform: translateX(17px); }

.pp-skip { padding: 6px 0 2px; }
.pp-skip-head { display: flex; justify-content: space-between; padding: 4px 10px; font-size: 14px; }
.pp-skip-head b { font-variant-numeric: tabular-nums; }

.pp-slider { display: grid; gap: 8px; padding: 10px; }
.pp-slider-head { display: flex; justify-content: space-between; font-size: 14px; }
.pp-slider-head b { font-weight: 600; font-variant-numeric: tabular-nums; }

.pp-slider input {
  -webkit-appearance: none;
  appearance: none;
  width: 100%;
  height: 4px;
  margin: 6px 0;
  border-radius: var(--radius-full);
  background: linear-gradient(90deg, var(--vp-accent) var(--fill), rgba(255, 255, 255, 0.22) var(--fill));
  cursor: pointer;
}

.pp-slider input::-webkit-slider-thumb {
  -webkit-appearance: none;
  width: 18px;
  height: 18px;
  border-radius: 50%;
  background: #fff;
  box-shadow: 0 1px 4px rgba(0, 0, 0, 0.4);
}

.pp-actions { display: flex; justify-content: flex-end; padding: 0 8px 6px; }

.pp-list { display: grid; gap: 4px; }

.pp-episode {
  display: flex;
  align-items: center;
  gap: 10px;
  padding: 10px;
  border: 0;
  border-radius: var(--radius-md);
  background: rgba(255, 255, 255, 0.05);
  color: rgba(255, 255, 255, 0.9);
  font: inherit;
  text-align: left;
  cursor: pointer;
}

.pp-episode:hover { background: rgba(255, 255, 255, 0.1); }
.pp-episode.on { background: rgb(var(--brand-rgb, 99 102 241) / 0.25); color: #fff; }
.pp-episode-index { flex: none; min-width: 30px; font-weight: 700; font-variant-numeric: tabular-nums; }
.pp-episode.on .pp-episode-index { color: var(--vp-accent); }
.pp-episode-name { min-width: 0; font-size: 13px; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }

.pp-info {
  display: grid;
  grid-template-columns: auto 1fr;
  gap: 8px 14px;
  margin: 0;
  padding: 4px 10px 10px;
  font-size: 13px;
}

.pp-info dt { color: rgba(255, 255, 255, 0.5); white-space: nowrap; }
.pp-info dd { margin: 0; word-break: break-all; font-variant-numeric: tabular-nums; }
</style>
