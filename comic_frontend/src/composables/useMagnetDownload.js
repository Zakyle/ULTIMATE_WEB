import { computed, ref } from 'vue'
import { showFailToast, showSuccessToast, showToast } from '@/composables/vantFeedback'
import { downloadApi } from '@/api/download'
import { copyTextToClipboard } from '@/runtime/browser'
import { desktopReady, openDesktopMagnet } from '@/runtime/desktopShell'

// 桌面端额外提供的「下载引擎」：把磁力交给 Windows 里关联了 magnet: 的程序（qBittorrent、迅雷等）
export const DESKTOP_MAGNET_ENGINE = Object.freeze({
  name: '本机下载工具（qBittorrent 等）',
  plugin_id: '__desktop_magnet__',
  features: { target_dir: false }
})

export function withDesktopMagnetEngine(engines) {
  return desktopReady.value ? [...engines, DESKTOP_MAGNET_ENGINE] : engines
}

/** 交给本机下载工具；返回是否成功。 */
export async function handOffMagnetToDesktop(text) {
  const result = await openDesktopMagnet(text)
  if (result?.ok) {
    showToast('已交给本机下载工具，请在它里面确认后开始下载')
    return true
  }
  showFailToast(result?.message || '打开失败')
  return false
}

/**
 * 首页卡片上的「复制磁力 / 添加到下载」。
 *
 * 一部片子通常有十几条磁力，卡片上只放一条：优先 LTX，其次高清，再按体积从大到小。
 * 详情页只列名字含 LTX 或标签带高清的，按同样的顺序，最多 10 条。
 * 投递逻辑与详情页一致：只有一个可用下载引擎时直接投递，多个时由调用方弹出选择。
 */

const SIZE_UNITS = { B: 1, K: 1024, M: 1024 ** 2, G: 1024 ** 3, T: 1024 ** 4 }

function isTruthy(value) {
  if (typeof value === 'string') {
    return ['true', '1', 'yes'].includes(value.trim().toLowerCase())
  }
  return Boolean(value)
}

export function getMagnetLink(magnet) {
  if (typeof magnet === 'string') return magnet
  if (!magnet || typeof magnet !== 'object') return ''
  return String(magnet.magnet || magnet.url || magnet.link || '').trim()
}

export function parseSizeBytes(text) {
  const match = String(text || '').trim().match(/^([\d.]+)\s*([BKMGT])/i)
  if (!match) return 0
  const value = Number(match[1])
  return Number.isFinite(value) ? value * (SIZE_UNITS[match[2].toUpperCase()] || 1) : 0
}

export function magnetTags(magnet) {
  const tags = magnet?.tags
  const list = Array.isArray(tags) ? tags : String(tags || '').split(/[,，、\s]+/)
  return list.map(tag => String(tag || '').trim()).filter(Boolean)
}

/** 磁力名称；没有单独的名称时取链接里的 dn 参数 */
export function magnetName(magnet) {
  const name = String(magnet?.name || '').trim()
  if (name) return name
  const raw = getMagnetLink(magnet).match(/[?&]dn=([^&]*)/i)?.[1] || ''
  try {
    return decodeURIComponent(raw.replace(/\+/g, ' '))
  } catch {
    return raw
  }
}

export function isLtxMagnet(magnet) {
  return /ltx/i.test(magnetName(magnet))
}

export function isHdMagnet(magnet) {
  return isTruthy(magnet?.is_hd) || magnetTags(magnet).some(tag => /高清|^HD$/i.test(tag))
}

/** 排序：LTX > 高清 > 体积大；与后端 card_magnet.py 一致 */
function sortMagnets(magnets) {
  return (Array.isArray(magnets) ? magnets : [])
    .filter(item => getMagnetLink(item))
    .map((item, index) => ({
      item,
      index,
      key: [Number(isLtxMagnet(item)), Number(isHdMagnet(item)), parseSizeBytes(item?.size_text || item?.size)]
    }))
    .sort((a, b) => {
      for (let i = 0; i < a.key.length; i += 1) {
        if (b.key[i] !== a.key[i]) return b.key[i] - a.key[i]
      }
      return a.index - b.index
    })
    .map(entry => entry.item)
}

export function pickBestMagnet(magnets) {
  return sortMagnets(magnets)[0] || null
}

export const DETAIL_MAGNET_LIMIT = 10

/** 详情页展示的磁力 */
export function selectDetailMagnets(magnets) {
  return sortMagnets(magnets)
    .filter(item => isLtxMagnet(item) || isHdMagnet(item))
    .slice(0, DETAIL_MAGNET_LIMIT)
}

/** "5.41GB" -> "5.41G"，卡片按钮上更紧凑 */
export function formatMagnetSize(magnet) {
  const text = String(magnet?.size_text || magnet?.size || '').trim()
  return text.replace(/\s*([KMGT])i?B$/i, (_, unit) => unit.toUpperCase())
}

export function useMagnetDownload() {
  const engines = ref([])
  const enginesLoaded = ref(false)
  const sendingKey = ref('')
  const showEnginePicker = ref(false)
  const pending = ref(null)

  const availableEngines = computed(() =>
    withDesktopMagnetEngine(engines.value.filter(engine => engine.status?.configured !== false))
  )
  const enginePickerActions = computed(() =>
    availableEngines.value.map(engine => ({ name: engine.name, plugin_id: engine.plugin_id }))
  )

  async function ensureEngines() {
    if (enginesLoaded.value) return availableEngines.value
    try {
      const res = await downloadApi.listEngines()
      engines.value = res?.data?.engines || []
      enginesLoaded.value = true
    } catch (error) {
      console.error('获取下载引擎失败:', error)
    }
    return availableEngines.value
  }

  async function copyMagnet(magnet) {
    const text = getMagnetLink(magnet)
    if (!text) {
      showFailToast('没有可用的磁力链接')
      return
    }
    try {
      await copyTextToClipboard(text)
      showSuccessToast('已复制磁力链接')
    } catch (error) {
      console.error('复制磁力链接失败:', error)
      showFailToast('复制失败，请到详情页手动复制')
    }
  }

  async function dispatch(text, engine, { code = '', key = '' } = {}) {
    if (engine?.plugin_id === DESKTOP_MAGNET_ENGINE.plugin_id) {
      await handOffMagnetToDesktop(text)
      return
    }
    sendingKey.value = key || text
    try {
      // 与详情页一致：引擎支持指定目录时下载到 下载根目录\<番号>
      const supportsTargetDir = engine?.features?.target_dir !== false
      const res = await downloadApi.addMagnet({
        magnet: text,
        engine: engine.plugin_id,
        dir_subfolder: supportsTargetDir ? (code || undefined) : undefined
      })
      const payload = res?.data || {}
      if (payload.added) {
        if (payload.handoff) {
          showToast(`已交给 ${engine.name}，请在它里面确认后开始下载`)
        } else {
          showSuccessToast(`已添加到 ${engine.name}`)
        }
        if (payload.warning) showToast(String(payload.warning))
      } else {
        showFailToast(res?.msg || '添加失败')
      }
    } catch (error) {
      console.error('投递磁力链接失败:', error)
      showFailToast(error?.response?.data?.msg || error?.message || '添加失败，请检查下载引擎配置')
    } finally {
      sendingKey.value = ''
    }
  }

  async function sendToDownloader(magnet, { code = '', key = '' } = {}) {
    const text = getMagnetLink(magnet)
    if (!text) {
      showFailToast('没有可用的磁力链接')
      return
    }
    const available = await ensureEngines()
    if (!available.length) {
      showFailToast('未配置可用的下载引擎，请到「第三方平台配置」启用')
      return
    }
    if (available.length === 1) {
      await dispatch(text, available[0], { code, key })
      return
    }
    pending.value = { text, code, key }
    showEnginePicker.value = true
  }

  async function onEngineSelect(action) {
    const engine = availableEngines.value.find(item => item.plugin_id === action?.plugin_id)
    const task = pending.value
    pending.value = null
    showEnginePicker.value = false
    if (engine && task) {
      await dispatch(task.text, engine, task)
    }
  }

  return {
    sendingKey,
    showEnginePicker,
    enginePickerActions,
    copyMagnet,
    sendToDownloader,
    onEngineSelect
  }
}
