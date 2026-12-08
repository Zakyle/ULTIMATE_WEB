// 切换内容时的小动画。
const reduced = typeof window !== 'undefined' && window.matchMedia ? window.matchMedia('(prefers-reduced-motion: reduce)') : null
const EASE = 'cubic-bezier(0.2, 0.8, 0.2, 1)'

const enabled = (el) => Boolean(el?.isConnected && el.animate && !reduced?.matches)

/** 新内容滑进来。direction：1 从右边来，-1 从左边来，0 只淡入。 */
export function slideIn(el, direction = 0) {
  if (!enabled(el)) return
  el.animate(
    [{ opacity: 0, transform: `translate3d(${direction * 40}px, 0, 0)` }, { opacity: 1, transform: 'none' }],
    { duration: 260, easing: EASE }
  )
}

function onScreen(box) {
  return box.width > 0 && box.bottom > -80 && box.top < window.innerHeight + 80
}

/** 记下卡片现在的位置；排版变了之后调用返回的函数，卡片从原来的位置和大小变过去。 */
export function captureLayout(root, selector) {
  if (!enabled(root)) return () => {}
  const before = new Map()
  root.querySelectorAll(selector).forEach((el) => {
    const box = el.getBoundingClientRect()
    if (onScreen(box)) before.set(el, box)
  })
  return () => {
    if (!enabled(root)) return
    const moves = []
    root.querySelectorAll(selector).forEach((el) => {
      const box = el.getBoundingClientRect()
      if (onScreen(box)) moves.push([el, before.get(el), box])
    })
    moves.forEach(([el, from, to]) => {
      const start = from
        ? { opacity: 0.4, transform: `translate(${from.left - to.left}px, ${from.top - to.top}px) scale(${from.width / to.width})` }
        : { opacity: 0, transform: 'scale(0.9)' }
      el.animate([{ ...start, transformOrigin: '0 0' }, { opacity: 1, transform: 'none', transformOrigin: '0 0' }], { duration: 300, easing: EASE })
    })
  }
}

// ---------- v-slider：一排选项里选中的底色滑过去（样式见 style.css 的 .slide-group）

function place(el) {
  const active = el.querySelector(':scope > .is-active')
  el.classList.toggle('has-active', Boolean(active))
  // 被收起来的时候量出来是 0
  if (!active?.offsetWidth) return
  el.style.setProperty('--slide-x', `${active.offsetLeft}px`)
  el.style.setProperty('--slide-y', `${active.offsetTop}px`)
  el.style.setProperty('--slide-w', `${active.offsetWidth}px`)
  el.style.setProperty('--slide-h', `${active.offsetHeight}px`)
  // 第一次直接摆好，不滑
  if (!el.classList.contains('is-ready')) {
    void el.offsetWidth
    el.classList.add('is-ready')
  }
}

export const vSlider = {
  mounted(el) {
    el.classList.add('slide-group')
    place(el)
    if (window.ResizeObserver) {
      el.slideObserver = new ResizeObserver(() => place(el))
      el.slideObserver.observe(el)
    }
  },
  updated: place,
  unmounted(el) {
    el.slideObserver?.disconnect()
  }
}
