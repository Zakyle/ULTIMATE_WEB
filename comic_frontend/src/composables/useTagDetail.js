// 标签详情页（某个标签下的本地库 / 预览库内容、改名）的数据和操作。
// 由 components/base/BaseTagDetail.vue 的页面逻辑原样搬来，手机版和桌面版共用。
// notify(message, kind)、confirm({ title, message, confirmButtonText, danger }) → Promise<boolean> 由页面传入；props 传组件的 props（或同名字段的对象）。
import { ref, computed, onMounted, watch } from 'vue'
import { useRouter } from 'vue-router'
import { onPageReturn, useOwnRoute } from '@/composables/useKeptPage'
import { useClientPagination } from '@/composables/useClientPagination'
import { clearBrowseState, loadBrowseState, saveBrowseState } from '@/utils'

export function useTagDetail({ props, notify, confirm }) {
  // 原代码直接用 Vant 的提示和确认框，这里换成页面传入的实现，调用方式不变
  const showConfirmDialog = (options) => confirm(options).then((ok) => { if (!ok) throw 'cancel' })
  const toastText = (message) => (message && typeof message === 'object' ? message.message : message)
  const showSuccessToast = (message) => notify(toastText(message), 'success')
  const showFailToast = (message) => notify(toastText(message), 'error')
  const showToast = (message) => notify(toastText(message), 'info')
  void showConfirmDialog; void showSuccessToast; void showFailToast; void showToast

  const route = useOwnRoute()
  const router = useRouter()

  const isLoading = ref(true)
  const activeTab = ref(0)
  const tagInfo = ref({})
  const homeItems = ref([])
  const recommendationItems = ref([])

  const showEditPopup = ref(false)
  const editTagName = ref('')

  const isVideo = computed(() => props.contentType === 'video')

  const contentLabel = computed(() => isVideo.value ? '视频' : '漫画')

  const homeCount = computed(() => homeItems.value.length)

  const recommendationCount = computed(() => recommendationItems.value.length)

  const totalCount = computed(() => homeCount.value + recommendationCount.value)

  const allItems = computed(() => {
    const homeWithSource = homeItems.value.map(item => ({ ...item, source: 'home' }))
    const recWithSource = recommendationItems.value.map(item => ({ ...item, source: 'recommendation' }))
    return [...homeWithSource, ...recWithSource]
  })

  const {
    pageSize: homePageSize,
    currentPage: homeCurrentPage,
    totalItems: homeTotalItems,
    pagedItems: pagedHomeItems,
  } = useClientPagination(homeItems, computed(() => `tag_detail_home_${props.contentType}_${route.params.id}`))

  const {
    pageSize: recommendationPageSize,
    currentPage: recommendationCurrentPage,
    totalItems: recommendationTotalItems,
    pagedItems: pagedRecommendationItems,
  } = useClientPagination(recommendationItems, computed(() => `tag_detail_recommendation_${props.contentType}_${route.params.id}`))

  const {
    pageSize: allPageSize,
    currentPage: allCurrentPage,
    totalItems: allTotalItems,
    pagedItems: pagedAllItems,
  } = useClientPagination(allItems, computed(() => `tag_detail_all_${props.contentType}_${route.params.id}`))

  function getBrowseStateKey() {
    return `tag_detail_state_${props.contentType}_${route.params.id}`
  }

  function persistBrowseState() {
    if (activeTab.value <= 0) {
      clearBrowseState(getBrowseStateKey())
      return
    }
    saveBrowseState(getBrowseStateKey(), { activeTab: activeTab.value })
  }

  function restoreBrowseState() {
    const parsed = loadBrowseState(getBrowseStateKey(), null)
    if (!parsed) {
      return
    }
    if (Number(parsed.activeTab) >= 0) {
      activeTab.value = Math.max(0, Math.floor(Number(parsed.activeTab)))
    }
  }

  async function fetchTagDetail() {
    const tagId = route.params.id
    if (!tagId) {
      showFailToast('标签ID不存在')
      router.back()
      return
    }

    isLoading.value = !tagInfo.value?.id
    try {
      const response = isVideo.value
        ? await props.tagApi.getVideos(tagId)
        : await props.tagApi.getComics(tagId)

      if (response.code === 200) {
        tagInfo.value = response.data.tag || {}
        if (isVideo.value) {
          homeItems.value = response.data.home_videos || []
          recommendationItems.value = response.data.recommendation_videos || []
        } else {
          homeItems.value = response.data.home_comics || []
          recommendationItems.value = response.data.recommendation_comics || []
        }
      } else {
        showFailToast(response.msg || '获取标签详情失败')
      }
    } catch (error) {
      console.error('获取标签详情失败:', error)
      showFailToast('获取标签详情失败')
    } finally {
      isLoading.value = false
    }
  }

  function goToHomeItem(item) {
    router.push({ name: props.homeDetailRoute, params: { id: item.id } })
  }

  function goToRecommendationItem(item) {
    router.push({ name: props.recommendationDetailRoute, params: { id: item.id } })
  }

  function goToItem(item) {
    const routeName = item.source === 'home' 
      ? props.homeDetailRoute 
      : props.recommendationDetailRoute
    router.push({ name: routeName, params: { id: item.id } })
  }

  function openEditPopup() {
    editTagName.value = tagInfo.value.name || ''
    showEditPopup.value = true
  }

  async function saveEdit() {
    if (!editTagName.value.trim()) {
      showFailToast('请输入标签名称')
      return
    }

    try {
      const response = isVideo.value
        ? await props.tagStore.editVideoTag(tagInfo.value.id, editTagName.value.trim())
        : await props.tagStore.editTag(tagInfo.value.id, editTagName.value.trim())

      if (response.success) {
        tagInfo.value.name = editTagName.value.trim()
        showEditPopup.value = false
        showSuccessToast('已保存')
      } else {
        showFailToast(response.message || '修改失败')
      }
    } catch (error) {
      console.error('修改标签失败:', error)
      showFailToast('修改失败')
    }
  }

  onPageReturn(fetchTagDetail)

  onMounted(() => {
    restoreBrowseState()
    fetchTagDetail()
  })

  watch(activeTab, () => {
    persistBrowseState()
  })

  return {
    route, router, isLoading, activeTab, tagInfo, homeItems,
    recommendationItems, showEditPopup, editTagName, isVideo, contentLabel, homeCount,
    recommendationCount, totalCount, allItems, getBrowseStateKey, persistBrowseState, restoreBrowseState,
    fetchTagDetail, goToHomeItem, goToRecommendationItem, goToItem, openEditPopup, saveEdit,
    homePageSize, homeCurrentPage, homeTotalItems, pagedHomeItems, recommendationPageSize, recommendationCurrentPage,
    recommendationTotalItems, pagedRecommendationItems, allPageSize, allCurrentPage, allTotalItems, pagedAllItems
  }
}
