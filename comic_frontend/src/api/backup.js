import request from './request'

// 恢复和写到另一块硬盘可能要一会儿
const SLOW = { timeout: 120000 }

export const backupApi = {
  list: () => request.get('/v1/backup/list'),
  create: () => request.post('/v1/backup/create', {}, SLOW),
  restore: (name) => request.post('/v1/backup/restore', { name }, SLOW),
  setExtraDir: (extraDir) => request.put('/v1/backup/settings', { extra_dir: extraDir }, SLOW)
}
