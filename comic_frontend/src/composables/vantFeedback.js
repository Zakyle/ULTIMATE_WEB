// 和 Vant 同名同用法的提示 / 确认框：手机版原样交给 Vant，桌面版换成 Fluent 的提示条和对话框。
// 页面里把 `from 'vant'` 换成 `from '@/composables/vantFeedback'` 就行，调用处不用改。
import * as vant from 'vant'
import { desktopUi } from '@/desktop/desktopUi'
import { closeToast as closeFluentToast, showDialog, toast } from '@/desktop/ui/overlays'

const messageOf = (options) => (typeof options === 'string' || typeof options === 'number' ? String(options) : String(options?.message ?? ''))
const durationOf = (options, fallback) => (options && typeof options === 'object' && options.duration !== undefined ? Number(options.duration) : fallback)

function fluentToast(options, kind, fallbackDuration = 2600) {
  const duration = durationOf(options, fallbackDuration)
  const id = toast(messageOf(options), kind, duration === 0 ? 0 : Math.max(duration, 1600))
  return { close: () => closeFluentToast(id) }
}

export function showToast(options) {
  if (!desktopUi.value) return vant.showToast(options)
  const type = typeof options === 'object' ? options?.type : ''
  if (type === 'loading') return showLoadingToast(options)
  return fluentToast(options, type === 'success' ? 'success' : type === 'fail' ? 'error' : 'info')
}

export function showSuccessToast(options) {
  return desktopUi.value ? fluentToast(options, 'success') : vant.showSuccessToast(options)
}

export function showFailToast(options) {
  return desktopUi.value ? fluentToast(options, 'error', 3200) : vant.showFailToast(options)
}

/** 桌面版：一直显示的「正在…」提示条，直到 closeToast() 或换成别的提示 */
export function showLoadingToast(options) {
  if (!desktopUi.value) return vant.showLoadingToast(options)
  closeFluentToast()
  return fluentToast(messageOf(options) || '请稍候…', 'loading', 0)
}

export function closeToast(all) {
  closeFluentToast()
  vant.closeToast(all)
}

/** 同 Vant：确定 resolve，取消 reject('cancel')。支持 title / message / confirmButtonText / cancelButtonText / showCancelButton */
export function showConfirmDialog(options = {}) {
  if (!desktopUi.value) return vant.showConfirmDialog(options)
  closeFluentToast()
  const danger = /删除|移除|清空|回收站|覆盖|放弃/.test(`${options.title || ''}${options.confirmButtonText || ''}`)
  return showDialog({
    title: options.title || '',
    content: String(options.message || ''),
    primaryText: options.confirmButtonText || '确定',
    closeText: options.showCancelButton === false ? '' : (options.cancelButtonText || '取消'),
    danger
  }).then((result) => (result === 'primary' ? 'confirm' : Promise.reject('cancel')))
}

export const showImagePreview = (...args) => vant.showImagePreview(...args)
