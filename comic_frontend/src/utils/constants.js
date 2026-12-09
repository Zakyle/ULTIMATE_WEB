import { getRawItem } from '@/runtime/storage'

/**
 * 常量定义
 * 集中管理应用中的所有常量，避免硬编码
 */

// 阅读器翻页模式
export const PAGE_MODE = {
  LEFT_RIGHT: 'left_right',
  UP_DOWN: 'up_down'
}

// 阅读器背景色
export const BACKGROUND = {
  WHITE: 'white',
  DARK: 'dark',
  SEPIA: 'sepia',
  // Legacy value kept for backward compatibility with old local data.
  EYE_PROTECTION: 'eye_protection'
}

// 应用界面主题（与阅读页背景色相互独立）
export const APP_THEME = {
  SYSTEM: 'system',
  LIGHT: 'light',
  DARK: 'dark',
  SEPIA: 'sepia'
}

// 默认配置
export const DEFAULT_CONFIG = {
  PAGE_MODE: PAGE_MODE.UP_DOWN,
  BACKGROUND: BACKGROUND.WHITE,
  APP_THEME: APP_THEME.SYSTEM,
  AUTO_HIDE_TOOLBAR: true,
  SHOW_PAGE_NUMBER: true,
  AUTO_DOWNLOAD_PREVIEW_IMPORT_ASSETS: false,
  SINGLE_PAGE_BROWSING: false,
  SHOW_FLOATING_MODE_SWITCH: true,
  LIST_PAGE_SIZE: 20,
  EPISODE_PAGE_SIZE: 20,
  VIDEO_PREVIEW_COUNT: 10,
  LEFT_RIGHT_READING_REVERSED: false,
  PAGE_TURN_EFFECT: 'none',
  DEBUG_MODE: false
}

// 阅读页点按 / 按键翻页的效果
export const PAGE_TURN_EFFECTS = ['none', 'fade', 'slide']

export const LIST_PAGE_SIZE_OPTIONS = [20, 40, 60]

// 视频分P、选集、文件夹播放列表一页几条
export const EPISODE_PAGE_SIZE_OPTIONS = [10, 20, 30, 50, 100]

// 详情页从视频里截几张预览图
export const VIDEO_PREVIEW_COUNT_OPTIONS = [5, 10, 15, 20, 30]

// 缓存过期时间（毫秒）
export const CACHE_EXPIRY = {
  COMIC_LIST: getCacheExpiry(),    // 动态获取
  COMIC_DETAIL: getCacheExpiry(),  // 动态获取
  TAGS: getCacheExpiry() * 2,      // 2倍时间
  IMAGES: getCacheExpiry() * 6,    // 6倍时间
  AUTHORS: getCacheExpiry() * 2,   // 作者列表缓存
  AUTHOR_WORKS: getCacheExpiry()   // 作者作品缓存
}

// 获取缓存过期时间（支持用户自定义）
function getCacheExpiry() {
  const minutes = parseInt(getRawItem('cache_expiry_minutes'), 10)
  if (minutes && minutes > 0) {
    return minutes * 60 * 1000
  }
  return 30 * 60 * 1000 // 默认30分钟
}

// 本地存储键名
export const STORAGE_KEYS = {
  CONFIG: 'comic_config',
  READ_PROGRESS: 'comic_read_progress',
  CACHE: 'comic_cache',
  PAGINATION_STATE: 'pagination_state'
}

