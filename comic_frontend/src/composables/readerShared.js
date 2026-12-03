import {
  getDocument,
  getLocation,
  getNavigator,
  getViewportHeight,
  requestNextFrame
} from '@/runtime/browser'

export function clampPage(page, totalPages) {
  const safeTotal = Number.isFinite(totalPages) ? Math.max(0, Math.floor(totalPages)) : 0
  if (safeTotal <= 0) return 1

  const numericPage = Number.isFinite(page) ? page : 1
  const roundedPage = Math.round(numericPage)
  return Math.min(safeTotal, Math.max(1, roundedPage))
}

export function calculateLoadSequence(centerPage, totalPages) {
  const safeTotal = Number.isFinite(totalPages) ? Math.max(0, Math.floor(totalPages)) : 0
  if (safeTotal <= 0) return []

  const startPage = clampPage(centerPage, safeTotal)
  const sequence = []
  const added = new Set()

  const appendPage = (page) => {
    if (page < 1 || page > safeTotal || added.has(page)) return
    sequence.push(page)
    added.add(page)
  }

  appendPage(startPage)

  let forwardOffset = 1
  let backwardOffset = 1
  let forwardSinceBackward = 0
  let safety = 0
  const maxSafety = safeTotal * 4

  while (added.size < safeTotal && safety < maxSafety) {
    safety += 1
    appendPage(startPage + forwardOffset)
    if (added.has(startPage + forwardOffset)) {
      forwardSinceBackward += 1
    }
    forwardOffset += 1

    if (forwardSinceBackward >= 4) {
      appendPage(startPage - backwardOffset)
      backwardOffset += 1
      forwardSinceBackward = 0
    }
  }

  for (let page = 1; page <= safeTotal; page += 1) {
    appendPage(page)
  }

  return sequence
}

export function isLikelyLanHost(hostname) {
  const location = getLocation()
  const host = hostname || location?.hostname || ''

  if (!host) return false

  return (
    host === 'localhost' ||
    host === '127.0.0.1' ||
    host === '::1' ||
    /^10\./.test(host) ||
    /^192\.168\./.test(host) ||
    /^172\.(1[6-9]|2\d|3[0-1])\./.test(host)
  )
}

export function getAdaptiveMaxConcurrent({
  isMobileViewport = false,
  lanHost = false,
  hardwareConcurrency
} = {}) {
  const runtimeNavigator = getNavigator()
  const cores =
    Number.isFinite(hardwareConcurrency) && hardwareConcurrency > 0
      ? hardwareConcurrency
      : runtimeNavigator && runtimeNavigator.hardwareConcurrency
        ? runtimeNavigator.hardwareConcurrency
        : 8

  const lanBoost = lanHost ? 4 : 0

  if (isMobileViewport) {
    return Math.min(10, Math.max(3, Math.floor(cores / 2) + Math.floor(lanBoost / 2)))
  }

  return Math.min(28, Math.max(8, cores + 4 + lanBoost))
}

export function nextAnimationFrame() {
  return new Promise((resolve) => {
    const frameId = requestNextFrame(() => resolve())
    if (!frameId) {
      resolve()
    }
  })
}

export function updateViewportHeightCssVar(varName = '--reader-vh') {
  const documentRef = getDocument()
  if (!documentRef) return
  const height = getViewportHeight()
  documentRef.documentElement.style.setProperty(varName, `${height}px`)
}

/**
 * 规范化后端返回的页面宽高：[[w, h] | null, ...] -> [{ w, h } | null, ...]
 * 长度与 expectedTotal 不一致时视为过期数据，返回空数组。
 */
export function normalizePageDims(rawDims, expectedTotal) {
  if (!Array.isArray(rawDims) || rawDims.length === 0) return []
  if (Number.isFinite(expectedTotal) && expectedTotal > 0 && rawDims.length !== expectedTotal) return []
  return rawDims.map((item) => {
    if (!Array.isArray(item) || item.length < 2) return null
    const w = Number(item[0])
    const h = Number(item[1])
    if (!Number.isFinite(w) || !Number.isFinite(h) || w <= 0 || h <= 0) return null
    return { w, h }
  })
}

/** 页面占位样式：把宽高写成 CSS 变量，由阅读器样式计算出与真实图片一致的尺寸 */
export function buildPagePlaceholderStyle(dims) {
  if (!dims) return undefined
  return { '--page-w': dims.w, '--page-h': dims.h }
}

/** 给 promise 加超时，超时返回 fallback（原 promise 仍会继续执行） */
export function withTimeout(promise, ms, fallback) {
  return new Promise((resolve) => {
    let settled = false
    const timer = setTimeout(() => {
      if (settled) return
      settled = true
      resolve(fallback)
    }, ms)
    Promise.resolve(promise).then(
      (value) => {
        if (settled) return
        settled = true
        clearTimeout(timer)
        resolve(value)
      },
      () => {
        if (settled) return
        settled = true
        clearTimeout(timer)
        resolve(fallback)
      }
    )
  })
}

/**
 * 用 IntersectionObserver 记录当前在可视区内的页面（按 data-display-index），
 * 让"当前页"计算只需检查可见页附近的少数元素，而不是每帧遍历所有页面。
 */
export function createVisiblePageTracker() {
  let observer = null
  const visible = new Set()

  const disconnect = () => {
    if (observer) observer.disconnect()
    observer = null
    visible.clear()
  }

  const observe = (container, elements) => {
    disconnect()
    const win = typeof window !== 'undefined' ? window : null
    if (!container || !win || typeof win.IntersectionObserver !== 'function') return false
    observer = new win.IntersectionObserver(
      (entries) => {
        for (const entry of entries) {
          const index = Number(entry.target?.dataset?.displayIndex)
          if (!Number.isFinite(index)) continue
          if (entry.isIntersecting) {
            visible.add(index)
          } else {
            visible.delete(index)
          }
        }
      },
      { root: container, threshold: 0 }
    )
    for (const element of elements || []) {
      observer.observe(element)
    }
    return true
  }

  /**
   * 返回需要精确测量的页面下标（升序）；观察器未就绪或无可见页时返回 null，调用方应全量扫描。
   * 每个可见页向前后各扩展 radius 页，以覆盖观察器回调比滚动晚一帧的情况。
   */
  const getCandidateIndices = (total, extraIndices = [], radius = 2) => {
    if (!observer || visible.size === 0 || total <= 0) return null
    const result = new Set()
    const addAround = (center) => {
      for (let offset = -radius; offset <= radius; offset += 1) {
        const index = center + offset
        if (index >= 0 && index < total) result.add(index)
      }
    }
    visible.forEach(addAround)
    for (const index of extraIndices) {
      if (Number.isFinite(index)) addAround(index)
    }
    return Array.from(result).sort((a, b) => a - b)
  }

  return { observe, disconnect, getCandidateIndices }
}
