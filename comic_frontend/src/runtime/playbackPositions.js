import request from '@/api/request'

/**
 * 视频看到第几秒：电脑上存一份，各设备共用；本机 localStorage 里也留一份，读取不用等。
 *
 * 播放时约 10 秒传一次，暂停、关闭时马上传；打开视频、回到前台、进首页时先用 syncPositions 取最新的。
 * 没传上去的（断网）标 dirty，下次同步时按时间决定用哪边的。
 */

const PREFIX = 'ultimate.player.progress:'
const META_PREFIX = 'ultimate.player.progressMeta:'
const PUSH_INTERVAL_MS = 10 * 1000

const lastPushed = {}

/** 看到第几秒，没有为 0 */
export function readPosition(key) {
  if (!key) return 0
  try {
    const value = Number(localStorage.getItem(PREFIX + key))
    return Number.isFinite(value) ? value : 0
  } catch (_) {
    return 0
  }
}

function readMeta(key) {
  try {
    return JSON.parse(localStorage.getItem(META_PREFIX + key) || 'null')
  } catch (_) {
    return null
  }
}

function write(key, seconds, meta) {
  try {
    if (seconds > 0) localStorage.setItem(PREFIX + key, String(seconds))
    else localStorage.removeItem(PREFIX + key)
    localStorage.setItem(META_PREFIX + key, JSON.stringify(meta))
  } catch (_) {
    // 存不下就只靠电脑上那份
  }
}

/** 记下位置；0 表示看完或还没开始。和上次一样就不动，免得一直停着的旧页面盖掉别的设备的新进度。 */
export function savePosition(key, seconds, force = false) {
  if (!key) return
  const value = Math.max(0, Math.floor(Number(seconds) || 0))
  const meta = readMeta(key)
  if (value !== readPosition(key)) write(key, value, { changed: Date.now(), dirty: true })
  else if (!meta?.dirty) return
  if (force || Date.now() - (lastPushed[key] || 0) >= PUSH_INTERVAL_MS) {
    // 停下来的那次存好以后通知一声，文件夹上的「上次看到第几集」跟着变
    void push(key).then(() => { if (force) window.dispatchEvent(new CustomEvent('ulw-position-saved')) })
  }
}

async function push(key, legacy = false) {
  lastPushed[key] = Date.now()
  const changed = readMeta(key)?.changed
  try {
    const response = await request.put('/v1/video/position', { key, seconds: readPosition(key), legacy: legacy || undefined }, { silentToast: true })
    // 传的时候又往后放了：还没传的那段等下一次
    if (readMeta(key)?.changed === changed) write(key, Number(response?.data?.seconds) || 0, {})
  } catch (_) {
    // 留着 dirty，下次再传
  }
}

/** 从电脑取这些视频的最新位置，写到本机。连不上时保持本机的。 */
export async function syncPositions(keys) {
  const wanted = [...new Set(keys.filter(Boolean))]
  if (!wanted.length) return
  const before = Object.fromEntries(wanted.map((key) => [key, readMeta(key)?.changed]))
  let items
  try {
    const response = await request.get('/v1/video/positions', { params: { keys: wanted }, silentToast: true, timeout: 3000 })
    items = response?.data?.items || {}
  } catch (_) {
    return
  }
  const uploads = []
  for (const key of wanted) {
    const meta = readMeta(key)
    // 取的时候本机又变了（正在放）：以本机为准
    if (meta?.changed !== before[key]) continue
    const local = readPosition(key)
    const remote = items[key]
    if (!remote) {
      if (local > 0) uploads.push(push(key, !meta))
    } else if (meta?.dirty && meta.changed > remote.updated_at) {
      uploads.push(push(key))
    } else if (!meta && remote.legacy && local > remote.seconds) {
      uploads.push(push(key, true))
    } else {
      write(key, Number(remote.seconds) || 0, {})
    }
  }
  await Promise.all(uploads)
}