<template>
  <div class="bk-page">
    <FPageHeader title="备份与恢复" subtitle="库、标签、清单、阅读和播放进度、订阅、设置有变化时自动备份，可以整体回到某个时间">
      <FButton variant="accent" glyph="&#xE74E;" :disabled="Boolean(busy)" @click="createNow">
        {{ busy === 'create' ? '正在备份…' : '立即备份' }}
      </FButton>
    </FPageHeader>

    <section class="f-settings-group">
      <FSettingsCard glyph="&#xEDA2;" title="另存一份到别的文件夹">
        <template #description>
          <span v-if="extraError" class="bk-error" role="alert">{{ extraDir }} · 没能存过去：{{ extraError }}。恢复正常后会自动补上</span>
          <span v-else-if="extraDir">{{ extraDir }}<template v-if="extraSameDrive"> · 和数据在同一块硬盘，硬盘坏了会一起丢</template></span>
          <span v-else>现在只存在数据目录里，硬盘坏了会一起丢。最好选另一块硬盘上的文件夹</span>
        </template>
        <FButton v-if="extraDir" :disabled="Boolean(busy)" @click="saveExtraDir('')">关闭</FButton>
        <DirectoryPicker :model-value="extraDir" @update:model-value="saveExtraDir" />
      </FSettingsCard>
    </section>

    <div v-if="loading && !days.length" class="bk-loading"><FSpinner /></div>
    <FEmpty v-else-if="!days.length" glyph="&#xE777;" :title="failed ? '备份列表没加载出来' : '还没有备份'">
      <FButton v-if="failed" @click="load">重试</FButton>
    </FEmpty>
    <section v-for="day in days" v-else :key="day.key" class="f-settings-group">
      <h2 class="f-settings-group__title">{{ day.label }}</h2>
      <div class="bk-list">
        <div v-for="item in day.items" :key="item.name" class="bk-row" :data-testid="`backup-${item.name}`">
          <span class="bk-row__time">{{ item.time }}</span>
          <span class="bk-row__main">
            {{ item.summary }}
            <small v-if="item.kind !== 'auto'" class="bk-tag">{{ item.kindLabel }}</small>
          </span>
          <FButton :disabled="Boolean(busy)" @click="restore(item)">
            <FSpinner v-if="busy === item.name" size="16" />
            恢复
          </FButton>
        </div>
      </div>
    </section>
    <p class="bk-foot">最近 2 小时的都留着，再往前每小时、每天、每周各留一份，最长半年。不包含漫画和视频文件，也不包含平台的登录 Cookie。</p>
  </div>
</template>

<script setup>
// 桌面版备份与恢复。数据和操作在 useBackup，和手机版共用。
import DirectoryPicker from '@/components/common/DirectoryPicker.vue'
import { useBackup } from '@/composables/useBackup'
import FButton from '@/desktop/ui/FButton.vue'
import FEmpty from '@/desktop/ui/FEmpty.vue'
import FPageHeader from '@/desktop/ui/FPageHeader.vue'
import FSettingsCard from '@/desktop/ui/FSettingsCard.vue'
import FSpinner from '@/desktop/ui/FSpinner.vue'
import { confirmDialog, toast } from '@/desktop/ui/overlays'

defineOptions({ name: 'BackupPageDesktop' })

const {
  loading, busy, failed, days, extraDir, extraError, extraSameDrive, load, createNow, saveExtraDir, restore
} = useBackup({
  notify: toast,
  confirm: ({ title, message, confirmButtonText }) => confirmDialog(title, message, { primaryText: confirmButtonText })
})
</script>

<style scoped>
.bk-page {
  max-width: 1040px;
  padding-bottom: 48px;
}
.bk-loading { display: grid; place-items: center; padding: 96px 0; }
.bk-error { color: var(--f-danger); }
.bk-list {
  overflow: hidden;
  border: 1px solid var(--f-card-stroke);
  border-radius: var(--f-radius-control);
  background: var(--f-card);
}
.bk-row {
  display: flex;
  align-items: center;
  gap: 16px;
  min-height: 48px;
  padding: 6px 12px 6px 16px;
}
.bk-row + .bk-row { border-top: 1px solid var(--f-card-stroke); }
.bk-row__time {
  width: 48px;
  color: var(--f-text-1);
  font: 600 14px/20px var(--f-font);
  font-variant-numeric: tabular-nums;
}
.bk-row__main {
  flex: 1;
  min-width: 0;
  color: var(--f-text-2);
  font: 400 13px/20px var(--f-font);
}
.bk-tag {
  margin-left: 8px;
  padding: 2px 8px;
  border-radius: 10px;
  background: var(--f-subtle-hover);
  color: var(--f-text-2);
  font: 400 12px/16px var(--f-font-small);
}
.bk-foot {
  margin: 16px 0 0;
  color: var(--f-text-2);
  font: 400 12px/18px var(--f-font-small);
}
</style>
