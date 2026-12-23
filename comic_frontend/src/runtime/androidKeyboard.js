// 安卓外壳弹出键盘时不压缩网页（壁纸、侧边栏留在原处），只告诉网页键盘盖住了多高。
// 对话框、底部弹层按 --ulw-kb 让开（见 style.css），正在输入的框滚到键盘上面。

const GAP = 24

function scrollable(el) {
  return el.scrollHeight > el.clientHeight + 1 && /auto|scroll|overlay/.test(getComputedStyle(el).overflowY)
}

function reveal(height) {
  const el = document.activeElement
  if (!el || !el.matches('input, textarea, select, [contenteditable="true"]')) return
  const top = window.innerHeight - height
  const over = (limit) => el.getBoundingClientRect().bottom + GAP - limit
  // 从里到外：先在各层滚动区里露出来（对话框底部的按钮也会挡住），再滚整页
  for (let box = el.parentElement; box && box !== document.body; box = box.parentElement) {
    if (!scrollable(box)) continue
    const hidden = over(Math.min(top, box.getBoundingClientRect().bottom))
    if (hidden > 0) box.scrollTop += hidden
  }
  const hidden = over(top)
  if (hidden > 0) window.scrollBy(0, hidden)
}

export function setupAndroidKeyboard(bridge) {
  if (typeof bridge.keyboardOverlay !== 'function') return
  const root = document.documentElement
  let height = 0
  const revealSoon = () => setTimeout(() => { if (height) reveal(height) }, 60)
  window.__ulwKeyboard = (value) => {
    height = Math.max(0, Math.round(Number(value) || 0))
    root.classList.toggle('ulw-kb', height > 0)
    if (height) root.style.setProperty('--ulw-kb', `${height}px`)
    else root.style.removeProperty('--ulw-kb')
    revealSoon()
  }
  // 键盘开着时换到另一个输入框
  document.addEventListener('focusin', revealSoon)
  bridge.keyboardOverlay(true)
}
