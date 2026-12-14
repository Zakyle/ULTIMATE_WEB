// 桌面窗口的系统材质（Windows 11）：亚克力 / 云母 / 不透明，以及网页底色的透明程度。
// 材质由桌面端设置（记在桌面端设置里），透明程度只影响网页底色，记在本机 localStorage。
// 样式在 fluent.css 的「窗口材质」：html.has-backdrop + --f-backdrop-t。
import { computed, ref, watch } from 'vue'
import { desktopCaps, desktopSetBackdrop } from '@/runtime/desktopShell'
import { desktopUi } from './desktopUi'

const TRANSPARENCY_KEY = 'ulw.desktop.backdrop.transparency'
export const DEFAULT_TRANSPARENCY = 50

export const BACKDROP_OPTIONS = [
  { value: 'acrylic', label: '亚克力', description: '模糊身后的窗口和桌面，最通透' },
  { value: 'mica', label: '云母', description: '只取壁纸的色调，不透出其它窗口' },
  { value: 'none', label: '不透明', description: '纯色背景' }
]

/** 桌面窗口支持系统材质（Windows 11 22H2 起的桌面端） */
export const backdropAvailable = computed(() => Boolean(desktopCaps.value?.backdrop))

export const backdropKind = ref('acrylic')
watch(() => desktopCaps.value?.backdrop_kind, (kind) => {
  if (BACKDROP_OPTIONS.some((item) => item.value === kind)) backdropKind.value = kind
}, { immediate: true })

/** 换了材质后要重启才完全生效：媒体键接管（只在「不透明」时开）是启动参数，和透明背景冲突 */
export const backdropNeedsRestart = ref(false)
watch(() => desktopCaps.value?.backdrop_restart, (value) => {
  if (typeof value === 'boolean') backdropNeedsRestart.value = value
}, { immediate: true })

function readTransparency() {
  try {
    const value = Number(window.localStorage.getItem(TRANSPARENCY_KEY))
    return Number.isFinite(value) && window.localStorage.getItem(TRANSPARENCY_KEY) !== null
      ? Math.min(100, Math.max(0, value))
      : DEFAULT_TRANSPARENCY
  } catch (_) {
    return DEFAULT_TRANSPARENCY
  }
}

export const backdropTransparency = ref(typeof window === 'undefined' ? DEFAULT_TRANSPARENCY : readTransparency())

export async function setBackdropKind(kind) {
  if (!BACKDROP_OPTIONS.some((item) => item.value === kind)) return
  backdropKind.value = kind
  const result = await desktopSetBackdrop(kind)
  if (result && typeof result.restart === 'boolean') backdropNeedsRestart.value = result.restart
}

export function setBackdropTransparency(value) {
  const next = Math.min(100, Math.max(0, Math.round(Number(value) || 0)))
  backdropTransparency.value = next
  try {
    window.localStorage.setItem(TRANSPARENCY_KEY, String(next))
  } catch (_) {
    // 写不进去就只在本次生效
  }
}

function applyBackdrop() {
  if (typeof document === 'undefined') return
  const root = document.documentElement
  const on = desktopUi.value && backdropAvailable.value && backdropKind.value !== 'none'
  root.classList.toggle('has-backdrop', on)
  if (on) root.style.setProperty('--f-backdrop-t', String(backdropTransparency.value))
  else root.style.removeProperty('--f-backdrop-t')
}

if (typeof window !== 'undefined') {
  watch([desktopUi, backdropAvailable, backdropKind, backdropTransparency], applyBackdrop, { immediate: true })
}
