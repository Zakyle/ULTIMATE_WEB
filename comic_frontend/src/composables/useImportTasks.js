// 任务中心（导入 / 补全 / 下载等后台任务）的数据和操作。
// 由 views/ImportTasks.vue 的页面逻辑原样搬来，手机版和桌面版共用。
// notify(message, kind)、confirm({ title, message, confirmButtonText, danger }) → Promise<boolean> 由页面传入。
import { computed, onMounted, onUnmounted, ref } from 'vue'
import { useAuthStore, useDownloadTaskStore, useImportTaskStore } from '@/stores'

export function useImportTasks({ notify, confirm }) {
  // 原代码直接用 Vant 的提示和确认框，这里换成页面传入的实现，调用方式不变
  const showConfirmDialog = (options) => confirm(options).then((ok) => { if (!ok) throw 'cancel' })
  const toastText = (message) => (message && typeof message === 'object' ? message.message : message)
  const showSuccessToast = (message) => notify(toastText(message), 'success')
  const showFailToast = (message) => notify(toastText(message), 'error')
  const showToast = (message) => notify(toastText(message), 'info')
  void showConfirmDialog; void showSuccessToast; void showFailToast; void showToast

  const taskStore = useImportTaskStore()
  const authStore = useAuthStore()
  const downloadStore = useDownloadTaskStore()

  // 下载引擎属于正常空间资产：隐私空间下不展示下载任务
  const isNormalSpace = computed(() => !authStore.enabled || authStore.mode === 'normal')

  const activeTasks = computed(() => taskStore.activeTasks)
  const activeTaskCount = computed(() => taskStore.activeTaskCount)
  const completedTasks = computed(() => taskStore.completedTasks)

  // 导入任务与下载任务合在同一条列表里，只是卡片不同
  const activeTotal = computed(() => activeTaskCount.value + downloadStore.activeTasks.length)
  const historyTotal = computed(() => completedTasks.value.length + downloadStore.historyTasks.length)

  // 按钮上的转圈只在用户主动点「刷新」时出现，后台轮询不触发
  const manualRefreshing = ref(false)

  async function handleManualRefresh() {
    if (manualRefreshing.value) return
    manualRefreshing.value = true
    try {
      await downloadStore.refreshAll()
    } finally {
      manualRefreshing.value = false
    }
  }

  const batchTaskTypes = new Set([
    'comic_local_metadata_refresh',
    'video_local_metadata_refresh',
    'video_local_thumbnail_generate'
  ])

  function isBatchTask(task) {
    return batchTaskTypes.has(String(task?.import_type || '').trim())
  }

  function getStatusText(status) {
    return taskStore.getStatusText(status)
  }

  function getStatusColor(status) {
    return taskStore.getStatusColor(status)
  }

  function getTaskTypeText(task) {
    const importType = String(task?.import_type || '').trim()
    const contentType = String(task?.content_type || '').trim()
    const typeMap = {
      by_id: '单项导入',
      by_search: '搜索导入',
      by_list: '批量导入',
      by_platform_list: '平台清单导入',
      migrate_to_local: contentType === 'video' ? '迁移到本地视频库' : '迁移到本地漫画库',
      comic_local_metadata_refresh: '本地漫画补全',
      video_local_metadata_refresh: '本地视频补全',
      video_local_thumbnail_generate: '视频预览图',
    }
    return typeMap[importType] || '后台任务'
  }

  function getTaskMetaText(task) {
    if (isBatchTask(task)) {
      const count = Number(task?.total_pages || 0)
      const unit = String(task?.content_type || '').trim() === 'video' ? '个视频' : '部漫画'
      return `处理范围 ${count} ${unit}`
    }

    const platform = String(task?.platform || '').trim() || '-'
    const targetMap = {
      home: '本地库',
      recommendation: '预览库',
      local: '本地',
    }
    return `${platform} · ${targetMap[String(task?.target || '').trim()] || '后台任务'}`
  }

  function getProgressCountText(task) {
    const total = Number(task?.total_pages || 0)
    const done = Number(task?.downloaded_pages || 0)
    if (total <= 0) {
      return '等待统计总量'
    }
    const unit = isBatchTask(task) ? '项' : '项'
    return `已完成 ${done} / ${total} ${unit}`
  }

  function getTaskResultText(task) {
    const result = task?.result || {}
    if (isBatchTask(task)) {
      const processed = Number(result.processed_count || task?.downloaded_pages || 0)
      const success = Number(result.success_count || 0)
      const failed = Number(result.failed_count || 0)
      const skipped = Number(result.skipped_count || 0)
      if (task?.status === 'cancelled') {
        return `已取消，已完成 ${processed} 项`
      }
      if (task?.status === 'failed') {
        return task?.error_msg || '任务执行失败'
      }
      return `已完成 ${processed} 项，成功 ${success}，失败 ${failed}，跳过 ${skipped}`
    }

    const importedCount = Number(result.imported_count || 0)
    const skippedCount = Number(result.skipped_count || 0)
    const failedCount = Number(result.failed_count || 0)
    if (importedCount > 0 || skippedCount > 0 || failedCount > 0) {
      return `成功 ${importedCount}，跳过 ${skippedCount}，失败 ${failedCount}`
    }
    if (task?.status === 'cancelled') {
      return '任务已取消'
    }
    if (task?.status === 'failed') {
      return task?.error_msg || '任务执行失败'
    }
    return task?.message || '任务已完成'
  }

  function formatTime(timeStr) {
    if (!timeStr) return '-'
    const date = new Date(timeStr)
    return date.toLocaleString('zh-CN', {
      month: 'short',
      day: 'numeric',
      hour: '2-digit',
      minute: '2-digit'
    })
  }

  async function handleCancel(taskId) {
    showConfirmDialog({
      title: '取消任务',
      message: '确定取消这个后台任务吗？',
    }).then(async () => {
      await taskStore.cancelTask(taskId)
    }).catch(() => {})
  }

  async function handleClear() {
    showConfirmDialog({
      title: '清理任务',
      message: '确定清理已完成的任务吗？将保留最近 10 个任务。',
    }).then(async () => {
      await taskStore.clearCompletedTasks(10)
    }).catch(() => {})
  }

  onMounted(async () => {
    await taskStore.fetchTasks()
    if (taskStore.hasActiveTasks) {
      taskStore.startPolling()
    }
    if (isNormalSpace.value) {
      await downloadStore.init()
    }
  })

  onUnmounted(() => {
    taskStore.stopPolling()
    downloadStore.stopPolling()
  })

  return {
    taskStore, authStore, downloadStore, isNormalSpace, activeTasks, activeTaskCount,
    completedTasks, activeTotal, historyTotal, manualRefreshing, handleManualRefresh, batchTaskTypes,
    isBatchTask, getStatusText, getStatusColor, getTaskTypeText, getTaskMetaText, getProgressCountText,
    getTaskResultText, formatTime, handleCancel, handleClear
  }
}
