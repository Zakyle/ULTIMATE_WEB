<template>
  <div class="og-page">
    <FPageHeader
      title="数据库整理"
      :subtitle="`${isVideoMode ? '视频' : '漫画'}库的批量修复和清理。重复内容只会移进回收站，不会直接删除`"
    >
      <FButton glyph="&#xE72C;" :disabled="loadingOrganizeOptions || runningOrganizeAction" @click="loadOrganizeOptions">刷新</FButton>
    </FPageHeader>

    <div v-if="loadingOrganizeOptions && organizeActions.length === 0" class="og-loading"><FSpinner /></div>
    <FEmpty v-else-if="organizeActions.length === 0" glyph="&#xEA99;" title="暂无可用的整理功能" />

    <section v-else class="f-settings-group">
      <div v-for="action in organizeActions" :key="action.action" class="og-item">
        <FSettingsCard
          :glyph="ACTION_GLYPHS[action.action] || ''"
          :title="action.name"
          :description="action.subname"
          :class="{ 'is-disabled': action.disabled, 'has-result': results[action.action] }"
        >
          <span v-if="action.disabled" class="og-tag">尚未实现</span>
          <FButton
            v-else
            :disabled="runningOrganizeAction"
            :data-testid="`organize-run-${action.action}`"
            @click="handleOrganizeAction(action)"
          >
            <FSpinner v-if="runningAction === action.action" size="16" />
            {{ runningAction === action.action ? '正在执行…' : '执行' }}
          </FButton>
        </FSettingsCard>
        <div
          v-if="results[action.action]"
          class="og-result"
          :class="results[action.action].ok ? 'is-ok' : 'is-error'"
          role="status"
        >
          <i class="f-glyph" aria-hidden="true">{{ results[action.action].ok ? '' : '' }}</i>
          <div class="og-result__body">
            <strong>{{ results[action.action].ok ? '执行完成' : '执行失败' }} · {{ formatTime(results[action.action].at) }}</strong>
            <pre>{{ results[action.action].text }}</pre>
          </div>
          <FButton v-tip="'关闭'" variant="subtle" compact glyph="&#xE711;" aria-label="关闭结果" @click="dismiss(action.action)" />
        </div>
      </div>
    </section>
  </div>
</template>

<script setup>
// 桌面版数据库整理：每个整理动作一张卡片，执行结果直接显示在卡片下面。数据和操作在 useOrganize，和手机版共用。
import { useOrganize } from '@/composables/useOrganize'
import FButton from '@/desktop/ui/FButton.vue'
import FEmpty from '@/desktop/ui/FEmpty.vue'
import FPageHeader from '@/desktop/ui/FPageHeader.vue'
import FSettingsCard from '@/desktop/ui/FSettingsCard.vue'
import FSpinner from '@/desktop/ui/FSpinner.vue'
import { confirmDialog, toast, vTip } from '@/desktop/ui/overlays'

defineOptions({ name: 'OrganizePageDesktop' })

const ACTION_GLYPHS = {
  repair_cover: '',
  deduplicate_by_title: '',
  deduplicate_by_code: '',
  enrich_local_metadata: '',
  refetch_local_metadata: '',
  normalize_names: '',
  refresh_persisted_metadata: ''
}

const {
  isVideoMode, organizeActions, runningOrganizeAction, runningAction, loadingOrganizeOptions, results,
  loadOrganizeOptions, handleOrganizeAction
} = useOrganize({
  notify: toast,
  confirm: ({ title, message, confirmButtonText }) => confirmDialog(title, message, { primaryText: confirmButtonText || '确定' }),
  showResult: () => toast('数据库整理已完成', 'success')
})

function dismiss(action) {
  const next = { ...results.value }
  delete next[action]
  results.value = next
}

function formatTime(date) {
  if (!(date instanceof Date)) return ''
  const pad = (n) => String(n).padStart(2, '0')
  return `${pad(date.getHours())}:${pad(date.getMinutes())}`
}
</script>

<style scoped>
.og-page {
  max-width: 1040px;
  padding-bottom: 48px;
}
.og-loading { display: grid; place-items: center; padding: 96px 0; }
.og-item + .og-item { margin-top: 4px; }
.og-item :deep(.f-setting.is-disabled) { opacity: 0.6; }
.og-item :deep(.f-setting.has-result) { border-bottom-left-radius: 0; border-bottom-right-radius: 0; }
.og-tag {
  padding: 2px 8px;
  border-radius: 10px;
  background: var(--f-subtle-hover);
  color: var(--f-text-2);
  font: 400 12px/16px var(--f-font-small);
}
.og-result {
  display: flex;
  align-items: flex-start;
  gap: 12px;
  margin-top: -1px;
  padding: 12px 12px 12px 16px;
  border: 1px solid var(--f-card-stroke);
  border-top: 0;
  border-radius: 0 0 var(--f-radius-control) var(--f-radius-control);
  background: var(--f-success-bg);
  color: var(--f-text-1);
}
.og-result.is-error { background: var(--f-danger-bg); }
.og-result > .f-glyph { margin-top: 2px; color: var(--f-success); }
.og-result.is-error > .f-glyph { color: var(--f-danger); }
.og-result__body { flex: 1; min-width: 0; }
.og-result__body strong { font: 600 13px/20px var(--f-font); }
.og-result__body pre {
  margin: 4px 0 0;
  color: var(--f-text-1);
  font: 400 13px/20px var(--f-font);
  white-space: pre-wrap;
  word-break: break-word;
}
</style>
