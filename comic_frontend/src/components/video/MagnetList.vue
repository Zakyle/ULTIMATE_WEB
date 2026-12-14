<template>
  <div v-if="total" class="magnets-section">
    <div class="magnets-head" role="button" tabindex="0" :aria-expanded="expanded" @click="expanded = !expanded" @keydown.enter.self="expanded = !expanded">
      <span class="magnets-title">磁力链接（{{ shown.length }}）</span>
      <UiButton size="mini" plain type="default" @click.stop="router.push({ name: 'DownloadTasks' })">下载任务</UiButton>
      <UiIcon :name="expanded ? 'arrow-up' : 'arrow-down'" />
    </div>
    <template v-if="expanded">
      <p v-if="!shown.length" class="magnets-none">共 {{ total }} 条磁力，没有 LTX 或高清的</p>
      <div v-for="magnet in shown" :key="getMagnetLink(magnet)" class="magnet-row">
        <div class="magnet-main" title="点击复制磁力链接" @click="copyMagnet(magnet)">
          <div class="magnet-name">{{ magnetName(magnet) || '未命名' }}</div>
          <div class="magnet-meta">
            <span class="magnet-size">{{ magnet.size_text || magnet.size || '未知大小' }}</span>
            <span v-for="tag in magnetTags(magnet)" :key="tag" class="magnet-tag" :class="{ 'is-subtitle': /字幕|中字/.test(tag) }">{{ tag }}</span>
            <span v-if="magnet.date" class="magnet-date">{{ magnet.date }}</span>
          </div>
        </div>
        <UiLoading v-if="sendingKey === getMagnetLink(magnet)" size="18" class="magnet-icon" />
        <UiIcon v-else name="down" class="magnet-icon is-send" title="发送到下载器" @click="sendToDownloader(magnet, { code })" />
        <UiIcon name="description" class="magnet-icon" title="复制磁力链接" @click="copyMagnet(magnet)" />
      </div>
    </template>
    <UiActionSheet
      v-model:show="showEnginePicker"
      :actions="enginePickerActions"
      cancel-text="取消"
      close-on-click-action
      teleport="body"
      @select="onEngineSelect"
    />
  </div>
</template>

<script setup>
import { UiActionSheet, UiButton, UiIcon, UiLoading } from '@/components/ui'
import { computed, ref } from 'vue'
import { useRouter } from 'vue-router'
import {
  getMagnetLink,
  magnetName,
  magnetTags,
  selectDetailMagnets,
  useMagnetDownload
} from '@/composables/useMagnetDownload'

const props = defineProps({
  magnets: { type: Array, default: () => [] },
  code: { type: String, default: '' }
})

const router = useRouter()
const expanded = ref(false)
const total = computed(() => props.magnets?.length || 0)
const shown = computed(() => selectDetailMagnets(props.magnets))
const code = computed(() => String(props.code || '').trim())

const { sendingKey, showEnginePicker, enginePickerActions, copyMagnet, sendToDownloader, onEngineSelect } = useMagnetDownload()
</script>

<style scoped>
.magnets-head {
  display: flex;
  align-items: center;
  gap: 10px;
  padding: 12px 20px;
  color: var(--text-3);
  cursor: pointer;
}

.magnets-title {
  flex: 1;
  color: var(--text-strong);
  font-size: 15px;
  font-weight: 650;
}

.magnets-none {
  margin: 0;
  padding: 4px 20px 16px;
  color: var(--text-3);
  font-size: 13px;
}

.magnet-row {
  display: flex;
  align-items: center;
  gap: 6px;
  padding: 10px 14px 10px 20px;
  border-top: 1px solid var(--border-soft);
}

.magnet-main {
  flex: 1;
  min-width: 0;
  cursor: pointer;
}

.magnet-name {
  color: var(--text-strong);
  font-size: 14px;
  line-height: 1.45;
  overflow-wrap: anywhere;
}

.magnet-meta {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  gap: 4px 8px;
  margin-top: 5px;
  color: var(--text-3);
  font-size: 12px;
  font-variant-numeric: tabular-nums;
}

.magnet-size {
  color: var(--text-strong);
  font-weight: 600;
}

.magnet-tag {
  padding: 1px 7px;
  border-radius: 6px;
  background: rgb(var(--brand-rgb) / 0.12);
  color: var(--brand-600);
}

.magnet-tag.is-subtitle {
  background: color-mix(in srgb, var(--warning-500) 16%, transparent);
  color: var(--warning-500);
}

.magnet-icon {
  flex: none;
  padding: 8px;
  color: var(--text-3);
  font-size: 18px;
  cursor: pointer;
}

.magnet-icon.is-send {
  color: var(--brand-600);
}

.magnet-icon:active {
  opacity: 0.55;
}
</style>
