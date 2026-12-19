<template>
  <div class="import-center desktop-page-shell">
    <van-nav-bar title="导入" left-text="返回" left-arrow @click-left="goBack" />

    <van-tabs ref="tabsRef" v-model:active="activeTab" class="import-tabs">
      <van-tab :title="IMPORT_TAB_LABELS.sync" name="sync">
        <LocalLibrarySync :key="syncKey" embedded :content-type="isVideoMode ? 'video' : 'comic'" />
      </van-tab>
      <van-tab :title="IMPORT_TAB_LABELS.id" name="id">
        <OnlineImportPanel />
      </van-tab>
      <van-tab :title="IMPORT_TAB_LABELS.local" name="local">
        <ComicLocalImport v-if="!isVideoMode" embedded @watch-folder="openSyncTab" />
        <VideoLocalImport v-else embedded @watch-folder="openSyncTab" />
      </van-tab>
    </van-tabs>
  </div>
</template>

<script setup>
import { computed, ref } from 'vue'
import { useRoute, useRouter } from 'vue-router'

import { useModeStore } from '@/stores'
import { IMPORT_TAB_LABELS, importTabFromQuery } from '@/utils/importTabs'
import { useTabsResize } from '@/composables/useTabsResize'
import ComicLocalImport from '@/views/ComicLocalImport.vue'
import VideoLocalImport from '@/views/VideoLocalImport.vue'
import OnlineImportPanel from '@/components/import/OnlineImportPanel.vue'
import LocalLibrarySync from '@/views/LocalLibrarySync.vue'

const route = useRoute()
const router = useRouter()
const modeStore = useModeStore()

const isVideoMode = computed(() => modeStore.isVideoMode)
const activeTab = ref(importTabFromQuery(route.query))

// 手动导入完成后可以把同一目录登记为同步文件夹，登记成功后切到「文件夹同步」看结果
const syncKey = ref(0)
function openSyncTab() {
  syncKey.value += 1
  activeTab.value = 'sync'
}

const tabsRef = ref(null)
// 侧边导航栏收起/展开会改变内容区宽度，让选项卡下划线跟着重算
useTabsResize(tabsRef, '.import-tabs')

function goBack() {
  if (window.history.length > 1) router.back()
  else router.push('/mine')
}
</script>

<style scoped>
.import-center {
  min-height: 95vh;
  min-height: 95dvh;
  background: transparent;
  padding-bottom: 24px;
}

.import-tabs :deep(.van-tabs__wrap) {
  background: transparent;
}

/* 标签平分内容区宽度，侧边栏伸缩时一起自适应 */
.import-tabs :deep(.van-tab) {
  flex: 1;
  font-size: 14px;
}

.import-tabs :deep(.van-tab--active) {
  font-weight: 600;
}
</style>
