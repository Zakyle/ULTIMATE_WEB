// 备份与恢复页的数据和操作，手机版和桌面版共用。
// notify(message, kind)、confirm({ title, message, confirmButtonText }) → Promise<boolean>
import { computed, onMounted, ref } from 'vue'
import { backupApi } from '@/api'

const KIND_LABELS = { auto: '自动', manual: '手动', restore: '恢复前自动存的' }
const WEEKDAYS = ['周日', '周一', '周二', '周三', '周四', '周五', '周六']

const pad = (n) => String(n).padStart(2, '0')
const dayKey = (date) => `${date.getFullYear()}-${date.getMonth()}-${date.getDate()}`

function dayLabel(date) {
  const today = new Date()
  const yesterday = new Date(today.getFullYear(), today.getMonth(), today.getDate() - 1)
  const text = `${date.getMonth() + 1} 月 ${date.getDate()} 日 ${WEEKDAYS[date.getDay()]}`
  if (dayKey(date) === dayKey(today)) return `今天 · ${text}`
  if (dayKey(date) === dayKey(yesterday)) return `昨天 · ${text}`
  return date.getFullYear() === today.getFullYear() ? text : `${date.getFullYear()} 年 ${text}`
}

function describe(item) {
  const counts = item.counts || {}
  const parts = [`${counts.comics || 0} 本漫画`, `${counts.videos || 0} 个视频`]
  if (item.in_extra) parts.push(item.in_local ? '已另存' : '只在另存位置')
  return parts.join(' · ')
}

export function useBackup({ notify, confirm, reload = () => window.location.reload() }) {
  const loading = ref(false)
  const busy = ref('')
  const failed = ref(false)
  const snapshots = ref([])
  const extraDir = ref('')
  const extraError = ref('')
  const extraSameDrive = ref(false)

  const items = computed(() => snapshots.value.map((item) => {
    const date = new Date(item.created_at)
    return {
      ...item,
      date,
      time: `${pad(date.getHours())}:${pad(date.getMinutes())}`,
      kindLabel: KIND_LABELS[item.kind] || '',
      summary: describe(item)
    }
  }))

  const days = computed(() => {
    const groups = []
    for (const item of items.value) {
      const key = dayKey(item.date)
      if (groups.at(-1)?.key !== key) groups.push({ key, label: dayLabel(item.date), items: [] })
      groups.at(-1).items.push(item)
    }
    return groups
  })

  function apply(data) {
    snapshots.value = data?.snapshots || []
    extraDir.value = data?.extra_dir || ''
    extraError.value = data?.extra_error || ''
    extraSameDrive.value = Boolean(data?.extra_same_drive)
  }

  async function load() {
    if (loading.value) return
    loading.value = true
    try {
      apply((await backupApi.list())?.data)
      failed.value = false
    } catch (error) {
      failed.value = true
      notify(error?.message || '获取备份列表失败', 'error')
    } finally {
      loading.value = false
    }
  }

  async function run(name, action) {
    if (busy.value) return null
    busy.value = name
    try {
      return await action()
    } catch (error) {
      notify(error?.message || '操作失败', 'error')
      return null
    } finally {
      busy.value = ''
    }
  }

  async function createNow() {
    const response = await run('create', () => backupApi.create())
    if (!response) return
    apply(response.data)
    notify('已备份', 'success')
  }

  async function saveExtraDir(path) {
    const response = await run('extra', () => backupApi.setExtraDir(path))
    if (!response) return false
    apply(response.data)
    notify(response.msg || '已保存', 'success')
    return true
  }

  async function restore(item) {
    if (busy.value) return
    const ok = await confirm({
      title: `恢复到 ${dayLabel(item.date)} ${item.time}？`,
      message: '库、标签、清单、进度、订阅和设置都会回到那时候，之后的改动会撤销。漫画和视频文件不受影响。\n\n现在的数据会先自动存一份，恢复错了可以再恢复回来。',
      confirmButtonText: '恢复'
    })
    if (!ok) return
    const response = await run(item.name, () => backupApi.restore(item.name))
    if (!response) {
      await load()
      return
    }
    notify('已恢复，正在重新加载', 'success')
    setTimeout(reload, 800)
  }

  onMounted(load)

  return { loading, busy, failed, days, extraDir, extraError, extraSameDrive, load, createNow, saveExtraDir, restore }
}
