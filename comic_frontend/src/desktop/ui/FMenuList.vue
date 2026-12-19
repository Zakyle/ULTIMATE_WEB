<template>
  <div
    ref="listRef"
    class="f-menu"
    :class="{ measured }"
    role="menu"
    tabindex="-1"
    :style="style"
    @keydown="onKeydown"
    @contextmenu.prevent
  >
    <template v-for="(item, index) in items" :key="index">
      <div v-if="item.divider" class="f-menu__divider" role="separator" />
      <button
        v-else
        type="button"
        class="f-menu__item"
        :class="{ danger: item.danger, active: activeIndex === index, 'has-sub': item.children?.length }"
        role="menuitem"
        :aria-checked="item.checked === undefined ? undefined : Boolean(item.checked)"
        :aria-haspopup="item.children?.length ? 'menu' : undefined"
        :disabled="item.disabled"
        @pointerenter="onEnter(index, $event)"
        @click="activate(index, $event)"
      >
        <span v-if="hasCheck" class="f-menu__check f-glyph">{{ item.checked ? '' : '' }}</span>
        <i v-if="hasGlyph" class="f-glyph f-menu__glyph">{{ item.glyph || '' }}</i>
        <span class="f-menu__label">{{ item.label }}</span>
        <span v-if="item.shortcut" class="f-menu__shortcut">{{ item.shortcut }}</span>
        <i v-if="item.children?.length" class="f-glyph f-menu__chevron">&#xE76C;</i>
      </button>
    </template>
  </div>
  <FMenuList
    v-if="subIndex >= 0 && items[subIndex]?.children?.length"
    :key="subIndex"
    :items="items[subIndex].children"
    :anchor="subAnchor"
    side
    @close="$emit('close')"
    @back="closeSub(true)"
  />
</template>

<script setup>
import { computed, nextTick, onMounted, ref } from 'vue'

defineOptions({ name: 'FMenuList' })

const props = defineProps({
  items: { type: Array, required: true },
  // 右键菜单：鼠标位置；下拉菜单：按钮的位置；子菜单：父项的位置（side）
  point: { type: Object, default: null },
  anchor: { type: Object, default: null },
  root: { type: Boolean, default: false },
  side: { type: Boolean, default: false }
})
const emit = defineEmits(['close', 'back'])

const listRef = ref(null)
const measured = ref(false)
const style = ref({ left: '0px', top: '0px' })
const activeIndex = ref(-1)
const subIndex = ref(-1)
const subAnchor = ref(null)
let subTimer = 0

const hasGlyph = computed(() => props.items.some((item) => item.glyph))
const hasCheck = computed(() => props.items.some((item) => item.checked !== undefined))

const MARGIN = 8

function place() {
  const el = listRef.value
  if (!el) return
  const w = el.offsetWidth
  const h = el.offsetHeight
  const vw = window.innerWidth
  const vh = window.innerHeight
  let x
  let y
  if (props.point) {
    x = props.point.x
    y = props.point.y
    if (x + w > vw - MARGIN) x = Math.max(MARGIN, x - w)
    if (y + h > vh - MARGIN) y = Math.max(MARGIN, y - h)
  } else if (props.side && props.anchor) {
    x = props.anchor.right - 4
    if (x + w > vw - MARGIN) x = Math.max(MARGIN, props.anchor.left - w + 4)
    y = Math.min(props.anchor.top - 5, vh - h - MARGIN)
  } else if (props.anchor) {
    x = Math.min(props.anchor.left, vw - w - MARGIN)
    y = props.anchor.bottom + 4
    if (y + h > vh - MARGIN) y = Math.max(MARGIN, props.anchor.top - h - 4)
  } else {
    x = MARGIN
    y = MARGIN
  }
  style.value = { left: `${Math.max(MARGIN, x)}px`, top: `${Math.max(MARGIN, y)}px` }
  measured.value = true
}

function enabledIndexes() {
  return props.items.map((item, index) => (!item.divider && !item.disabled ? index : -1)).filter((i) => i >= 0)
}

function move(step) {
  const list = enabledIndexes()
  if (!list.length) return
  const pos = list.indexOf(activeIndex.value)
  const next = pos < 0 ? (step > 0 ? 0 : list.length - 1) : (pos + step + list.length) % list.length
  activeIndex.value = list[next]
  focusActive()
}

function focusActive() {
  nextTick(() => listRef.value?.querySelectorAll('.f-menu__item')[buttonPosition(activeIndex.value)]?.focus())
}

// items 里有分隔线，按钮的序号和 items 的序号不一样
function buttonPosition(index) {
  return props.items.slice(0, index).filter((item) => !item.divider).length
}

function openSub(index, el) {
  subAnchor.value = el.getBoundingClientRect()
  subIndex.value = index
}

function closeSub(refocus = false) {
  subIndex.value = -1
  if (refocus) {
    listRef.value?.focus()
    focusActive()
  }
}

function onEnter(index, event) {
  const item = props.items[index]
  activeIndex.value = item.disabled ? -1 : index
  clearTimeout(subTimer)
  const el = event.currentTarget
  // 悬停片刻再开 / 关子菜单，斜着移向子菜单时不会被经过的项打断
  subTimer = setTimeout(() => {
    if (item.children?.length && !item.disabled) openSub(index, el)
    else if (subIndex.value !== index) subIndex.value = -1
  }, 250)
}

function activate(index, event) {
  const item = props.items[index]
  if (!item || item.disabled || item.divider) return
  if (item.children?.length) {
    clearTimeout(subTimer)
    openSub(index, event.currentTarget)
    return
  }
  emit('close')
  // 菜单先关掉再执行，执行里弹对话框也不会被菜单挡住
  if (typeof item.onClick === 'function') setTimeout(() => item.onClick(), 0)
}

function onKeydown(event) {
  const key = event.key
  if (key === 'ArrowDown') move(1)
  else if (key === 'ArrowUp') move(-1)
  else if (key === 'Home') { activeIndex.value = -1; move(1) }
  else if (key === 'End') { activeIndex.value = -1; move(-1) }
  else if (key === 'Enter' || key === ' ') {
    if (activeIndex.value < 0) return
    const btn = listRef.value?.querySelectorAll('.f-menu__item')[buttonPosition(activeIndex.value)]
    activate(activeIndex.value, { currentTarget: btn })
  } else if (key === 'ArrowRight') {
    const item = props.items[activeIndex.value]
    if (!item?.children?.length) return
    const btn = listRef.value?.querySelectorAll('.f-menu__item')[buttonPosition(activeIndex.value)]
    openSub(activeIndex.value, btn)
  } else if (key === 'ArrowLeft' && props.side) emit('back')
  else if (key === 'Escape') {
    if (props.side) emit('back')
    else emit('close')
  } else if (key === 'Tab') emit('close')
  else return
  event.preventDefault()
  event.stopPropagation()
}

onMounted(async () => {
  place()
  // 量完位置才变可见，可见以后才能拿到焦点
  await nextTick()
  listRef.value?.focus({ preventScroll: true })
  // 子菜单用键盘打开时直接选中第一项
  if (props.side) move(1)
})
</script>

<style>
.f-menu {
  position: fixed;
  z-index: 3241;
  min-width: 200px;
  max-width: 360px;
  max-height: calc(100vh - 16px);
  padding: 4px;
  border: 1px solid var(--f-flyout-stroke);
  border-radius: var(--f-radius-overlay);
  background: var(--f-flyout);
  backdrop-filter: blur(30px) saturate(125%);
  box-shadow: var(--f-shadow-flyout);
  overflow-y: auto;
  outline: none;
  visibility: hidden;
}
.f-menu.measured {
  visibility: visible;
  animation: f-menu-in var(--f-normal) var(--f-ease);
}
@keyframes f-menu-in {
  from { opacity: 0; transform: translateY(-8px); }
}
.f-menu__item {
  display: flex;
  align-items: center;
  gap: 12px;
  width: 100%;
  height: 32px;
  padding: 0 12px;
  border: 0;
  border-radius: var(--f-radius-control);
  background: transparent;
  color: var(--f-text-1);
  font: 400 14px/20px var(--f-font);
  text-align: left;
  white-space: nowrap;
  cursor: default;
  outline: none;
}
.f-menu__item + .f-menu__item { margin-top: 2px; }
.f-menu__item.active:not(:disabled),
.f-menu__item:focus-visible { background: var(--f-subtle-hover); }
.f-menu__item:active:not(:disabled) { background: var(--f-subtle-pressed); color: var(--f-text-2); }
.f-menu__item:disabled { color: var(--f-text-disabled); }
.f-menu__item.danger:not(:disabled) { color: var(--f-danger); }
.f-menu__check { width: 12px; font-size: 12px; }
.f-menu__glyph { width: 16px; font-size: 16px; text-align: center; }
.f-menu__label { flex: 1; overflow: hidden; text-overflow: ellipsis; }
.f-menu__shortcut { margin-left: 24px; color: var(--f-text-2); font: 400 12px/16px var(--f-font-small); }
.f-menu__chevron { font-size: 12px; color: var(--f-text-2); }
.f-menu__divider { height: 1px; margin: 4px -4px; background: var(--f-divider); }
</style>
