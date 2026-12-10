import { defineStore } from 'pinia'
import { ref, computed } from 'vue'
import { notify } from '@/composables/uiFeedback'
import request from '@/api/request'
import { useTagStore } from './tag'
import { useCacheStore } from './cache'

export const useImportTaskStore = defineStore('importTask', () => {
  const tagStore = useTagStore()
  const cacheStore = useCacheStore()
  // State
  const tasks = ref([])
  const loading = ref(false)
  const pollingInterval = ref(null)
  const lastFetchSuccess = ref(true)
  const consecutiveFailures = ref(0)

  // Getters
  const pendingTasks = computed(() => 
    tasks.value.filter(t => t.status === 'pending')
  )
  
  const processingTasks = computed(() => 
    tasks.value.filter(t => t.status === 'processing')
  )
  
  const completedTasks = computed(() => 
    tasks.value.filter(t => ['completed', 'failed', 'cancelled'].includes(t.status))
  )

  const activeTasks = computed(() =>
    tasks.value.filter(t => ['pending', 'processing'].includes(t.status))
  )
  
  const hasActiveTasks = computed(() => 
    pendingTasks.value.length > 0 || processingTasks.value.length > 0
  )
  
  const activeTaskCount = computed(() => 
    pendingTasks.value.length + processingTasks.value.length
  )

  // Actions
  // 获取任务列表
  const fetchTasks = async () => {
    try {
      const response = await request.get('/v1/comic/import/tasks')
      if (response && response.code === 200) {
        tasks.value = response.data.tasks || []
        lastFetchSuccess.value = true
        consecutiveFailures.value = 0
        return tasks.value
      } else {
        // 后端返回错误，可能是服务重启
        consecutiveFailures.value++
        if (consecutiveFailures.value >= 3) {
          lastFetchSuccess.value = false
          // 如果连续失败3次，停止轮询
          stopPolling()
          notify('后端服务异常，已停止任务轮询', 'error')
        }
      }
    } catch (error) {
      console.error('获取任务失败:', error)
      // 网络错误或后端不可用
      consecutiveFailures.value++
      if (consecutiveFailures.value >= 3) {
        lastFetchSuccess.value = false
        // 如果连续失败3次，停止轮询
        stopPolling()
        notify('后端服务不可用，已停止任务轮询', 'error')
      }
    }
    return []
  }

  // 创建异步导入任务
  const createImportTask = async (params) => {
    try {
      const payload = { ...(params || {}) }
      const isPlatformListImport = payload.import_type === 'by_platform_list'

      if (isPlatformListImport) {
        const platform = String(payload.platform || '').trim().toUpperCase()
        const platformListId = String(payload.platform_list_id || '').trim()
        const platformListName = String(payload.platform_list_name || payload.keyword || '').trim()
        if (!platform || !platformListId) {
          notify('缺少平台清单参数', 'error')
          return null
        }

        const response = await request.post('/v1/list/import', {
          platform,
          platform_list_id: platformListId,
          platform_list_name: platformListName,
          source: 'preview'
        })

        if (response && response.code === 200) {
          notify('任务已创建', 'success')
          await fetchTasks()
          startPolling()
          return response.data
        }

        notify(response?.msg || '创建任务失败', 'error')
        return null
      }

      if (!payload.content_type) {
        payload.content_type = 'comic'
      }

      const response = await request.post('/v1/comic/import/async', payload)
      if (response && response.code === 200) {
        notify('任务已创建', 'success')
        // 立即刷新任务列表
        await fetchTasks()
        // 开始轮询
        startPolling()
        return response.data
      } else {
        notify(response?.msg || '创建任务失败', 'error')
        return null
      }
    } catch (error) {
      console.error('创建导入任务失败:', error)
      notify('创建任务失败', 'error')
      return null
    }
  }

  const createContentTask = async ({ taskType, itemIds = [] } = {}) => {
    const normalizedIds = Array.isArray(itemIds)
      ? itemIds.map((item) => String(item || '').trim()).filter(Boolean)
      : []

    if (!taskType || normalizedIds.length === 0) {
      notify('缺少任务参数', 'error')
      return null
    }

    const endpointMap = {
      comic_local_metadata_refresh: {
        url: '/v1/comic/local-metadata/refresh/batch',
        payloadKey: 'comic_ids',
      },
      video_local_metadata_refresh: {
        url: '/v1/video/local-metadata/refresh/batch',
        payloadKey: 'video_ids',
      },
      video_local_thumbnail_generate: {
        url: '/v1/video/local-thumbnails/generate/batch',
        payloadKey: 'video_ids',
      },
    }

    const endpoint = endpointMap[String(taskType || '').trim()]
    if (!endpoint) {
      notify('不支持的任务类型', 'error')
      return null
    }

    try {
      const response = await request.post(endpoint.url, {
        [endpoint.payloadKey]: normalizedIds
      })
      if (response && response.code === 200) {
        notify('任务已创建', 'success')
        await fetchTasks()
        startPolling()
        return response.data
      }
      notify(response?.msg || '创建任务失败', 'error')
      return null
    } catch (error) {
      console.error('创建批量任务失败:', error)
      notify('创建任务失败', 'error')
      return null
    }
  }

  // 取消任务
  const cancelTask = async (taskId) => {
    try {
      const response = await request.post(`/v1/comic/import/task/${taskId}/cancel`)
      if (response && response.code === 200) {
        notify('已提交取消请求', 'success')
        await fetchTasks()
        return true
      } else {
        notify(response?.msg || '取消失败', 'error')
        return false
      }
    } catch (error) {
      console.error('取消任务失败:', error)
      notify('取消失败', 'error')
      return false
    }
  }

  // 清理已完成任务
  const clearCompletedTasks = async (keepCount = 20) => {
    try {
      const response = await request.post('/v1/comic/import/tasks/clear', { keep_count: keepCount })
      if (response && response.code === 200) {
        notify(`已清理 ${response.data.deleted_count} 个任务`, 'success')
        await fetchTasks()
        return true
      }
    } catch (error) {
      console.error('清理任务失败:', error)
      notify('清理失败', 'error')
    }
    return false
  }

  // 开始轮询任务状态
  const startPolling = () => {
    if (pollingInterval.value) return

    pollingInterval.value = setInterval(async () => {
      const prevActiveCount = activeTaskCount.value
      await fetchTasks()
      
      if (!hasActiveTasks.value && prevActiveCount > 0) {
        await refreshDataAfterTasks()
      }
      
      if (!hasActiveTasks.value) {
        stopPolling()
      }
    }, 2000)
  }

  const refreshDataAfterTasks = async () => {
    try {
      cacheStore.clearCache('tags')
      cacheStore.clearCache('video-tags')
      cacheStore.clearCache('list')
      await tagStore.fetchTags('comic', true)
      await tagStore.fetchTags('video', true)
      console.log('[TaskCenter] 标签列表已刷新')
    } catch (error) {
      console.error('[TaskCenter] 刷新标签列表失败:', error)
    }
  }

  // 停止轮询
  const stopPolling = () => {
    if (pollingInterval.value) {
      clearInterval(pollingInterval.value)
      pollingInterval.value = null
    }
  }

  // 获取状态文本
  const getStatusText = (status) => {
    const statusMap = {
      'pending': '等待中',
      'processing': '处理中',
      'completed': '已完成',
      'failed': '失败',
      'cancelled': '已取消'
    }
    return statusMap[status] || status
  }

  // 获取状态颜色
  const getStatusColor = (status) => {
    const colorMap = {
      'pending': '#ff976a',
      'processing': 'var(--brand-600)',
      'completed': 'var(--success-500)',
      'failed': 'var(--danger-500)',
      'cancelled': '#969799'
    }
    return colorMap[status] || '#969799'
  }

  return {
    tasks,
    loading,
    completedTasks,
    activeTasks,
    hasActiveTasks,
    activeTaskCount,
    fetchTasks,
    createImportTask,
    createContentTask,
    cancelTask,
    clearCompletedTasks,
    startPolling,
    stopPolling,
    getStatusText,
    getStatusColor
  }
})
