<template>
  <div class="td-page">
    <div v-if="isLoading" class="td-loading"><FSpinner /></div>
    <template v-else>
      <FPageHeader :title="tagInfo.name || '标签详情'" :subtitle="`${contentLabel}标签 · 本地库 ${homeCount} · 预览库 ${recommendationCount}`">
        <FButton glyph="&#xE70F;" @click="openEditPopup">改名</FButton>
      </FPageHeader>

      <nav class="td-pivot" role="tablist" aria-label="内容来源">
        <button
          v-for="(tab, index) in tabsDef"
          :key="tab.label"
          type="button"
          role="tab"
          class="td-pivot__item"
          :class="{ 'is-active': activeTab === index }"
          :aria-selected="activeTab === index"
          @click="activeTab = index"
        >{{ tab.label }}<span class="td-pivot__count">{{ tab.count }}</span></button>
      </nav>

      <FEmpty
        v-if="current.items.length === 0"
        glyph="&#xE8EC;"
        :title="`${current.where}暂无这个标签的${contentLabel}`"
      />
      <template v-else>
        <div class="f-tiles" :class="{ 'is-video': isVideo }">
          <FMediaTile
            v-for="item in current.paged"
            :key="`${item.source || ''}-${item.id}`"
            data-testid="tag-detail-card"
            :src="getCoverUrl(item)"
            :title="item.title"
            :subtitle="item.code || item.author || ''"
            :aspect="isVideo ? '16 / 9' : '3 / 4'"
            :badge="activeTab === 2 && item.source === 'recommendation' ? '预览' : ''"
            @click="current.open(item)"
          />
        </div>
        <AppPagination
          v-if="current.total > current.size"
          v-model="current.page.value"
          class="td-pager"
          :total-items="current.total"
          :page-size="current.size"
        />
      </template>
    </template>

    <FDialog v-model:open="showEditPopup" title="编辑标签" primary-text="保存" :primary-disabled="!editTagName.trim()" @primary="saveEdit">
      <FTextBox v-model="editTagName" label="标签名称" placeholder="输入标签名称" autofocus />
    </FDialog>
  </div>
</template>

<script setup>
// 桌面版标签详情：本地库 / 预览库 / 全部三栏封面墙，数据和改名在 useTagDetail（与手机版共用）。
import { computed } from 'vue'
import { useRoute } from 'vue-router'
import AppPagination from '@/components/common/AppPagination.vue'
import { useTagDetail } from '@/composables/useTagDetail'
import { tagApi } from '@/api'
import { useTagStore } from '@/stores'
import { getCoverUrl } from '@/utils'
import FButton from '@/desktop/ui/FButton.vue'
import FDialog from '@/desktop/ui/FDialog.vue'
import FEmpty from '@/desktop/ui/FEmpty.vue'
import FMediaTile from '@/desktop/ui/FMediaTile.vue'
import FPageHeader from '@/desktop/ui/FPageHeader.vue'
import FSpinner from '@/desktop/ui/FSpinner.vue'
import FTextBox from '@/desktop/ui/FTextBox.vue'
import { confirmDialog, toast } from '@/desktop/ui/overlays'

defineOptions({ name: 'TagDetailDesktop' })

// 漫画和视频标签详情共用这一页，按路由区分
const video = useRoute().name === 'VideoTagDetail'

const {
  isLoading, activeTab, tagInfo, homeItems, recommendationItems, allItems, showEditPopup, editTagName,
  isVideo, contentLabel, homeCount, recommendationCount, totalCount,
  goToHomeItem, goToRecommendationItem, goToItem, openEditPopup, saveEdit,
  homePageSize, homeCurrentPage, homeTotalItems, pagedHomeItems,
  recommendationPageSize, recommendationCurrentPage, recommendationTotalItems, pagedRecommendationItems,
  allPageSize, allCurrentPage, allTotalItems, pagedAllItems
} = useTagDetail({
  props: {
    contentType: video ? 'video' : 'comic',
    tagStore: useTagStore(),
    tagApi,
    homeDetailRoute: video ? 'VideoDetail' : 'ComicDetail',
    recommendationDetailRoute: video ? 'VideoRecommendationDetail' : 'RecommendationDetail'
  },
  notify: toast,
  confirm: ({ title, message, confirmButtonText, danger }) => confirmDialog(title, message, { primaryText: confirmButtonText || '确定', danger })
})

const tabsDef = computed(() => [
  { label: '本地库', count: homeCount.value },
  { label: '预览库', count: recommendationCount.value },
  { label: '全部', count: totalCount.value }
])

const current = computed(() => [
  { where: '本地库', items: homeItems.value, paged: pagedHomeItems.value, total: homeTotalItems.value, size: homePageSize.value, page: homeCurrentPage, open: goToHomeItem },
  { where: '预览库', items: recommendationItems.value, paged: pagedRecommendationItems.value, total: recommendationTotalItems.value, size: recommendationPageSize.value, page: recommendationCurrentPage, open: goToRecommendationItem },
  { where: '', items: allItems.value, paged: pagedAllItems.value, total: allTotalItems.value, size: allPageSize.value, page: allCurrentPage, open: goToItem }
][activeTab.value] || {})
</script>

<style scoped>
.td-page { padding-bottom: 40px; }
.td-loading { display: grid; place-items: center; padding: 96px 0; }
.td-pivot { display: flex; gap: 4px; margin-bottom: 16px; }
.td-pivot__item {
  position: relative;
  height: 36px;
  padding: 0 12px;
  border: 0;
  border-radius: var(--f-radius-control);
  background: transparent;
  color: var(--f-text-2);
  font: 400 14px/20px var(--f-font);
  cursor: default;
}
.td-pivot__item:hover { background: var(--f-subtle-hover); color: var(--f-text-1); }
.td-pivot__item.is-active { color: var(--f-text-1); font-weight: 600; }
.td-pivot__item.is-active::after {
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
.td-pivot__count { margin-left: 6px; color: var(--f-text-3); font: 400 12px/16px var(--f-font-small); }
.td-pager { margin-top: 24px; }
</style>
