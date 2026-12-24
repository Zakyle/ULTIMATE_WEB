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
      <!-- 文件夹同步、按 ID 导入、一次性导入合并为同一个入口，进去用选项卡区分 -->
      <van-cell title="导入" icon="add-o" to="/import" is-link label="文件夹自动同步 · ID 导入 · 一次性导入" />
      <van-cell title="任务中心" icon="clock-o" to="/import-tasks" is-link>
        <template #value>
          <van-tag v-if="activeTaskCount > 0" type="primary" round>
            {{ activeTaskCount }}
          </van-tag>
        </template>
      </van-cell>
    </van-cell-group>

    <van-cell-group class="mine-menu" inset>
      <van-cell title="数据库整理" icon="brush-o" to="/organize" is-link />
      <van-cell title="存储管理" icon="tosend" to="/storage" is-link />
      <van-cell title="备份与恢复" icon="replay" to="/backup" is-link />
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
      <van-cell
        v-if="isAndroidShell"
        title="App 更新"
        icon="upgrade"
        is-link
        :label="androidUpdateReady ? `现在是 ${androidUpdate.current}，电脑上有 ${androidUpdate.latest}` : `当前版本 ${androidUpdate.current}`"
        @click="checkAndroidUpdateNow"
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
import { showFailToast, showConfirmDialog, showSuccessToast } from '@/composables/vantFeedback'
import { useMinePage } from '@/composables/useMinePage'
import { androidUpdate, androidUpdateReady, checkAndroidUpdateNow } from '@/runtime/androidUpdate'

defineOptions({ name: 'MineMobile' })

const {
  nativeMine, desktopReady, isAndroidShell, isIosApp,
  connectedServer, switchServer,
  authEnabled, currentModeText,
  statCards, openStat, activeTaskCount, appVersionLabel, handleLogout
} = useMinePage({
  notify: (message, kind) => (kind === 'success' ? showSuccessToast(message) : showFailToast(message)),
  confirm: (options) => showConfirmDialog(options).then(() => true, () => false)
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
