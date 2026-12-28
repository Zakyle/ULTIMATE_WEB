/** 漫画书签：记下某一页，存在电脑上，各设备共用。两个阅读器共用。 */
import { computed, onMounted, ref, watch } from 'vue'
import { comicApi } from '@/api'
import { useForeground } from '@/composables/useForeground'
import { showToast } from '@/composables/vantFeedback'

export function useReaderBookmarks({ comicId, currentPage, currentPageLabel, totalPage }) {
  const saved = ref([])
  let busy = false
  // 改之前、改之后各加一：和保存同时进行的查询，结果可能是旧的，不用
  let round = 0

  const canBookmark = computed(() => Boolean(comicId()) && totalPage.value > 0)
  // 换过文件、页数变少时，超出的不显示
  const bookmarks = computed(() => saved.value.filter((page) => page <= totalPage.value))
  /** 现在这一屏的几页（双页时两页） */
  const shownPages = computed(() => String(currentPageLabel.value).split('-').map(Number))
  const isBookmarked = computed(() => shownPages.value.some((page) => bookmarks.value.includes(page)))

  const apply = (response) => {
    saved.value = (response?.data?.items || []).map((item) => Number(item.page)).filter((page) => page > 0)
  }

  async function load() {
    const id = comicId()
    if (!id) return
    const started = round
    try {
      const response = await comicApi.getBookmarks(id)
      if (id === comicId() && started === round) apply(response)
    } catch (_) {
      // 旧版电脑端没有书签，或者连不上：不影响阅读
    }
  }

  /** 不给页码：这一屏有书签就去掉，没有就给当前页加上 */
  async function toggleBookmark(page) {
    const id = comicId()
    if (!id || busy) return
    const picked = Number.isInteger(page) ? [page] : shownPages.value.filter((n) => bookmarks.value.includes(n))
    const on = picked.length ? !bookmarks.value.includes(picked[0]) : true
    const pages = picked.length ? picked : [Math.max(1, Math.round(currentPage.value || 1))]
    busy = true
    round += 1
    try {
      for (const target of pages) {
        const response = await comicApi.setBookmark(id, target, on)
        if (id === comicId()) apply(response)
      }
      showToast(on ? `第 ${pages[0]} 页已加书签` : `已去掉第 ${pages.join('、')} 页的书签`)
    } catch (error) {
      showToast(error?.response?.data?.msg || '书签没有保存成功，请再试一次')
    } finally {
      busy = false
      round += 1
    }
  }

  // 挂载后才开始：调用这里时，页面里的漫画 id 还没声明
  onMounted(() => watch(comicId, () => {
    saved.value = []
    void load()
  }, { immediate: true }))
  // 别的设备可能加了
  useForeground(load)

  return { canBookmark, bookmarks, isBookmarked, toggleBookmark }
}
