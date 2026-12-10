// 给 store 等不属于某个页面的代码用：按当前显示的界面选提示方式。
// 桌面版界面用 Fluent 的 toast / 对话框，手机版用 Vant。
import { showConfirmDialog, showFailToast, showSuccessToast, showToast } from 'vant'
import { desktopUi } from '@/desktop/desktopUi'
import { confirmDialog, toast } from '@/desktop/ui/overlays'

/** kind: info / success / error / warning */
export function notify(message, kind = 'info') {
  if (!message) return
  if (desktopUi.value) {
    toast(message, kind)
    return
  }
  if (kind === 'success') showSuccessToast(message)
  else if (kind === 'error') showFailToast(message)
  else showToast(message)
}

/** 返回 Promise<boolean>；options 同 Vant：{ title, message, confirmButtonText, cancelButtonText, danger } */
export async function confirmAction({ title = '', message = '', confirmButtonText = '确定', cancelButtonText = '取消', danger = false } = {}) {
  if (desktopUi.value) {
    return confirmDialog(title, message, { primaryText: confirmButtonText, closeText: cancelButtonText, danger })
  }
  return showConfirmDialog({ title, message, confirmButtonText, cancelButtonText }).then(() => true, () => false)
}
