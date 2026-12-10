<template>
  <div class="import-tasks-page desktop-page-shell">
    <van-nav-bar
      title="任务中心"
      left-text="返回"
      left-arrow
      @click-left="$router.back()"
    />

    <div class="tasks-container">
      <section class="hero-card">
        <div class="hero-copy">
          <div class="hero-title">后台任务</div>
          <div class="hero-subtitle">
            导入、补全、识图、缩略图和下载任务都会在这里持续更新进度。
          </div>
        </div>
        <div class="hero-cards">
          <div class="hero-mini">
            <span class="hero-mini-value">{{ activeTotal }}</span>
            <span class="hero-mini-label">进行中</span>
          </div>
          <div class="hero-mini">
            <span class="hero-mini-value">{{ historyTotal }}</span>
            <span class="hero-mini-label">已结束</span>
          </div>
          <div v-if="isNormalSpace" class="hero-mini">
            <span class="hero-mini-value speed">{{ downloadStore.totalDownloadSpeedText }}</span>
            <span class="hero-mini-label">下载速度</span>
          </div>
          <button
            v-if="isNormalSpace"
            type="button"
            class="hero-mini hero-mini-action"
            title="添加下载链接"
            aria-label="添加下载链接"
            @click="downloadStore.openAddPopup"
          >
            <van-icon name="plus" size="16" />
            <span class="hero-mini-label">添加链接</span>
          </button>
          <button
            v-if="isNormalSpace"
            type="button"
            class="hero-mini hero-mini-action"
            :class="{ 'is-refreshing': manualRefreshing }"
            title="刷新"
            aria-label="刷新"
            @click="handleManualRefresh"
          >
            <van-icon name="replay" size="16" />
            <span class="hero-mini-label">刷新</span>
          </button>
        </div>
      </section>

      <div v-if="activeTotal > 0" class="section active-section">
        <div class="section-title">
          <van-icon name="clock-o" />
          <span>进行中</span>
        </div>

        <div class="task-list">
          <article
            v-for="task in activeTasks"
            :key="task.task_id"
            class="task-card active"
          >
            <div class="task-header">
              <div class="task-heading">
                <span class="task-title">{{ task.title }}</span>
                <span class="task-type">{{ getTaskTypeText(task) }}</span>
              </div>
              <van-tag :color="getStatusColor(task.status)">
                {{ getStatusText(task.status) }}
              </van-tag>
            </div>

            <div class="task-meta">
              <span>{{ getTaskMetaText(task) }}</span>
              <span>{{ formatTime(task.create_time) }}</span>
            </div>

            <div class="progress-section">
              <div class="progress-header">
                <span class="progress-text">{{ task.message || '等待处理…' }}</span>
                <span class="progress-percent">{{ task.progress }}%</span>
              </div>
              <van-progress
                :percentage="task.progress"
                :stroke-width="8"
                :color="getStatusColor(task.status)"
              />
              <div class="progress-count">{{ getProgressCountText(task) }}</div>
            </div>

            <div class="task-actions">
              <van-button
                size="small"
                type="danger"
                plain
                @click="handleCancel(task.task_id)"
              >
                取消任务
              </van-button>
            </div>
          </article>

          <DownloadTaskCard
            v-for="task in downloadStore.activeTasks"
            :key="`download-${task.gid}`"
            :task="task"
          />
        </div>
      </div>

      <div v-else class="section empty-active">
        <van-empty description="当前没有进行中的任务" />
      </div>

      <VisionTasks />

      <div class="section completed-section">
        <div class="section-header">
          <div class="section-title">
            <van-icon name="completed" />
            <span>任务历史</span>
          </div>
          <van-button
            v-if="completedTasks.length > 0"
            size="small"
            type="default"
            plain
            @click="handleClear"
          >
            清理旧任务
          </van-button>
        </div>

        <div v-if="historyTotal === 0" class="empty-state">
          <van-empty description="暂无历史任务" />
        </div>

        <div v-else class="task-list history-list">
          <article
            v-for="task in completedTasks"
            :key="task.task_id"
            class="task-card"
            :class="task.status"
          >
            <div class="task-header">
              <div class="task-heading">
                <span class="task-title">{{ task.title }}</span>
                <span class="task-type">{{ getTaskTypeText(task) }}</span>
              </div>
              <van-tag :color="getStatusColor(task.status)">
                {{ getStatusText(task.status) }}
              </van-tag>
            </div>

            <div class="task-meta">
              <span>{{ getTaskMetaText(task) }}</span>
              <span v-if="task.complete_time">完成于 {{ formatTime(task.complete_time) }}</span>
              <span v-else>{{ formatTime(task.create_time) }}</span>
            </div>

            <div class="result-info" :class="{ danger: task.status === 'failed' }">
              <van-icon :name="task.status === 'failed' ? 'warning-o' : 'success'" />
              <span>{{ getTaskResultText(task) }}</span>
            </div>

            <div v-if="task.error_msg" class="error-message">
              <van-icon name="warning-o" />
              <span>{{ task.error_msg }}</span>
            </div>
          </article>

          <DownloadTaskCard
            v-for="task in downloadStore.historyTasks"
            :key="`download-${task.gid}`"
            :task="task"
            history
          />
        </div>
      </div>
    </div>

    <div class="footer-tip">
      <van-icon name="info-o" />
      <span>任务会在后台持续执行，离开当前页面也不会中断。</span>
    </div>

    <DownloadComposer v-if="isNormalSpace" />
  </div>
</template>

<script setup>
import { showConfirmDialog, showFailToast, showSuccessToast, showToast } from '@/composables/vantFeedback'
import DownloadTaskCard from '@/components/download/DownloadTaskCard.vue'
import DownloadComposer from '@/components/download/DownloadComposer.vue'
import VisionTasks from '@/components/tasks/VisionTasks.vue'
import { useImportTasks } from '@/composables/useImportTasks'

// eslint-disable-next-line no-unused-vars
const {
  taskStore, authStore, downloadStore, isNormalSpace, activeTasks, activeTaskCount,
  completedTasks, activeTotal, historyTotal, manualRefreshing, handleManualRefresh, batchTaskTypes,
  isBatchTask, getStatusText, getStatusColor, getTaskTypeText, getTaskMetaText, getProgressCountText,
  getTaskResultText, formatTime, handleCancel, handleClear
} = useImportTasks({
  notify: (message, kind) => (kind === 'success' ? showSuccessToast(message) : kind === 'error' ? showFailToast(message) : showToast(message)),
  confirm: ({ title, message }) => showConfirmDialog({ title, message }).then(() => true, () => false)
})
</script>

<style scoped>
.import-tasks-page {
  min-height: 95vh;
  min-height: 95dvh;
  background: transparent;
  padding-bottom: calc(64px + env(safe-area-inset-bottom, 0px));
}

/* 任务操作行已并入 hero 卡片，这里只保留旧类名兼容 */
.tasks-container {
  padding: 14px 12px 0;
}

.hero-card {
  display: flex;
  flex-direction: row;
  align-items: center;
  gap: 16px;
  margin-bottom: 18px;
  padding: 18px;
  border-radius: var(--radius-lg);
  background: linear-gradient(135deg, rgba(14, 25, 45, 0.94), rgba(25, 50, 95, 0.88));
  border: 1px solid rgba(120, 161, 255, 0.18);
  box-shadow: 0 20px 40px rgba(9, 18, 33, 0.22);
}

.hero-title {
  font-size: 20px;
  font-weight: 700;
  color: #f3f7ff;
}

.hero-subtitle {
  margin-top: 6px;
  font-size: 13px;
  line-height: 1.5;
  color: rgba(235, 242, 255, 0.76);
}

/* 右对齐的一排小卡片：三个统计 + 两个操作，五个等大 */
.hero-cards {
  display: grid;
  grid-auto-flow: column;
  grid-auto-columns: 84px;
  gap: 10px;
  margin-left: auto;
  flex-shrink: 0;
}

.hero-mini {
  height: 62px;
  display: flex;
  flex-direction: column;
  align-items: center;
  justify-content: center;
  gap: 2px;
  min-width: 0;
  padding: 0 6px;
  border-radius: var(--radius-lg);
  background: rgba(255, 255, 255, 0.08);
  border: 1px solid rgba(255, 255, 255, 0.1);
  color: #f3f7ff;
  text-align: center;
}

.hero-mini-value {
  max-width: 100%;
  font-size: 18px;
  font-weight: 700;
  color: #fff;
  white-space: nowrap;
  overflow: hidden;
  text-overflow: ellipsis;
}

.hero-mini-value.speed {
  font-size: 12px;
}

.hero-mini-label {
  font-size: 11px;
  color: rgba(235, 242, 255, 0.72);
}

.hero-mini-action {
  cursor: pointer;
  font: inherit;
  transition: background-color 0.18s ease, border-color 0.18s ease, transform 0.12s ease;
  -webkit-tap-highlight-color: transparent;
}

.hero-mini-action:hover {
  background: rgba(255, 255, 255, 0.16);
  border-color: rgba(255, 255, 255, 0.28);
}

.hero-mini-action:active {
  transform: scale(0.96);
}

.hero-mini-action.is-refreshing :deep(.van-icon) {
  animation: hero-spin 0.8s linear infinite;
}

@keyframes hero-spin {
  from { transform: rotate(0deg); }
  to { transform: rotate(360deg); }
}

.section {
  margin-bottom: 18px;
}

.section-title {
  display: flex;
  align-items: center;
  gap: 6px;
  margin-bottom: 12px;
  font-size: 15px;
  font-weight: 600;
  color: var(--text-strong);
}

.section-header {
  display: flex;
  justify-content: space-between;
  align-items: center;
  margin-bottom: 12px;
}

.task-list {
  display: flex;
  flex-direction: column;
  gap: 12px;
}

/* 任务历史过长时在区域内滚动，不把整页撑长 */
.history-list {
  max-height: min(520px, 58vh);
  overflow-y: auto;
  overscroll-behavior: contain;
  padding-right: 6px;
  scrollbar-width: thin;
}

.history-list::-webkit-scrollbar {
  width: 6px;
}

.history-list::-webkit-scrollbar-track {
  background: transparent;
}

.history-list::-webkit-scrollbar-thumb {
  background: var(--border-strong, rgba(69, 95, 153, 0.28));
  border-radius: 3px;
}

.history-list::-webkit-scrollbar-thumb:hover {
  background: var(--text-tertiary);
}

.task-card {
  padding: 16px;
  border-radius: var(--radius-lg);
  background: var(--surface-2);
  border: 1px solid var(--border-soft);
  box-shadow: 0 10px 22px rgba(12, 22, 37, 0.1);
}

.task-card.active {
  border-color: rgb(var(--brand-rgb) / 0.24);
}

.task-card.completed {
  border-color: rgba(18, 163, 116, 0.2);
}

.task-card.failed {
  border-color: rgba(229, 72, 77, 0.18);
}

.task-card.cancelled {
  border-color: rgba(150, 151, 153, 0.2);
}

.task-header {
  display: flex;
  justify-content: space-between;
  align-items: flex-start;
  gap: 12px;
}

.task-heading {
  display: flex;
  flex-direction: column;
  gap: 4px;
  min-width: 0;
}

.task-title {
  font-size: 15px;
  font-weight: 600;
  color: var(--text-strong);
  word-break: break-word;
}

.task-type {
  font-size: 12px;
  color: var(--text-tertiary);
}

.task-meta {
  display: flex;
  flex-wrap: wrap;
  gap: 10px;
  margin-top: 10px;
  font-size: 12px;
  color: var(--text-secondary);
}

.progress-section {
  margin-top: 14px;
  padding-top: 14px;
  border-top: 1px solid var(--border-soft);
}

.progress-header {
  display: flex;
  justify-content: space-between;
  gap: 12px;
  margin-bottom: 8px;
}

.progress-text {
  font-size: 13px;
  color: var(--text-secondary);
}

.progress-percent {
  flex-shrink: 0;
  font-size: 13px;
  font-weight: 600;
  color: var(--brand-600);
}

.progress-count {
  margin-top: 8px;
  font-size: 12px;
  color: var(--text-tertiary);
}

.task-actions {
  margin-top: 14px;
  display: flex;
  justify-content: flex-end;
}

.result-info {
  display: flex;
  align-items: center;
  gap: 8px;
  margin-top: 14px;
  padding: 10px 12px;
  border-radius: var(--radius-md);
  background: rgba(18, 163, 116, 0.1);
  color: var(--success-500);
  font-size: 13px;
}

.result-info.danger {
  background: rgba(229, 72, 77, 0.1);
  color: var(--danger-500);
}

.error-message {
  display: flex;
  align-items: center;
  gap: 8px;
  margin-top: 10px;
  padding: 10px 12px;
  border-radius: var(--radius-md);
  background: rgba(229, 72, 77, 0.1);
  color: var(--danger-500);
  font-size: 13px;
}

.empty-state,
.empty-active {
  padding: 18px 0;
}

.footer-tip {
  display: flex;
  align-items: center;
  justify-content: center;
  gap: 6px;
  margin: 0 12px;
  padding: 12px 14px;
  border-radius: var(--radius-lg);
  background: var(--surface-2);
  border: 1px solid var(--border-soft);
  font-size: 12px;
  color: var(--text-tertiary);
}

@media (max-width: 767px) {
  .hero-card {
    flex-direction: column;
    align-items: stretch;
    gap: 12px;
  }

  /* 窄屏：五个小卡片等分整行 */
  .hero-cards {
    width: 100%;
    margin-left: 0;
    grid-auto-flow: row;
    grid-auto-columns: auto;
    grid-template-columns: repeat(5, minmax(0, 1fr));
    gap: 8px;
  }

  .hero-mini {
    height: 58px;
    padding: 0 2px;
  }

  .hero-mini-value {
    font-size: 15px;
  }

  .hero-mini-value.speed {
    font-size: 11px;
  }

  .hero-mini-label {
    font-size: 11px;
  }

  .task-header,
  .section-header {
    align-items: stretch;
    flex-direction: column;
  }

  .task-actions .van-button,
  .section-header .van-button {
    width: 100%;
  }
}
</style>
