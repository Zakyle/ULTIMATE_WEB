<template>
  <div class="storage-page desktop-page-shell">
    <van-nav-bar
      title="存储管理"
      left-text="返回"
      left-arrow
      @click-left="$router.back()"
    >
      <template #right>
        <van-button size="small" plain class="refresh-btn" :loading="loading" @click="loadOverview">
          刷新
        </van-button>
      </template>
    </van-nav-bar>

    <main class="storage-shell">
      <section class="overview-card">
        <div class="overview-copy">
          <p class="eyebrow">占用空间</p>
          <h1>{{ total.size_label || '0 B' }}</h1>
          <p class="overview-desc">
            共 {{ total.file_count || 0 }} 个文件：data 目录 {{ total.data_size_label || total.size_label || '0 B' }}，
            引用的原文件 {{ total.soft_ref_size_label || '0 B' }}<template v-if="total.program_size_bytes">，程序与桌面端 {{ total.program_size_label }}</template>。引用的原文件只统计，不会被存储管理删除。
          </p>
        </div>

        <div class="donut-wrap" aria-label="存储占比">
          <div class="storage-donut" :style="donutStyle">
            <div class="donut-core">
              <span>{{ moduleCount }}</span>
              <small>模块</small>
            </div>
          </div>
        </div>

        <div class="overview-facts">
          <div class="fact">
            <span>本地内容</span>
            <strong>{{ localContentSizeLabel }}</strong>
          </div>
          <div class="fact">
            <span>可清理缓存</span>
            <strong>{{ clearableSizeLabel }}</strong>
          </div>
          <div v-if="disk.total_bytes" class="fact" :title="`data 目录所在磁盘，共 ${disk.total_label}`">
            <span>磁盘剩余</span>
            <strong>{{ disk.free_label }}</strong>
          </div>
        </div>
      </section>

      <section v-if="notes.length > 0" class="notice-card">
        <van-icon name="info-o" />
        <div>
          <p v-for="note in notes" :key="note">{{ note }}</p>
        </div>
      </section>

      <van-skeleton v-if="loading && modules.length === 0" title :row="8" class="storage-skeleton" />

      <section v-else class="module-section">
        <div class="section-heading">
          <div>
            <h2>分模块管理</h2>
          </div>
          <span>按真实目录统计</span>
        </div>

        <div class="module-grid">
          <article
            v-for="module in modules"
            :key="module.key"
            class="module-card"
            :class="{ clearable: module.clearable }"
          >
            <div class="module-top">
              <span class="module-dot" :style="{ background: module.color }"></span>
              <span class="module-percent">{{ modulePercent(module) }}</span>
            </div>
            <h3>{{ module.label }}</h3>
            <strong>{{ module.size_label }}</strong>
            <p>{{ module.description }}</p>
            <div v-if="Array.isArray(module.breakdown) && module.breakdown.length" class="module-breakdown">
              <div class="breakdown-bar" aria-hidden="true">
                <span
                  v-for="part in module.breakdown"
                  :key="part.key"
                  :class="`breakdown-bar__${part.key}`"
                  :style="{ width: breakdownPercent(module, part) }"
                />
              </div>
              <div
                v-for="part in module.breakdown"
                :key="part.key"
                class="breakdown-row"
                :title="part.hint"
              >
                <span class="breakdown-dot" :class="`breakdown-dot__${part.key}`" />
                <span class="breakdown-label">{{ part.label }}</span>
                <span class="breakdown-hint">{{ part.file_count || 0 }} 文件</span>
                <strong class="breakdown-size">{{ part.size_label }}</strong>
              </div>
            </div>
            <div class="module-footer">
              <span>{{ module.file_count || 0 }} 文件</span>
              <van-button
                v-if="module.clearable"
                size="small"
                plain
                type="danger"
                :loading="clearingType === module.cache_type"
                @click="confirmClearModule(module)"
              >
                清理
              </van-button>
              <van-button
                v-else-if="moduleRoute(module)"
                size="small"
                plain
                type="primary"
                @click="goModule(module)"
              >
                查看
              </van-button>
            </div>
          </article>
        </div>
      </section>

      <section class="ranking-section">
        <div class="section-heading">
          <div>
            <h2>大文件排行</h2>
          </div>
          <van-button size="small" plain type="primary" :loading="rankingLoading" @click="loadActiveRanking">
            查询排行
          </van-button>
        </div>

        <div class="ranking-tabs">
          <button
            v-for="tab in rankingTabs"
            :key="tab.key"
            type="button"
            :class="{ active: activeRanking === tab.key }"
            @click="activeRanking = tab.key"
          >
            <span>{{ tab.label }}</span>
            <small>{{ tab.count }}</small>
          </button>
        </div>

        <div class="ranking-card">
          <div v-if="rankingLoading" class="ranking-empty">
            正在扫描当前分类，请稍候…
          </div>

          <div v-else-if="!isActiveRankingLoaded" class="ranking-empty">
            点击「查询排行」后再扫描当前分类，避免进入页面时卡顿
          </div>

          <div v-else-if="activeRankingItems.length === 0" class="ranking-empty">
            暂无可统计的本地文件
          </div>

          <template v-else>
            <button
              v-for="(item, index) in activeRankingItems"
              :key="`${item.source}-${item.content_type}-${item.id}`"
              type="button"
              class="ranking-row"
              @click="goRankingItem(item)"
            >
              <span class="rank-index">{{ String(index + 1).padStart(2, '0') }}</span>
              <span class="rank-main">
                <strong>{{ item.title || item.id }}</strong>
                <small>
                  <template v-if="item.content_type === 'file'">
                    {{ item.relative_path || item.id }}
                  </template>
                  <template v-else>
                    {{ item.file_count || 0 }} 文件
                  </template>
                  <template v-if="item.path_kind"> · {{ item.path_kind }}</template>
                  <template v-if="item.is_soft_ref"> · 含引用的原文件</template>
                </small>
              </span>
              <span class="rank-size">{{ item.size_label }}</span>
              <van-icon v-if="item.content_type !== 'file'" name="arrow" />
            </button>
          </template>
        </div>
      </section>
    </main>
  </div>
</template>

<script setup>
import { closeToast, showConfirmDialog, showFailToast, showLoadingToast, showSuccessToast } from '@/composables/vantFeedback'
import { useStorageManage } from '@/composables/useStorageManage'

defineOptions({ name: 'StorageManageMobile' })

const {
  loading, rankingLoading, activeRanking, clearingType,
  total, disk, modules, notes, moduleCount, rankingTabs, activeRankingItems, isActiveRankingLoaded,
  donutStyle, localContentSizeLabel, clearableSizeLabel,
  breakdownPercent, modulePercent, moduleRoute, goModule, goRankingItem,
  loadOverview, loadActiveRanking, confirmClearModule
} = useStorageManage({
  notify: (message, kind) => (kind === 'success' ? showSuccessToast(message) : showFailToast(message)),
  confirm: (options) => showConfirmDialog(options).then(() => true, () => false),
  showBusy: (message) => showLoadingToast({ message, forbidClick: true, duration: 0 }),
  hideBusy: () => closeToast()
})
</script>

<style scoped>
.module-breakdown {
  display: grid;
  gap: 6px;
  margin: 4px 0 10px;
}

.breakdown-bar {
  display: flex;
  height: 6px;
  overflow: hidden;
  border-radius: var(--radius-full);
  background: var(--surface-sunken, rgba(127, 127, 127, 0.16));
}

.breakdown-bar span {
  height: 100%;
}

.breakdown-bar__hard_link,
.breakdown-dot__hard_link {
  background: var(--brand-500, #3b6cf6);
}

.breakdown-bar__soft_link,
.breakdown-dot__soft_link {
  background: #f59a22;
}

.breakdown-bar__trash,
.breakdown-dot__trash {
  background: var(--text-tertiary);
}

.breakdown-row {
  display: grid;
  grid-template-columns: 8px auto minmax(0, 1fr) auto;
  align-items: center;
  gap: 8px;
  font-size: 13px;
}

.breakdown-dot {
  width: 8px;
  height: 8px;
  border-radius: 50%;
}

.breakdown-label {
  color: var(--text-primary);
  font-weight: 600;
}

.breakdown-hint {
  overflow: hidden;
  color: var(--text-tertiary);
  white-space: nowrap;
  text-overflow: ellipsis;
}

.breakdown-size {
  color: var(--text-strong);
  font-size: 13px;
  font-weight: 700;
  font-variant-numeric: tabular-nums;
}

.storage-page {
  min-height: 95vh;
  min-height: 95dvh;
  background: transparent;
  color: var(--text-primary);
  padding-bottom: 24px;
}

.storage-page :deep(.van-nav-bar) {
  background: var(--nav-bg);
  border-bottom: 1px solid var(--border-soft);
}

.refresh-btn {
  border-radius: var(--radius-full);
  background: var(--plain-btn-bg);
}

.storage-shell {
  width: 100%;
  padding: clamp(14px, 2vw, 28px);
}

.overview-card,
.notice-card,
.module-card,
.ranking-card {
  background: var(--surface-2);
  border: 1px solid var(--border-soft);
  box-shadow: var(--shadow-sm);
  backdrop-filter: blur(14px);
}

.overview-card {
  position: relative;
  overflow: hidden;
  display: grid;
  grid-template-columns: minmax(0, 1fr) auto minmax(190px, 0.42fr);
  gap: clamp(18px, 3vw, 36px);
  align-items: center;
  border-radius: var(--radius-xl);
  padding: clamp(22px, 4vw, 42px);
}

.overview-card::before {
  content: "";
  position: absolute;
  inset: -35% -18% auto auto;
  width: 360px;
  height: 360px;
  border-radius: 50%;
  background: radial-gradient(circle, rgb(var(--brand-rgb) / 0.24), transparent 68%);
  pointer-events: none;
}

.eyebrow {
  margin: 0 0 8px;
  font-size: 11px;
  letter-spacing: 0.16em;
  color: var(--brand-600);
  font-weight: 800;
}

.overview-copy h1 {
  margin: 0;
  color: var(--text-strong);
  font-family: var(--font-display);
  font-size: clamp(34px, 7vw, 68px);
  line-height: 0.94;
}

.overview-desc {
  max-width: 520px;
  margin: 16px 0 0;
  color: var(--text-secondary);
  line-height: 1.75;
  font-size: 14px;
}

.donut-wrap {
  display: grid;
  place-items: center;
}

.storage-donut {
  position: relative;
  width: clamp(164px, 22vw, 240px);
  aspect-ratio: 1;
  border-radius: 50%;
  box-shadow:
    inset 0 0 0 1px rgba(255, 255, 255, 0.24),
    0 22px 44px rgba(20, 42, 81, 0.16);
  animation: donutIn 560ms var(--ease-standard) both;
}

.storage-donut::after {
  content: "";
  position: absolute;
  inset: 16%;
  border-radius: 50%;
  background: var(--surface-1);
  border: 1px solid var(--border-soft);
  box-shadow: inset 0 10px 24px rgba(22, 39, 68, 0.08);
}

.donut-core {
  position: absolute;
  inset: 0;
  z-index: 1;
  display: grid;
  place-items: center;
  align-content: center;
  color: var(--text-strong);
}

.donut-core span {
  font-size: 36px;
  font-weight: 900;
  line-height: 1;
}

.donut-core small {
  margin-top: 5px;
  color: var(--text-tertiary);
  font-size: 12px;
}

.overview-facts {
  display: grid;
  gap: 12px;
}

.fact {
  padding: 16px;
  border-radius: var(--radius-lg);
  border: 1px solid var(--border-soft);
  background: linear-gradient(145deg, rgba(255, 255, 255, 0.24), rgb(var(--brand-rgb) / 0.08));
}

.fact span {
  display: block;
  color: var(--text-tertiary);
  font-size: 12px;
  margin-bottom: 6px;
}

.fact strong {
  color: var(--text-strong);
  font-size: 18px;
}

.notice-card {
  display: flex;
  gap: 12px;
  margin-top: 16px;
  padding: 14px 16px;
  border-radius: var(--radius-lg);
  color: var(--text-secondary);
  line-height: 1.6;
}

.notice-card .van-icon {
  margin-top: 3px;
  color: var(--brand-600);
}

.notice-card p {
  margin: 0;
  font-size: 13px;
}

.storage-skeleton,
.module-section,
.ranking-section {
  margin-top: 28px;
}

.section-heading {
  display: flex;
  align-items: end;
  justify-content: space-between;
  gap: 16px;
  margin-bottom: 14px;
}

.section-heading h2 {
  margin: 0;
  color: var(--text-strong);
  font-size: 20px;
}

.section-heading span {
  color: var(--text-tertiary);
  font-size: 13px;
}

.module-grid {
  display: grid;
  grid-template-columns: repeat(3, minmax(0, 1fr));
  gap: 14px;
}

.module-card {
  display: flex;
  flex-direction: column;
  min-height: 210px;
  border-radius: var(--radius-xl);
  padding: 18px;
  transition:
    transform var(--motion-base) var(--ease-standard),
    box-shadow var(--motion-base) var(--ease-standard),
    border-color var(--motion-base) var(--ease-standard);
}

.module-card:hover {
  transform: translateY(-3px);
  border-color: var(--border-strong);
  box-shadow: var(--shadow-md);
}

.module-top,
.module-footer {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 12px;
}

.module-dot {
  width: 12px;
  height: 12px;
  border-radius: 50%;
  box-shadow: 0 0 0 6px rgb(var(--brand-rgb) / 0.08);
}

.module-percent {
  color: var(--text-tertiary);
  font-size: 12px;
  font-weight: 700;
}

.module-card h3 {
  margin: 18px 0 8px;
  color: var(--text-strong);
  font-size: 18px;
}

.module-card > strong {
  color: var(--text-strong);
  font-size: 24px;
  letter-spacing: -0.03em;
}

.module-card p {
  flex: 1;
  margin: 10px 0 18px;
  color: var(--text-secondary);
  font-size: 13px;
  line-height: 1.6;
}

.module-footer span {
  color: var(--text-tertiary);
  font-size: 12px;
}

.ranking-tabs {
  display: grid;
  grid-template-columns: repeat(4, 1fr);
  gap: 10px;
  margin-bottom: 12px;
}

.ranking-tabs button {
  border: 1px solid var(--border-soft);
  border-radius: var(--radius-lg);
  background: var(--surface-2);
  color: var(--text-secondary);
  padding: 12px 14px;
  text-align: left;
  cursor: pointer;
  transition:
    border-color var(--motion-base) var(--ease-standard),
    background var(--motion-base) var(--ease-standard),
    color var(--motion-base) var(--ease-standard);
}

.ranking-tabs button.active {
  border-color: rgb(var(--brand-rgb) / 0.5);
  background: linear-gradient(135deg, rgb(var(--brand-rgb) / 0.18), rgba(0, 168, 117, 0.08));
  color: var(--text-strong);
}

.ranking-tabs span,
.ranking-tabs small {
  display: block;
}

.ranking-tabs span {
  font-weight: 800;
}

.ranking-tabs small {
  margin-top: 4px;
  color: var(--text-tertiary);
}

.ranking-card {
  overflow: hidden;
  border-radius: var(--radius-xl);
}

.ranking-empty {
  padding: 34px 18px;
  text-align: center;
  color: var(--text-tertiary);
}

.ranking-row {
  width: 100%;
  display: grid;
  grid-template-columns: auto minmax(0, 1fr) auto auto;
  align-items: center;
  gap: 14px;
  padding: 15px 18px;
  border: 0;
  border-bottom: 1px solid var(--border-soft);
  background: transparent;
  color: inherit;
  text-align: left;
  cursor: pointer;
}

.ranking-row:last-child {
  border-bottom: 0;
}

.ranking-row:hover {
  background: rgb(var(--brand-rgb) / 0.08);
}

.rank-index {
  width: 34px;
  height: 34px;
  display: grid;
  place-items: center;
  border-radius: var(--radius-md);
  background: var(--surface-3);
  color: var(--brand-600);
  font-weight: 900;
  font-size: 12px;
}

.rank-main {
  min-width: 0;
}

.rank-main strong,
.rank-main small {
  display: block;
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}

.rank-main strong {
  color: var(--text-strong);
  font-size: 14px;
}

.rank-main small {
  margin-top: 4px;
  color: var(--text-tertiary);
  font-size: 12px;
}

.rank-size {
  color: var(--text-strong);
  font-weight: 900;
  white-space: nowrap;
}

@keyframes donutIn {
  from {
    transform: scale(0.92) rotate(-14deg);
    opacity: 0;
  }
  to {
    transform: scale(1) rotate(0deg);
    opacity: 1;
  }
}

@media (max-width: 960px) {
  .overview-card {
    grid-template-columns: 1fr;
  }

  .overview-facts {
    grid-template-columns: repeat(2, minmax(0, 1fr));
  }

  .module-grid {
    grid-template-columns: repeat(2, minmax(0, 1fr));
  }
}

@media (max-width: 640px) {
  .storage-shell {
    width: 100%;
    padding: 12px;
  }

  .overview-card {
    border-radius: var(--radius-xl);
    padding: 20px;
  }

  .overview-copy h1 {
    font-size: 40px;
  }

  .module-grid,
  .ranking-tabs {
    grid-template-columns: 1fr;
  }

  .section-heading {
    align-items: flex-start;
    flex-direction: column;
    gap: 4px;
  }

  .ranking-row {
    grid-template-columns: auto minmax(0, 1fr) auto;
  }

  .ranking-row .van-icon {
    display: none;
  }
}

@media (prefers-reduced-motion: reduce) {
  .storage-donut,
  .module-card,
  .ranking-tabs button {
    transition: none;
    animation: none;
  }
}
</style>
