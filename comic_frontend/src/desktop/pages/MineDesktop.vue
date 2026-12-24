<template>
  <div class="mg-page">
    <header class="mg-head">
      <h1 class="mg-head__title">管理</h1>
      <p class="mg-head__sub">{{ isVideoMode ? '视频库' : '漫画库' }} · 数量统计的是整个库</p>
    </header>

    <section class="mg-stats" aria-label="库统计">
      <button
        v-for="item in statCards"
        :key="item.key"
        v-tip="item.hint"
        type="button"
        class="mg-stat"
        :aria-label="`${item.label} ${item.value}，${item.hint}`"
        @click="openStat(item)"
      >
        <i class="f-glyph mg-stat__icon" aria-hidden="true">{{ STAT_GLYPHS[item.key] }}</i>
        <span class="mg-stat__value">{{ formatCount(item.value) }}</span>
        <span class="mg-stat__label">{{ item.label }}</span>
      </button>
    </section>

    <section class="f-settings-group">
      <h2 class="f-settings-group__title">内容</h2>
      <FSettingsCard glyph="&#xE8B5;" title="导入" description="文件夹自动同步、按 ID 导入、一次性导入" to="/import" />
      <FSettingsCard glyph="&#xE9F5;" title="任务中心" description="导入、下载、识图补全等后台任务的进度" to="/import-tasks">
        <span v-if="activeTaskCount > 0" class="mg-badge">{{ activeTaskCount }} 个进行中</span>
      </FSettingsCard>
      <FSettingsCard glyph="&#xEA99;" title="数据库整理" description="修复封面、按标题去重、补全书目信息、规范作者名和标签" to="/organize" />
      <FSettingsCard glyph="&#xEDA2;" title="存储管理" description="各模块占用、大文件排行，清理缓存" to="/storage" />
      <FSettingsCard glyph="&#xE777;" title="备份与恢复" description="自动备份库和进度，可以回到某个时间，也可以另存到别的硬盘" to="/backup" />
    </section>

    <section class="f-settings-group">
      <h2 class="f-settings-group__title">设置</h2>
      <FSettingsCard glyph="&#xE713;" title="系统设置" description="外观、列表、阅读器、播放器、检索与识图" to="/config" />
      <FSettingsCard glyph="&#xE71B;" title="第三方平台" description="搜索、导入和补全信息用到的平台插件" to="/config/third-party" />
      <FSettingsCard
        v-if="desktopReady"
        glyph="&#xE968;"
        title="服务设置"
        description="端口、手机和局域网访问、数据目录"
        to="/service-settings"
      />
    </section>

    <section v-if="authEnabled" class="f-settings-group">
      <h2 class="f-settings-group__title">账户</h2>
      <FSettingsCard glyph="&#xF3B1;" title="退出登录" :description="`当前在${currentModeText}，退出后进入隐私空间`" @click="handleLogout" />
    </section>

    <footer class="mg-about">
      <img class="mg-about__logo" :src="appIconUrl" alt="" draggable="false">
      <div>
        <p class="mg-about__name">Ultimate <span>{{ appVersionLabel }}</span></p>
        <p class="mg-about__note">个人漫画、视频内容管理小工具。为避免隐私泄露，不要部署在公网。</p>
        <p class="mg-about__note">开源地址：github.com/Mmmtttt/ULTIMATE_WEB</p>
      </div>
    </footer>
  </div>
</template>

<script setup>
// 原来的彩色应用图标（public/app-icon-192.png）
const appIconUrl = `${import.meta.env.BASE_URL || '/'}app-icon-192.png`
// 桌面版「管理」：库统计 + 各管理和设置入口。数据和操作在 useMinePage，和手机版共用。
import { useMinePage } from '@/composables/useMinePage'
import FSettingsCard from '@/desktop/ui/FSettingsCard.vue'
import { confirmDialog, toast, vTip } from '@/desktop/ui/overlays'

defineOptions({ name: 'MineDesktop' })

const STAT_GLYPHS = {
  count: '',
  read: '',
  tags: '',
  lists: '',
  favorites: '',
  trash: ''
}

const {
  desktopReady, isVideoMode, authEnabled, currentModeText,
  statCards, openStat, activeTaskCount, appVersionLabel, handleLogout
} = useMinePage({
  notify: toast,
  confirm: ({ title, message, confirmButtonText }) => confirmDialog(title, message, { primaryText: confirmButtonText || '确定' })
})

const formatCount = (value) => (typeof value === 'number' ? value.toLocaleString() : value)
</script>

<style scoped>
.mg-page {
  max-width: 1040px;
  padding-bottom: 48px;
}
.mg-head__title {
  margin: 0;
  color: var(--f-text-1);
  font: 600 28px/36px var(--f-font-display);
}
.mg-head__sub {
  margin: 2px 0 20px;
  color: var(--f-text-2);
  font: 400 13px/18px var(--f-font);
}

.mg-stats {
  display: grid;
  /* 宽屏一排六个；窄屏（竖着的平板）放不下就自动折成两排，数字和文字不再被挤成竖排 */
  grid-template-columns: repeat(auto-fit, minmax(150px, 1fr));
  gap: 8px;
  margin-bottom: 28px;
}
.mg-stat {
  display: grid;
  grid-template-columns: auto 1fr;
  grid-template-areas: 'icon value' 'icon label';
  align-items: center;
  column-gap: 12px;
  padding: 14px 16px;
  border: 1px solid var(--f-card-stroke);
  border-radius: var(--f-radius-overlay);
  background: var(--f-card);
  background-clip: padding-box;
  color: var(--f-text-1);
  text-align: left;
  cursor: default;
  transition: background var(--f-fast) var(--f-ease);
}
.mg-stat:hover { background: var(--f-card-hover); }
.mg-stat:active { background: var(--f-subtle-pressed); }
.mg-stat:focus-visible { outline: 2px solid var(--f-text-1); outline-offset: -2px; }
.mg-stat__icon {
  grid-area: icon;
  display: grid;
  place-items: center;
  width: 36px;
  height: 36px;
  border-radius: var(--f-radius-control);
  background: color-mix(in srgb, var(--f-accent) 14%, transparent);
  color: var(--f-accent);
  font-size: 18px;
}
.mg-stat__value {
  grid-area: value;
  font: 600 20px/26px var(--f-font-display);
  font-variant-numeric: tabular-nums;
}
.mg-stat__label {
  grid-area: label;
  color: var(--f-text-2);
  font: 400 12px/16px var(--f-font-small);
}

.mg-badge {
  padding: 1px 8px 2px;
  border-radius: 10px;
  background: var(--f-accent);
  color: var(--f-accent-text);
  font: 600 12px/16px var(--f-font-small);
}

.mg-about {
  display: flex;
  align-items: center;
  gap: 16px;
  margin-top: 36px;
  padding: 16px;
  border-radius: var(--f-radius-overlay);
  color: var(--f-text-2);
}
.mg-about__logo {
  flex: none;
  width: 44px;
  height: 44px;
  border-radius: 11px;
  box-shadow: 0 4px 12px rgb(214 51 108 / 0.25), 0 1px 3px rgb(0 0 0 / 0.12);
}
.mg-about__name {
  margin: 0;
  color: var(--f-text-1);
  font: 600 14px/20px var(--f-font);
}
.mg-about__name span { margin-left: 6px; color: var(--f-text-2); font-weight: 400; }
.mg-about__note {
  margin: 2px 0 0;
  font: 400 12px/16px var(--f-font-small);
}
</style>
