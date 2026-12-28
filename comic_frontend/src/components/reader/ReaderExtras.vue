<template>
  <div class="reader-extras" @click.stop>
    <div v-if="readerPrefs.showPageNumber && !menuVisible && !panel && total > 0" class="reader-page-no">
      {{ page }} / {{ total }}<template v-if="bookmarked"> · 书签</template><template v-if="autoPlaying"> · 自动</template><template v-if="animatedLoading"> · 动图加载中</template>
    </div>

    <template v-if="panel === 'settings' || panel === 'thumbs'">
      <div class="reader-panel-mask" @click="$emit('update:panel', '')" />
      <section v-if="panel === 'settings'" class="reader-panel" role="dialog" aria-label="阅读设置">
        <header class="reader-panel-head">
          <strong>阅读设置</strong>
          <button type="button" class="reader-panel-link" @click="resetReaderPrefs">恢复默认</button>
          <button type="button" class="reader-panel-close" aria-label="关闭" @click="$emit('update:panel', '')"><UiIcon name="cross" /></button>
        </header>
        <div class="reader-tabs" role="tablist">
          <button
            v-for="(group, index) in READER_SCHEMA"
            :key="group.title"
            type="button"
            role="tab"
            :aria-selected="index === tab"
            :class="{ 'is-active': index === tab }"
            @click="tab = index"
          >{{ group.title }}</button>
        </div>
        <div class="reader-panel-body">
          <PrefList :items="READER_SCHEMA[tab].items" :values="readerPrefs" @change="setReaderPref" />
        </div>
      </section>

      <section v-else class="reader-panel reader-panel--thumbs" role="dialog" aria-label="页面缩略图">
        <header class="reader-panel-head">
          <strong>第 {{ page }} 页，共 {{ total }} 页</strong>
          <button type="button" class="reader-panel-close" aria-label="关闭" @click="$emit('update:panel', '')"><UiIcon name="cross" /></button>
        </header>
        <div v-if="canBookmark" class="reader-tabs" role="tablist">
          <button type="button" role="tab" :aria-selected="!onlyMarked" :class="{ 'is-active': !onlyMarked }" @click="onlyMarked = false">全部页</button>
          <button type="button" role="tab" :aria-selected="onlyMarked" :class="{ 'is-active': onlyMarked }" @click="onlyMarked = true">书签 {{ bookmarks.length }}</button>
        </div>
        <p v-if="onlyMarked && !bookmarks.length" class="reader-thumbs-empty">还没有书签。翻到想记住的那一页，点菜单上的书签按钮。</p>
        <div v-else ref="thumbsRef" class="reader-panel-body reader-thumbs">
          <div v-for="n in onlyMarked ? bookmarks : total" :key="n" class="reader-thumb-cell">
            <button
              type="button"
              class="reader-thumb"
              :class="{ 'is-current': n === page, 'is-marked': bookmarks.includes(n) }"
              :aria-label="`跳到第 ${n} 页`"
              @click="pick(n)"
            >
              <span class="reader-thumb-img"><img :src="thumbUrl(images[n - 1])" loading="lazy" decoding="async" alt="" /></span>
              <span class="reader-thumb-no">{{ n }}</span>
            </button>
            <button v-if="onlyMarked" type="button" class="reader-thumb-remove" :aria-label="`去掉第 ${n} 页的书签`" @click="emit('bookmark', n)"><UiIcon name="cross" /></button>
          </div>
        </div>
      </section>
    </template>
  </div>
</template>

<script setup>
import { UiIcon } from '@/components/ui'
import { nextTick, onBeforeUnmount, onMounted, ref, watch } from 'vue'
import PrefList from '@/components/settings/PrefList.vue'
import { READER_SCHEMA, readerPrefs, resetReaderPrefs, setReaderPref } from '@/composables/readerPrefs'

const props = defineProps({
  panel: { type: String, default: '' },
  menuVisible: Boolean,
  autoPlaying: Boolean,
  page: { type: Number, default: 1 },
  total: { type: Number, default: 0 },
  animatedLoading: Boolean,
  images: { type: Array, default: () => [] },
  canBookmark: Boolean,
  bookmarks: { type: Array, default: () => [] },
  bookmarked: Boolean
})
const emit = defineEmits(['update:panel', 'jump', 'bookmark'])

const tab = ref(0)
const thumbsRef = ref(null)
/** 缩略图只看有书签的 */
const onlyMarked = ref(false)

// 自己后端的图片可以要小图；第三方地址没有小图，直接用原图
function thumbUrl(url) {
  if (!url) return undefined
  return /\/v1\/(comic\/image|recommendation\/cache\/image)\?/.test(url) ? `${url}&thumb=1` : url
}

function pick(n) {
  emit('jump', n)
  emit('update:panel', '')
}

watch(() => props.panel, (panel) => {
  if (panel === 'thumbs') onlyMarked.value = false
  scrollToCurrent()
})
watch(onlyMarked, scrollToCurrent)

async function scrollToCurrent() {
  await nextTick()
  thumbsRef.value?.querySelector('.is-current')?.scrollIntoView({ block: 'center' })
}

// 面板打开时按键归面板：Esc 关闭，方向键不翻背后的页
function onKeydown(event) {
  if (!props.panel) return
  event.stopPropagation()
  if (event.key === 'Escape') {
    event.preventDefault()
    emit('update:panel', '')
  }
}

onMounted(() => document.addEventListener('keydown', onKeydown, true))
onBeforeUnmount(() => document.removeEventListener('keydown', onKeydown, true))
</script>

<style scoped>
/* 面板固定用深色，和阅读器的菜单一致，不跟随界面主题 */
.reader-extras {
  --text-primary: #f2f2f2;
  --text-secondary: #cfcfcf;
  --text-tertiary: #9a9a9a;
  --border-soft: rgba(255, 255, 255, 0.12);
  --van-switch-background: rgba(255, 255, 255, 0.28);
}

.reader-page-no {
  position: fixed;
  bottom: calc(6px + env(safe-area-inset-bottom, 0px));
  left: 50%;
  z-index: 950;
  transform: translateX(-50%);
  color: #fff;
  font-size: 12px;
  font-variant-numeric: tabular-nums;
  text-shadow: 0 0 2px #000, 0 0 4px rgba(0, 0, 0, 0.9);
  pointer-events: none;
}

.reader-panel-mask {
  position: fixed;
  inset: 0;
  z-index: 1200;
  background: rgba(0, 0, 0, 0.25);
}

.reader-panel {
  position: fixed;
  right: 0;
  bottom: 0;
  left: 0;
  z-index: 1201;
  display: flex;
  flex-direction: column;
  max-width: 640px;
  max-height: min(62vh, 560px);
  margin: 0 auto;
  padding-bottom: env(safe-area-inset-bottom, 0px);
  border-radius: var(--radius-lg) var(--radius-lg) 0 0;
  background: #1c1c1e;
  color: #f2f2f2;
  box-shadow: 0 -8px 30px rgba(0, 0, 0, 0.45);
}

.reader-panel--thumbs {
  max-width: 1000px;
  max-height: 78vh;
}

.reader-panel-head {
  display: flex;
  align-items: center;
  gap: 12px;
  padding: 12px 12px 8px 16px;
  font-size: 15px;
}

.reader-panel-head strong {
  flex: 1;
}

.reader-panel-link,
.reader-panel-close,
.reader-tabs button {
  border: 0;
  background: none;
  color: #cfcfcf;
  cursor: pointer;
}

.reader-panel-link {
  font-size: 13px;
}

.reader-panel-close {
  display: grid;
  place-items: center;
  width: 36px;
  height: 36px;
  font-size: 18px;
}

.reader-tabs {
  display: flex;
  flex: none;
  gap: 4px;
  padding: 0 12px;
  border-bottom: 1px solid var(--border-soft);
  overflow-x: auto;
}

.reader-tabs button {
  padding: 8px 12px;
  border-bottom: 2px solid transparent;
  font-size: 14px;
  white-space: nowrap;
}

.reader-tabs button.is-active {
  border-color: var(--brand-500);
  color: #fff;
  font-weight: 600;
}

.reader-panel-body {
  flex: 1 1 auto;
  min-height: 0;
  overflow-y: auto;
  overscroll-behavior: contain;
}

.reader-thumbs {
  display: grid;
  grid-template-columns: repeat(auto-fill, minmax(92px, 1fr));
  gap: 12px 10px;
  padding: 4px 16px 16px;
}

.reader-thumb-cell {
  position: relative;
}

.reader-thumbs-empty {
  margin: 0;
  padding: 40px 24px;
  color: var(--text-tertiary);
  font-size: 14px;
  text-align: center;
}

.reader-thumb-remove {
  position: absolute;
  top: 4px;
  left: 4px;
  display: grid;
  place-items: center;
  width: 28px;
  height: 28px;
  padding: 0;
  border: 0;
  border-radius: 50%;
  background: rgba(0, 0, 0, 0.66);
  color: #fff;
  font-size: 14px;
  cursor: pointer;
}

/* 有书签的页：右上角一条书签带 */
.reader-thumb.is-marked .reader-thumb-img::after {
  content: '';
  position: absolute;
  top: 0;
  right: 8px;
  width: 12px;
  height: 20px;
  background: #ffc83d;
  clip-path: polygon(0 0, 100% 0, 100% 100%, 50% 74%, 0 100%);
}

.reader-thumb {
  display: block;
  width: 100%;
  padding: 0;
  border: 0;
  background: none;
  color: #cfcfcf;
  font-size: 12px;
  text-align: center;
  cursor: pointer;
}

.reader-thumb-img {
  position: relative;
  display: block;
  aspect-ratio: 5 / 7;
  margin-bottom: 4px;
  overflow: hidden;
  border: 2px solid transparent;
  border-radius: var(--radius-xs);
  background: #2c2c2e;
}

.reader-thumb-img img {
  width: 100%;
  height: 100%;
  object-fit: cover;
  object-position: top;
}

.reader-thumb.is-current .reader-thumb-img {
  border-color: var(--brand-500);
}

.reader-thumb.is-current .reader-thumb-no {
  color: #fff;
  font-weight: 700;
}
</style>
