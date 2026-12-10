// 多选页面的键盘：Ctrl+A 全选、Esc 清除选择、Delete 删除选中。
// 只在页面可见时生效（keep-alive 缓存的页面离开后自动解绑）；输入框里不拦截。
import { onActivated, onDeactivated, onMounted, onUnmounted } from 'vue'

export function useSelectionKeys({ selectAll, clear, remove } = {}) {
  let bound = false

  function onKeydown(event) {
    const tag = event.target?.tagName
    if (tag === 'INPUT' || tag === 'TEXTAREA' || event.target?.isContentEditable) return
    if (document.querySelector('[role="dialog"][aria-modal="true"]')) return
    if ((event.ctrlKey || event.metaKey) && event.key.toLowerCase() === 'a' && selectAll) {
      event.preventDefault()
      selectAll()
    } else if (event.key === 'Escape' && clear) {
      clear()
    } else if (event.key === 'Delete' && remove) {
      event.preventDefault()
      remove()
    }
  }

  const bind = () => {
    if (bound) return
    window.addEventListener('keydown', onKeydown)
    bound = true
  }
  const unbind = () => {
    window.removeEventListener('keydown', onKeydown)
    bound = false
  }

  onMounted(bind)
  onActivated(bind)
  onDeactivated(unbind)
  onUnmounted(unbind)
}
