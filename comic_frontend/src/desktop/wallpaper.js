// 自己选的壁纸：一张图片铺在界面最底下，网页底色半透明地透出它（样式在 fluent.css 的「窗口材质」）。
// 图片缩小后存在本机的 IndexedDB，不上传；模糊程度存 localStorage。
import { ref } from 'vue'
import { isAndroidShell } from '@/runtime/androidShell'

const DB_NAME = 'ulw-wallpaper'
const STORE = 'images'
const IMAGE_KEY = 'current'
const BLUR_KEY = 'ulw.desktop.wallpaper.blur'
// 平板屏幕小、显存紧，存小一点
const MAX_EDGE = isAndroidShell ? 2560 : 3840
export const MAX_BLUR = 40

/** 壁纸的 blob 地址；没有壁纸时是空串 */
export const wallpaperUrl = ref('')
export const wallpaperBlur = ref(readBlur())
/** 壁纸顶上一条的平均颜色 [r, g, b]：安卓状态栏是纯色，按它来配 */
export const wallpaperTop = ref(null)

function clampBlur(value) {
  return Math.min(MAX_BLUR, Math.max(0, Math.round(Number(value) || 0)))
}

function readBlur() {
  try {
    return clampBlur(window.localStorage.getItem(BLUR_KEY))
  } catch (_) {
    return 0
  }
}

export function setWallpaperBlur(value) {
  wallpaperBlur.value = clampBlur(value)
  try {
    window.localStorage.setItem(BLUR_KEY, String(wallpaperBlur.value))
  } catch (_) {
    // 写不进去就只在本次生效
  }
}

/** 打开数据库做一次读写，事务完成后返回 request 的结果 */
function withStore(mode, run) {
  return new Promise((resolve, reject) => {
    const open = window.indexedDB.open(DB_NAME, 1)
    open.onupgradeneeded = () => open.result.createObjectStore(STORE)
    open.onerror = () => reject(open.error)
    open.onsuccess = () => {
      const db = open.result
      const tx = db.transaction(STORE, mode)
      const request = run(tx.objectStore(STORE))
      tx.oncomplete = () => {
        db.close()
        resolve(request.result)
      }
      tx.onabort = () => {
        db.close()
        reject(tx.error)
      }
    }
  })
}

function show(blob) {
  const old = wallpaperUrl.value
  wallpaperUrl.value = blob ? URL.createObjectURL(blob) : ''
  if (old) URL.revokeObjectURL(old)
  wallpaperTop.value = null
  if (blob && isAndroidShell) sampleTop(blob).then((color) => { wallpaperTop.value = color }).catch(() => {})
}

async function sampleTop(blob) {
  const bitmap = await createImageBitmap(blob)
  const canvas = document.createElement('canvas')
  canvas.width = canvas.height = 1
  const ctx = canvas.getContext('2d')
  ctx.imageSmoothingQuality = 'high'
  ctx.drawImage(bitmap, 0, 0, bitmap.width, Math.max(1, bitmap.height * 0.06), 0, 0, 1, 1)
  bitmap.close()
  return Array.from(ctx.getImageData(0, 0, 1, 1).data.slice(0, 3))
}

/** 手机拍的、壁纸站下的原图可能上亿像素：先缩小再存，滚动和启动都不受影响 */
async function shrink(file) {
  let bitmap
  try {
    bitmap = await createImageBitmap(file)
  } catch (_) {
    throw new Error('这个文件打不开，请换一张 JPG、PNG 或 WebP 图片')
  }
  const scale = Math.min(1, MAX_EDGE / Math.max(bitmap.width, bitmap.height))
  const canvas = document.createElement('canvas')
  canvas.width = Math.max(1, Math.round(bitmap.width * scale))
  canvas.height = Math.max(1, Math.round(bitmap.height * scale))
  canvas.getContext('2d').drawImage(bitmap, 0, 0, canvas.width, canvas.height)
  bitmap.close()
  const blob = await new Promise((resolve) => canvas.toBlob(resolve, 'image/jpeg', 0.92))
  if (!blob) throw new Error('图片处理失败，请换一张')
  return blob
}

let loading = null

/** 读出上次存的壁纸，只读一次 */
export function loadWallpaper() {
  loading ||= withStore('readonly', (store) => store.get(IMAGE_KEY))
    .then((blob) => { if (blob && !wallpaperUrl.value) show(blob) })
    .catch(() => {})
  return loading
}

export async function saveWallpaper(file) {
  const blob = await shrink(file)
  await withStore('readwrite', (store) => store.put(blob, IMAGE_KEY))
  show(blob)
}

export async function removeWallpaper() {
  await withStore('readwrite', (store) => store.delete(IMAGE_KEY))
  show(null)
}
