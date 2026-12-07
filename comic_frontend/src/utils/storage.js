import {
  StorageArea,
  clearStorage,
  getRawItem,
  removeRawItem,
  setRawItem
} from '@/runtime/storage'

export const StorageType = {
  LOCAL: 'localStorage',
  SESSION: 'sessionStorage'
}

function toStorageArea(type = StorageType.LOCAL) {
  return type === StorageType.SESSION ? StorageArea.SESSION : StorageArea.LOCAL
}

export function setItem(key, value, type = StorageType.LOCAL) {
  try {
    setRawItem(key, JSON.stringify(value), toStorageArea(type))
  } catch (error) {
    console.error('Storage setItem error:', error)
  }
}

export function getItem(key, defaultValue = null, type = StorageType.LOCAL) {
  try {
    const raw = getRawItem(key, toStorageArea(type))
    if (raw === null) {
      return defaultValue
    }
    try {
      return JSON.parse(raw)
    } catch {
      // Backward compatibility: old entries may be stored as plain text.
      return raw
    }
  } catch (error) {
    console.error('Storage getItem error:', error)
    return defaultValue
  }
}

export function removeItem(key, type = StorageType.LOCAL) {
  try {
    removeRawItem(key, toStorageArea(type))
  } catch (error) {
    console.error('Storage removeItem error:', error)
  }
}

export function clear(type = StorageType.LOCAL) {
  try {
    clearStorage(toStorageArea(type))
  } catch (error) {
    console.error('Storage clear error:', error)
  }
}

