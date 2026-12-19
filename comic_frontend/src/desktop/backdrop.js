// 窗口背景：系统材质（Windows 11 的亚克力 / 云母）、自己选的壁纸，或者不透明，以及网页底色的透明程度。
// 系统材质由桌面端设置（记在桌面端设置里）；壁纸只在网页里画，盖在系统材质上面，开关记在本机。
// 透明程度只影响网页底色，每种背景各记一份，存在本机 localStorage。
// 样式在 fluent.css 的「窗口材质」：html.has-backdrop + --f-backdrop-t。
import { computed, ref, watch } from 'vue'
import { desktopCaps, desktopSetBackdrop } from '@/runtime/desktopShell'
import { isAndroidShell, syncTheme } from '@/runtime/androidShell'
import { desktopUi } from './desktopUi'
import { loadWallpaper, removeWallpaper, wallpaperBlur, wallpaperTop, wallpaperUrl } from './wallpaper'

const WALLPAPER_ON_KEY = 'ulw.desktop.wallpaper.on'
// 旧版只有一份透明程度，两种系统材质都从它起步
const LEGACY_TRANSPARENCY_KEY = 'ulw.desktop.backdrop.transparency'
const transparencyKey = (kind) => `${LEGACY_TRANSPARENCY_KEY}.${kind}`
export const DEFAULT_TRANSPARENCY = 50
// 壁纸是清晰的图片，深浅也不受控制：底色默认更实一些，文字才看得清
const WALLPAPER_TRANSPARENCY = 30

export const BACKDROP_OPTIONS = [
  { value: 'acrylic', label: '亚克力', description: '模糊身后的窗口和桌面，最通透' },
  { value: 'mica', label: '云母', description: '淡淡染上 Windows 桌面壁纸的颜色，不透出其它窗口' },
  { value: 'wallpaper', label: '自选壁纸', description: '选一张图片铺在 Ultimate 里，和桌面无关' },
  { value: 'none', label: '不透明', description: '纯色背景' }
]
const SYSTEM_KINDS = ['acrylic', 'mica']
/** 有透明程度可调的背景 */
const MATERIAL_KINDS = [...SYSTEM_KINDS, 'wallpaper']

/** 桌面窗口支持系统材质（Windows 11 22H2 起的桌面端） */
export const backdropAvailable = computed(() => Boolean(desktopCaps.value?.backdrop))

/** 这台设备上能选的背景：系统材质要 Windows 11 的桌面窗口，壁纸和不透明哪里都能用 */
export const backdropOptions = computed(() => (
  BACKDROP_OPTIONS.filter((item) => backdropAvailable.value || !SYSTEM_KINDS.includes(item.value))
))

// 桌面端记着的材质；不支持系统材质时就是不透明
const systemKind = ref('acrylic')
watch(() => desktopCaps.value?.backdrop_kind, (kind) => {
  if (kind === 'none' || SYSTEM_KINDS.includes(kind)) systemKind.value = kind
}, { immediate: true })

function readWallpaperOn() {
  try {
    return window.localStorage.getItem(WALLPAPER_ON_KEY) === '1'
  } catch (_) {
    return false
  }
}
const wallpaperOn = ref(typeof window !== 'undefined' && readWallpaperOn())

function setWallpaperOn(on) {
  wallpaperOn.value = on
  try {
    window.localStorage.setItem(WALLPAPER_ON_KEY, on ? '1' : '0')
  } catch (_) {
    // 写不进去就只在本次生效
  }
}

/** 当前的背景；选了壁纸但图片还没读出来（或已经没了）时按原来的材质显示 */
export const backdropKind = computed(() => {
  if (wallpaperOn.value && wallpaperUrl.value) return 'wallpaper'
  return backdropAvailable.value ? systemKind.value : 'none'
})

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
    result[kind] = own ?? (kind === 'wallpaper' ? WALLPAPER_TRANSPARENCY : legacy ?? DEFAULT_TRANSPARENCY)
  }
  return result
}

const transparencies = ref(readTransparencies())

/** 滑块调的是哪种背景：当前背景；「不透明」时是上一次用的 */
export const transparencyKind = computed(() => {
  if (MATERIAL_KINDS.includes(backdropKind.value)) return backdropKind.value
  return backdropAvailable.value ? lastMaterialKind.value : 'wallpaper'
})

/** 当前材质的透明程度（0–100） */
export const backdropTransparency = computed(() => transparencies.value[transparencyKind.value] ?? DEFAULT_TRANSPARENCY)

export async function setBackdropKind(kind) {
  if (!BACKDROP_OPTIONS.some((item) => item.value === kind)) return
  setWallpaperOn(kind === 'wallpaper')
  // 壁纸盖在最上面，系统材质保持原样，移除壁纸后自动回到它
  if (kind === 'wallpaper') return
  systemKind.value = kind
  await desktopSetBackdrop(kind)
}

/** 删掉壁纸，回到原来的材质 */
export async function clearWallpaper() {
  await removeWallpaper()
  setWallpaperOn(false)
}

/** 调当前背景的透明程度；其它背景的值不变 */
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

let barTimer = 0
function applyBackdrop() {
  if (typeof document === 'undefined') return
  const root = document.documentElement
  const on = desktopUi.value && backdropKind.value !== 'none'
  const wallpaper = on && backdropKind.value === 'wallpaper'
  root.classList.toggle('has-backdrop', on)
  if (on) root.style.setProperty('--f-backdrop-t', String(backdropTransparency.value))
  else root.style.removeProperty('--f-backdrop-t')
  root.classList.toggle('has-wallpaper', wallpaper)
  if (wallpaper) {
    root.style.setProperty('--f-wallpaper', `url("${wallpaperUrl.value}")`)
    root.style.setProperty('--f-wallpaper-blur', `${wallpaperBlur.value}px`)
  } else {
    root.style.removeProperty('--f-wallpaper')
    root.style.removeProperty('--f-wallpaper-blur')
  }
  if (!isAndroidShell) return
  if (wallpaper && wallpaperTop.value) root.style.setProperty('--f-wallpaper-top', wallpaperTop.value.join(' '))
  else root.style.removeProperty('--f-wallpaper-top')
  // 等标题栏换完底色（有过渡动画）再取色
  clearTimeout(barTimer)
  barTimer = setTimeout(syncTheme, 300)
}

if (typeof window !== 'undefined') {
  if (wallpaperOn.value) loadWallpaper()
  watch([desktopUi, backdropKind, backdropTransparency, wallpaperUrl, wallpaperBlur, wallpaperTop], applyBackdrop, { immediate: true })
}
