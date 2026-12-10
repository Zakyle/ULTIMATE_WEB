<template>
  <div class="base-tag-detail">
    <van-nav-bar 
      :title="tagInfo.name || '标签详情'" 
      left-text="返回" 
      left-arrow 
      @click-left="$router.back()"
    >
      <template #right>
        <van-icon name="edit" @click="openEditPopup" />
      </template>
    </van-nav-bar>

    <van-loading v-if="isLoading" type="spinner" color="var(--brand-600)" class="loading-center" />

    <div v-else class="content">
      <div class="tag-stats">
        <div class="stat-item">
          <span class="stat-value">{{ homeCount }}</span>
          <span class="stat-label">本地库{{ contentLabel }}</span>
        </div>
        <div class="stat-item">
          <span class="stat-value">{{ recommendationCount }}</span>
          <span class="stat-label">预览库{{ contentLabel }}</span>
        </div>
        <div class="stat-item">
          <span class="stat-value">{{ totalCount }}</span>
          <span class="stat-label">总计</span>
        </div>
      </div>

      <van-tabs v-model:active="activeTab" sticky>
        <van-tab :title="`本地库${contentLabel}`">
          <div v-if="homeItems.length === 0" class="empty-section">
            <van-empty :description="`本地库暂无此标签的${contentLabel}`" />
          </div>
          <MediaGrid 
            v-else 
            :items="pagedHomeItems" 
            :content-type="props.contentType"
            :class="{ 'video-mode': isVideo }"
            @click="goToHomeItem" 
            @play="goToHomeItem"
            @direct-read="goToHomeItem"
          />
          <AppPagination
            v-if="homeItems.length > 0"
            v-model="homeCurrentPage"
            class="tag-pagination"
            :total-items="homeTotalItems"
            :page-size="homePageSize"
          />
        </van-tab>

        <van-tab :title="`预览库${contentLabel}`">
          <div v-if="recommendationItems.length === 0" class="empty-section">
            <van-empty :description="`预览库暂无此标签的${contentLabel}`" />
          </div>
          <MediaGrid 
            v-else 
            :items="pagedRecommendationItems" 
            :content-type="props.contentType"
            :class="{ 'video-mode': isVideo }"
            @click="goToRecommendationItem" 
          />
          <AppPagination
            v-if="recommendationItems.length > 0"
            v-model="recommendationCurrentPage"
            class="tag-pagination"
            :total-items="recommendationTotalItems"
            :page-size="recommendationPageSize"
          />
        </van-tab>

        <van-tab :title="`全部 (${totalCount})`">
          <div v-if="allItems.length === 0" class="empty-section">
            <van-empty :description="`暂无此标签的${contentLabel}`" />
          </div>
          <MediaGrid 
            v-else 
            :items="pagedAllItems" 
            :content-type="props.contentType"
            :class="{ 'video-mode': isVideo }"
            @click="goToItem" 
          />
          <AppPagination
            v-if="allItems.length > 0"
            v-model="allCurrentPage"
            class="tag-pagination"
            :total-items="allTotalItems"
            :page-size="allPageSize"
          />
        </van-tab>
      </van-tabs>
    </div>

    <van-popup v-model:show="showEditPopup" round position="bottom" :style="{ height: '30%' }">
      <div class="edit-popup">
        <van-nav-bar title="编辑标签" left-text="取消" @click-left="showEditPopup = false">
          <template #right>
            <van-button type="primary" size="small" @click="saveEdit">保存</van-button>
          </template>
        </van-nav-bar>
        <van-field
          v-model="editTagName"
          label="标签名称"
          placeholder="请输入标签名称"
          :rules="[{ required: true, message: '请输入标签名称' }]"
        />
      </div>
    </van-popup>
  </div>
</template>

<script setup>
import { showConfirmDialog, showFailToast, showSuccessToast, showToast } from '@/composables/vantFeedback'
import MediaGrid from '@/components/common/MediaGrid.vue'
import AppPagination from '@/components/common/AppPagination.vue'
import { useTagDetail } from '@/composables/useTagDetail'

const props = defineProps({
  contentType: {
    type: String,
    required: true,
    validator: (v) => ['comic', 'video'].includes(v)
  },
  tagStore: {
    type: Object,
    required: true
  },
  tagApi: {
    type: Object,
    required: true
  },
  homeDetailRoute: {
    type: String,
    default: 'ComicDetail'
  },
  recommendationDetailRoute: {
    type: String,
    default: 'RecommendationDetail'
  }
})

// eslint-disable-next-line no-unused-vars
const {
  route, router, isLoading, activeTab, tagInfo, homeItems,
  recommendationItems, showEditPopup, editTagName, isVideo, contentLabel, homeCount,
  recommendationCount, totalCount, allItems, getBrowseStateKey, persistBrowseState, restoreBrowseState,
  fetchTagDetail, goToHomeItem, goToRecommendationItem, goToItem, openEditPopup, saveEdit,
  homePageSize, homeCurrentPage, homeTotalItems, pagedHomeItems, recommendationPageSize, recommendationCurrentPage,
  recommendationTotalItems, pagedRecommendationItems, allPageSize, allCurrentPage, allTotalItems, pagedAllItems
} = useTagDetail({
  props,
  notify: (message, kind) => (kind === 'success' ? showSuccessToast(message) : kind === 'error' ? showFailToast(message) : showToast(message)),
  confirm: ({ title, message }) => showConfirmDialog({ title, message }).then(() => true, () => false)
})
</script>

<style scoped>
.base-tag-detail {
  min-height: 100vh;
  min-height: 100dvh;
  background: var(--surface-0);
}

.loading-center {
  display: flex;
  justify-content: center;
  padding: 100px 0;
}

.content {
  padding-bottom: 20px;
}

.tag-stats {
  display: flex;
  justify-content: space-around;
  padding: 20px;
  background: var(--surface-2);
  border: 1px solid var(--border-soft);
  border-radius: var(--radius-lg);
  margin-bottom: 10px;
}

.stat-item {
  display: flex;
  flex-direction: column;
  align-items: center;
}

.stat-value {
  font-size: 24px;
  font-weight: bold;
  color: var(--brand-600);
}

.stat-label {
  font-size: 12px;
  color: var(--text-secondary);
  margin-top: 4px;
}

.empty-section {
  padding: 40px 0;
}

.edit-popup {
  padding-bottom: 20px;
}

.tag-pagination {
  margin-top: 6px;
}
</style>
