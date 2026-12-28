<template>
  <div class="rdc" :class="{ 'is-fullscreen': isFullscreen }" @click.stop>
    <!-- 顶部：返回、标题 / 章节、阅读方式和工具 -->
    <transition name="rdc-top">
      <header
        v-show="visible"
        class="rdc-bar rdc-top"
        @mouseenter="hovering = true"
        @mouseleave="hovering = false"
      >
        <FButton v-tip="'返回（Backspace）'" variant="subtle" glyph="&#xE72B;" aria-label="返回" @click="goBack" />
        <div class="rdc-title">
          <strong :title="title">{{ title || '漫画阅读' }}</strong>
          <span v-if="currentChapter">{{ currentChapter.title }}</span>
        </div>
        <div class="rdc-tools" role="toolbar" aria-label="阅读工具">
          <FButton
            v-tip="'翻页方式（V）'"
            variant="subtle"
            :glyph="pageMode === 'left_right' ? '&#xE8AB;' : '&#xE8CB;'"
            aria-label="翻页方式"
            @click="openModeMenu($event.currentTarget)"
          >{{ pageMode === 'left_right' ? '左右翻页' : '上下滚动' }}</FButton>
          <FButton
            v-tip="isSinglePageBrowsing ? '当前一次只看一页，点击改为连续浏览' : '当前连续浏览，点击改为一次只看一页'"
            variant="subtle"
            :glyph="isSinglePageBrowsing ? '&#xE7C3;' : '&#xE8A9;'"
            @click="toggleSinglePageBrowsing"
          >{{ isSinglePageBrowsing ? '单页' : '连续' }}</FButton>
          <FButton
            v-if="pageMode === 'left_right'"
            v-tip="doubleTip"
            variant="subtle"
            glyph="&#xE8A1;"
            :class="{ 'is-on': readerPrefs.doublePage }"
            :aria-pressed="readerPrefs.doublePage"
            @click="toggleDouble"
          >双页</FButton>
          <span class="rdc-sep" aria-hidden="true" />
          <FButton
            v-if="chapters.length > 1"
            v-tip="'目录（C）'"
            variant="subtle"
            glyph="&#xE8FD;"
            aria-label="目录"
            :class="{ 'is-on': panel === 'chapters' }"
            @click="togglePanel('chapters')"
          />
          <FButton
            v-tip="'缩略图（T）'"
            variant="subtle"
            glyph="&#xE8B9;"
            aria-label="缩略图"
            :class="{ 'is-on': panel === 'thumbs' }"
            @click="togglePanel('thumbs')"
          />
          <FButton
            v-if="canBookmark"
            v-tip="isBookmarked ? '去掉这一页的书签（B）' : '给这一页加书签（B）'"
            variant="subtle"
            class="f-btn--icon rdc-bookmark"
            :aria-label="isBookmarked ? '去掉这一页的书签' : '给这一页加书签'"
            :aria-pressed="isBookmarked"
            :class="{ 'is-on': isBookmarked }"
            @click="toggleBookmark()"
          ><svg viewBox="0 0 16 16" width="16" height="16" aria-hidden="true"><path d="M4.5 2h7a.8.8 0 0 1 .8.8v11L8 10.9l-4.3 2.9v-11a.8.8 0 0 1 .8-.8z" /></svg></FButton>
          <FButton
            v-tip="autoPlaying ? '停止自动阅读（A）' : '自动阅读（A）'"
            variant="subtle"
            :glyph="autoPlaying ? '&#xE769;' : '&#xE768;'"
            :aria-label="autoPlaying ? '停止自动阅读' : '自动阅读'"
            :class="{ 'is-on': autoPlaying }"
            @click="toggleAuto"
          />
          <FButton
            v-if="canFullscreen"
            v-tip="'全屏（F）'"
            variant="subtle"
            :glyph="isFullscreen ? '&#xE73F;' : '&#xE740;'"
            :aria-label="isFullscreen ? '退出全屏' : '全屏'"
            @click="toggleFullscreen"
          />
          <FButton
            v-tip="'阅读设置'"
            variant="subtle"
            glyph="&#xE713;"
            aria-label="阅读设置"
            :class="{ 'is-on': panel === 'settings' }"
            @click="togglePanel('settings')"
          />
        </div>
      </header>
    </transition>

    <!-- 底部：上一页、进度、下一页 -->
    <transition name="rdc-bottom">
      <footer
        v-show="visible && total > 0"
        class="rdc-bar rdc-bottom"
        @mouseenter="hovering = true"
        @mouseleave="hovering = false"
      >
        <FButton v-tip="prevTip" variant="subtle" :glyph="prevGlyph" aria-label="上一页" @click="prevPage" />
        <span class="rdc-page">{{ pageLabel }}</span>
        <div class="rdc-track">
          <i
            v-for="mark in total > 1 ? bookmarks : []"
            :key="mark"
            class="rdc-mark"
            :style="{ '--at': (mark - 1) / (total - 1) }"
            aria-hidden="true"
          />
          <input
            class="rdc-slider"
            type="range"
            min="1"
            :max="total"
            :value="page"
            :style="{ '--rdc-fill': `${total > 1 ? ((page - 1) / (total - 1)) * 100 : 100}%` }"
            aria-label="跳到页"
            @change="onSlide"
          >
        </div>
        <span class="rdc-page">{{ total }}</span>
        <FButton v-tip="nextTip" variant="subtle" :glyph="nextGlyph" aria-label="下一页" @click="nextPage" />
      </footer>
    </transition>

    <!-- 目录 -->
    <transition name="rdc-pane">
      <aside v-if="panel === 'chapters'" class="rdc-pane" role="dialog" aria-label="目录">
        <header class="rdc-pane__head">
          <strong>目录</strong>
          <span>{{ chapters.length }} 章</span>
          <FButton variant="subtle" glyph="&#xE711;" aria-label="关闭目录" @click="panel = ''" />
        </header>
        <ol ref="chapterListRef" class="rdc-chapters">
          <li v-for="(chapter, index) in chapters" :key="chapter.key">
            <button
              type="button"
              class="rdc-chapter"
              :class="{ 'is-current': currentChapter && currentChapter.key === chapter.key }"
              @click="jumpTo(chapter.start)"
            >
              <span class="rdc-chapter__no">{{ String(index + 1).padStart(2, '0') }}</span>
              <span class="rdc-chapter__title">{{ chapter.title }}</span>
              <span class="rdc-chapter__pages">{{ chapter.start === chapter.end ? chapter.start : `${chapter.start}-${chapter.end}` }}</span>
            </button>
          </li>
        </ol>
      </aside>
    </transition>
  </div>
</template>

<script setup>
// 桌面版阅读器的工具栏：顶部（返回、标题、翻页方式、目录 / 缩略图 / 自动 / 全屏 / 设置）和底部进度条。
// 鼠标移到窗口上下边缘时出现，停一会儿自动收起；缩略图和设置面板沿用 ReaderExtras。
import { computed, nextTick, onBeforeUnmount, onMounted, ref, watch } from 'vue'
import { useRouter } from 'vue-router'
import FButton from '@/desktop/ui/FButton.vue'
import { showMenu as showFluentMenu, vTip } from '@/desktop/ui/overlays'
import { supportsFullscreen } from '@/runtime/browser'
import { readerPrefs, setReaderPref } from '@/composables/readerPrefs'

const props = defineProps({
  reader: { type: Object, required: true },
  meta: { type: Object, default: () => ({}) }
})

const router = useRouter()
const canFullscreen = supportsFullscreen()

const {
  currentPage,
  totalPage,
  showMenu,
  pageMode,
  panel,
  autoPlaying,
  toggleAuto,
  isSinglePageBrowsing,
  toggleSinglePageBrowsing,
  togglePageMode,
  toggleFullscreen,
  jumpToPage,
  prevPage,
  nextPage,
  readerRoot,
  isDoublePage,
  currentPageLabel,
  canBookmark,
  bookmarks,
  isBookmarked,
  toggleBookmark
} = props.reader

const page = computed(() => Math.max(1, Math.round(currentPage.value || 1)))
const total = computed(() => totalPage.value || 0)
const title = computed(() => String(props.meta?.title || ''))

const chapters = computed(() => {
  const list = Array.isArray(props.meta?.chapters) ? props.meta.chapters : []
  return list.map((chapter, index) => {
    const start = Number(chapter?.start_page || 1)
    const end = Number(chapter?.end_page || start)
    return { key: chapter?.key || `${start}-${index}`, title: chapter?.title || `第${index + 1}章`, start, end }
  })
})
const currentChapter = computed(() => (chapters.value.length > 1 ? chapters.value.find((c) => page.value >= c.start && page.value <= c.end) || null : null))

// 左右翻页且从右往左读时，按钮箭头跟着反过来
const reversed = computed(() => pageMode.value === 'left_right' && Boolean(props.reader.isLeftRightReadingReversed?.value))
const prevGlyph = computed(() => (pageMode.value === 'left_right' ? (reversed.value ? '' : '') : ''))
const nextGlyph = computed(() => (pageMode.value === 'left_right' ? (reversed.value ? '' : '') : ''))
const prevTip = computed(() => (pageMode.value === 'left_right' ? '上一页（← / PageUp）' : '上一页（↑ / PageUp）'))
const nextTip = computed(() => (pageMode.value === 'left_right' ? '下一页（→ / 空格）' : '下一页（↓ / 空格）'))

const pageLabel = computed(() => currentPageLabel?.value || String(page.value))
const doubleTip = computed(() => {
  if (!readerPrefs.doublePage) return '双页并排（D）：一屏显示两页'
  if (isDoublePage?.value) return '关闭双页并排（D）'
  return '已开启双页，窗口太窄时自动改为一页'
})

// 双页只在单页浏览下生效，打开时顺手切到单页
function toggleDouble() {
  const next = !readerPrefs.doublePage
  setReaderPref('doublePage', next)
  if (next && !isSinglePageBrowsing.value) toggleSinglePageBrowsing()
}

function goBack() {
  router.back()
}

function jumpTo(target) {
  void jumpToPage(target, false, { reason: 'chapters' })
}

function onSlide(event) {
  const target = Number(event.target.value)
  if (target >= 1 && target <= total.value) void jumpToPage(target, false, { reason: 'slider' })
}

function togglePanel(name) {
  panel.value = panel.value === name ? '' : name
}

function openModeMenu(target) {
  const choose = (mode) => {
    if (pageMode.value !== mode) void togglePageMode()
  }
  showFluentMenu(target, [
    { label: '上下滚动', glyph: pageMode.value === 'up_down' ? '' : ' ', onClick: () => choose('up_down') },
    { label: '左右翻页', glyph: pageMode.value === 'left_right' ? '' : ' ', onClick: () => choose('left_right') }
  ])
}

// ---------- 全屏状态
const isFullscreen = ref(Boolean(document.fullscreenElement))
const onFullscreenChange = () => { isFullscreen.value = Boolean(document.fullscreenElement) }

// ---------- 工具栏自动显示 / 收起
const hovering = ref(false)
const visible = computed(() => showMenu.value || Boolean(panel.value))
const EDGE = 84
// 不全屏时阅读器在应用标题栏下面
const TITLEBAR_H = parseFloat(getComputedStyle(document.documentElement).getPropertyValue('--f-titlebar-h')) || 48
const IDLE_MS = 2400
let idleTimer = 0

function scheduleHide() {
  clearTimeout(idleTimer)
  idleTimer = setTimeout(() => {
    if (hovering.value || panel.value) return scheduleHide()
    showMenu.value = false
  }, IDLE_MS)
}

function onPointerMove(event) {
  if (event.pointerType && event.pointerType !== 'mouse') return
  const height = window.innerHeight
  const top = isFullscreen.value ? 0 : TITLEBAR_H
  if ((event.clientY >= top && event.clientY <= top + EDGE) || event.clientY >= height - EDGE) {
    if (!showMenu.value) showMenu.value = true
    scheduleHide()
  }
}

watch(showMenu, (value) => {
  if (value) scheduleHide()
})

// 打开目录时把当前章滚到中间
const chapterListRef = ref(null)
watch(panel, async (value) => {
  if (value !== 'chapters') return
  await nextTick()
  chapterListRef.value?.querySelector('.is-current')?.scrollIntoView({ block: 'center' })
})

// ---------- 额外快捷键（翻页、全屏、M 在阅读引擎里）
function onKeydown(event) {
  const tag = event.target?.tagName?.toLowerCase()
  if (tag === 'input' || tag === 'textarea' || event.target?.isContentEditable) return
  if (event.ctrlKey || event.metaKey || event.altKey) return
  const key = event.key.toLowerCase()
  if (key === 'escape' && panel.value) {
    event.preventDefault()
    panel.value = ''
  } else if (key === 't') {
    togglePanel('thumbs')
  } else if (key === 'c' && chapters.value.length > 1) {
    togglePanel('chapters')
  } else if (key === 'b') {
    if (!event.repeat) void toggleBookmark()
  } else if (key === 'a') {
    toggleAuto()
  } else if (key === 'd' && pageMode.value === 'left_right') {
    toggleDouble()
  } else if (key === 'v') {
    void togglePageMode()
  } else if (key === 'backspace') {
    event.preventDefault()
    goBack()
  }
}

onMounted(() => {
  window.addEventListener('pointermove', onPointerMove, { passive: true })
  window.addEventListener('keydown', onKeydown)
  document.addEventListener('fullscreenchange', onFullscreenChange)
  if (showMenu.value) scheduleHide()
})
onBeforeUnmount(() => {
  clearTimeout(idleTimer)
  window.removeEventListener('pointermove', onPointerMove)
  window.removeEventListener('keydown', onKeydown)
  document.removeEventListener('fullscreenchange', onFullscreenChange)
})

defineExpose({ readerRoot })
</script>

<style scoped>
.rdc-bar {
  position: absolute;
  left: 0;
  right: 0;
  z-index: 30;
  display: flex;
  align-items: center;
  gap: 8px;
  padding: 8px 12px;
  color: #fff;
  background: rgba(32, 32, 32, 0.82);
  backdrop-filter: blur(24px) saturate(140%);
  -webkit-backdrop-filter: blur(24px) saturate(140%);
  font: 400 14px/20px var(--f-font);
  /* 深色背景上的按钮配色 */
  --f-text-1: #fff;
  --f-text-2: rgba(255, 255, 255, 0.786);
  --f-subtle-hover: rgba(255, 255, 255, 0.0605);
  --f-subtle-pressed: rgba(255, 255, 255, 0.0419);
}
.rdc-top { top: var(--f-titlebar-h, 48px); border-bottom: 1px solid rgba(255, 255, 255, 0.08); }
.rdc-bottom {
  bottom: 16px;
  left: 50%;
  right: auto;
  width: min(720px, calc(100% - 48px));
  transform: translateX(-50%);
  border: 1px solid rgba(255, 255, 255, 0.08);
  border-radius: 8px;
  box-shadow: 0 8px 16px rgba(0, 0, 0, 0.26);
}

.rdc-title {
  display: flex;
  flex: 1;
  min-width: 0;
  align-items: baseline;
  gap: 10px;
}
.rdc-title strong {
  overflow: hidden;
  white-space: nowrap;
  text-overflow: ellipsis;
  font: 600 14px/20px var(--f-font);
}
.rdc-title span {
  flex: none;
  color: rgba(255, 255, 255, 0.6);
  font-size: 12px;
}

.rdc-tools { display: flex; align-items: center; gap: 2px; }
.rdc-tools :deep(.f-btn.is-on) { background: rgba(255, 255, 255, 0.0837); color: var(--f-accent-light, #99ebff); }
.rdc-bookmark svg { display: block; fill: none; stroke: currentColor; stroke-width: 1.1; stroke-linejoin: round; }
.rdc-tools :deep(.rdc-bookmark.is-on) { color: #ffc83d; }
.rdc-bookmark.is-on svg { fill: currentColor; }
.rdc-sep { width: 1px; height: 20px; margin: 0 6px; background: rgba(255, 255, 255, 0.14); }

.rdc-page {
  min-width: 28px;
  color: rgba(255, 255, 255, 0.786);
  font: 400 12px/16px var(--f-font);
  text-align: center;
  font-variant-numeric: tabular-nums;
}

.rdc-track { position: relative; display: flex; flex: 1; margin: 0 4px; }
/* 书签在进度条上的位置；滑块宽 20，两头各留半个 */
.rdc-mark {
  position: absolute;
  top: -3px;
  left: calc(10px + var(--at) * (100% - 20px));
  width: 3px;
  height: 7px;
  border-radius: 1.5px;
  background: #ffc83d;
  transform: translateX(-50%);
  pointer-events: none;
}
.rdc-slider {
  --rdc-fill: 0%;
  flex: 1;
  height: 20px;
  margin: 0;
  background: transparent;
  appearance: none;
  -webkit-appearance: none;
  cursor: default;
}
.rdc-slider::-webkit-slider-runnable-track {
  height: 4px;
  border-radius: 2px;
  background: linear-gradient(to right, var(--f-accent-light, #99ebff) var(--rdc-fill), rgba(255, 255, 255, 0.54) var(--rdc-fill));
}
.rdc-slider::-webkit-slider-thumb {
  width: 20px;
  height: 20px;
  margin-top: -8px;
  border: 1px solid rgba(255, 255, 255, 0.1);
  border-radius: 50%;
  background: radial-gradient(circle, var(--f-accent-light, #99ebff) 0 5px, #454545 6px);
  -webkit-appearance: none;
  transition: background 120ms;
}
.rdc-slider:hover::-webkit-slider-thumb { background: radial-gradient(circle, var(--f-accent-light, #99ebff) 0 6px, #454545 7px); }
.rdc-slider:focus-visible { outline: 2px solid #fff; outline-offset: 2px; border-radius: 4px; }

.is-fullscreen .rdc-top { top: 0; }
.is-fullscreen .rdc-pane { top: 60px; }
.rdc-pane {
  position: absolute;
  top: calc(var(--f-titlebar-h, 48px) + 60px);
  right: 12px;
  bottom: 84px;
  z-index: 31;
  display: flex;
  flex-direction: column;
  width: 320px;
  border: 1px solid rgba(255, 255, 255, 0.08);
  border-radius: 8px;
  color: #fff;
  background: rgba(32, 32, 32, 0.92);
  backdrop-filter: blur(24px);
  -webkit-backdrop-filter: blur(24px);
  box-shadow: 0 8px 16px rgba(0, 0, 0, 0.26);
  --f-text-1: #fff;
  --f-subtle-hover: rgba(255, 255, 255, 0.0605);
}
.rdc-pane__head {
  display: flex;
  align-items: center;
  gap: 8px;
  padding: 8px 8px 8px 16px;
  border-bottom: 1px solid rgba(255, 255, 255, 0.08);
}
.rdc-pane__head strong { font: 600 14px/20px var(--f-font); }
.rdc-pane__head span { flex: 1; color: rgba(255, 255, 255, 0.6); font-size: 12px; }
.rdc-chapters { flex: 1; margin: 0; padding: 4px; overflow: auto; list-style: none; }
.rdc-chapter {
  position: relative;
  display: flex;
  align-items: center;
  gap: 10px;
  width: 100%;
  min-height: 36px;
  padding: 6px 10px;
  border: 0;
  border-radius: 4px;
  background: transparent;
  color: rgba(255, 255, 255, 0.9);
  font: 400 14px/20px var(--f-font);
  text-align: left;
  cursor: default;
}
.rdc-chapter:hover { background: rgba(255, 255, 255, 0.0605); }
.rdc-chapter.is-current { background: rgba(255, 255, 255, 0.0837); color: #fff; }
.rdc-chapter.is-current::before {
  content: '';
  position: absolute;
  left: 0;
  top: 50%;
  width: 3px;
  height: 16px;
  border-radius: 2px;
  background: var(--f-accent-light, #99ebff);
  transform: translateY(-50%);
}
.rdc-chapter__no { color: rgba(255, 255, 255, 0.5); font-size: 12px; font-variant-numeric: tabular-nums; }
.rdc-chapter__title { flex: 1; min-width: 0; overflow: hidden; white-space: nowrap; text-overflow: ellipsis; }
.rdc-chapter__pages { color: rgba(255, 255, 255, 0.5); font-size: 12px; }

.rdc-top-enter-active, .rdc-top-leave-active,
.rdc-bottom-enter-active, .rdc-bottom-leave-active,
.rdc-pane-enter-active, .rdc-pane-leave-active { transition: opacity 167ms cubic-bezier(0, 0, 0, 1), transform 250ms cubic-bezier(0, 0, 0, 1); }
.rdc-top-enter-from, .rdc-top-leave-to { opacity: 0; transform: translateY(-8px); }
.rdc-bottom-enter-from, .rdc-bottom-leave-to { opacity: 0; transform: translate(-50%, 8px); }
.rdc-pane-enter-from, .rdc-pane-leave-to { opacity: 0; transform: translateX(16px); }
</style>
