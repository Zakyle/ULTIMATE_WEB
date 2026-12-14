// 桌面窗口的系统材质（Windows 11）：亚克力 / 云母 / 不透明，以及网页底色的透明程度。
// 材质由桌面端设置（记在桌面端设置里）；透明程度只影响网页底色，亚克力和云母各记一份，存在本机 localStorage。
// 样式在 fluent.css 的「窗口材质」：html.has-backdrop + --f-backdrop-t。
import { computed, ref, watch } from 'vue'
import { desktopCaps, desktopSetBackdrop } from '@/runtime/desktopShell'
import { desktopUi } from './desktopUi'

// 旧版只有一份透明程度，两种材质都从它起步
const LEGACY_TRANSPARENCY_KEY = 'ulw.desktop.backdrop.transparency'
const transparencyKey = (kind) => `${LEGACY_TRANSPARENCY_KEY}.${kind}`
export const DEFAULT_TRANSPARENCY = 50

export const BACKDROP_OPTIONS = [
  { value: 'acrylic', label: '亚克力', description: '模糊身后的窗口和桌面，最通透' },
  { value: 'mica', label: '云母', description: '只取壁纸的色调，不透出其它窗口' },
  { value: 'none', label: '不透明', description: '纯色背景' }
]
/** 有透明程度可调的材质 */
const MATERIAL_KINDS = ['acrylic', 'mica']

/** 桌面窗口支持系统材质（Windows 11 22H2 起的桌面端） */
export const backdropAvailable = computed(() => Boolean(desktopCaps.value?.backdrop))

export const backdropKind = ref('acrylic')
watch(() => desktopCaps.value?.backdrop_kind, (kind) => {
  if (BACKDROP_OPTIONS.some((item) => item.value === kind)) backdropKind.value = kind
}, { immediate: true })

/** 选「不透明」时滑块停在上一次用的材质上（禁用，只展示） */
const lastMaterialKind = ref('acrylic')
watch(backdropKind, (kind) => {
  if (MATERIAL_KINDS.includes(kind)) lastMaterialKind.value = kind
}, { immediate: true })

function clampTransparency(value) {
  return Math.min(100, Math.max(0, Math.round(Number(value) || 0)))
}

function readStored(key) {
  try {
    const raw = window.localStorage.getItem(key)
    if (raw === null) return null
    const value = Number(raw)
    return Number.isFinite(value) ? clampTransparency(value) : null
  } catch (_) {
    return null
  }
}

function readTransparencies() {
  const legacy = typeof window === 'undefined' ? null : readStored(LEGACY_TRANSPARENCY_KEY)
  const result = {}
  for (const kind of MATERIAL_KINDS) {
    const own = typeof window === 'undefined' ? null : readStored(transparencyKey(kind))
    result[kind] = own ?? legacy ?? DEFAULT_TRANSPARENCY
  }
  return result
}

const transparencies = ref(readTransparencies())

/** 滑块调的是哪种材质：当前材质；「不透明」时是上一次用的材质 */
export const transparencyKind = computed(() => (
  MATERIAL_KINDS.includes(backdropKind.value) ? backdropKind.value : lastMaterialKind.value
))

/** 当前材质的透明程度（0–100） */
export const backdropTransparency = computed(() => transparencies.value[transparencyKind.value] ?? DEFAULT_TRANSPARENCY)

export async function setBackdropKind(kind) {
  if (!BACKDROP_OPTIONS.some((item) => item.value === kind)) return
  backdropKind.value = kind
  await desktopSetBackdrop(kind)
}

/** 调当前材质的透明程度；另一种材质的值不变 */
export function setBackdropTransparency(value) {
  const kind = transparencyKind.value
  const next = clampTransparency(value)
  transparencies.value = { ...transparencies.value, [kind]: next }
  try {
    window.localStorage.setItem(transparencyKey(kind), String(next))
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
