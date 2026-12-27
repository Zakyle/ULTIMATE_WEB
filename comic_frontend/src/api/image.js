/**
 * 图片相关 API
 */
import request from './request'
import { toBackendApiUrl, toBackendUrl } from '@/utils/url'

/**
 * 构建图片 URL
 * @param {string} comicId - 漫画ID
 * @param {number} pageNum - 页码
 * @param {string} source - 图片来源（local/image_host）
 * @returns {string} 图片URL
 */
export function buildImageUrl(comicId, pageNum, source = 'local') {
  const params = new URLSearchParams()
  params.append('comic_id', comicId)
  params.append('page_num', pageNum)
  if (source !== 'local') {
    params.append('source', source)
  }
  return toBackendApiUrl(`/v1/comic/image?${params.toString()}`)
}

/**
 * 构建封面 URL
 * @param {string} coverPath - 封面路径
 * @returns {string} 封面URL
 */
export function buildCoverUrl(coverPath) {
  let normalizedPath = ''
  if (typeof coverPath === 'string') {
    normalizedPath = coverPath.trim()
  } else if (coverPath && typeof coverPath === 'object') {
    normalizedPath = String(
      coverPath.cover_path_local ||
      coverPath.cover_path ||
      coverPath.cover_url ||
      coverPath.thumbnail_url ||
      ''
    ).trim()
  } else if (coverPath !== null && coverPath !== undefined) {
    normalizedPath = String(coverPath).trim()
  }

  normalizedPath = String(normalizedPath || '').trim()

  if (!normalizedPath) {
    return '/default-cover.jpg'
  }

  if (normalizedPath.startsWith('/')) {
    return toBackendUrl(normalizedPath)
  }

  if (normalizedPath.startsWith('http')) {
    // Local absolute asset URLs also need the normal-space token. Remote URLs
    // are returned unchanged by toBackendUrl, so this is safe for both cases.
    return toBackendUrl(normalizedPath)
  }

  return toBackendUrl(normalizedPath)
}
/**
 * 详情页那张封面：用电脑缩好的（640 宽），原图可能有十几 MB。没有缩略图（网上的封面）返回空
 */
export function detailCoverThumbnail(item) {
  const url = String(item?.cover_thumbnail_url || '').trim()
  return url ? toBackendUrl(url.replace(/([?&]w=)\d+/, '$1640')) : ''
}

/**
 * 详情页的「内容预览」：自己后端的页面图要小图，点开看大图时才下原图。第三方地址没有小图
 */
export function pagePreviewUrl(url) {
  return /\/v1\/(comic\/image|recommendation\/cache\/image)\?/.test(url || '') ? `${url}&thumb=2` : url
}

/**
 * 构建缩略图 URL
 * @param {string} comicId - 漫画ID
 * @param {number} pageNum - 页码
 * @returns {string} 缩略图URL
 */
export function buildThumbnailUrl(comicId, pageNum) {
  return toBackendApiUrl(`/v1/comic/thumbnail?comic_id=${comicId}&page_num=${pageNum}`)
}

export const imageApi = {
  /**
   * 获取图片（用于直接下载或预览）
   * @param {string} comicId - 漫画ID
   * @param {number} pageNum - 页码
   * @param {string} source - 图片来源
   * @returns {string} 图片URL
   */
  getImageUrl: buildImageUrl,
  
  /**
   * 获取封面URL
   * @param {string} coverPath - 封面路径
   * @returns {string} 封面URL
   */
  getCoverUrl: buildCoverUrl,
  
  /**
   * 预加载图片
   * @param {string} url - 图片URL
   * @returns {Promise}
   */
  preload: (url) => {
    return new Promise((resolve, reject) => {
      const img = new Image()
      img.onload = () => resolve(url)
      img.onerror = () => reject(new Error(`Failed to load image: ${url}`))
      img.src = url
    })
  },
  
  /**
   * 批量预加载图片
   * @param {string[]} urls - 图片URL数组
   * @param {number} concurrency - 并发数
   * @returns {Promise}
   */
}
