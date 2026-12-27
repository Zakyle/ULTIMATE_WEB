import { isIosApp } from '@/runtime/iosShell'
import { androidNativePlayer, hasNativePlayer } from '@/runtime/nativeHost'

// 播放器偏好的设置页入口：和播放器写同一份 localStorage，改完发事件让已打开的播放器重新读取
export const PLAYER_PREF_KEY = 'ultimate.player.prefs'
export const PLAYER_PREFS_EVENT = 'ulw-player-prefs'

const opt = (value, label) => ({ value, label })

// 字幕设置：播放器的「字幕设置」面板和系统设置页共用
export const SUBTITLE_DEFAULTS = Object.freeze({
  subAuto: true,
  subLang: 'zh',
  subEffects: true,
  subScale: 100,
  subPos: 7,
  subColor: '#ffffff',
  subEdge: 'shadow',
  subBg: 35,
  subFont: 'default',
  subBold: false
})

export const SUBTITLE_ITEMS = [
  // 网页播放器还画不了特效，只有 iOS App 能
  ...(isIosApp ? [{ key: 'subEffects', label: '显示特效', desc: 'ASS 字幕按原来的字体、位置和动画显示；关掉就用下面的样式', type: 'switch' }] : []),
  { key: 'subScale', label: '字号', type: 'range', min: 50, max: 220, step: 5, unit: '%' },
  { key: 'subPos', label: '离底部距离', type: 'range', min: 0, max: 85, step: 1, unit: '%' },
  {
    key: 'subColor',
    label: '文字颜色',
    type: 'select',
    color: true,
    options: [opt('#ffffff', '白'), opt('#ffe14d', '黄'), opt('#5ee6ff', '青'), opt('#7dff8a', '绿'), opt('#ffa6d5', '粉')]
  },
  { key: 'subEdge', label: '描边', type: 'select', options: [opt('none', '无'), opt('shadow', '阴影'), opt('thin', '细描边'), opt('thick', '粗描边')] },
  { key: 'subBg', label: '背景不透明度', type: 'range', min: 0, max: 100, step: 5, unit: '%' },
  { key: 'subFont', label: '字体', type: 'select', options: [opt('default', '默认'), opt('serif', '宋体'), opt('kai', '楷体')] },
  { key: 'subBold', label: '粗体', type: 'switch' },
  { key: 'subAuto', label: '自动显示字幕', desc: '视频带字幕时自动打开；某个视频手动关过就不再自动打开', type: 'switch' },
  { key: 'subLang', label: '首选语言', desc: '有多条字幕时先用哪种', type: 'select', options: [opt('zh', '中文'), opt('ja', '日语'), opt('en', '英语'), opt('', '不限')] }
]

const LEGACY_SUB_SCALE = { s: 80, l: 125, xl: 150 }

/** 从存下来的偏好里取出字幕设置，缺的或不合法的用默认值；旧版只有 小/中/大/特大 四档字号。 */
export function pickSubtitlePrefs(raw) {
  const prefs = { ...SUBTITLE_DEFAULTS }
  if (LEGACY_SUB_SCALE[raw?.subSize]) prefs.subScale = LEGACY_SUB_SCALE[raw.subSize]
  for (const item of SUBTITLE_ITEMS) {
    const value = raw?.[item.key]
    const ok = item.type === 'switch'
      ? typeof value === 'boolean'
      : item.type === 'range'
        ? Number.isFinite(value) && value >= item.min && value <= item.max
        : item.options.some((o) => o.value === value)
    if (ok) prefs[item.key] = value
  }
  return prefs
}

// 流量：只对 App 的原生播放器有用，浏览器自己决定下多少
export const BUFFER_OPTIONS = [opt('auto', '自动'), opt('30', '30 秒'), opt('60', '1 分钟'), opt('120', '2 分钟')]

const TRAFFIC_ITEMS = [
  { key: 'bufferAhead', label: '提前缓冲', desc: '自动：Wi-Fi 下多缓一些，移动数据只提前下 30 秒。越长越不容易卡，中途退出或跳转时浪费的流量也越多。从下一个视频开始生效', type: 'select', options: BUFFER_OPTIONS },
  ...(androidNativePlayer ? [{ key: 'meteredFollow', label: '移动数据下拖动时画面跟手', desc: '每拖到一处都要重新下一段，拖几下可能就是几十 MB；关掉时只显示小预览图，松手再跳', type: 'switch' }] : [])
]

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
  hdr: false,
  hdrLevel: 'standard',
  smooth: false,
  bufferAhead: 'auto',
  meteredFollow: false,
  ...SUBTITLE_DEFAULTS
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
      { key: 'hoverPreview', label: '进度条预览图', desc: '拖动或悬停进度条时显示画面缩略图', type: 'switch' },
      { key: 'gestures', label: '滑动手势', desc: '触屏左右滑调进度，全屏时上下滑调亮度和音量', type: 'switch' },
      { key: 'showInfo', label: '显示视频参数', desc: '全屏时左下角显示编码、分辨率、帧率、码率', type: 'switch' }
    ]
  },
  ...(hasNativePlayer ? [{ title: '流量', items: TRAFFIC_ITEMS }] : []),
  { title: '字幕', items: SUBTITLE_ITEMS }
]

function readRaw() {
  try {
    return JSON.parse(localStorage.getItem(PLAYER_PREF_KEY) || '{}') || {}
  } catch (_) {
    return {}
  }
}

export function readPlayerPrefs() {
  const { subSize, ...raw } = readRaw()
  return { ...PLAYER_DEFAULTS, ...raw, ...pickSubtitlePrefs({ ...raw, subSize }) }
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
