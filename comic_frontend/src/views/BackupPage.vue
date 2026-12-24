<template>
  <div class="backup-page desktop-page-shell">
    <van-nav-bar title="备份与恢复" left-text="返回" left-arrow @click-left="$router.back()">
      <template #right>
        <van-button size="small" type="primary" :loading="busy === 'create'" :disabled="Boolean(busy)" @click="createNow">立即备份</van-button>
      </template>
    </van-nav-bar>

    <p class="backup-intro">
      库、标签、清单、阅读和播放进度、订阅、设置有变化时自动备份，最近 2 小时的都留着，再往前每小时、每天、每周各留一份，最长半年。不包含漫画和视频文件，也不包含平台的登录 Cookie。
    </p>

    <van-cell-group inset title="另存一份">
      <van-field
        v-model="draftDir"
        placeholder="电脑上的文件夹，最好在另一块硬盘"
        clearable
        aria-label="另存位置"
        @keyup.enter="saveExtraDir(draftDir)"
      >
        <template #right-icon><DirectoryPicker v-model="draftDir" /></template>
        <template #button>
          <van-button size="small" type="primary" :loading="busy === 'extra'" :disabled="draftDir === extraDir" @click="saveExtraDir(draftDir)">保存</van-button>
        </template>
      </van-field>
    </van-cell-group>
    <p v-if="extraError" class="backup-note is-error" role="alert">没能存过去：{{ extraError }}。恢复正常后会自动补上。</p>
    <p v-else-if="extraSameDrive" class="backup-note">这个文件夹和数据在同一块硬盘，硬盘坏了会一起丢。</p>
    <p v-else-if="!extraDir" class="backup-note">没设置时只存在数据目录里，硬盘坏了会一起丢。</p>

    <van-skeleton v-if="loading && !days.length" title :row="6" class="backup-skeleton" />
    <van-empty v-else-if="!days.length" :description="failed ? '备份列表没加载出来' : '还没有备份'">
      <van-button v-if="failed" size="small" @click="load">重试</van-button>
    </van-empty>
    <van-cell-group v-for="day in days" v-else :key="day.key" inset :title="day.label">
      <van-cell v-for="item in day.items" :key="item.name" :label="item.summary" center>
        <template #title>
          <span class="backup-time">{{ item.time }}</span>
          <van-tag v-if="item.kind !== 'auto'" plain type="primary">{{ item.kindLabel }}</van-tag>
        </template>
        <template #value>
          <van-button size="small" plain :loading="busy === item.name" :disabled="Boolean(busy)" @click="restore(item)">恢复</van-button>
        </template>
      </van-cell>
    </van-cell-group>
  </div>
</template>

<script setup>
import { ref, watch } from 'vue'
import DirectoryPicker from '@/components/common/DirectoryPicker.vue'
import { useBackup } from '@/composables/useBackup'
import { showConfirmDialog, showFailToast, showSuccessToast } from '@/composables/vantFeedback'

const {
  loading, busy, failed, days, extraDir, extraError, extraSameDrive, load, createNow, saveExtraDir, restore
} = useBackup({
  notify: (message, kind) => (kind === 'error' ? showFailToast(message) : showSuccessToast(message)),
  confirm: (options) => showConfirmDialog(options).then(() => true, () => false)
})

const draftDir = ref('')
watch(extraDir, (value) => { draftDir.value = value })
</script>

<style scoped>
.backup-page {
  min-height: 95vh;
  min-height: 95dvh;
  padding-bottom: 24px;
  background: transparent;
}
.backup-intro,
.backup-note {
  margin: 12px 28px 0;
  color: var(--text-secondary);
  font-size: 13px;
  line-height: 1.6;
}
.backup-note { margin-top: 8px; }
.backup-note.is-error { color: var(--van-danger-color); }
.backup-skeleton { margin-top: 24px; }
.backup-time {
  margin-right: 8px;
  font-variant-numeric: tabular-nums;
  font-weight: 600;
}
</style>
