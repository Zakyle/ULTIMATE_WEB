// 桌面版强调色：默认跟随 Windows 设置里的强调色，也可以在设置里换成预设颜色。
// 算出整套色阶写到 <html> 上：新组件用 --f-accent*，老页面的 --brand-* 也跟着换。
import { ref, watch } from 'vue'
import { desktopCaps } from '@/runtime/desktopShell'
import { desktopUi } from './desktopUi'

const STORAGE_KEY = 'ulw.desktop.accent'
const WINDOWS_DEFAULT = '#0078d4'

export const ACCENT_PRESETS = [
  { value: 'system', label: '跟随系统' },
  // 和应用图标一样的玫红
  { value: '#d6336c', label: '品牌' },
  { value: '#0078d4', label: '蓝' },
  { value: '#5b57e6', label: '靛蓝' },
  { value: '#8764b8', label: '紫' },
  { value: '#e3008c', label: '粉' },
  { value: '#c42b1c', label: '红' },
  { value: '#ca5010', label: '橙' },
  { value: '#107c10', label: '绿' },
  { value: '#038387', label: '青' },
  { value: '#69797e', label: '灰' }
]

function readStored() {
  try {
    return window.localStorage.getItem(STORAGE_KEY) || 'system'
  } catch (_) {
    return 'system'
  }
}

export const accentChoice = ref(typeof window === 'undefined' ? 'system' : readStored())

const HEX_COLOR = /^#[0-9a-f]{6}$/i

/** 预设之外自己挑的颜色（#rrggbb） */
export function isCustomAccent(value) {
  return HEX_COLOR.test(String(value || '')) && !ACCENT_PRESETS.some((item) => item.value.toLowerCase() === String(value).toLowerCase())
}

export function setAccentChoice(value) {
  const text = String(value || '')
  const preset = ACCENT_PRESETS.find((item) => item.value.toLowerCase() === text.toLowerCase())
  accentChoice.value = preset ? preset.value : HEX_COLOR.test(text) ? text.toLowerCase() : 'system'
  try {
    window.localStorage.setItem(STORAGE_KEY, accentChoice.value)
  } catch (_) {
    // 写不进去就只在本次生效
  }
}

// ---------- 颜色计算

function hexToRgb(hex) {
  const text = String(hex || '').replace('#', '')
  const num = parseInt(text.length === 3 ? text.replace(/./g, '$&$&') : text, 16)
  return [(num >> 16) & 255, (num >> 8) & 255, num & 255]
}

function rgbToHex([r, g, b]) {
  return `#${[r, g, b].map((v) => Math.round(Math.min(255, Math.max(0, v))).toString(16).padStart(2, '0')).join('')}`
}

function rgbToHsl([r, g, b]) {
  r /= 255; g /= 255; b /= 255
  const max = Math.max(r, g, b)
  const min = Math.min(r, g, b)
  const l = (max + min) / 2
  if (max === min) return [0, 0, l]
  const d = max - min
  const s = l > 0.5 ? d / (2 - max - min) : d / (max + min)
  let h
  if (max === r) h = (g - b) / d + (g < b ? 6 : 0)
  else if (max === g) h = (b - r) / d + 2
  else h = (r - g) / d + 4
  return [h / 6, s, l]
}

function hslToRgb([h, s, l]) {
  if (!s) return [l * 255, l * 255, l * 255]
  const q = l < 0.5 ? l * (1 + s) : l + s - l * s
  const p = 2 * l - q
  const hue = (t) => {
    if (t < 0) t += 1
    if (t > 1) t -= 1
    if (t < 1 / 6) return p + (q - p) * 6 * t
    if (t < 1 / 2) return q
    if (t < 2 / 3) return p + (q - p) * (2 / 3 - t) * 6
    return p
  }
  return [hue(h + 1 / 3) * 255, hue(h) * 255, hue(h - 1 / 3) * 255]
}

/** 按 Windows 的做法从主色推出 浅3 浅2 浅1 主色 深1 深2 深3 */
function paletteFrom(base) {
  const [h, s, l] = rgbToHsl(hexToRgb(base))
  const at = (target) => rgbToHex(hslToRgb([h, s, Math.min(0.92, Math.max(0.08, target))]))
  return [at(l + 0.36), at(l + 0.24), at(l + 0.12), base, at(l - 0.08), at(l - 0.16), at(l - 0.24)]
}

function resolvePalette() {
  if (accentChoice.value === 'system') {
    const system = desktopCaps.value?.accent_palette
    if (Array.isArray(system) && system.length >= 7) return system.slice(0, 7)
    return paletteFrom(WINDOWS_DEFAULT)
  }
  return paletteFrom(accentChoice.value)
}

const VARS = ['--f-accent', '--f-accent-hover', '--f-accent-pressed', '--f-accent-text', '--f-accent-fg',
  '--brand-rgb', '--brand-500', '--brand-600', '--brand-700']

export function applyAccent() {
  if (typeof document === 'undefined') return
  const root = document.documentElement
  if (!desktopUi.value) {
    VARS.forEach((name) => root.style.removeProperty(name))
    return
  }
  const [light3, light2, light1, base, dark1, dark2] = resolvePalette()
  const dark = root.getAttribute('data-theme') === 'dark'
  // 和 WinUI 一样：浅色主题用 深1 填充，深色主题用 浅2 填充
  const fill = dark ? light2 : dark1
  const set = (name, value) => root.style.setProperty(name, value)
  set('--f-accent', fill)
  set('--f-accent-hover', dark ? light1 : base)
  set('--f-accent-pressed', dark ? base : dark2)
  set('--f-accent-text', dark ? '#000000' : '#ffffff')
  // 链接、选中文字等用强调色写的字
  set('--f-accent-fg', dark ? light3 : dark2)
  set('--brand-rgb', hexToRgb(fill).join(' '))
  set('--brand-500', dark ? light1 : base)
  set('--brand-600', fill)
  set('--brand-700', dark ? light3 : dark2)
}

if (typeof window !== 'undefined') {
  watch([accentChoice, desktopUi, desktopCaps], applyAccent, { immediate: true })
  // 主题切换改的是 data-theme，跟着重算
  new MutationObserver(applyAccent).observe(document.documentElement, { attributes: true, attributeFilter: ['data-theme'] })
  // 回到窗口时重读一次系统强调色（可能刚在 Windows 设置里改过）
  window.addEventListener('focus', () => {
    if (accentChoice.value === 'system' && desktopCaps.value) {
      import('@/runtime/desktopShell').then(({ loadDesktopCapabilities }) => loadDesktopCapabilities(true))
    }
  })
}
