// 订阅列表（作者 / 演员）的数据和操作，手机版和桌面版共用。
// 提示和确认由页面传进来：手机版用 Vant，桌面版用 desktop/ui。
//   notify(message, kind)            kind: 'info' | 'success' | 'error' | 'warning'
//   confirm(title, message) → Promise<boolean>
import { computed, onActivated, onDeactivated, onMounted, reactive, ref, watch } from 'vue'
import { useRouter } from 'vue-router'
import { useActorStore, useAuthorStore, useModeStore } from '@/stores'
import { buildCoverUrl } from '@/api/image'
import { onPageReturn } from '@/composables/useKeptPage'
import { useAuthorSearchName } from '@/composables/useAuthorSearchName'
import { formatWorkMeta } from '@/utils'

export function extractActorIdFromManualSource(value) {
  const raw = String(value || '').trim()
  if (!raw) return ''

  const actorPathMatch = raw.match(/\/(?:actors?|stars?|persons?)\/([^/?#]+)/i)
  if (actorPathMatch?.[1]) {
    return decodeURIComponent(actorPathMatch[1]).trim()
  }

  try {
    const url = new URL(raw.includes('://') ? raw : `https://${raw}`)
    const segments = url.pathname.split('/').filter(Boolean)
    const markerIndex = segments.findIndex(segment =>
      ['actor', 'actors', 'star', 'stars', 'person', 'persons'].includes(segment.toLowerCase())
    )
    if (markerIndex >= 0 && segments[markerIndex + 1]) {
      return decodeURIComponent(segments[markerIndex + 1]).trim()
    }
  } catch (_e) {
    // Plain actor IDs are valid manual input.
  }

  return raw
}

export function useSubscriptionList({ notify, confirm, onModeChange } = {}) {
  const router = useRouter()
  const modeStore = useModeStore()
  const actorStore = useActorStore()
  const authorStore = useAuthorStore()

  const loading = ref(false)
  const items = ref([])
  const searchKeyword = ref('')
  const newSubscriptionName = ref('')
  const newSearchName = ref('')
  const showManualActorSource = ref(false)
  const manualActorPlatform = ref('')
  const manualActorSource = ref('')
  const checkingUpdates = ref(false)
  const unsubscribingIds = reactive(new Set())

  const isVideoMode = computed(() => modeStore.isVideoMode)
  const currentStore = computed(() => (isVideoMode.value ? actorStore : authorStore))
  const addDialogTitle = computed(() => (isVideoMode.value ? '添加演员订阅' : '添加作者订阅'))

  const filteredItems = computed(() => {
    const safeItems = items.value || []
    const keyword = String(searchKeyword.value || '').trim().toLowerCase()
    if (!keyword) return safeItems
    return safeItems.filter(item => item.name?.toLowerCase().includes(keyword))
  })

  function getCoverCandidate(item) {
    const latestWork = item?.latest_work && typeof item.latest_work === 'object' ? item.latest_work : {}
    return String(
      item?.latest_work_cover_url ||
      latestWork.cover_path_local ||
      latestWork.cover_path ||
      latestWork.cover_url ||
      item?.avatar_url ||
      ''
    ).trim()
  }

  function getCoverUrl(item) {
    const cover = getCoverCandidate(item)
    return cover ? buildCoverUrl(cover) : ''
  }

  function getLatestTitle(item) {
    const latestWork = item?.latest_work && typeof item.latest_work === 'object' ? item.latest_work : {}
    return String(item?.last_work_title || latestWork.title || '').trim() || '暂无更新'
  }

  /** 最新作品的语言和上传日期（漫画） */
  function getLatestMeta(item) {
    return isVideoMode.value ? '' : formatWorkMeta(item?.latest_work)
  }

  /** 搜过但一部都没有：多半是名字和来源网站的写法对不上 */
  function needsSearchName(item) {
    return !isVideoMode.value && item?.search_state === 'empty'
  }

  function getStatusText(item) {
    return !isVideoMode.value && item?.search_state === 'failed'
      ? '上次没查成，请检查漫画插件和网络'
      : getLatestTitle(item)
  }

  function getInitials(name) {
    const text = String(name || '').trim()
    if (!text) return isVideoMode.value ? '演' : '作'
    return Array.from(text).slice(0, 2).join('')
  }

  function getPlaceholderStyle(item) {
    const seed = Array.from(String(item?.name || '')).reduce((sum, char) => sum + char.charCodeAt(0), 0)
    const hue = seed % 360
    return {
      background: `linear-gradient(135deg, hsl(${hue} 72% 38%), hsl(${(hue + 48) % 360} 78% 58%))`
    }
  }

  function formatCheckTime(value) {
    const text = String(value || '').trim()
    if (!text) return '尚未检查'
    const normalized = text.replace('T', ' ')
    return `检查 ${normalized.slice(0, 16)}`
  }

  async function loadData({ silent = false } = {}) {
    if (!silent) {
      loading.value = true
      items.value = []
    }

    try {
      await currentStore.value.fetchList()
      items.value = currentStore.value.actors || []
    } catch (e) {
      notify('加载失败', 'error')
    } finally {
      loading.value = false
    }
  }

  async function checkAllUpdates() {
    if (checkingUpdates.value) return
    checkingUpdates.value = true
    try {
      const res = await currentStore.value.checkUpdates()
      if (res) {
        await loadData({ silent: true })
        const total = res?.total_new_works || 0
        notify(total > 0 ? `共 ${total} 个新作品` : '暂无新作品', total > 0 ? 'success' : 'info')
      } else {
        notify('检查更新失败', 'error')
      }
    } catch (e) {
      notify('检查更新失败', 'error')
    } finally {
      checkingUpdates.value = false
    }
  }

  const searchName = useAuthorSearchName({
    notify,
    onSaved: async (subscription) => {
      items.value = authorStore.actors || []
      notify('已保存，正在重新搜索…', 'info')
      const res = await authorStore.checkUpdates(subscription.id)
      if (isVideoMode.value) return
      items.value = authorStore.actors || []
      const state = items.value.find(entry => entry.id === subscription.id)?.search_state
      if (res && state === 'ok') notify('找到作品了', 'success')
      else if (res && state === 'empty') notify('还是没有搜到作品，换个写法试试', 'warning')
      else notify('没查成，请检查漫画插件和网络', 'error')
    }
  })

  function resetAddForm() {
    newSubscriptionName.value = ''
    newSearchName.value = ''
    showManualActorSource.value = false
    manualActorPlatform.value = ''
    manualActorSource.value = ''
  }

  function buildManualActorSubscribeOptions(actorName) {
    if (!isVideoMode.value) {
      return { searchName: String(newSearchName.value || '').trim() }
    }

    const sourceValue = String(manualActorSource.value || '').trim()
    const platform = String(manualActorPlatform.value || '').trim().toLowerCase()
    if (!sourceValue) {
      return {}
    }
    if (!platform) {
      return { error: '请填写平台名称' }
    }

    const actorId = extractActorIdFromManualSource(sourceValue)
    if (!actorId) {
      return { error: '请填写有效的演员链接或ID' }
    }

    return {
      actorRefs: [
        {
          platform,
          actor_id: actorId,
          actor_name: actorName,
          actor_url: sourceValue.includes('/') ? sourceValue : ''
        }
      ]
    }
  }

  async function clearNewCount(item) {
    const subscriptionId = String(item?.id || '').trim()
    if (!subscriptionId || Number(item?.new_work_count || 0) <= 0) return
    try {
      await currentStore.value.clearNewCount(subscriptionId)
      items.value = (items.value || []).map(entry => (
        String(entry?.id || '') === subscriptionId ? { ...entry, new_work_count: 0 } : entry
      ))
    } catch (_) {
      // 清不掉角标不影响进入详情
    }
  }

  async function goToDetail(item) {
    await clearNewCount(item)
    router.push(`/creator/${encodeURIComponent(item.name)}`)
  }

  function latestPresenceList(item) {
    const work = item?.latest_work
    const list = Array.isArray(work?.library_presences) ? work.library_presences : []
    if (list.length) return list.filter((presence) => presence && presence.id)
    return work?.library_presence?.id ? [work.library_presence] : []
  }

  function latestPresenceLabel(presence) {
    return presence?.source === 'preview' ? '预览库' : '本地库'
  }

  function openLatestPresence(presence) {
    const id = String(presence?.id || '').trim()
    if (!id) return
    const isPreview = presence.source === 'preview'
    const name = isVideoMode.value
      ? (isPreview ? 'VideoRecommendationDetail' : 'VideoDetail')
      : (isPreview ? 'RecommendationDetail' : 'ComicDetail')
    router.push({ name, params: { id } })
  }

  /** 提交添加表单；成功返回 true（页面据此关闭对话框） */
  async function addSubscription() {
    const subscriptionName = String(newSubscriptionName.value || '').trim()
    if (!subscriptionName) {
      notify(isVideoMode.value ? '请输入演员名称' : '请输入作者名称', 'warning')
      return false
    }

    try {
      const options = buildManualActorSubscribeOptions(subscriptionName)
      if (options.error) {
        notify(options.error, 'warning')
        return false
      }

      const res = await currentStore.value.subscribe(subscriptionName, options)
      if (!res.success) {
        notify(res.message || '订阅失败', 'error')
        return false
      }
      notify('已订阅', 'success')
      await loadData({ silent: true })
      resetAddForm()
      return true
    } catch (e) {
      notify('操作失败', 'error')
      return false
    }
  }

  async function unsubscribe(item) {
    const subId = String(item?.id || '').trim()
    if (!subId || unsubscribingIds.has(subId)) return

    if (!(await confirm('取消订阅', `确定取消订阅 ${item.name} 吗？`))) return

    unsubscribingIds.add(subId)
    try {
      const success = await currentStore.value.unsubscribe(subId)
      if (!success) {
        notify('操作失败', 'error')
        return
      }
      notify('已取消订阅', 'success')
      await loadData({ silent: true })
    } catch (_e) {
      notify('操作失败', 'error')
    } finally {
      unsubscribingIds.delete(subId)
    }
  }

  // 有上次的列表就先显示，后台再刷新；页面在后台时不用管，回来时会刷新
  let pageActive = true
  onActivated(() => { pageActive = true })
  onDeactivated(() => { pageActive = false })
  watch(() => modeStore.currentMode, () => {
    onModeChange?.()
    items.value = currentStore.value.actors || []
    if (pageActive) loadData({ silent: items.value.length > 0 })
  })

  onPageReturn(() => loadData({ silent: true }))
  onMounted(() => loadData())

  return {
    isVideoMode,
    loading,
    items,
    filteredItems,
    searchKeyword,
    checkingUpdates,
    unsubscribingIds,
    addDialogTitle,
    newSubscriptionName,
    newSearchName,
    showManualActorSource,
    manualActorPlatform,
    manualActorSource,
    getCoverUrl,
    getLatestTitle,
    getLatestMeta,
    getStatusText,
    needsSearchName,
    ...searchName,
    getInitials,
    getPlaceholderStyle,
    formatCheckTime,
    loadData,
    checkAllUpdates,
    resetAddForm,
    goToDetail,
    latestPresenceList,
    latestPresenceLabel,
    openLatestPresence,
    addSubscription,
    unsubscribe
  }
}
