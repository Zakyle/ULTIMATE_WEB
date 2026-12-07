import {
  resolveBackendApiUrl,
  resolveBackendUrl
} from '@/runtime/endpoint'

export function toBackendUrl(path) {
  return resolveBackendUrl(path)
}

export function toBackendApiUrl(path) {
  return resolveBackendApiUrl(path)
}

