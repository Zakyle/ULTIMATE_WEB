<template>
  <div class="organize-page desktop-page-shell">
    <van-nav-bar
      title="数据库整理"
      left-text="返回"
      left-arrow
      @click-left="$router.back()"
    >
      <template #right>
        <van-button
          size="small"
          plain
          :loading="loadingOrganizeOptions"
          @click="loadOrganizeOptions"
        >
          刷新
        </van-button>
      </template>
    </van-nav-bar>

    <div class="organize-content">
      <van-skeleton v-if="loadingOrganizeOptions && organizeActions.length === 0" title :row="6" />

      <template v-else-if="organizeActions.length > 0">
        <section class="organize-section">
          <van-cell-group inset>
            <van-cell
              v-for="(action, index) in organizeActions"
              :key="index"
              :title="action.name"
              :label="action.subname"
              is-link
              :disabled="action.disabled"
              @click="handleOrganizeAction(action)"
            />
          </van-cell-group>
        </section>
      </template>

      <van-empty v-else description="暂无可用整理功能" />
    </div>
  </div>
</template>

<script setup>
import { closeToast, showFailToast, showConfirmDialog, showLoadingToast } from '@/composables/vantFeedback'
import { useOrganize } from '@/composables/useOrganize'

const {
  organizeActions, loadingOrganizeOptions, loadOrganizeOptions, handleOrganizeAction
} = useOrganize({
  notify: (message) => showFailToast(message),
  confirm: ({ title, message }) => showConfirmDialog({ title: '数据库整理', message }).then(() => true, () => false),
  showBusy: (message) => showLoadingToast({ message, forbidClick: true, duration: 0 }),
  hideBusy: () => closeToast(),
  showResult: (message) => showConfirmDialog({
    title: '执行完成',
    message,
    confirmButtonText: '知道了',
    showCancelButton: false
  }).catch(() => {})
})
</script>

<style scoped>
.organize-page {
  min-height: 95vh;
  min-height: 95dvh;
  background: transparent;
  padding-bottom: 24px;
}

.organize-content {
  padding: 0 12px;
}

.organize-section {
  margin-top: 12px;
}
</style>
