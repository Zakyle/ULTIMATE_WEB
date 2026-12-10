// 确认框：桌面版用 Fluent 对话框，移动版用 Vant。返回 true / false。
import { showConfirmDialog } from 'vant'
import { desktopUi } from '@/desktop/desktopUi'
import { confirmDialog } from '@/desktop/ui/overlays'

export async function askConfirm({ title, message = '', confirmText = '确定', danger = false } = {}) {
  if (desktopUi.value) return confirmDialog(title, message, { primaryText: confirmText, danger })
  try {
    await showConfirmDialog({ title, message, confirmButtonText: confirmText })
    return true
  } catch {
    return false
  }
}
