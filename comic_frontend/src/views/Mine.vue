<template>
  <!-- iOS App 里「我的」是原生的，网页这页留空 -->
  <div v-if="nativeMine" class="mine-native" />
  <div v-else class="mine-page">
    <div class="stats-overview">
      <div class="stats-grid">
        <button
          v-for="item in statCards"
          :key="item.key"
          type="button"
          class="stat-card"
          :title="item.hint"
          :aria-label="`${item.label} ${item.value}，${item.hint}`"
          @click="openStat(item)"
        >
          <!-- 纵向排列时自上而下必须是：图标 → 文字说明 → 数据，所以 DOM 顺序按此写，
               横向排版再靠 grid-template-areas 把数据放回说明上方。 -->
          <span class="stat-icon"><van-icon :name="item.icon" /></span>
          <span class="stat-label">{{ item.label }}</span>
          <span class="stat-value">{{ item.value }}</span>
          <van-icon name="arrow" class="stat-arrow" />
        </button>
      </div>
    </div>
    
    <van-cell-group class="mine-menu" inset>
      <!-- 本地导入、文件夹同步、按 ID 导入合并为同一个入口，进去用选项卡区分 -->
      <van-cell title="导入" icon="add-o" to="/import" is-link label="本地导入 · 文件夹自动同步 · ID 导入" />
      <van-cell title="任务中心" icon="clock-o" to="/import-tasks" is-link>
        <template #value>
          <van-tag v-if="activeTaskCount > 0" type="primary" round>
            {{ activeTaskCount }}
          </van-tag>
        </template>
      </van-cell>
    </van-cell-group>

    <van-cell-group class="mine-menu" inset>
      <van-cell title="数据同步" icon="share-o" to="/sync" is-link />
      <van-cell title="数据库整理" icon="brush-o" to="/organize" is-link />
      <van-cell title="存储管理" icon="tosend" to="/storage" is-link />
    </van-cell-group>

    <van-cell-group class="mine-menu" inset>
      <van-cell title="系统设置" icon="setting-o" to="/config" is-link />
      <!-- 原控制中心的服务配置，只有桌面端能改（要读写本机配置文件、重启服务） -->
      <van-cell
        v-if="desktopReady"
        title="服务设置"
        icon="cluster-o"
        to="/service-settings"
        is-link
        label="端口 · 手机 / 局域网访问 · 数据目录"
      />
      <!-- 安卓版、iOS 版连接的是电脑上的服务，这里换连别的电脑 -->
      <van-cell
        v-if="isAndroidShell || isIosApp"
        title="切换电脑"
        icon="exchange"
        is-link
        :label="connectedServer"
        @click="switchServer"
      />
    </van-cell-group>

    <van-cell-group v-if="authEnabled" class="mine-menu" inset>
      <van-cell title="退出登录" icon="logout" @click="handleLogout" is-link>
        <template #value>
          <span style="color: var(--text-tertiary); font-size: 13px;">{{ currentModeText }}</span>
        </template>
      </van-cell>
    </van-cell-group>
    
    <div class="about">
      <div class="about-card">
        <div class="about-meta">
          <p class="version">版本 {{ appVersionLabel }}</p>
          <p class="copyright">© 2026 Ultimate</p>
          <p class="mmmtttt">个人漫画电影内容管理小工具，为避免隐私泄露，禁止部署在公网</p>
          <p class="mmmtttt link-wrap">持续更新开源链接 https://github.com/Mmmtttt/ULTIMATE_WEB</p>
        </div>
      </div>
    </div>
    
  </div>
</template>

<script setup>
import { ref, computed, onMounted, watch } from 'vue'
import { onPageReturn } from '@/composables/useKeptPage'
import { useRouter } from 'vue-router'
import { useTagStore, useListStore, useModeStore, useImportTaskStore } from '@/stores'
import { useAuthStore } from '@/stores/auth'
import { showFailToast, showConfirmDialog, showSuccessToast } from 'vant'
import { useDevice } from '@/composables/useDevice'
import { comicApi, videoApi, historyApi } from '@/api'
import { desktopReady } from '@/runtime/desktopShell'
import { androidShellInfo, isAndroidShell, openAndroidConnect } from '@/runtime/androidShell'
import { iosPost, isIosApp } from '@/runtime/iosShell'
import { nativeMine } from '@/runtime/iosNative'

const connectedServer = isAndroidShell
  ? String(androidShellInfo().server || '').replace(/^https?:\/\//, '')
  : window.location.host

function switchServer() {
  if (isIosApp) iosPost('connect')
  else openAndroidConnect()
}
const router = useRouter()
const modeStore = useModeStore()
const authStore = useAuthStore()
const tagStore = useTagStore()
const listStore = useListStore()
const importTaskStore = useImportTaskStore()
const { isMobile } = useDevice()

const isVideoMode = computed(() => modeStore.isVideoMode)
const authEnabled = computed(() => authStore.enabled)
const currentModeText = computed(() => authStore.mode === 'normal' ? '正常空间' : '隐私空间')

// State

// Stats：全部是整个库的总数，不跟本地库当前页 / 筛选走。
// 内容数、历史数单独向后端要总数，不去读也不去改本地库的列表 store（那里只有当前页）。
const contentTotal = ref(null)
const historyTotal = ref(null)

const stats = computed(() => ({
  count: contentTotal.value === null ? '—' : contentTotal.value,
  read: historyTotal.value === null ? '—' : historyTotal.value,
  tags: isVideoMode.value ? tagStore.videoTags.length : tagStore.tags.length,
  lists: listStore.lists.length
}))

async function loadContentTotal() {
  const api = isVideoMode.value ? videoApi : comicApi
  try {
    const response = await api.getList({ paginate: true, page: 1, page_size: 1 })
    const data = response?.data
    const total = Array.isArray(data) ? data.length : Number(data?.total)
    contentTotal.value = Number.isFinite(total) ? total : null
  } catch (_) {
    contentTotal.value = null
  }
}

async function loadHistoryTotal() {
  try {
    const response = await historyApi.list(isVideoMode.value ? 'video' : 'comic')
    const data = response?.data
    const total = Number(data?.total ?? (Array.isArray(data?.items) ? data.items.length : NaN))
    historyTotal.value = Number.isFinite(total) ? total : null
  } catch (_) {
    historyTotal.value = null
  }
}

function loadGlobalStats() {
  loadContentTotal()
  loadHistoryTotal()
  loadTrashCount()
  tagStore.fetchTags(isVideoMode.value ? 'video' : 'comic')
}

const tagManagePath = '/tags'

const favoritesPath = computed(() => (
  isVideoMode.value ? '/list/list_favorites_video' : '/list/list_favorites_comic'
))

const favoritesCount = computed(() => {
  const list = listStore.favoritesList
  if (!list) return '—'
  return Number(isVideoMode.value ? (list.video_count || 0) : (list.comic_count || 0))
})

const trashCount = ref(null)

const statCards = computed(() => [
  { key: 'count', icon: 'photo-o', value: stats.value.count, label: '内容', to: '/library', hint: '进入本地库' },
  { key: 'read', icon: 'bookmark-o', value: stats.value.read, label: '历史', to: '/history', hint: '进入浏览历史' },
  { key: 'tags', icon: 'label-o', value: stats.value.tags, label: '标签', to: tagManagePath, hint: '进入标签管理' },
  { key: 'lists', icon: 'orders-o', value: stats.value.lists, label: '清单', to: '/lists', hint: '进入清单管理' },
  { key: 'favorites', icon: 'star-o', value: favoritesCount.value, label: '收藏', to: favoritesPath.value, hint: '进入收藏' },
  { key: 'trash', icon: 'delete-o', value: trashCount.value === null ? '—' : trashCount.value, label: '回收站', to: '/trash', hint: '进入回收站' }
])

async function loadTrashCount() {
  try {
    const api = isVideoMode.value ? videoApi : comicApi
    const response = await api.getTrashList()
    const data = response?.data
    const items = Array.isArray(data) ? data : (Array.isArray(data?.list) ? data.list : [])
    trashCount.value = items.length
  } catch (_) {
    trashCount.value = null
  }
}

function openStat(item) {
  if (!item?.to) return
  router.push(item.to)
}

const activeTaskCount = computed(() => importTaskStore.activeTaskCount)
const appVersionLabel = computed(() => String(import.meta.env.VITE_APP_VERSION || '0.0.0').trim() || '0.0.0')

async function handleLogout() {
  try {
    await showConfirmDialog({
      title: '退出登录',
      message: '确定退出登录吗？退出后将进入隐私空间。',
      confirmButtonText: '退出',
      cancelButtonText: '取消'
    })
  } catch (e) {
    // 用户取消
    return
  }

  try {
    await authStore.logout()
    showSuccessToast('已退出登录')
  } catch (e) {
    showFailToast('退出失败')
    return
  }

  // 跳转到登录页
  router.replace('/login')
}

// 从二级页面回来时更新数量
onPageReturn(() => {
  loadGlobalStats()
  listStore.fetchLists()
})

// Init
onMounted(() => {
  if (nativeMine) return
  loadGlobalStats()
  listStore.fetchLists()
  importTaskStore.fetchTasks()
})

watch(() => modeStore.currentMode, () => {
  loadGlobalStats()
})
</script>

<style scoped>
.mine-page {
  padding: 2px 0 20px;
}

.stats-overview {
  background: var(--surface-2);
  padding: 12px;
  margin: 12px 16px;
  border: 1px solid var(--border-soft);
  border-radius: var(--radius-lg);
  box-shadow: var(--shadow-sm);
}

.stats-grid {
  display: grid;
  grid-template-columns: repeat(3, minmax(0, 1fr));
  gap: 10px;
}

@media (min-width: 768px) {
  .stats-grid {
    grid-template-columns: repeat(6, minmax(0, 1fr));
  }
}

.stat-card {
  min-width: 0;
  min-height: 66px;
  border: 1px solid var(--border-soft);
  border-radius: var(--radius-lg);
  background: var(--surface-1);
  display: grid;
  grid-template-areas:
    "icon value"
    "icon label";
  grid-template-columns: auto minmax(0, 1fr);
  align-items: center;
  column-gap: 8px;
  padding: 10px;
  position: relative;
  appearance: none;
  -webkit-appearance: none;
  font: inherit;
  color: inherit;
  text-align: left;
  cursor: pointer;
  transition: border-color 0.18s ease, background-color 0.18s ease, transform 0.12s ease;
}

.stat-card:hover {
  border-color: rgb(var(--brand-rgb) / 0.45);
  background: var(--surface-3);
}

.stat-card:active {
  transform: scale(0.98);
}

.stat-card:focus-visible {
  outline: 2px solid var(--brand-500);
  outline-offset: 2px;
}

.stat-arrow {
  position: absolute;
  right: 8px;
  bottom: 8px;
  font-size: 11px;
  color: var(--text-tertiary);
  opacity: 0.5;
}

.stat-icon {
  grid-area: icon;
  width: 30px;
  height: 30px;
  display: inline-flex;
  align-items: center;
  justify-content: center;
  border-radius: var(--radius-md);
  background: rgb(var(--brand-rgb) / 0.12);
  color: var(--brand-600);
  font-size: 18px;
}

.stat-value {
  grid-area: value;
  color: var(--text-strong);
  font-size: 18px;
  font-weight: 800;
  line-height: 1.1;
}

.stat-label {
  grid-area: label;
  color: var(--text-secondary);
  font-size: 12px;
  white-space: nowrap;
}

.mine-menu {
  margin: 0 16px 12px;
  background: var(--surface-2);
  border: 1px solid var(--border-soft);
  border-radius: var(--radius-lg);
  overflow: hidden;
  box-shadow: var(--shadow-xs);
}

.mine-menu :deep(.van-cell) {
  background: transparent;
  min-height: 52px;
}

.mine-menu :deep(.van-cell__left-icon) {
  width: 30px;
  height: 30px;
  margin-right: 10px;
  display: inline-flex;
  align-items: center;
  justify-content: center;
  border-radius: var(--radius-md);
  background: rgb(var(--brand-rgb) / 0.12);
  color: var(--brand-600);
  font-size: 16px;
}

.about {
  padding: 16px 16px;
  color: var(--text-tertiary);
}

.about-card {
  width: 100%;
  padding: 16px;
  border: 1px solid var(--border-soft);
  border-radius: var(--radius-lg);
  background: var(--surface-2);
  box-shadow: var(--shadow-sm);
}

.about-meta {
  text-align: center;
}

.version {
  font-size: 14px;
  margin-bottom: 4px;
}

.copyright {
  font-size: 12px;
}

.mmmtttt {
  color: #969799;
  font-size: 12px;
}

.link-wrap {
  line-height: 1.6;
  word-break: break-all;
}

/* Panels & Dialogs */

@media (max-width: 767px) {
  .stats-overview {
    padding: 8px;
    border-radius: var(--radius-lg);
  }

  .stats-grid {
    gap: 6px;
  }

  .stat-card {
    min-height: 56px;
    /* 纵向排列时自上而下：图标 → 文字说明 → 数据 */
    grid-template-areas:
      "icon"
      "label"
      "value";
    grid-template-columns: 1fr;
    justify-items: center;
    row-gap: 3px;
    padding: 8px 4px;
  }

  .stat-icon {
    width: 24px;
    height: 24px;
    border-radius: var(--radius-sm);
    font-size: 14px;
  }

  .stat-value {
    font-size: 14px;
  }

  .stat-label {
    font-size: 11px;
  }

  .stats-overview,
  .mine-menu {
    margin-inline: 10px;
  }

  .about {
    padding: 12px 10px;
  }

}

</style>
