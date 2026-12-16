import { getRawItem, removeRawItem, setRawItem, StorageArea } from '@/runtime/storage'

export const SORT_ORDER = {
  ASC: 'asc',
  DESC: 'desc'
}

export const DEFAULT_SORT_ORDER = SORT_ORDER.DESC
export const DEFAULT_SORT_FIELD = ''

const UI_STATE_CLIENT_ID_KEY = 'ui_state_client_id'
const BROWSE_STATE_PREFIX = 'browse_state'

function generateClientId() {
  const prefix = 'ui'
  if (typeof crypto !== 'undefined' && typeof crypto.randomUUID === 'function') {
    return `${prefix}-${crypto.randomUUID()}`
  }
  return `${prefix}-${Date.now().toString(36)}-${Math.random().toString(36).slice(2, 10)}`
}

export function getOrCreateUiStateClientId() {
  const cached = String(getRawItem(UI_STATE_CLIENT_ID_KEY, StorageArea.LOCAL) || '').trim()
  if (cached) {
    return cached
  }
  const nextValue = generateClientId()
  setRawItem(UI_STATE_CLIENT_ID_KEY, nextValue, StorageArea.LOCAL)
  return nextValue
}

export function buildUiStateScope(baseScope, isVideoMode = false) {
  return `${String(baseScope || '').trim()}_${isVideoMode ? 'video' : 'comic'}`
}

export function buildBrowseStateStorageKey(scope) {
  return `${BROWSE_STATE_PREFIX}:${String(scope || '').trim()}`
}

export function loadBrowseState(scope, fallback = null, area = StorageArea.SESSION) {
  const normalizedScope = String(scope || '').trim()
  if (!normalizedScope) {
    return fallback
  }

  const raw = getRawItem(buildBrowseStateStorageKey(normalizedScope), area)
  if (!raw) {
    return fallback
  }

  try {
    return JSON.parse(raw)
  } catch {
    return fallback
  }
}

export function saveBrowseState(scope, state, area = StorageArea.SESSION) {
  const normalizedScope = String(scope || '').trim()
  if (!normalizedScope || !state || typeof state !== 'object') {
    return
  }

  try {
    setRawItem(buildBrowseStateStorageKey(normalizedScope), JSON.stringify(state), area)
  } catch (error) {
    console.error('saveBrowseState error:', error)
  }
}

export function clearBrowseState(scope, area = StorageArea.SESSION) {
  const normalizedScope = String(scope || '').trim()
  if (!normalizedScope) {
    return
  }

  try {
    removeRawItem(buildBrowseStateStorageKey(normalizedScope), area)
  } catch (error) {
    console.error('clearBrowseState error:', error)
  }
}

export function normalizeSortOrder(value) {
  return String(value || '').trim().toLowerCase() === SORT_ORDER.ASC ? SORT_ORDER.ASC : SORT_ORDER.DESC
}

export function isDefaultSortState(sortField, sortOrder = DEFAULT_SORT_ORDER) {
  return !String(sortField || '').trim() && normalizeSortOrder(sortOrder) === DEFAULT_SORT_ORDER
}

export function encodeSortSelection(sortField, sortOrder = DEFAULT_SORT_ORDER) {
  const field = String(sortField || '').trim()
  if (!field) {
    return 'default'
  }
  return `${field}:${normalizeSortOrder(sortOrder)}`
}

export function decodeSortSelection(rawValue) {
  const value = String(rawValue || '').trim()
  if (!value || value === 'default') {
    return {
      sortField: DEFAULT_SORT_FIELD,
      sortOrder: DEFAULT_SORT_ORDER,
    }
  }
  const [sortField, sortOrder] = value.split(':', 2)
  return {
    sortField: String(sortField || '').trim(),
    sortOrder: normalizeSortOrder(sortOrder),
  }
}

export function buildSortOptions(isVideoMode = false, isGeneral = false) {
  const options = [
    { text: '默认顺序', value: encodeSortSelection('', DEFAULT_SORT_ORDER) },
    { text: '最近导入', value: encodeSortSelection('create_time', SORT_ORDER.DESC) },
    { text: '最早导入', value: encodeSortSelection('create_time', SORT_ORDER.ASC) },
    { text: '名称 A-Z', value: encodeSortSelection('name', SORT_ORDER.ASC) },
    { text: '名称 Z-A', value: encodeSortSelection('name', SORT_ORDER.DESC) },
    { text: '综合评分最高', value: encodeSortSelection('composite', SORT_ORDER.DESC) },
    { text: '综合评分最低', value: encodeSortSelection('composite', SORT_ORDER.ASC) },
    { text: '我的评分最高', value: encodeSortSelection('score', SORT_ORDER.DESC) },
    { text: '我的评分最低', value: encodeSortSelection('score', SORT_ORDER.ASC) },
    { text: '随机排序', value: encodeSortSelection('random', DEFAULT_SORT_ORDER) },
    { text: '自定义顺序', value: encodeSortSelection('custom', SORT_ORDER.ASC) },
  ]
  if (isVideoMode) {
    options.push(
      { text: isGeneral ? '文件日期最新' : '最新发布', value: encodeSortSelection('date', SORT_ORDER.DESC) },
      { text: isGeneral ? '文件日期最早' : '最早发布', value: encodeSortSelection('date', SORT_ORDER.ASC) },
    )
  }
  if (isGeneral) {
    options.push(
      { text: '时长最长', value: encodeSortSelection('duration', SORT_ORDER.DESC) },
      { text: '时长最短', value: encodeSortSelection('duration', SORT_ORDER.ASC) },
      { text: '清晰度最高', value: encodeSortSelection('resolution', SORT_ORDER.DESC) },
      { text: '清晰度最低', value: encodeSortSelection('resolution', SORT_ORDER.ASC) },
    )
  }
  return options
}

