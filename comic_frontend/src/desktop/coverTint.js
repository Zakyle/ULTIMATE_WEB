// 从封面里取一个主色，给详情页做氛围色（背景渐变、主按钮、选中线）
// 返回 { h, s } 或 null；CSS 里按主题自己定亮度，见 desktop/detail.css
import { ref, watch } from 'vue'

const cache = new Map()
const SIZE = 32

function rgbToHsl(r, g, b) {
  r /= 255
  g /= 255
  b /= 255
  const max = Math.max(r, g, b)
  const min = Math.min(r, g, b)
  const l = (max + min) / 2
  if (max === min) return { h: 0, s: 0, l }
  const d = max - min
  const s = l > 0.5 ? d / (2 - max - min) : d / (max + min)
  let h
  if (max === r) h = (g - b) / d + (g < b ? 6 : 0)
  else if (max === g) h = (b - r) / d + 2
  else h = (r - g) / d + 4
  return { h: h * 60, s, l }
}

/** 按色相分 24 桶，饱和度高、亮度适中的像素权重大，取权重最大的桶 */
function pickTint(data) {
  const buckets = Array.from({ length: 24 }, () => ({ weight: 0, x: 0, y: 0, s: 0 }))
  let total = 0
  for (let i = 0; i < data.length; i += 4) {
    if (data[i + 3] < 200) continue
    const { h, s, l } = rgbToHsl(data[i], data[i + 1], data[i + 2])
    if (l < 0.12 || l > 0.92 || s < 0.15) continue
    const weight = s * s * (1 - Math.abs(l - 0.5) * 1.4)
    if (weight <= 0) continue
    const bucket = buckets[Math.floor(h / 15) % 24]
    const rad = (h * Math.PI) / 180
    bucket.weight += weight
    bucket.x += Math.cos(rad) * weight
    bucket.y += Math.sin(rad) * weight
    bucket.s += s * weight
    total += weight
  }
  const best = buckets.reduce((a, b) => (b.weight > a.weight ? b : a))
  // 封面基本是灰的：不上色
  if (!total || best.weight < 0.4) return null
  const h = ((Math.atan2(best.y, best.x) * 180) / Math.PI + 360) % 360
  const s = Math.min(0.85, Math.max(0.45, best.s / best.weight))
  return { h: Math.round(h), s: Math.round(s * 100) }
}

function loadTint(url) {
  if (cache.has(url)) return cache.get(url)
  const task = new Promise((resolve) => {
    const img = new Image()
    img.crossOrigin = 'anonymous'
    img.decoding = 'async'
    img.onload = () => {
      try {
        const canvas = document.createElement('canvas')
        canvas.width = SIZE
        canvas.height = SIZE
        const ctx = canvas.getContext('2d', { willReadFrequently: true })
        ctx.drawImage(img, 0, 0, SIZE, SIZE)
        resolve(pickTint(ctx.getImageData(0, 0, SIZE, SIZE).data))
      } catch {
        // 跨域封面读不了像素
        resolve(null)
      }
    }
    img.onerror = () => resolve(null)
    img.src = url
  })
  cache.set(url, task)
  return task
}

/** 封面地址变了就重新取色；取不到时为 null */
export function useCoverTint(urlSource) {
  const tint = ref(null)
  let seq = 0
  watch(urlSource, async (url) => {
    const current = ++seq
    if (!url) {
      tint.value = null
      return
    }
    const result = await loadTint(String(url))
    if (current === seq) tint.value = result
  }, { immediate: true })
  return tint
}

/** 给模板用：绑到页面根元素的 style 上 */
export function tintStyle(tint) {
  return tint ? { '--tint-h': String(tint.h), '--tint-s': `${tint.s}%` } : {}
}
