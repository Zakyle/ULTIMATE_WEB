<template>
  <div class="mini-player">
    <VideoPlayer
      v-if="src"
      class="mini-player__video"
      :storage-key="storageKey"
      :media-title="title"
      mini-mode
      @element="attach"
    />
    <div v-else class="mini-player__empty">没有可播放的视频</div>
  </div>
</template>

<script setup>
// 桌面端置顶小窗：主窗口把当前视频的站内直链和进度键传过来，这里接着播放。
// 进度写进同源 localStorage，小窗关掉后主窗口按同一个 key 读回去。
import { onMounted } from 'vue'
import { useRoute } from 'vue-router'
import VideoPlayer from '@/components/video/VideoPlayer.vue'
import { hidesMedia } from '@/runtime/appLock'

const route = useRoute()

function safeSrc(value) {
  const text = String(value || '')
  // 只接受站内路径，避免被拼成任意外部地址
  return text.startsWith('/') && !text.startsWith('//') ? text : ''
}

const src = safeSrc(route.query.src)
const storageKey = String(route.query.key || '')
const title = String(route.query.title || '')
const startAt = Number(route.query.t) || 0

let attached = false
function attach(el) {
  if (!el || attached) return
  attached = true
  el.addEventListener('loadedmetadata', () => {
    if (startAt > 0 && Math.abs((el.currentTime || 0) - startAt) > 2) el.currentTime = startAt
    el.play().catch(() => {})
  }, { once: true })
  el.src = src
}

onMounted(() => {
  document.documentElement.classList.add('mini-player-page')
  // 没有单独给媒体信息时，系统的播放卡片显示网页标题
  if (title) document.title = hidesMedia.value ? 'Ultimate' : title
})
</script>

<style scoped>
.mini-player {
  position: fixed;
  inset: 0;
  background: #000;
  display: flex;
}

.mini-player__video {
  flex: 1;
  width: 100%;
  height: 100%;
}

.mini-player__empty {
  margin: auto;
  color: #aaa;
  font-size: 14px;
}
</style>
