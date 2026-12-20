// 作者订阅的「搜索用名」：去来源网站搜作品时用的名字，列表里照旧显示作者原名。
// 订阅列表和作者详情页共用。onSaved(subscription) 在保存成功后调用。
import { computed, ref } from 'vue'
import { useAuthorStore } from '@/stores'

export const SEARCH_NAME_PLACEHOLDER = '例如 group:"罗马字名$"'
export const SEARCH_NAME_HINT = '填作者或社团在来源网站上的写法，也可以直接粘贴 E-Hentai 的标签链接；多个用分号隔开，结果会合并。留空就用作者名和库里的别名搜，并自动换成对应的罗马字标签。'

export function useAuthorSearchName({ notify, onSaved } = {}) {
  const authorStore = useAuthorStore()
  const searchNameOpen = ref(false)
  const searchNameTarget = ref(null)
  const searchNameInput = ref('')
  const searchNameSaving = ref(false)
  const searchNameLabel = computed(() => {
    const target = searchNameTarget.value
    const names = [target?.name, ...(target?.aliases || [])].filter(Boolean)
    return `搜「${names.join('、')}」的作品时用`
  })

  function openSearchName(subscription) {
    if (!subscription?.id) return
    searchNameTarget.value = subscription
    searchNameInput.value = String(subscription.search_name || '')
    searchNameOpen.value = true
  }

  /** 保存；成功返回 true（页面据此关闭对话框） */
  async function saveSearchName() {
    const target = searchNameTarget.value
    if (!target?.id || searchNameSaving.value) return false
    searchNameSaving.value = true
    try {
      const res = await authorStore.setSearchName(target.id, searchNameInput.value.trim())
      if (!res.success) {
        notify(res.message || '保存失败', 'error')
        return false
      }
      searchNameOpen.value = false
      // 重新搜索要几秒，不等它，对话框先关掉
      if ((res.data?.search_name || '') !== (target.search_name || '')) onSaved?.(res.data)
      return true
    } finally {
      searchNameSaving.value = false
    }
  }

  return {
    searchNameOpen,
    searchNameTarget,
    searchNameInput,
    searchNameLabel,
    searchNameSaving,
    openSearchName,
    saveSearchName
  }
}
