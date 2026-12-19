/**
 * 漫画阅读器偏好：只保存在当前设备。阅读器、阅读器内的设置面板、系统设置页共用同一份响应式数据。
 */
import { reactive, watch } from 'vue'
import { detectMobileDevice, detectTouchSupport } from '@/runtime/browser'

const KEY = 'ultimate.reader.prefs'
const MODES_KEY = 'ultimate.reader.modes'
const MODES_LIMIT = 500

export const READER_DEFAULTS = Object.freeze({
  fit: 'screen',
  stretch: false,
  sidePadding: 0,
  pageGap: 0,
  background: 'black',
  brightness: 100,
  contrast: 100,
  warm: 0,
  grayscale: false,
  invert: false,
  tapZone: 'sides',
  tapInvert: false,
  clickTurn: false,
  volumeKeys: false,
  showPageNumber: true,
  autoInterval: 5,
  autoSpeed: 80,
  rememberMode: false,
  doublePage: false,
  doublePageCover: true,
  keepAwake: true
})

const opt = (value, label) => ({ value, label })

// 手机和平板点屏幕直接按区域翻页；电脑（含触屏电脑）要先开「鼠标单击也按区域翻页」，否则区域设置不起作用
const tapZoneUsable = (p) => p.clickTurn || (detectMobileDevice() && detectTouchSupport())

/** 设置项说明，阅读器面板和系统设置页都按这份清单渲染。visible(当前设置) 返回假时不显示该项。 */
export const READER_SCHEMA = [
  {
    title: '画面',
    items: [
      { key: 'fit', label: '上下模式图片大小', desc: '适应屏幕保证整页可见；适应宽度更适合条漫', type: 'select', options: [opt('screen', '适应屏幕'), opt('width', '适应宽度')] },
      { key: 'stretch', label: '放大小图', desc: '图片比屏幕小时放大铺满', type: 'switch' },
      { key: 'sidePadding', label: '左右留白', desc: '按比例收窄画面，两侧留出空白，仅上下模式', type: 'range', min: 0, max: 35, step: 5, unit: '%' },
      { key: 'pageGap', label: '页间距', desc: '多页浏览时页与页之间的间隔', type: 'select', options: [opt(0, '无'), opt(8, '小'), opt(16, '中'), opt(32, '大')] },
      { key: 'background', label: '阅读背景色', type: 'select', options: [opt('black', '黑'), opt('gray', '灰'), opt('white', '白'), opt('sepia', '护眼')] },
      { key: 'showPageNumber', label: '显示页码', desc: '菜单收起时在底部显示当前页码', type: 'switch' }
    ]
  },
  {
    title: '色彩',
    items: [
      { key: 'brightness', label: '亮度', type: 'range', min: 30, max: 130, step: 5, unit: '%' },
      { key: 'contrast', label: '对比度', type: 'range', min: 60, max: 160, step: 5, unit: '%' },
      { key: 'warm', label: '暖色', desc: '夜间看减少蓝光', type: 'range', min: 0, max: 100, step: 10, unit: '%' },
      { key: 'grayscale', label: '黑白显示', type: 'switch' },
      { key: 'invert', label: '反色', desc: '白底黑字变黑底白字', type: 'switch' }
    ]
  },
  {
    title: '翻页操作',
    items: [
      { key: 'clickTurn', label: '鼠标单击也按区域翻页', desc: '关闭时鼠标单击只呼出菜单；打开后可以选翻页区域', type: 'switch' },
      {
        key: 'tapZone',
        label: '点击翻页区域',
        desc: '点屏幕翻页的位置，其余位置呼出菜单',
        type: 'select',
        options: [opt('sides', '左右两侧'), opt('lshape', 'L 形'), opt('kindle', 'Kindle'), opt('edge', '窄边'), opt('off', '关闭')],
        visible: tapZoneUsable
      },
      { key: 'tapInvert', label: '翻页区域反向', desc: '上一页和下一页的位置互换', type: 'switch', visible: (p) => tapZoneUsable(p) && p.tapZone !== 'off' },
      { key: 'volumeKeys', label: '音量键翻页', desc: '阅读时音量减为下一页、音量加为上一页', type: 'switch', androidOnly: true },
      { key: 'doublePage', label: '双页并排', desc: '电脑上左右翻页、窗口够宽时一屏显示两页；横向的跨页图单独一屏', type: 'switch', desktopOnly: true },
      { key: 'doublePageCover', label: '双页时封面单独一屏', desc: '大多数漫画第 1 页是封面，之后 2-3、4-5 成对；关掉则从第 1 页开始成对', type: 'switch', desktopOnly: true },
      { key: 'rememberMode', label: '每本漫画单独记住翻页模式', desc: '在阅读器里切换上下 / 左右时只影响这一本', type: 'switch' }
    ]
  },
  {
    title: '自动阅读',
    items: [
      { key: 'autoInterval', label: '自动翻页间隔', desc: '单页浏览或左右模式', type: 'range', min: 2, max: 30, step: 1, unit: ' 秒' },
      { key: 'autoSpeed', label: '自动滚动速度', desc: '上下连续浏览', type: 'range', min: 20, max: 400, step: 20, unit: ' 像素/秒' },
      { key: 'keepAwake', label: '阅读时保持屏幕常亮', type: 'switch' }
    ]
  }
]

const ITEMS = READER_SCHEMA.flatMap((group) => group.items)

function normalize(raw) {
  const out = { ...READER_DEFAULTS }
  for (const item of ITEMS) {
    const value = raw?.[item.key]
    if (item.type === 'switch' && typeof value === 'boolean') out[item.key] = value
    if (item.type === 'select' && item.options.some((o) => o.value === value)) out[item.key] = value
    if (item.type === 'range' && Number.isFinite(value)) out[item.key] = Math.min(item.max, Math.max(item.min, value))
  }
  return out
}

function readJson(key) {
  try {
    return JSON.parse(localStorage.getItem(key) || '{}') || {}
  } catch (_) {
    return {}
  }
}

function writeJson(key, value) {
  try {
    localStorage.setItem(key, JSON.stringify(value))
  } catch (_) {
    // 存储不可用时只在本次有效
  }
}

export const readerPrefs = reactive(normalize(readJson(KEY)))
watch(readerPrefs, (value) => writeJson(KEY, value))

export function setReaderPref(key, value) {
  Object.assign(readerPrefs, normalize({ ...readerPrefs, [key]: value }))
}

export function resetReaderPrefs() {
  Object.assign(readerPrefs, READER_DEFAULTS)
  try {
    localStorage.removeItem(MODES_KEY)
  } catch (_) {
    // 忽略
  }
}

export function getSavedReaderMode(id) {
  return readerPrefs.rememberMode && id ? readJson(MODES_KEY)[id] || '' : ''
}

export function saveReaderMode(id, mode) {
  if (!id) return
  const modes = readJson(MODES_KEY)
  delete modes[id]
  modes[id] = mode
  writeJson(MODES_KEY, Object.fromEntries(Object.entries(modes).slice(-MODES_LIMIT)))
}

const BACKGROUNDS = { black: '#000', gray: '#2b2b2b', white: '#fff', sepia: '#c7edcc' }

/** 挂在阅读器根节点上的 CSS 变量 */
export function readerStyleVars(p = readerPrefs) {
  const filters = []
  if (p.grayscale) filters.push('grayscale(1)')
  if (p.invert) filters.push('invert(1)')
  if (p.warm) filters.push(`sepia(${((p.warm / 100) * 0.6).toFixed(2)})`)
  if (p.contrast !== 100) filters.push(`contrast(${p.contrast / 100})`)
  if (p.brightness !== 100) filters.push(`brightness(${p.brightness / 100})`)
  return {
    '--reader-bg': BACKGROUNDS[p.background] || '#000',
    '--reader-filter': filters.join(' ') || 'none',
    '--reader-gap': `${p.pageGap}px`,
    '--reader-page-scale': (100 - p.sidePadding * 2) / 100
  }
}

export function readerClasses(p = readerPrefs) {
  return { 'fit-width': p.fit === 'width', 'fit-stretch': p.stretch, 'has-gap': p.pageGap > 0 }
}

/** 点击位置（0~1 比例）对应的动作：prev / next / ''（菜单）。从右到左阅读时左右互换。 */
export function resolveTapZone(x, y, { rtl = false } = {}, p = readerPrefs) {
  const horizontal = (side) => {
    const left = x < side
    const right = x > 1 - side
    if (!left && !right) return ''
    return left !== rtl ? 'prev' : 'next'
  }
  let action = ''
  if (p.tapZone === 'sides') action = horizontal(0.3)
  else if (p.tapZone === 'edge') action = horizontal(0.15)
  else if (p.tapZone === 'lshape') {
    // 上方和左侧中段上一页，下方和右侧中段下一页
    if (y < 0.25) action = 'prev'
    else if (y > 0.75) action = 'next'
    else action = horizontal(0.3)
  } else if (p.tapZone === 'kindle') {
    if (y >= 0.2) action = (rtl ? x > 0.7 : x < 0.3) ? 'prev' : 'next'
  }
  if (action && p.tapInvert) action = action === 'prev' ? 'next' : 'prev'
  return action
}
