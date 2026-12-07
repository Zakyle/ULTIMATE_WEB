// 播放器偏好的设置页入口：和播放器写同一份 localStorage，改完发事件让已打开的播放器重新读取
export const PLAYER_PREF_KEY = 'ultimate.player.prefs'
export const PLAYER_PREFS_EVENT = 'ulw-player-prefs'

const opt = (value, label) => ({ value, label })

export const PLAYER_DEFAULTS = Object.freeze({
  volume: 1,
  muted: false,
  rate: 1,
  playMode: 'next',
  hoverPreview: true,
  showInfo: true,
  gestures: true,
  pressRate: 2,
  seekStep: 10,
  aspect: 'fit',
  enhance: { brightness: 1, contrast: 1, saturation: 1 },
  enhancePreset: false,
  subSize: 'm'
})

export const PLAYER_SCHEMA = [
  {
    title: '播放',
    items: [
      { key: 'playMode', label: '播放模式', type: 'select', options: [opt('next', '顺序播放'), opt('loop', '单集循环'), opt('pause', '播完暂停')] },
      { key: 'rate', label: '播放速度', type: 'select', options: [0.5, 0.75, 1, 1.25, 1.5, 2, 3, 4].map((n) => opt(n, `${n}x`)) },
      { key: 'seekStep', label: '快进 / 快退秒数', desc: '按钮、方向键、双击屏幕共用', type: 'select', options: [5, 10, 15, 30].map((n) => opt(n, `${n} 秒`)) },
      { key: 'pressRate', label: '长按倍速', desc: '长按屏幕或 → 键时的播放速度', type: 'select', options: [1.5, 2, 3, 4].map((n) => opt(n, `${n}x`)) }
    ]
  },
  {
    title: '画面与操作',
    items: [
      {
        key: 'aspect',
        label: '画面比例',
        type: 'select',
        options: [opt('fit', '适应'), opt('fill', '填充'), opt('stretch', '拉伸'), opt('16:9', '16:9'), opt('4:3', '4:3'), opt('21:9', '21:9'), opt('1:1', '1:1')]
      },
      { key: 'subSize', label: '字幕大小', type: 'select', options: [opt('s', '小'), opt('m', '中'), opt('l', '大'), opt('xl', '特大')] },
      { key: 'hoverPreview', label: '进度条预览图', desc: '拖动或悬停进度条时显示画面缩略图', type: 'switch' },
      { key: 'gestures', label: '滑动手势', desc: '触屏左右滑调进度，全屏时上下滑调亮度和音量', type: 'switch' },
      { key: 'showInfo', label: '显示视频参数', desc: '全屏时左下角显示编码、分辨率、帧率、码率', type: 'switch' }
    ]
  }
]

function readRaw() {
  try {
    return JSON.parse(localStorage.getItem(PLAYER_PREF_KEY) || '{}') || {}
  } catch (_) {
    return {}
  }
}

export function readPlayerPrefs() {
  return { ...PLAYER_DEFAULTS, ...readRaw() }
}

export function writePlayerPrefs(patch) {
  const next = { ...readPlayerPrefs(), ...patch }
  try {
    localStorage.setItem(PLAYER_PREF_KEY, JSON.stringify(next))
  } catch (_) {
    // 存储不可用时忽略
  }
  window.dispatchEvent(new CustomEvent(PLAYER_PREFS_EVENT))
  return next
}

/** 恢复默认，音量保留 */
export function resetPlayerPrefs() {
  const { volume, muted } = readPlayerPrefs()
  return writePlayerPrefs({ ...PLAYER_DEFAULTS, volume, muted })
}
