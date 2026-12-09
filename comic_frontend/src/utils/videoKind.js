/** 视频分类：影片 / 普通视频（没有网络资料，按文件夹浏览）。对应后端 application/video_kind.py */
export const VIDEO_KINDS = [
  { value: '', label: '全部' },
  { value: 'movie', label: '影片' },
  { value: 'general', label: '普通视频' }
]

/** 普通视频的筛选项 */
export const MEDIA_FILTERS = [
  {
    key: 'durations',
    label: '时长',
    options: [
      { value: 'short', label: '5 分钟内' },
      { value: 'medium', label: '5–30 分钟' },
      { value: 'long', label: '30 分钟以上' }
    ]
  },
  {
    key: 'resolutions',
    label: '清晰度',
    options: [
      { value: 'sd', label: '标清' },
      { value: '720p', label: '720p' },
      { value: '1080p', label: '1080p' },
      { value: '2k', label: '2K' },
      { value: '4k', label: '4K' }
    ]
  },
  {
    key: 'orientations',
    label: '横竖屏',
    options: [
      { value: 'landscape', label: '横屏' },
      { value: 'portrait', label: '竖屏' }
    ]
  }
]

export function emptyMediaFilters() {
  return { durations: [], resolutions: [], orientations: [] }
}

export function isGeneralVideo(item) {
  return item?.video_kind === 'general'
}

export function isPortraitVideo(item) {
  return Number(item?.media_height) > Number(item?.media_width)
}

/** 125 → 2:05 */
export function formatClock(seconds) {
  const total = Math.round(Number(seconds) || 0)
  if (total <= 0) return ''
  const pad = (value) => String(value).padStart(2, '0')
  const hours = Math.floor(total / 3600)
  const minutes = Math.floor(total / 60) % 60
  return hours ? `${hours}:${pad(minutes)}:${pad(total % 60)}` : `${minutes}:${pad(total % 60)}`
}

/** 1536 → 1.5 KB */
export function formatSize(bytes) {
  let value = Number(bytes) || 0
  if (value <= 0) return ''
  const units = ['B', 'KB', 'MB', 'GB', 'TB']
  let unit = 0
  while (value >= 1000 && unit < units.length - 1) {
    value /= 1024
    unit += 1
  }
  return `${value >= 100 || unit < 2 ? Math.round(value) : value.toFixed(1)} ${units[unit]}`
}

/** 按短边算：竖屏 1080×1920 也是 1080p */
export function resolutionLabel(item) {
  const side = Math.min(Number(item?.media_width) || 0, Number(item?.media_height) || 0)
  if (!side) return ''
  if (side >= 2000) return '4K'
  if (side >= 1400) return '2K'
  if (side >= 1000) return '1080p'
  return side >= 700 ? '720p' : '标清'
}

/** 所在文件夹的名字 */
export function folderName(item) {
  return String(item?.library_folder || '').split('/').pop()
}
