/*
 * NVIDIA RTX 视频超分 / HDR：由显卡驱动在硬件视频层上做，网页开不了也关不了，
 * 只能判断「条件够不够」；超分的开关桌面端能读到。条件（WebView2 实测）：画面上没有 CSS 滤镜、毛玻璃、半透明父级、两层圆角裁剪；
 * 超分还要求画面比视频大、没有旋转 90°，HDR 要求 Windows 开了 HDR。
 */
import { ref, watch } from 'vue'
import { desktopReady, readRtxSuperResolution } from '@/runtime/desktopShell'

let gpuName = null

/** 用的是 RTX 显卡就返回型号（如「RTX 5060」），否则空串。Windows 上的 Chrome / Edge / 桌面端才有。 */
export function rtxGpuName() {
  if (gpuName !== null) return gpuName
  gpuName = ''
  const ua = navigator.userAgent
  if (!/Windows/.test(ua) || !/Chrome\//.test(ua)) return gpuName
  try {
    const gl = document.createElement('canvas').getContext('webgl')
    const info = gl?.getExtension('WEBGL_debug_renderer_info')
    const renderer = info ? String(gl.getParameter(info.UNMASKED_RENDERER_WEBGL)) : ''
    gpuName = renderer.match(/NVIDIA.*?(RTX\s[\w ]+?)\s*(?:\(|Direct3D|,|$)/i)?.[1] || ''
    gl?.getExtension('WEBGL_lose_context')?.loseContext()
  } catch (_) {
    // 没有 WebGL：当作不支持
  }
  return gpuName
}

/** Windows 的 HDR 开着没有（随系统开关变化）。 */
export const hdrScreen = ref(false)
const hdrQuery = typeof window === 'undefined' ? null : window.matchMedia?.('(dynamic-range: high)')
if (hdrQuery) {
  hdrScreen.value = hdrQuery.matches
  hdrQuery.addEventListener?.('change', (e) => { hdrScreen.value = e.matches })
}

/** NVIDIA App 里的超分开关：true / false，读不到是 null。切回窗口时重新读。 */
export const srSwitch = ref(null)
async function readSwitch() {
  if (desktopReady.value) srSwitch.value = await readRtxSuperResolution()
}
if (typeof window !== 'undefined') {
  watch(desktopReady, readSwitch, { immediate: true })
  window.addEventListener('focus', readSwitch)
}

const size = (w, h) => `${Math.round(w)}×${Math.round(h)}`

/**
 * @param natural 视频分辨率 { w, h }；shown 画面实际占的屏幕像素 { w, h }（没旋转前）
 * @returns {{ sr: { ok, text }, hdr: { ok, text } }}
 */
export function rtxStatus({ natural, shown, rotated, srOn, hdrSource, hdrOn }) {
  const short = Math.min(natural.w, natural.h)
  let sr
  if (!short || !shown.w) sr = { ok: false, text: '视频还没加载好' }
  else if (srOn === false) sr = { ok: false, text: '不生效：NVIDIA App 里没打开' }
  else if (short < 360 || short > 1440) sr = { ok: false, text: '不生效：只支持 360p～1440p 的视频' }
  else if (rotated) sr = { ok: false, text: '不生效：画面被旋转了' }
  else if (shown.w < natural.w * 0.995) sr = { ok: false, text: `暂不需要：画面 ${size(shown.w, shown.h)} 比视频 ${size(natural.w, natural.h)} 小，放大窗口或全屏后生效` }
  else sr = { ok: true, text: `条件已满足：${size(natural.w, natural.h)} → ${size(shown.w, shown.h)}` }

  let hdr
  if (hdrSource) hdr = { ok: false, text: '不需要：视频本身就是 HDR' }
  else if (!hdrOn) hdr = { ok: false, text: '不生效：Windows 的 HDR 没打开' }
  else hdr = { ok: true, text: '条件已满足' }
  return { sr, hdr }
}
