// 作者 / 演员详情页（订阅里点进来）的数据和操作，手机版和桌面版共用。
// 提示和确认由页面传进来：notify(message, kind)、confirm(title, message) → Promise<boolean>
import { ref, computed, onMounted, watch } from 'vue'
import { useOwnRoute } from '@/composables/useKeptPage'
import { useRouter } from 'vue-router'
import { useModeStore, useImportTaskStore, useConfigStore } from '@/stores'
import { actorApi, authorApi } from '@/api'
import { usePersistentPage } from '@/composables/useClientPagination'
import { useAuthorSearchName } from '@/composables/useAuthorSearchName'
import {
  buildDisplayCoverStyle,
  formatWorkMeta,
  getCoverUrl,
  isAllSelected,
  resolveDisplayCoverFit,
  resolveImportPlatform,
  resolvePlatformBadgeLabel,
  shouldShowPlatformBadge,
  toggleSelectAll,
} from '@/utils'

export function useCreatorDetail({ notify, confirm }) {
  const route = useOwnRoute()
  const router = useRouter()
  const modeStore = useModeStore()
  const importTaskStore = useImportTaskStore()
  const configStore = useConfigStore()

  const creatorName = computed(() => decodeURIComponent(route.params.name))
  const isVideoMode = computed(() => modeStore.isVideoMode)
  const pageSize = computed(() => {
    const value = Number(configStore.listPageSize)
    return Number.isFinite(value) && value > 0 ? value : 20
  })
  const pageStorageKey = computed(() => {
    return `creator_detail_${isVideoMode.value ? 'video' : 'comic'}_${encodeURIComponent(creatorName.value)}`
  })
  const { currentPage, setPage, ensureWithinRange } = usePersistentPage(pageStorageKey)

  const loading = ref(false)
  const works = ref([])
  const totalWorks = ref(0)
  const hasMoreWorks = ref(false)
  const selectedIds = ref([])
  const isSubscribed = ref(false)
  const subscribing = ref(false)
  const authorSubscriptionId = ref(null)
  const authorSubscription = ref(null)
  // ok / empty 搜过但没有 / failed 没查成 / never 还没搜过
  const searchState = ref('never')
  const actorId = ref(null)
  const totalPages = computed(() => {
    const loadedPages = Math.max(1, Math.ceil((totalWorks.value || 0) / pageSize.value))
    return loadedPages + (hasMoreWorks.value ? 1 : 0)
  })
  const worksCountText = computed(() => {
    if (totalWorks.value <= 0) {
      return '暂无作品'
    }
    if (hasMoreWorks.value) {
      return `已加载 ${totalWorks.value}+ 部作品`
    }
    return `共 ${totalWorks.value} 部作品`
  })

  const isAllWorksSelected = computed(() => {
    return isAllSelected(selectedIds.value, works.value, (item) => getItemId(item))
  })

  const emptyHint = computed(() => {
    if (!isVideoMode.value && searchState.value === 'failed') {
      return { title: '没查成', description: '没能连上来源网站，请检查漫画插件有没有装好、启用，以及网络是否正常' }
    }
    if (!isVideoMode.value && searchState.value === 'empty') {
      const terms = authorSubscription.value?.search_terms || []
      const used = (terms.length ? terms : [creatorName.value]).join('」「')
      return {
        title: `用「${used}」没有搜到作品`,
        description: isSubscribed.value
          ? '来源网站上的写法可能不一样，比如 E-Hentai 的作者和社团用罗马字。填上那边的写法再试试'
          : '来源网站上的写法可能不一样。订阅后可以填「搜索用名」，按那边的写法去搜',
        canSetSearchName: isSubscribed.value
      }
    }
    return {
      title: '还没有作品',
      description: isSubscribed.value
        ? '点「查询作品」从网站拉取作品列表'
        : '订阅后可以检查新作品；也可以点「查询作品」先看看'
    }
  })

  const searchNameText = computed(() => {
    const subscription = isVideoMode.value ? null : authorSubscription.value
    if (subscription?.search_name) return `搜索用名：${subscription.search_name}`
    return subscription?.aliases?.length ? `别名：${subscription.aliases.join('、')}` : ''
  })

  const searchName = useAuthorSearchName({
    notify,
    onSaved: async () => {
      await resolveSubscription()
      await queryWorks()
    }
  })

  async function resolveSubscription() {
    if (isVideoMode.value) {
      const actorListRes = await actorApi.getList()
      const actorList = Array.isArray(actorListRes?.data) ? actorListRes.data : []
      const actor = actorList.find(item => item?.name === creatorName.value)
      isSubscribed.value = Boolean(actor)
      actorId.value = actor?.id || null
      return
    }

    const authorListRes = await authorApi.getList()
    const authorList = Array.isArray(authorListRes?.data) ? authorListRes.data : []
    const author = authorList.find(item => item?.name === creatorName.value)
    isSubscribed.value = Boolean(author)
    authorSubscriptionId.value = author?.id || null
    authorSubscription.value = author || null
  }

  function applyWorksPage(res) {
    const newWorks = res?.data?.works || []
    works.value = Array.isArray(newWorks) ? newWorks : []
    totalWorks.value = res?.data?.total || works.value.length
    hasMoreWorks.value = Boolean(res?.data?.has_more)
    searchState.value = res?.data?.search_state || (works.value.length ? 'ok' : 'never')
    ensureWithinRange(totalPages.value)
  }

  async function loadData(page = 1, options = {}) {
    loading.value = true
    const allowRemoteFetch = Boolean(options?.allowRemoteFetch || options?.forceQuery)
    const forceRefresh = Boolean(options?.forceRefresh || (options?.forceQuery && page === 1))
    const offset = (page - 1) * pageSize.value

    try {
      if (page === 1) {
        await resolveSubscription()
      }

      if (isVideoMode.value) {
        if (isSubscribed.value && actorId.value) {
          const cacheOnly = !allowRemoteFetch
          const res = await actorApi.getWorks(actorId.value, offset, pageSize.value, { cacheOnly, forceRefresh })
          if (res.code === 200) {
            const previousPage = currentPage.value
            applyWorksPage(res)
            if (currentPage.value !== previousPage) {
              await loadData(currentPage.value, { allowRemoteFetch, forceRefresh })
              return
            }
          }
        } else {
          if (!allowRemoteFetch) {
            works.value = []
            totalWorks.value = 0
            hasMoreWorks.value = false
            ensureWithinRange(totalPages.value)
            return
          }
          const res = await actorApi.searchWorksByName(
            creatorName.value,
            offset,
            pageSize.value,
            { forceRefresh }
          )
          if (res.code === 200) {
            const previousPage = currentPage.value
            applyWorksPage(res)
            if (currentPage.value !== previousPage) {
              await loadData(currentPage.value, { allowRemoteFetch: true })
              return
            }
          }
        }
        return
      }

      if (isSubscribed.value && authorSubscriptionId.value) {
        const cacheOnly = !allowRemoteFetch
        const res = await authorApi.getWorks(authorSubscriptionId.value, offset, pageSize.value, { cacheOnly, forceRefresh })
        if (res.code === 200) {
          const previousPage = currentPage.value
          applyWorksPage(res)
          if (currentPage.value !== previousPage) {
            await loadData(currentPage.value, { allowRemoteFetch, forceRefresh })
            return
          }
        }
        return
      }

      if (!allowRemoteFetch) {
        works.value = []
        totalWorks.value = 0
        hasMoreWorks.value = false
        ensureWithinRange(totalPages.value)
        return
      }

      const res = await authorApi.searchWorksByName(creatorName.value, offset, pageSize.value)
      if (res.code === 200) {
        const previousPage = currentPage.value
        applyWorksPage(res)
        if (currentPage.value !== previousPage) {
          await loadData(currentPage.value, { allowRemoteFetch: true })
          return
        }
      }

    } catch (e) {
      notify('加载失败', 'error')
    } finally {
      loading.value = false
    }
  }

  async function queryWorks() {
    setPage(1)
    selectedIds.value = []
    await loadData(1, { allowRemoteFetch: true, forceRefresh: true })
  }

  function shouldFetchRemoteForPage(page) {
    const nextPage = Number(page)
    return Boolean(hasMoreWorks.value && nextPage === totalPages.value)
  }

  async function handlePageChange(page, forceQuery = false) {
    const nextPage = Number(page)
    if (!Number.isFinite(nextPage) || nextPage < 1) {
      return
    }
    const allowRemoteFetch = Boolean(forceQuery || shouldFetchRemoteForPage(nextPage))
    setPage(nextPage)
    selectedIds.value = []
    await loadData(currentPage.value, {
      allowRemoteFetch,
      forceRefresh: Boolean(forceQuery && currentPage.value === 1)
    })
  }

  function toggleSelection(item) {
    const id = getItemId(item)
    if (selectedIds.value.includes(id)) {
      selectedIds.value = selectedIds.value.filter(i => i !== id)
    } else {
      selectedIds.value.push(id)
    }
  }

  function toggleSelectAllWorks() {
    toggleSelectAll(selectedIds, works.value, (item) => getItemId(item))
  }

  function getItemId(item) {
    return item.id || item.video_id || item.album_id || item.comic_id
  }

  function getItemCreator(item) {
    return item.author || item.actor || ''
  }

  // 漫画作品写语言和上传日期；作者名页头已经有了，没有这些信息时才写
  function getItemMeta(item) {
    return (!isVideoMode.value && formatWorkMeta(item)) || getItemCreator(item)
  }

  function getCoverFit(item) {
    return resolveDisplayCoverFit(item) || 'cover'
  }

  function getCoverStyle(item) {
    return buildDisplayCoverStyle(item)
  }

  function shouldRenderPlatformBadge(item) {
    return shouldShowPlatformBadge(item)
  }

  function getPlatformBadgeLabel(item) {
    return resolvePlatformBadgeLabel(item)
  }

  function isSelected(item) {
    const id = getItemId(item)
    return selectedIds.value.includes(id)
  }

  async function confirmImport(target) {
    const selectedItems = works.value.filter(item =>
      selectedIds.value.includes(getItemId(item))
    )

    try {
      const itemsByPlatform = {}
      selectedItems.forEach(item => {
        const platform = resolveImportPlatform(item)
        if (!platform) {
          return
        }
        if (!itemsByPlatform[platform]) {
          itemsByPlatform[platform] = []
        }
        itemsByPlatform[platform].push(getItemId(item))
      })

      let taskCount = 0
      for (const [platform, itemIds] of Object.entries(itemsByPlatform)) {
        const params = {
          import_type: 'by_list',
          target,
          platform: isVideoMode.value ? String(platform).toUpperCase() : platform,
          item_ids: itemIds,
          content_type: isVideoMode.value ? 'video' : 'comic'
        }
        const created = await importTaskStore.createImportTask(params)
        if (created) {
          taskCount += 1
        }
      }

      if (taskCount === 0) {
        throw new Error('未找到可导入的平台标识')
      }
      notify(`已创建 ${taskCount} 个导入任务，可在任务中心查看进度`, 'success')
      selectedIds.value = []
    } catch (e) {
      notify('导入失败', 'error')
    }
  }

  async function toggleSubscribe() {
    if (subscribing.value) return
    const name = creatorName.value
    const subscriptionId = isVideoMode.value ? actorId.value : authorSubscriptionId.value

    if (isSubscribed.value && !(await confirm('取消订阅', `确定取消订阅 ${name} 吗？`))) return

    subscribing.value = true
    try {
      if (isSubscribed.value) {
        const res = isVideoMode.value
          ? await actorApi.unsubscribe(subscriptionId)
          : await authorApi.unsubscribe(subscriptionId)
        if (res?.code !== 200) {
          notify(res?.msg || '取消订阅失败', 'error')
          return
        }
        notify('已取消订阅', 'success')
      } else {
        const res = isVideoMode.value
          ? await actorApi.subscribe(name)
          : await authorApi.subscribe(name)
        if (res?.code !== 200) {
          notify(res?.msg || '订阅失败', 'error')
          return
        }
        notify('已订阅', 'success')
      }
      await resolveSubscription()
    } catch (e) {
      notify(e?.message || '操作失败', 'error')
    } finally {
      subscribing.value = false
    }
  }

  // 同一作品可能同时在本地库和预览库，各给一个标签
  function presenceList(item) {
    const list = Array.isArray(item?.library_presences) ? item.library_presences : []
    if (list.length) return list.filter((presence) => presence && presence.id)
    return item?.library_presence?.id ? [item.library_presence] : []
  }

  function presenceLabel(presence) {
    return presence?.source === 'preview' ? '预览库' : '本地库'
  }

  function openPresence(presence) {
    const id = String(presence?.id || '').trim()
    if (!id) return
    const isPreview = presence.source === 'preview'
    const name = isVideoMode.value
      ? (isPreview ? 'VideoRecommendationDetail' : 'VideoDetail')
      : (isPreview ? 'RecommendationDetail' : 'ComicDetail')
    router.push({ name, params: { id } })
  }

  watch(pageStorageKey, async () => {
    selectedIds.value = []
    hasMoreWorks.value = false
    searchState.value = 'never'
    await loadData(currentPage.value, { allowRemoteFetch: false })
  })

  watch(pageSize, async () => {
    ensureWithinRange(totalPages.value)
    await loadData(currentPage.value, {
      allowRemoteFetch: shouldFetchRemoteForPage(currentPage.value)
    })
  })

  onMounted(async () => {
    ensureWithinRange(totalPages.value)
    await loadData(currentPage.value, { allowRemoteFetch: false })
  })

  return {
    creatorName,
    isVideoMode,
    pageSize,
    currentPage,
    loading,
    works,
    totalWorks,
    hasMoreWorks,
    selectedIds,
    isSubscribed,
    subscribing,
    authorSubscription,
    emptyHint,
    searchNameText,
    ...searchName,
    worksCountText,
    isAllWorksSelected,
    queryWorks,
    handlePageChange,
    toggleSelection,
    toggleSelectAllWorks,
    getItemId,
    getItemCreator,
    getCoverUrl,
    getCoverFit,
    getCoverStyle,
    shouldRenderPlatformBadge,
    getPlatformBadgeLabel,
    isSelected,
    confirmImport,
    toggleSubscribe,
    presenceList,
    presenceLabel,
    getItemMeta,
    openPresence
  }
}
