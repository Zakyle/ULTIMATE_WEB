// 桌面布局左侧导航的开合。窄栏（rail）和展开的侧栏（full）是两个一直都在的元素：
// - 宽屏：二选一显示，切换时展开的侧栏跟着内容区的左边缘收窄 / 展开，同时和窄栏交叉淡化
// - 窄屏：窄栏固定显示；展开的侧栏是抽屉，整个从左边滑出来盖在上面，收回时整个滑走，遮罩随位置变淡
// 动画只动 transform / clip-path / opacity，不逐帧改宽度（那样整页封面每帧都要重新排版）。
import { computed, nextTick, onMounted, onUnmounted, ref, watch } from 'vue'

const PANE_KEY = 'ulw.desktop.paneCompact'
const NARROW_WIDTH = 1100
const EASE = 'cubic-bezier(0.22, 0.8, 0.36, 1)'
const DOCK_MS = 220

const reducedMotion = () => window.matchMedia?.('(prefers-reduced-motion: reduce)').matches

function readCompact() {
  try {
    return window.localStorage.getItem(PANE_KEY) === '1'
  } catch (_) {
    return false
  }
}

/** fullRef / railRef 是 NavPane 组件，scrimRef / mainRef 是元素 */
export function useNavPane({ fullRef, railRef, scrimRef, mainRef }) {
  const compact = ref(readCompact())
  const narrow = ref(window.innerWidth < NARROW_WIDTH)
  const drawerOpen = ref(false)
  // 收起时先滑走再隐藏，所以「还在显示」比「打开着」晚一点结束
  const drawerShown = ref(false)

  /** 内容区左边留的是窄栏的宽度 */
  const paneRail = computed(() => compact.value || narrow.value)
  const paneExpanded = computed(() => drawerOpen.value || !paneRail.value)

  const fullEl = () => fullRef.value?.$el || null
  const railEl = () => railRef.value?.$el || null

  // ---------- 宽屏：展开 / 收起
  let dockAnims = []

  async function setCompact(value) {
    if (compact.value === value) return
    compact.value = value
    try {
      window.localStorage.setItem(PANE_KEY, value ? '1' : '0')
    } catch (_) {
      // 写不进去就只在本次生效
    }
    if (narrow.value) return
    await nextTick()
    playDock(value)
  }

  function playDock(toRail) {
    dockAnims.forEach((anim) => anim.cancel())
    dockAnims = []
    const full = fullEl()
    const rail = railEl()
    if (!full || !rail || reducedMotion()) return
    const shift = full.offsetWidth - rail.offsetWidth
    const options = { duration: DOCK_MS, easing: EASE }
    // visibility 写进关键帧：隐藏的那个在动画期间也要看得见
    const wide = { visibility: 'visible', opacity: 1, clipPath: 'inset(0)' }
    const slim = { visibility: 'visible', opacity: 0, clipPath: `inset(0 ${shift}px 0 0)` }
    const shown = { visibility: 'visible', opacity: 1 }
    const faded = { visibility: 'visible', opacity: 0 }
    dockAnims.push(full.animate(toRail ? [wide, slim] : [slim, wide], options))
    dockAnims.push(rail.animate(toRail ? [faded, shown] : [shown, faded], options))
    const main = mainRef.value
    // 页内有固定在底部的操作栏时不平移：transform 会让它脱离窗口底部
    if (main && !main.querySelector('.f-cmdbar, .cr-cmd')) {
      dockAnims.push(main.animate(
        [{ transform: `translateX(${toRail ? shift : -shift}px)` }, { transform: 'none' }],
        options
      ))
    }
  }

  // ---------- 窄屏：抽屉的位置，0 是完全打开，-宽度 是完全收起
  let slideAnims = []

  function currentX() {
    const value = getComputedStyle(fullEl()).transform
    return value === 'none' ? 0 : new DOMMatrixReadOnly(value).m41
  }

  function dropSlide() {
    slideAnims.forEach((anim) => anim.cancel())
    slideAnims = []
  }

  function setX(x) {
    const full = fullEl()
    if (!full) return
    full.style.transform = x ? `translateX(${x}px)` : ''
    if (scrimRef.value) scrimRef.value.style.opacity = String(1 + x / full.offsetWidth)
  }

  /** 从当前位置滑到 x；中途被新的动作打断时返回 false */
  async function slideTo(x) {
    const full = fullEl()
    if (!full) return true
    const from = currentX()
    dropSlide()
    setX(x)
    const distance = Math.abs(x - from)
    if (distance < 1 || reducedMotion()) return true
    const width = full.offsetWidth
    const options = { duration: 130 + 130 * Math.min(1, distance / width), easing: EASE }
    const slide = full.animate([{ transform: `translateX(${from}px)` }, { transform: `translateX(${x}px)` }], options)
    slideAnims = [slide]
    if (scrimRef.value) {
      slideAnims.push(scrimRef.value.animate([{ opacity: 1 + from / width }, { opacity: 1 + x / width }], options))
    }
    try {
      await slide.finished
      return true
    } catch (_) {
      return false
    }
  }

  function closeDrawer() {
    drawerOpen.value = false
  }

  watch(drawerOpen, async (open) => {
    const full = fullEl()
    if (!full) return
    if (open) {
      if (!drawerShown.value) setX(-full.offsetWidth)
      drawerShown.value = true
      await nextTick()
      if (drag?.active) followDrag()
      else slideTo(0)
      return
    }
    if (narrow.value) slideAway()
  })

  async function slideAway() {
    const finished = await slideTo(-fullEl().offsetWidth)
    if (finished && !drawerOpen.value) drawerShown.value = false
  }

  // 变宽：抽屉直接变成固定的侧栏，不用滑
  watch(narrow, (value) => {
    if (value) return
    endDrag()
    drawerOpen.value = false
    drawerShown.value = false
    dropSlide()
    setX(0)
  })

  function toggle() {
    if (narrow.value) drawerOpen.value = !drawerOpen.value
    else setCompact(!compact.value)
  }

  // ---------- 触屏手势：窄栏上右滑拉出、侧栏或遮罩上左滑推回。窄屏跟手，宽屏直接展开 / 收起
  let drag = null

  function startDrag(event, opening) {
    if (event.pointerType !== 'touch' || !event.isPrimary) return
    endDrag()
    drag = {
      id: event.pointerId,
      el: event.currentTarget,
      x: event.clientX,
      y: event.clientY,
      dx: 0,
      base: 0,
      speed: 0,
      lastX: event.clientX,
      lastT: event.timeStamp,
      opening,
      active: false
    }
    window.addEventListener('pointermove', onDragMove, { passive: true })
    window.addEventListener('pointerup', onDragEnd, { passive: true })
    window.addEventListener('pointercancel', onDragEnd, { passive: true })
  }

  function onDragMove(event) {
    if (!drag || event.pointerId !== drag.id) return
    drag.dx = event.clientX - drag.x
    if (!drag.active) {
      const dy = Math.abs(event.clientY - drag.y)
      if (Math.hypot(drag.dx, dy) < 10) return
      // 竖着滑是滚动列表；方向反了也不管
      if (dy > Math.abs(drag.dx) || (drag.dx > 0) !== drag.opening) {
        endDrag()
        return
      }
      if (!narrow.value) {
        const { opening } = drag
        endDrag()
        setCompact(!opening)
        return
      }
      drag.active = true
      // 抓住这根手指：松手时不会误点到下面的导航项
      try { drag.el.setPointerCapture(event.pointerId) } catch (_) { /* 手指已经抬起 */ }
      // 从当前位置接着拖（收到一半又抓住时不会跳）
      drag.base = drawerShown.value ? currentX() : -fullEl().offsetWidth
      if (drag.opening) drawerOpen.value = true
    }
    const elapsed = event.timeStamp - drag.lastT
    if (elapsed > 0) {
      drag.speed = (event.clientX - drag.lastX) / elapsed
      drag.lastX = event.clientX
      drag.lastT = event.timeStamp
    }
    if (drawerShown.value) followDrag()
  }

  function followDrag() {
    const full = fullEl()
    if (!full) return
    dropSlide()
    setX(Math.max(-full.offsetWidth, Math.min(0, drag.base + drag.dx)))
  }

  function onDragEnd(event) {
    if (!drag || event.pointerId !== drag.id) return
    const { active, speed } = drag
    endDrag()
    if (!active || !drawerShown.value) return
    // 甩得快看方向，慢慢拖看过没过一半
    const open = Math.abs(speed) > 0.35 ? speed > 0 : currentX() > -fullEl().offsetWidth / 2
    // 状态没变时监听不会触发（比如收到一半又被抓住再松开），这里自己滑到位
    if (open !== drawerOpen.value) drawerOpen.value = open
    else if (open) slideTo(0)
    else slideAway()
  }

  function endDrag() {
    drag = null
    window.removeEventListener('pointermove', onDragMove)
    window.removeEventListener('pointerup', onDragEnd)
    window.removeEventListener('pointercancel', onDragEnd)
  }

  function onResize() {
    narrow.value = window.innerWidth < NARROW_WIDTH
  }

  onMounted(() => window.addEventListener('resize', onResize, { passive: true }))
  onUnmounted(() => {
    window.removeEventListener('resize', onResize)
    endDrag()
  })

  return { narrow, paneRail, paneExpanded, drawerOpen, drawerShown, toggle, closeDrawer, startDrag }
}
