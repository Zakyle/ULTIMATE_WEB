<template>
  <MissingFilesDialog v-model:show="show" :content-type="type" auto />
</template>

<script setup>
/**
 * 自动检查本地库里的失效文件，发现新的就弹出清理窗口（放在桌面版 / 移动版外壳里，全局一个）。
 * 检查时机：进入程序后、每 10 分钟、窗口重新获得焦点（最多 2 分钟一次）。
 * 关掉弹窗后同一批不再提醒，又有新的失效才再弹。磁盘没连上的不算（后端标了 offline）。
 * 正在看漫画、放视频或有别的弹窗时先等着。
 */
import { onBeforeUnmount, onMounted, ref, watch } from 'vue'
import { useRoute } from 'vue-router'
import { localLibraryApi } from '@/api/localLibrary'
import MissingFilesDialog from '@/components/library/MissingFilesDialog.vue'
import { nativeComics, nativeUi } from '@/runtime/iosNative'
import { useModeStore } from '@/stores'

const FIRST_CHECK_MS = 3000
const CHECK_INTERVAL_MS = 10 * 60 * 1000
const FOCUS_GAP_MS = 2 * 60 * 1000
const SHOW_RETRY_MS = 3000

const route = useRoute()
const modeStore = useModeStore()
const show = ref(false)
const type = ref('comic')

// 等着弹的：{ comic: [标识…], video: [标识…] }
const pending = {}
let checking = false
let lastCheckAt = 0
let firstTimer = 0
let checkTimer = 0
let showTimer = 0

const seenKey = (contentType) => `ultimate.missing.seen:${contentType}`

function readSeen(contentType) {
  try {
    return new Set(JSON.parse(localStorage.getItem(seenKey(contentType)) || '[]'))
  } catch (_) {
    return new Set()
  }
}

function writeSeen(contentType, marks) {
  try {
    localStorage.setItem(seenKey(contentType), JSON.stringify(marks))
  } catch (_) {
    // 存不下就下次再提醒，不影响功能
  }
}

// 视频又丢了几个分P，也算新的失效
const markOf = (item) => `${item.id}:${item.missing_episodes?.length || 0}`

async function check() {
  if (checking || show.value) return
  checking = true
  lastCheckAt = Date.now()
  try {
    for (const contentType of ['comic', 'video']) {
      const response = await localLibraryApi.listMissing(contentType, { silent: true })
      const marks = (response?.data?.items || []).filter((item) => !item.offline).map(markOf)
      const seen = readSeen(contentType)
      if (marks.some((mark) => !seen.has(mark))) pending[contentType] = marks
      else delete pending[contentType]
    }
  } catch (_) {
    // 没连上或没登录：下次再查
  } finally {
    checking = false
  }
  tryShow()
}

function busy() {
  if (document.visibilityState === 'hidden' || document.fullscreenElement) return true
  if (/Reader$/.test(String(route.name || ''))) return true
  if ([...document.querySelectorAll('video')].some((video) => !video.paused && !video.ended)) return true
  return [...document.querySelectorAll('[role="dialog"], .f-dialog, .van-popup, .missing-dialog')].some((el) => el.getClientRects().length > 0)
}

function tryShow() {
  if (show.value) return
  const types = modeStore.isVideoMode ? ['video', 'comic'] : ['comic', 'video']
  const next = types.find((item) => pending[item])
  if (!next || busy()) return
  type.value = next
  show.value = true
}

watch(show, (visible) => {
  if (visible) return
  if (pending[type.value]) writeSeen(type.value, pending[type.value])
  delete pending[type.value]
})

function onFocus() {
  if (Date.now() - lastCheckAt >= FOCUS_GAP_MS) void check()
}

onMounted(() => {
  // iOS App 的页面是原生的，网页藏在后面，弹了也看不到
  if (nativeUi || nativeComics) return
  firstTimer = window.setTimeout(check, FIRST_CHECK_MS)
  checkTimer = window.setInterval(check, CHECK_INTERVAL_MS)
  showTimer = window.setInterval(tryShow, SHOW_RETRY_MS)
  window.addEventListener('focus', onFocus)
})

onBeforeUnmount(() => {
  window.clearTimeout(firstTimer)
  window.clearInterval(checkTimer)
  window.clearInterval(showTimer)
  window.removeEventListener('focus', onFocus)
})
</script>
