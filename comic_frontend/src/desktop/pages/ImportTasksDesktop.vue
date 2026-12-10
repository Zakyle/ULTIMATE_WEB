<template>
  <div class="tk-page">
    <FPageHeader title="任务中心" subtitle="导入、补全、识图、缩略图和下载任务都在这里更新进度，离开页面也不会中断">
      <FButton v-if="isNormalSpace" glyph="&#xE710;" @click="downloadStore.openAddPopup">添加下载链接</FButton>
      <FButton v-if="isNormalSpace" v-tip="'刷新'" glyph="&#xE72C;" aria-label="刷新" :disabled="manualRefreshing" @click="handleManualRefresh" />
    </FPageHeader>

    <div class="tk-stats">
      <div class="tk-stat">
        <span class="tk-stat__value">{{ activeTotal }}</span>
        <span class="tk-stat__label">进行中</span>
      </div>
      <div class="tk-stat">
        <span class="tk-stat__value">{{ historyTotal }}</span>
        <span class="tk-stat__label">已结束</span>
      </div>
      <div v-if="isNormalSpace" class="tk-stat">
        <span class="tk-stat__value">{{ downloadStore.totalDownloadSpeedText }}</span>
        <span class="tk-stat__label">下载速度</span>
      </div>
    </div>

    <h2 class="f-settings-group__title">进行中</h2>
    <div v-if="activeTotal === 0" class="tk-none">
      <i class="f-glyph" aria-hidden="true">&#xE930;</i>
      当前没有进行中的任务
    </div>
    <div v-else class="tk-list">
      <article v-for="task in activeTasks" :key="task.task_id" class="tk-card" data-testid="task-card-active">
        <div class="tk-card__head">
          <div class="tk-card__heading">
            <span class="tk-card__title">{{ task.title }}</span>
            <span class="tk-card__meta">{{ getTaskTypeText(task) }} · {{ getTaskMetaText(task) }} · {{ formatTime(task.create_time) }}</span>
          </div>
          <span class="tk-status" :class="`is-${task.status}`">{{ getStatusText(task.status) }}</span>
          <FButton compact @click="handleCancel(task.task_id)">取消</FButton>
        </div>
        <div class="tk-progress" role="progressbar" :aria-valuenow="task.progress" aria-valuemin="0" aria-valuemax="100" :aria-label="task.title">
          <div class="tk-progress__bar" :style="{ width: `${task.progress || 0}%` }" />
        </div>
        <div class="tk-card__foot">
          <span>{{ task.message || '等待处理…' }}</span>
          <span>{{ getProgressCountText(task) }} · {{ task.progress || 0 }}%</span>
        </div>
      </article>
      <DownloadTaskCard
        v-for="task in downloadStore.activeTasks"
        :key="`download-${task.gid}`"
        class="tk-download"
        :task="task"
      />
    </div>

    <VisionTasks class="tk-vision" />

    <div class="tk-section-head">
      <h2 class="f-settings-group__title">任务历史</h2>
      <FButton v-if="completedTasks.length > 0" variant="subtle" compact glyph="&#xE74D;" @click="handleClear">清理旧任务</FButton>
    </div>
    <div v-if="historyTotal === 0" class="tk-none">
      <i class="f-glyph" aria-hidden="true">&#xE81C;</i>
      暂无历史任务
    </div>
    <div v-else class="tk-list">
      <article v-for="task in completedTasks" :key="task.task_id" class="tk-card is-history" data-testid="task-card-history">
        <i class="f-glyph tk-card__icon" :class="`is-${task.status}`" aria-hidden="true">{{ statusGlyph(task.status) }}</i>
        <div class="tk-card__heading">
          <span class="tk-card__title">{{ task.title }}</span>
          <span class="tk-card__meta">
            {{ getTaskTypeText(task) }} · {{ getTaskMetaText(task) }} ·
            {{ task.complete_time ? `完成于 ${formatTime(task.complete_time)}` : formatTime(task.create_time) }}
          </span>
          <span class="tk-card__result" :class="{ 'is-failed': task.status === 'failed' }">{{ getTaskResultText(task) }}</span>
          <span v-if="task.error_msg && task.error_msg !== getTaskResultText(task)" class="tk-card__error">{{ task.error_msg }}</span>
        </div>
        <span class="tk-status" :class="`is-${task.status}`">{{ getStatusText(task.status) }}</span>
      </article>
      <DownloadTaskCard
        v-for="task in downloadStore.historyTasks"
        :key="`download-${task.gid}`"
        class="tk-download"
        :task="task"
        history
      />
    </div>

    <DownloadComposer v-if="isNormalSpace" />
  </div>
</template>

<script setup>
// 桌面版任务中心。导入类任务用 Fluent 卡片；下载卡片、识图任务、添加下载链接沿用现有组件。
import DownloadTaskCard from '@/components/download/DownloadTaskCard.vue'
import DownloadComposer from '@/components/download/DownloadComposer.vue'
import VisionTasks from '@/components/tasks/VisionTasks.vue'
import { useImportTasks } from '@/composables/useImportTasks'
import FButton from '@/desktop/ui/FButton.vue'
import FPageHeader from '@/desktop/ui/FPageHeader.vue'
import { confirmDialog, toast, vTip } from '@/desktop/ui/overlays'

defineOptions({ name: 'ImportTasksDesktop' })

const {
  downloadStore, isNormalSpace, activeTasks, completedTasks, activeTotal, historyTotal,
  manualRefreshing, handleManualRefresh, getStatusText, getTaskTypeText, getTaskMetaText,
  getProgressCountText, getTaskResultText, formatTime, handleCancel, handleClear
} = useImportTasks({
  notify: toast,
  confirm: ({ title, message }) => confirmDialog(title, message, {
    primaryText: title === '取消任务' ? '取消任务' : '清理',
    closeText: title === '取消任务' ? '继续运行' : '取消',
    danger: title === '取消任务'
  })
})

function statusGlyph(status) {
  if (status === 'failed') return ''
  if (status === 'cancelled') return ''
  return ''
}
</script>

<style scoped>
.tk-page { padding-bottom: 40px; }
.tk-stats { display: flex; gap: 8px; margin-bottom: 24px; }
.tk-stat {
  display: flex;
  flex-direction: column;
  min-width: 120px;
  padding: 12px 16px;
  border: 1px solid var(--f-card-stroke);
  border-radius: var(--f-radius-overlay);
  background: var(--f-card);
  background-clip: padding-box;
}
.tk-stat__value { color: var(--f-text-1); font: 600 20px/28px var(--f-font-display); }
.tk-stat__label { color: var(--f-text-2); font: 400 12px/16px var(--f-font-small); }

.tk-section-head { display: flex; align-items: center; justify-content: space-between; margin-top: 28px; }
.tk-section-head .f-settings-group__title { margin: 0; }
.tk-none {
  display: flex;
  align-items: center;
  gap: 10px;
  padding: 14px 16px;
  border: 1px dashed var(--f-card-stroke);
  border-radius: var(--f-radius-overlay);
  color: var(--f-text-2);
  font: 400 13px/18px var(--f-font);
}
.tk-list { display: flex; flex-direction: column; gap: 4px; margin-top: 8px; }

.tk-card {
  padding: 12px 16px;
  border: 1px solid var(--f-card-stroke);
  border-radius: var(--f-radius-overlay);
  background: var(--f-card);
  background-clip: padding-box;
}
.tk-card.is-history { display: flex; align-items: flex-start; gap: 14px; }
.tk-card__head { display: flex; align-items: center; gap: 12px; }
.tk-card__heading { display: flex; flex: 1; min-width: 0; flex-direction: column; gap: 2px; }
.tk-card__title {
  overflow: hidden;
  color: var(--f-text-1);
  font: 400 14px/20px var(--f-font);
  white-space: nowrap;
  text-overflow: ellipsis;
}
.tk-card__meta { color: var(--f-text-2); font: 400 12px/16px var(--f-font-small); }
.tk-card__result { margin-top: 4px; color: var(--f-text-1); font: 400 13px/18px var(--f-font); }
.tk-card__result.is-failed,
.tk-card__error { color: var(--f-danger); }
.tk-card__error { font: 400 12px/16px var(--f-font-small); word-break: break-all; }
.tk-card__icon { margin-top: 3px; font-size: 16px; color: var(--f-success); }
.tk-card__icon.is-failed { color: var(--f-danger); }
.tk-card__icon.is-cancelled { color: var(--f-text-3); }
.tk-card__foot {
  display: flex;
  justify-content: space-between;
  gap: 12px;
  color: var(--f-text-2);
  font: 400 12px/16px var(--f-font-small);
}

.tk-progress {
  height: 4px;
  margin: 12px 0 8px;
  overflow: hidden;
  border-radius: 2px;
  background: var(--f-control-stroke);
}
.tk-progress__bar {
  height: 100%;
  border-radius: 2px;
  background: var(--f-accent);
  transition: width var(--f-normal) var(--f-ease);
}

.tk-status {
  flex: none;
  padding: 2px 8px;
  border-radius: 10px;
  background: var(--f-subtle-hover);
  color: var(--f-text-2);
  font: 600 11px/16px var(--f-font-small);
}
.tk-status.is-processing { background: color-mix(in srgb, var(--f-accent) 16%, transparent); color: var(--f-accent); }
.tk-status.is-pending { background: var(--f-caution-bg); color: var(--f-caution); }
.tk-status.is-completed { background: var(--f-success-bg); color: var(--f-success); }
.tk-status.is-failed { background: var(--f-danger-bg); color: var(--f-danger); }

/* 沿用的下载卡片、识图任务：换成和其他卡片一样的底色和描边 */
.tk-list :deep(.tk-download) {
  margin: 0;
  border: 1px solid var(--f-card-stroke);
  border-radius: var(--f-radius-overlay);
  background: var(--f-card);
  box-shadow: none;
}
.tk-vision { margin-top: 28px; }
.tk-vision :deep(.task-card) {
  border: 1px solid var(--f-card-stroke);
  border-radius: var(--f-radius-overlay);
  background: var(--f-card);
  box-shadow: none;
}
</style>
