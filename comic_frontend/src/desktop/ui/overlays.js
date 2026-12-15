// 桌面版的浮层：右键 / 下拉菜单、对话框、悬停提示。状态放在这里，由 FOverlayHost 统一渲染。
// 用法：
//   showMenu(event, items)                 在鼠标位置弹出（右键菜单）
//   showMenu(buttonEl, items)              贴着按钮下方弹出（下拉菜单）
//   await showDialog({ title, content, primaryText, closeText, danger }) → 'primary' | 'secondary' | 'close'
//   await confirmDialog('标题', '内容', { primaryText, danger }) → true / false
//   v-tip="'说明文字'"                      悬停半秒显示提示
//
// 菜单项：{ label, glyph?, shortcut?, danger?, disabled?, checked?, onClick?, children? } 或 { divider: true }
import { reactive } from 'vue'

export const menuState = reactive({ open: false, items: [], x: 0, y: 0, anchor: null, key: 0 })
export const dialogState = reactive({ open: false, options: {}, resolve: null, key: 0 })
export const tipState = reactive({ open: false, text: '', rect: null })

export function showMenu(target, items) {
  const list = (items || []).filter(Boolean)
  if (!list.length) return
  if (target && typeof target.preventDefault === 'function') {
    target.preventDefault()
    target.stopPropagation?.()
    menuState.anchor = null
    menuState.x = target.clientX
    menuState.y = target.clientY
  } else if (target?.getBoundingClientRect) {
    menuState.anchor = target.getBoundingClientRect()
  } else {
    return
  }
  hideTip()
  menuState.items = list
  menuState.key += 1
  menuState.open = true
}

export function closeMenu() {
  menuState.open = false
}

export function showDialog(options = {}) {
  closeMenu()
  if (dialogState.open) dialogState.resolve?.('close')
  return new Promise((resolve) => {
    dialogState.options = { closeText: '取消', ...options }
    dialogState.resolve = resolve
    dialogState.key += 1
    dialogState.open = true
  })
}

export function finishDialog(result) {
  if (!dialogState.open) return
  dialogState.open = false
  const resolve = dialogState.resolve
  dialogState.resolve = null
  resolve?.(result)
}

export async function confirmDialog(title, content = '', options = {}) {
  const result = await showDialog({ title, content, primaryText: '确定', ...options })
  return result === 'primary'
}

// ---------- 悬停提示
let tipTimer = 0

function showTipFor(el) {
  const text = el.__fTip
  if (!text) return
  tipState.text = text
  tipState.rect = el.getBoundingClientRect()
  tipState.open = true
}

export function hideTip() {
  clearTimeout(tipTimer)
  tipState.open = false
}

function bindTip(el, value) {
  el.__fTip = typeof value === 'string' ? value : ''
  // 屏幕阅读器仍然读得到
  if (el.__fTip && !el.getAttribute('aria-label') && !el.textContent.trim()) el.setAttribute('aria-label', el.__fTip)
}

export const vTip = {
  mounted(el, binding) {
    bindTip(el, binding.value)
    el.__fTipEnter = () => {
      // 触屏（安卓平板的桌面布局）：点一下会模拟出 mouseenter，提示会一直挂着，不弹
      if (document.documentElement.classList.contains('ui-touch')) return
      clearTimeout(tipTimer)
      // 已经有提示在显示时（在一排按钮上滑过）立刻切换，否则等半秒
      tipTimer = setTimeout(() => showTipFor(el), tipState.open ? 0 : 500)
    }
    el.addEventListener('mouseenter', el.__fTipEnter)
    el.addEventListener('mouseleave', hideTip)
    el.addEventListener('mousedown', hideTip)
  },
  updated(el, binding) {
    bindTip(el, binding.value)
    if (tipState.open && tipState.rect && el.__fTip) tipState.text = el.__fTip
  },
  beforeUnmount(el) {
    el.removeEventListener('mouseenter', el.__fTipEnter)
    el.removeEventListener('mouseleave', hideTip)
    el.removeEventListener('mousedown', hideTip)
    hideTip()
  }
}

/**
 * 把页面里给 van-action-sheet 用的动作列表（{ name, value, color?, disabled?, loading? }）弹成下拉菜单
 * 红色的项（删除、回收站）放到最后，前面加一条分隔线
 */
export function showActionMenu(target, actions, onSelect) {
  const list = (actions || []).filter(Boolean)
  const isDanger = (action) => /danger/.test(String(action.color || '')) || action.value === 'trash' || action.value === 'delete'
  const normal = list.filter((action) => !isDanger(action))
  const danger = list.filter(isDanger)
  const toItem = (action) => ({
    label: action.name,
    danger: isDanger(action),
    disabled: Boolean(action.disabled || action.loading),
    onClick: () => onSelect(action)
  })
  const items = normal.map(toItem)
  if (normal.length && danger.length) items.push({ divider: true })
  items.push(...danger.map(toItem))
  showMenu(target, items)
}

// ---------- 提示条（替代手机版的 showToast）：窗口底部居中，几秒后自动消失
//   toast('已复制')、toast('失败了', 'error')、toast('已加入任务', 'success')
export const toastState = reactive({ items: [] })
let toastSeq = 0

/** duration 为 0 时一直显示（用于「正在…」），返回 id，用 closeToast(id) 关掉 */
export function toast(message, kind = 'info', duration = 2600) {
  const text = String(message || '').trim()
  if (!text) return 0
  const id = ++toastSeq
  toastState.items = [...toastState.items.filter((item) => item.text !== text).slice(-2), { id, text, kind }]
  if (duration > 0) setTimeout(() => closeToast(id), duration)
  return id
}

/** 不传 id：关掉所有一直显示的提示（kind 为 loading 的） */
export function closeToast(id) {
  toastState.items = toastState.items.filter((item) => (id ? item.id !== id : item.kind !== 'loading'))
}
