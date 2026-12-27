import request from './request'

/** 清理了失效内容（detail: { contentType, result }） */
export const MISSING_CLEANED_EVENT = 'ultimate:missing-cleaned'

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

  /** 漫画文件夹「调整分组」：扫一遍文件夹，返回目录树和现在生效的标记 */
  openComicLayout(folderId) {
    return request.get(`/v1/local-library/watch/folders/${folderId}/comic-layout`, { timeout: 10 * 60 * 1000 })
  },

  previewComicLayout(folderId, { sessionId, assignments, tagAssignments }) {
    return request.post(`/v1/local-library/watch/folders/${folderId}/comic-layout/preview`, {
      session_id: sessionId,
      assignments,
      tag_assignments: tagAssignments
    }, { timeout: 5 * 60 * 1000 })
  },

  /** 保存标记并按它同步一遍，返回按新分组已经不算作品的旧条目 */
  saveComicLayout(folderId, { sessionId, assignments, tagAssignments }) {
    return request.post(`/v1/local-library/watch/folders/${folderId}/comic-layout`, {
      session_id: sessionId,
      assignments,
      tag_assignments: tagAssignments
    }, { timeout: 30 * 60 * 1000 })
  },

  /** 丢掉手动标记，恢复自动判断 */
  resetComicLayout(folderId) {
    return request.delete(`/v1/local-library/watch/folders/${folderId}/comic-layout`)
  },

  /** 替换文件：现在用的是哪个文件，选文件从哪个文件夹开始 */
  getSource(contentType, id) {
    return request.get('/v1/local-library/source', { params: { content_type: contentType, id } })
  },

  /** 列出电脑上一个文件夹里的子文件夹和视频 / 压缩包；path 为空时列盘符 */
  browse(contentType, path = '') {
    return request.get('/v1/local-library/browse', { params: { content_type: contentType, path }, timeout: 60 * 1000 })
  },

  /** 记录不动，换成新的文件。返回 replaced，或者要先问用户的 duplicates / password_required */
  replaceSource({ contentType, id, path, episodeIndex = 0, password = '', confirm = false }) {
    return request.post('/v1/local-library/source/replace', {
      content_type: contentType,
      id,
      path,
      episode_index: episodeIndex,
      password,
      confirm
    }, { timeout: 10 * 60 * 1000 })
  },

  listMissing(contentType, { refresh = false, silent = false } = {}) {
    return request.get('/v1/local-library/missing', {
      params: { content_type: contentType, refresh: refresh ? 1 : undefined },
      silentToast: silent,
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
