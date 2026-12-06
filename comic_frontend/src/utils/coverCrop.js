// 封面显示区域：item.display.cover_crop = { x, y, w, h }，相对原图宽高的比例（0~1）。
// v-cover-crop 指令放在封面容器（van-image 根节点或包着 <img> 的盒子）上：
// 图片加载后按原图尺寸和容器尺寸算出 object-position + 缩放，让框选的区域正好铺满容器。
// 容器比例和框的比例不一致时（列表、详情页等），以框的中心为准、尽量完整地显示框内内容。

const POSTER_ASPECT = 7 / 10
const DEFAULT_COMIC_ASPECT = 2 / 3

export function normalizeCoverCrop(value) {
  if (!value || typeof value !== 'object') return null
  const nums = ['x', 'y', 'w', 'h'].map((key) => Number(value[key]))
  if (nums.some((n) => !Number.isFinite(n))) return null
  let [x, y, w, h] = nums
  w = Math.min(Math.max(w, 0.02), 1)
  h = Math.min(Math.max(h, 0.02), 1)
  x = Math.min(Math.max(x, 0), 1 - w)
  y = Math.min(Math.max(y, 0), 1 - h)
  if (w >= 0.999 && h >= 0.999) return null
  return { x, y, w, h }
}

export function getCoverCrop(item) {
  return normalizeCoverCrop(item?.display?.cover_crop)
}

function parseRatio(value) {
  const match = String(value || '').match(/^\s*([\d.]+)\s*\/\s*([\d.]+)\s*$/)
  if (!match) return 0
  const w = Number(match[1])
  const h = Number(match[2])
  return w > 0 && h > 0 ? w / h : 0
}

/** 网格卡片封面框的宽高比（宽 / 高）：视频统一 7:10 竖版海报，漫画按插件声明，默认 2:3。 */
export function cardCoverAspect(item, isVideo) {
  if (isVideo) return POSTER_ASPECT
  return parseRatio(item?.display?.cover?.aspect_ratio) || DEFAULT_COMIC_ASPECT
}

/**
 * 算出 <img> 的样式。W/H 容器尺寸，nw/nh 原图尺寸。
 * 先把框按容器比例扩成同比例的区域，再在 object-fit: cover 的可见窗口里定位，最后放大到铺满。
 */
export function computeCoverCropStyle(crop, W, H, nw, nh) {
  if (!crop || !(W > 0 && H > 0 && nw > 0 && nh > 0)) return null
  const ratio = W / H
  const cx = (crop.x + crop.w / 2) * nw
  const cy = (crop.y + crop.h / 2) * nh
  let rw = crop.w * nw
  let rh = crop.h * nh
  if (rw / rh < ratio) rw = rh * ratio
  else rh = rw / ratio
  if (rw > nw) { rw = nw; rh = rw / ratio }
  if (rh > nh) { rh = nh; rw = rh * ratio }
  const clamp = (v, lo, hi) => Math.min(Math.max(v, lo), Math.max(lo, hi))
  const x0 = clamp(cx - rw / 2, 0, nw - rw)
  const y0 = clamp(cy - rh / 2, 0, nh - rh)

  // object-fit: cover 时原图缩放比例和容器里能看到的窗口（原图像素）
  const base = Math.max(W / nw, H / nh)
  const winW = W / base
  const winH = H / base
  const ox = clamp(x0 + rw / 2 - winW / 2, 0, nw - winW)
  const oy = clamp(y0 + rh / 2 - winH / 2, 0, nh - winH)
  const posX = nw - winW > 0.5 ? (ox / (nw - winW)) * 100 : 50
  const posY = nh - winH > 0.5 ? (oy / (nh - winH)) * 100 : 50

  const zoom = W / rw / base
  const tx = (-(x0 - ox) * base * zoom / W) * 100
  const ty = (-(y0 - oy) * base * zoom / H) * 100
  return {
    objectFit: 'cover',
    objectPosition: `${posX.toFixed(3)}% ${posY.toFixed(3)}%`,
    transformOrigin: '0 0',
    transform: `translate(${tx.toFixed(3)}%, ${ty.toFixed(3)}%) scale(${zoom.toFixed(4)})`
  }
}

const STYLE_KEYS = ['objectFit', 'objectPosition', 'transformOrigin', 'transform']

function apply(el) {
  const state = el.__coverCrop
  if (!state) return
  const img = el.tagName === 'IMG' ? el : el.querySelector('img')
  if (!img) return
  const style = state.crop && img.complete
    ? computeCoverCropStyle(state.crop, el.clientWidth, el.clientHeight, img.naturalWidth, img.naturalHeight)
    : null
  if (style) {
    if (state.applied !== img) {
      // 第一次接管前记下组件原本的 fit / position，取消框选时还原
      state.fit = img.style.objectFit
      state.position = img.style.objectPosition
    }
    STYLE_KEYS.forEach((key) => { img.style[key] = style[key] })
    state.applied = img
  } else if (state.applied) {
    // 去掉框选时把自己设过的样式清掉，object-fit / object-position 交回组件自己的设置
    const previous = state.applied
    STYLE_KEYS.forEach((key) => { previous.style[key] = '' })
    state.applied = null
    previous.style.objectFit = state.fit
    previous.style.objectPosition = state.position
  }
}

export const vCoverCrop = {
  mounted(el, binding) {
    el.__coverCrop = { crop: normalizeCoverCrop(binding.value), applied: null, fit: '', position: '' }
    el.__coverCropLoad = () => apply(el)
    // load 事件不冒泡，用捕获阶段接住懒加载后才出现的 <img>
    el.addEventListener('load', el.__coverCropLoad, true)
    if (typeof ResizeObserver !== 'undefined') {
      el.__coverCropObserver = new ResizeObserver(() => apply(el))
      el.__coverCropObserver.observe(el)
    }
    apply(el)
  },
  updated(el, binding) {
    if (!el.__coverCrop) return
    el.__coverCrop.crop = normalizeCoverCrop(binding.value)
    apply(el)
  },
  unmounted(el) {
    el.removeEventListener('load', el.__coverCropLoad, true)
    el.__coverCropObserver?.disconnect()
    delete el.__coverCrop
  }
}

/** 保存后把新的 display 同步到已加载的列表里（返回列表页时卡片立刻是新的显示区域）。 */
export function patchItemDisplay(lists, id, display) {
  for (const list of lists) {
    if (!Array.isArray(list)) continue
    for (const item of list) {
      if (item && item.id === id) item.display = { ...(display || {}) }
    }
  }
}
