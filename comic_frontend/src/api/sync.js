import request from './request'

const syncRequestOptions = {
  timeout: 0
}


export const syncApi = {
  createSession(payload = {}) {
    return request.post('/v1/sync/session', payload, syncRequestOptions)
  },

  createPairingInvite(payload = {}) {
    return request.post('/v1/sync/pairing/invite', payload, syncRequestOptions)
  },

  connectPairing(payload = {}) {
    return request.post('/v1/sync/pairing/connect', payload, syncRequestOptions)
  },

  listPeers() {
    return request.get('/v1/sync/peers', syncRequestOptions)
  },

  removePeer(peerId) {
    return request.delete(`/v1/sync/peers/${encodeURIComponent(peerId)}`, syncRequestOptions)
  },

  previewDirectional(peerId, direction) {
    return request.post('/v1/sync/directional/preview', {
      peer_id: peerId,
      direction
    }, syncRequestOptions)
  },

  previewListScopeWithDirection(peerId, listId, direction) {
    return request.post('/v1/sync/list-scope/preview', {
      peer_id: peerId,
      list_id: listId,
      direction,
    }, syncRequestOptions)
  },

  startDirectionalTask(peerId, direction) {
    return request.post('/v1/sync/directional/task/start', {
      peer_id: peerId,
      direction
    }, syncRequestOptions)
  },

  getDirectionalTask(taskId) {
    return request.get(`/v1/sync/directional/task/${encodeURIComponent(taskId)}`, syncRequestOptions)
  },

  startListScopeTask(peerId, listId, direction = 'push') {
    return request.post('/v1/sync/list-scope/task/start', {
      peer_id: peerId,
      list_id: listId,
      direction,
    }, syncRequestOptions)
  },

  getListScopeTask(taskId) {
    return request.get(`/v1/sync/list-scope/task/${encodeURIComponent(taskId)}`, syncRequestOptions)
  },

  getListScopeOptions(peerId = '') {
    return request.get('/v1/sync/list-scope/options', {
      ...syncRequestOptions,
      params: peerId ? { peer_id: peerId } : undefined,
    })
  }
}


export default syncApi
