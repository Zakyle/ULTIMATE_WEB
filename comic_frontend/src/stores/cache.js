import { defineStore } from 'pinia'
import { shallowRef, computed } from 'vue'
import { CACHE_EXPIRY } from '@/utils'

const debugLog = import.meta.env.DEV
  ? (...args) => console.debug('[Cache]', ...args)
  : () => {}

/**
 * 带过期时间与容量上限的 LRU 缓存。
 *
 * 缓存的数据（列表、详情）通常很大，存进深层响应式 ref 会在每次写入时递归创建代理，
 * 这里改为普通 Map 保存原始对象，只用一个版本号通知依赖缓存状态的计算属性。
 */
function createTimedLru({ getTtl, maxEntries, onChange }) {
  const entries = new Map()

  function get(key) {
    const entry = entries.get(key)
    if (!entry) return null
    if (Date.now() - entry.time >= getTtl()) {
      entries.delete(key)
      onChange()
      return null
    }
    // 刷新 LRU 顺序
    entries.delete(key)
    entries.set(key, entry)
    return entry.value
  }

  function set(key, value) {
    entries.delete(key)
    entries.set(key, { value, time: Date.now() })
    while (entries.size > maxEntries) {
      entries.delete(entries.keys().next().value)
    }
    onChange()
  }

  function remove(key) {
    if (entries.delete(key)) onChange()
  }

  function clear() {
    if (entries.size === 0) return
    entries.clear()
    onChange()
  }

  function pruneExpired() {
    const now = Date.now()
    const ttl = getTtl()
    let changed = false
    for (const [key, entry] of entries) {
      if (now - entry.time >= ttl) {
        entries.delete(key)
        changed = true
      }
    }
    if (changed) onChange()
  }

  return {
    get,
    set,
    remove,
    clear,
    pruneExpired,
    size: () => entries.size,
    snapshot: () => Object.fromEntries(Array.from(entries, ([key, entry]) => [key, entry.value]))
  }
}

/** 单值缓存（列表、标签等），同样不做深层响应式。 */
function createTimedValue({ getTtl }) {
  const value = shallowRef(null)
  const time = shallowRef(0)

  const isFresh = () => value.value != null && Date.now() - time.value < getTtl()
  // 注意：computed 不会随时间重新求值，这里仅供展示；读取缓存时用 isFresh() 实时判断
  const isValid = computed(isFresh)

  function get() {
    return isFresh() ? value.value : null
  }

  function set(data) {
    value.value = data
    time.value = Date.now()
  }

  function clear() {
    value.value = null
    time.value = 0
  }

  function pruneExpired() {
    if (value.value != null && Date.now() - time.value >= getTtl()) clear()
  }

  return { value, time, isValid, get, set, clear, pruneExpired }
}

/**
 * 缓存管理 Store
 * 统一管理应用中的各类缓存数据
 */
export const useCacheStore = defineStore('cache', () => {
  // 按 id 存储的缓存变化时递增，供依赖缓存状态的计算属性追踪
  const keyedVersion = shallowRef(0)
  const bump = () => { keyedVersion.value += 1 }

  // ============ State ============

  const list = createTimedValue({ getTtl: () => CACHE_EXPIRY.COMIC_LIST })
  const tags = createTimedValue({ getTtl: () => CACHE_EXPIRY.TAGS })
  const videoTags = createTimedValue({ getTtl: () => CACHE_EXPIRY.TAGS })
  const recommendationList = createTimedValue({ getTtl: () => CACHE_EXPIRY.COMIC_LIST })
  const authors = createTimedValue({ getTtl: () => CACHE_EXPIRY.AUTHORS })

  const details = createTimedLru({ getTtl: () => CACHE_EXPIRY.COMIC_DETAIL, maxEntries: 100, onChange: bump })
  const images = createTimedLru({ getTtl: () => CACHE_EXPIRY.IMAGES, maxEntries: 50, onChange: bump })
  const recommendationDetails = createTimedLru({ getTtl: () => CACHE_EXPIRY.COMIC_DETAIL, maxEntries: 100, onChange: bump })
  const authorWorks = createTimedLru({ getTtl: () => CACHE_EXPIRY.AUTHOR_WORKS, maxEntries: 50, onChange: bump })

  // ============ Getters ============

  const cacheStats = computed(() => {
    keyedVersion.value
    return {
      list: list.value.value ? 'cached' : 'empty',
      detailCount: details.size(),
      imagesCount: images.size(),
      tags: tags.value.value ? 'cached' : 'empty'
    }
  })

  const keyedSnapshot = (cache) => computed(() => {
    keyedVersion.value
    return cache.snapshot()
  })

  // ============ 漫画列表 / 详情 / 图片 ============

  function getListCache() {
    const data = list.get()
    if (data) debugLog('使用缓存的漫画列表')
    return data
  }

  function setListCache(data) {
    list.set(data)
  }

  function getDetailCache(id) {
    return details.get(id)
  }

  function setDetailCache(id, data) {
    details.set(id, data)
  }

  function getImagesCache(id) {
    return images.get(id)
  }

  function setImagesCache(id, data) {
    images.set(id, data)
  }

  // ============ 标签 ============

  function getTagsCache() {
    return tags.get()
  }

  function setTagsCache(data) {
    tags.set(data)
  }

  function getVideoTagsCache() {
    return videoTags.get()
  }

  function setVideoTagsCache(data) {
    videoTags.set(data)
  }

  // ============ 作者 ============

  function getAuthorsCache() {
    return authors.get()
  }

  function setAuthorsCache(data) {
    authors.set(data)
  }

  function clearAuthorsCache() {
    authors.clear()
  }

  function getAuthorWorksCache(authorId) {
    return authorWorks.get(authorId)
  }

  function setAuthorWorksCache(authorId, data) {
    authorWorks.set(authorId, data)
  }

  function clearAuthorWorksCache(authorId) {
    authorWorks.remove(authorId)
  }

  function clearAllAuthorWorksCache() {
    authorWorks.clear()
  }

  // ============ 推荐漫画 ============

  function getRecommendationListCache() {
    return recommendationList.get()
  }

  function setRecommendationListCache(data) {
    recommendationList.set(data)
  }

  function getRecommendationDetailCache(id) {
    return recommendationDetails.get(id)
  }

  function setRecommendationDetailCache(id, data) {
    recommendationDetails.set(id, data)
  }

  function clearRecommendationDetailCache(id) {
    recommendationDetails.remove(id)
  }

  /**
   * 清除缓存
   * @param {string} type - 缓存类型（all/list/detail/images/tags/video-tags）
   * @param {string} id - 特定ID（用于detail/images）
   */
  function clearCache(type = 'all', id = null) {
    debugLog('清除缓存', { type, id })

    if (type === 'all' || type === 'list') list.clear()

    if (type === 'all' || type === 'detail') {
      if (id) details.remove(id)
      else details.clear()
    }

    if (type === 'all' || type === 'images') {
      if (id) images.remove(id)
      else images.clear()
    }

    if (type === 'all' || type === 'tags') tags.clear()
    if (type === 'all' || type === 'video-tags') videoTags.clear()
  }

  function clearExpiredCache() {
    list.pruneExpired()
    tags.pruneExpired()
    videoTags.pruneExpired()
    recommendationList.pruneExpired()
    authors.pruneExpired()
    details.pruneExpired()
    images.pruneExpired()
    recommendationDetails.pruneExpired()
    authorWorks.pruneExpired()
  }

  return {
    // State (只读)
    listCache: computed(() => list.value.value),
    detailCache: keyedSnapshot(details),
    imagesCache: keyedSnapshot(images),
    tagsCache: computed(() => tags.value.value),
    videoTagsCache: computed(() => videoTags.value.value),
    recommendationListCache: computed(() => recommendationList.value.value),
    recommendationDetailCache: keyedSnapshot(recommendationDetails),
    authorsCache: computed(() => authors.value.value),

    // Getters
    cacheStats,
    isListCacheValid: list.isValid,
    isTagsCacheValid: tags.isValid,
    isVideoTagsCacheValid: videoTags.isValid,
    isRecommendationListCacheValid: recommendationList.isValid,
    isAuthorsCacheValid: authors.isValid,

    // Actions
    getListCache,
    setListCache,
    getDetailCache,
    setDetailCache,
    getImagesCache,
    setImagesCache,
    getTagsCache,
    setTagsCache,
    getVideoTagsCache,
    setVideoTagsCache,
    getAuthorsCache,
    setAuthorsCache,
    clearAuthorsCache,
    getAuthorWorksCache,
    setAuthorWorksCache,
    clearAuthorWorksCache,
    clearAllAuthorWorksCache,
    getRecommendationListCache,
    setRecommendationListCache,
    getRecommendationDetailCache,
    setRecommendationDetailCache,
    clearRecommendationDetailCache,
    clearCache,
    clearExpiredCache
  }
})
