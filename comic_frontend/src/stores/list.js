import { defineStore } from 'pinia'
import { ref, computed } from 'vue'
import { listApi } from '@/api'
import { notify } from '@/composables/uiFeedback'

const FAVORITES_COMIC_LIST_ID = 'list_favorites_comic'
const FAVORITES_VIDEO_LIST_ID = 'list_favorites_video'

export const useListStore = defineStore('list', () => {
  const lists = ref([])
  const currentList = ref(null)
  const loading = ref(false)
  
  const favoritesList = computed(() => 
    lists.value.find(l => l.id === FAVORITES_COMIC_LIST_ID || l.id === FAVORITES_VIDEO_LIST_ID)
  )
  
  const customLists = computed(() => 
    lists.value.filter(l => l.id !== FAVORITES_COMIC_LIST_ID && l.id !== FAVORITES_VIDEO_LIST_ID)
  )
  
  async function fetchLists(contentType = null) {
    loading.value = true
    try {
      const res = await listApi.getListAll(contentType)
      if (res.code === 200) {
        lists.value = res.data || []
        return true
      }
      return false
    } catch (e) {
      console.error('获取清单列表失败:', e)
      return false
    } finally {
      loading.value = false
    }
  }
  
  async function fetchListDetail(listId) {
    loading.value = true
    try {
      const res = await listApi.getDetail(listId)
      if (res.code === 200) {
        currentList.value = res.data
        return res.data
      }
      return null
    } catch (e) {
      console.error('获取清单详情失败:', e)
      return null
    } finally {
      loading.value = false
    }
  }
  
  async function createList(name, desc = '', contentType = 'comic') {
    try {
      const res = await listApi.create(name, desc, contentType)
      if (res.code === 200) {
        notify('已创建', 'success')
        await fetchLists(contentType)
        return res.data
      } else {
        notify(res.msg || '创建失败', 'error')
        return null
      }
    } catch (e) {
      notify('创建失败', 'error')
      return null
    }
  }
  
  async function updateList(listId, name, desc, contentType = 'comic') {
    try {
      const res = await listApi.update(listId, name, desc)
      if (res.code === 200) {
        notify('已保存', 'success')
        await fetchLists(contentType)
        return true
      } else {
        notify(res.msg || '更新失败', 'error')
        return false
      }
    } catch (e) {
      notify('更新失败', 'error')
      return false
    }
  }
  
  async function deleteList(listId, contentType = 'comic') {
    try {
      const res = await listApi.delete(listId)
      if (res.code === 200) {
        notify('已删除', 'success')
        await fetchLists(contentType)
        return true
      } else {
        notify(res.msg || '删除失败', 'error')
        return false
      }
    } catch (e) {
      notify('删除失败', 'error')
      return false
    }
  }
  
  async function bindComics(listId, comicIds, source = 'local') {
    try {
      const res = await listApi.bindComics(listId, comicIds, source)
      if (res.code === 200) {
        notify(`成功加入${res.data.updated_count}个漫画`, 'success')
        return true
      } else {
        notify(res.msg || '加入失败', 'error')
        return false
      }
    } catch (e) {
      notify('加入失败', 'error')
      return false
    }
  }
  
  async function removeComics(listId, comicIds, source = 'local') {
    try {
      const res = await listApi.removeComics(listId, comicIds, source)
      if (res.code === 200) {
        notify(`成功移出${res.data.updated_count}个漫画`, 'success')
        return true
      } else {
        notify(res.msg || '移出失败', 'error')
        return false
      }
    } catch (e) {
      notify('移出失败', 'error')
      return false
    }
  }
  
  async function toggleFavorite(comicId, source = 'local') {
    try {
      const res = await listApi.toggleFavorite(comicId, source)
      if (res.code === 200) {
        const action = res.data.is_favorited ? '收藏成功' : '取消收藏'
        notify(action, 'success')
        return res.data.is_favorited
      } else {
        notify(res.msg || '操作失败', 'error')
        return null
      }
    } catch (e) {
      notify('操作失败', 'error')
      return null
    }
  }

  async function bindVideos(listId, videoIds, source = 'local') {
    try {
      const res = await listApi.bindVideos(listId, videoIds, source)
      if (res.code === 200) {
        notify(`成功加入${res.data.updated_count}个视频`, 'success')
        return true
      } else {
        notify(res.msg || '加入失败', 'error')
        return false
      }
    } catch (e) {
      notify('加入失败', 'error')
      return false
    }
  }

  async function removeVideos(listId, videoIds, source = 'local') {
    try {
      const res = await listApi.removeVideos(listId, videoIds, source)
      if (res.code === 200) {
        notify(`成功移出${res.data.updated_count}个视频`, 'success')
        return true
      } else {
        notify(res.msg || '移出失败', 'error')
        return false
      }
    } catch (e) {
      notify('移出失败', 'error')
      return false
    }
  }

  async function toggleFavoriteVideo(videoId, source = 'local') {
    try {
      const res = await listApi.toggleFavoriteVideo(videoId, source)
      if (res.code === 200) {
        const action = res.data.is_favorited ? '收藏成功' : '取消收藏'
        notify(action, 'success')
        return res.data.is_favorited
      } else {
        notify(res.msg || '操作失败', 'error')
        return null
      }
    } catch (e) {
      notify('操作失败', 'error')
      return null
    }
  }

  function isFavorited(comic) {
    return comic?.list_ids?.includes(FAVORITES_COMIC_LIST_ID) || false
  }

  function isFavoritedVideo(video) {
    return video?.list_ids?.includes(FAVORITES_VIDEO_LIST_ID) || false
  }

  return {
    lists,
    loading,
    favoritesList,
    customLists,
    fetchLists,
    fetchListDetail,
    createList,
    updateList,
    deleteList,
    bindComics,
    removeComics,
    toggleFavorite,
    bindVideos,
    removeVideos,
    toggleFavoriteVideo,
    isFavorited,
    isFavoritedVideo
  }
})
