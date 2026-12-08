import request from './request'

/** 本地库维护：监视文件夹自动导入 + 失效文件清理 */
export const localLibraryApi = {
  getWatchOverview() {
    return request.get('/v1/local-library/watch')
  },

  updateWatchSettings({ autoSync, intervalMinutes, autoProcessVideos } = {}) {
    const payload = {}
    if (autoSync !== undefined) payload.auto_sync = autoSync
    if (intervalMinutes !== undefined) payload.interval_minutes = intervalMinutes
    if (autoProcessVideos !== undefined) payload.auto_process_videos = autoProcessVideos
    return request.put('/v1/local-library/watch/settings', payload)
  },

  addWatchFolder({ contentType, path, groupingMode = 'smart', videoKind = '' }) {
    return request.post('/v1/local-library/watch/folders', {
      content_type: contentType,
      path,
      grouping_mode: groupingMode,
      video_kind: videoKind
    })
  },

  updateWatchFolder(folderId, { enabled, groupingMode, videoKind } = {}) {
    const payload = {}
    if (enabled !== undefined) payload.enabled = enabled
    if (groupingMode !== undefined) payload.grouping_mode = groupingMode
    if (videoKind !== undefined) payload.video_kind = videoKind
    return request.put(`/v1/local-library/watch/folders/${folderId}`, payload)
  },

  /** 把还没封面 / 还能补全信息的本地视频排进后台处理队列 */
  processExistingVideos() {
    return request.post('/v1/local-library/videos/process-existing')
  },

  removeWatchFolder(folderId) {
    return request.delete(`/v1/local-library/watch/folders/${folderId}`)
  },

  // 同步可能要扫很多文件，放宽超时
  syncWatchFolder(folderId) {
    return request.post(`/v1/local-library/watch/folders/${folderId}/sync`, null, { timeout: 30 * 60 * 1000 })
  },

  syncAllWatchFolders() {
    return request.post('/v1/local-library/watch/sync', null, { timeout: 60 * 60 * 1000 })
  },

  listMissing(contentType, { refresh = false } = {}) {
    return request.get('/v1/local-library/missing', {
      params: { content_type: contentType, refresh: refresh ? 1 : undefined },
      timeout: 5 * 60 * 1000
    })
  },

  /** ids 为空数组以外的值：只清理这些；all=true：清理全部失效条目 */
  cleanupMissing(contentType, { ids, all = false } = {}) {
    const payload = { content_type: contentType }
    if (Array.isArray(ids)) payload.ids = ids
    if (all) payload.all = true
    return request.post('/v1/local-library/missing/cleanup', payload, { timeout: 5 * 60 * 1000 })
  }
}

export default localLibraryApi
