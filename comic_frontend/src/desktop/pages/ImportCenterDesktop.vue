<template>
  <div class="ic-page">
    <FPageHeader title="导入" :subtitle="SUBTITLES[activeTab]">
      <FButton glyph="&#xE9F5;" @click="router.push({ name: 'ImportTasks' })">任务中心</FButton>
    </FPageHeader>

    <nav class="ic-pivot" role="tablist" aria-label="导入方式">
      <button
        v-for="tab in TABS"
        :key="tab.name"
        type="button"
        role="tab"
        class="ic-pivot__item"
        :class="{ 'is-active': activeTab === tab.name }"
        :aria-selected="activeTab === tab.name"
        @click="activeTab = tab.name"
      ><i class="f-glyph" aria-hidden="true">{{ tab.glyph }}</i>{{ tab.label }}</button>
    </nav>

    <div class="ic-panel">
      <template v-if="activeTab === 'local'">
        <ComicLocalImport v-if="!isVideoMode" embedded @watch-folder="openSyncTab" />
        <VideoLocalImport v-else embedded @watch-folder="openSyncTab" />
      </template>
      <LocalLibrarySync v-else-if="activeTab === 'sync'" :key="syncKey" embedded :content-type="isVideoMode ? 'video' : 'comic'" />
      <OnlineImportPanel v-else />
    </div>
  </div>
</template>

<script setup>
// 桌面版导入中心：标题和分栏换成桌面样式，三个导入面板沿用现有组件。
import { computed, ref, watch } from 'vue'
import { useRoute, useRouter } from 'vue-router'
import { useModeStore } from '@/stores'
import ComicLocalImport from '@/views/ComicLocalImport.vue'
import VideoLocalImport from '@/views/VideoLocalImport.vue'
import OnlineImportPanel from '@/components/import/OnlineImportPanel.vue'
import LocalLibrarySync from '@/views/LocalLibrarySync.vue'
import FButton from '@/desktop/ui/FButton.vue'
import FPageHeader from '@/desktop/ui/FPageHeader.vue'

defineOptions({ name: 'ImportCenterDesktop' })

const TABS = [
  { name: 'local', label: '本地导入', glyph: '' },
  { name: 'sync', label: '文件夹同步', glyph: '' },
  { name: 'id', label: 'ID 导入', glyph: '' }
]
const SUBTITLES = {
  local: '从电脑上的文件夹或压缩包导入到本地库',
  sync: '登记文件夹后自动把新增内容同步进来',
  id: '按平台编号从第三方平台导入'
}

const route = useRoute()
const router = useRouter()
const modeStore = useModeStore()
const isVideoMode = computed(() => modeStore.isVideoMode)

const TAB_NAMES = TABS.map((tab) => tab.name)
const activeTab = ref(TAB_NAMES.includes(String(route.query.tab || '')) ? String(route.query.tab) : 'local')

// 从别处带 ?tab= 进来时切到对应分栏（页面被缓存时也生效）
watch(() => route.query.tab, (tab) => {
  if (route.name === 'ImportCenter' && TAB_NAMES.includes(String(tab || ''))) activeTab.value = String(tab)
})

// 手动导入完成后可以把同一目录登记为同步文件夹，登记成功后切到「文件夹同步」看结果
const syncKey = ref(0)
function openSyncTab() {
  syncKey.value += 1
  activeTab.value = 'sync'
}
</script>

<style scoped>
.ic-page { padding-bottom: 40px; }
.ic-pivot { display: flex; gap: 4px; margin-bottom: 16px; }
/* 文件夹同步：单独成页时居中，放进这里要和标题、其他分栏左对齐 */
.ic-panel :deep(.local-sync-page.embedded .sync-shell) { margin: 0; padding: 0; }
.ic-pivot__item {
  position: relative;
  display: inline-flex;
  align-items: center;
  gap: 8px;
  height: 36px;
  padding: 0 12px;
  border: 0;
  border-radius: var(--f-radius-control);
  background: transparent;
  color: var(--f-text-2);
  font: 400 14px/20px var(--f-font);
  cursor: default;
}
.ic-pivot__item .f-glyph { font-size: 14px; }
.ic-pivot__item:hover { background: var(--f-subtle-hover); color: var(--f-text-1); }
.ic-pivot__item.is-active { color: var(--f-text-1); font-weight: 600; }
.ic-pivot__item.is-active::after {
  content: '';
  position: absolute;
  left: 50%;
  bottom: 2px;
  width: 16px;
  height: 3px;
  border-radius: 2px;
  background: var(--f-accent);
  transform: translateX(-50%);
}
</style>
