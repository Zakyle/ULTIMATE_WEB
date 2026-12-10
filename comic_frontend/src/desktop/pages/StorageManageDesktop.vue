<template>
  <div class="st-page">
    <header class="st-head">
      <div>
        <h1 class="st-head__title">存储管理</h1>
        <p class="st-head__sub">按真实目录统计；引用的原文件只统计，不会被删除</p>
      </div>
      <FButton glyph="&#xE72C;" :disabled="loading" @click="loadOverview">刷新</FButton>
    </header>

    <section class="st-overview">
      <div class="st-overview__top">
        <div>
          <span class="st-overview__label">已用</span>
          <strong class="st-overview__size">{{ total.size_label || '0 B' }}</strong>
          <span class="st-overview__files">{{ (total.file_count || 0).toLocaleString() }} 个文件</span>
        </div>
        <div v-if="disk.total_bytes" class="st-overview__disk" :title="`data 目录所在磁盘，共 ${disk.total_label}`">
          磁盘剩余 <strong>{{ disk.free_label }}</strong> / {{ disk.total_label }}
        </div>
      </div>
      <div class="st-bar" role="img" :aria-label="`共 ${total.size_label}，按模块分布`">
        <span
          v-for="module in visibleModules"
          :key="module.key"
          v-tip="`${module.label} · ${module.size_label}`"
          class="st-bar__seg"
          :style="{ width: share(module), background: module.color }"
        />
      </div>
      <ul class="st-legend">
        <li v-for="module in visibleModules" :key="module.key">
          <i :style="{ background: module.color }" />{{ module.label }}
        </li>
      </ul>
      <dl class="st-facts">
        <div><dt>data 目录</dt><dd>{{ total.data_size_label || total.size_label || '0 B' }}</dd></div>
        <div><dt>引用的原文件</dt><dd>{{ total.soft_ref_size_label || '0 B' }}</dd></div>
        <div v-if="total.program_size_bytes"><dt>程序与桌面端</dt><dd>{{ total.program_size_label }}</dd></div>
        <div><dt>本地内容</dt><dd>{{ localContentSizeLabel }}</dd></div>
        <div><dt>可清理缓存</dt><dd>{{ clearableSizeLabel }}</dd></div>
      </dl>
    </section>

    <div v-if="notes.length > 0" class="st-info" role="note">
      <i class="f-glyph" aria-hidden="true">&#xE946;</i>
      <div><p v-for="note in notes" :key="note">{{ note }}</p></div>
    </div>

    <section class="f-settings-group">
      <h2 class="f-settings-group__title">分模块</h2>
      <div v-if="loading && modules.length === 0" class="st-loading"><FSpinner /> 正在统计…</div>
      <div v-else class="st-modules">
        <article v-for="module in modules" :key="module.key" class="st-module" :class="{ 'is-open': openKey === module.key }">
          <div class="st-module__row">
            <span class="st-module__dot" :style="{ background: module.color }" />
            <div class="st-module__copy">
              <div class="st-module__line">
                <strong>{{ module.label }}</strong>
                <span class="st-module__size">{{ module.size_label }}</span>
              </div>
              <div class="st-module__meter"><span :style="{ width: share(module), background: module.color }" /></div>
              <p class="st-module__desc">{{ module.description }} · {{ (module.file_count || 0).toLocaleString() }} 文件 · 占 {{ modulePercent(module) }}</p>
            </div>
            <div class="st-module__actions">
              <FButton
                v-if="module.clearable"
                class="st-danger"
                :disabled="Boolean(clearingType)"
                @click="confirmClearModule(module)"
              >
                <FSpinner v-if="clearingType === module.cache_type" size="16" />
                清理
              </FButton>
              <FButton v-else-if="moduleRoute(module)" @click="goModule(module)">查看</FButton>
              <FButton
                v-if="hasBreakdown(module)"
                v-tip="openKey === module.key ? '收起明细' : '展开明细'"
                variant="subtle"
                :glyph="openKey === module.key ? '' : ''"
                :aria-label="openKey === module.key ? '收起明细' : '展开明细'"
                :aria-expanded="openKey === module.key"
                @click="openKey = openKey === module.key ? '' : module.key"
              />
            </div>
          </div>
          <div v-if="openKey === module.key && hasBreakdown(module)" class="st-breakdown">
            <div v-for="part in module.breakdown" :key="part.key" class="st-breakdown__row" :title="part.hint">
              <span class="st-breakdown__label">{{ part.label }}</span>
              <div class="st-breakdown__meter"><span :style="{ width: breakdownPercent(module, part) }" :class="`is-${part.key}`" /></div>
              <span class="st-breakdown__files">{{ part.file_count || 0 }} 文件</span>
              <strong class="st-breakdown__size">{{ part.size_label }}</strong>
            </div>
          </div>
        </article>
      </div>
    </section>

    <section class="f-settings-group">
      <div class="st-rank-head">
        <h2 class="f-settings-group__title">大文件排行</h2>
        <FButton :disabled="rankingLoading" @click="loadActiveRanking">
          <FSpinner v-if="rankingLoading" size="16" />
          {{ isActiveRankingLoaded ? '重新扫描' : '扫描这一类' }}
        </FButton>
      </div>
      <nav class="st-pills" role="tablist" aria-label="排行分类">
        <button
          v-for="tab in rankingTabs"
          :key="tab.key"
          type="button"
          role="tab"
          class="st-pill"
          :class="{ 'is-active': activeRanking === tab.key }"
          :aria-selected="activeRanking === tab.key"
          @click="activeRanking = tab.key"
        >
          {{ tab.label }}<small v-if="typeof tab.count === 'number'">{{ tab.count }}</small>
        </button>
      </nav>
      <div class="st-rank">
        <div v-if="rankingLoading" class="st-rank__empty"><FSpinner /> 正在扫描当前分类…</div>
        <div v-else-if="!isActiveRankingLoaded" class="st-rank__empty">点「扫描这一类」后再统计，避免进入页面时卡顿</div>
        <div v-else-if="activeRankingItems.length === 0" class="st-rank__empty">暂无可统计的本地文件</div>
        <template v-else>
          <component
            :is="item.content_type === 'file' ? 'div' : 'button'"
            v-for="(item, index) in activeRankingItems"
            :key="`${item.source}-${item.content_type}-${item.id}`"
            :type="item.content_type === 'file' ? undefined : 'button'"
            class="st-rank__row"
            :class="{ 'is-link': item.content_type !== 'file' }"
            @click="goRankingItem(item)"
          >
            <span class="st-rank__index">{{ index + 1 }}</span>
            <span class="st-rank__main">
              <strong>{{ item.title || item.id }}</strong>
              <small>
                <template v-if="item.content_type === 'file'">{{ item.relative_path || item.id }}</template>
                <template v-else>{{ item.file_count || 0 }} 文件</template>
                <template v-if="item.path_kind"> · {{ item.path_kind }}</template>
                <template v-if="item.is_soft_ref"> · 含引用的原文件</template>
              </small>
            </span>
            <span class="st-rank__size">{{ item.size_label }}</span>
            <i v-if="item.content_type !== 'file'" class="f-glyph st-rank__chevron" aria-hidden="true">&#xE76C;</i>
          </component>
        </template>
      </div>
    </section>
  </div>
</template>

<script setup>
// 桌面版存储管理：参照 Windows 11「存储」页。数据和操作在 useStorageManage，和手机版共用。
import { computed, ref } from 'vue'
import { useStorageManage } from '@/composables/useStorageManage'
import FButton from '@/desktop/ui/FButton.vue'
import FSpinner from '@/desktop/ui/FSpinner.vue'
import { confirmDialog, toast, vTip } from '@/desktop/ui/overlays'

defineOptions({ name: 'StorageManageDesktop' })

const {
  loading, rankingLoading, activeRanking, clearingType,
  total, disk, modules, notes, rankingTabs, activeRankingItems, isActiveRankingLoaded,
  localContentSizeLabel, clearableSizeLabel,
  breakdownPercent, modulePercent, moduleRoute, goModule, goRankingItem,
  loadOverview, loadActiveRanking, confirmClearModule
} = useStorageManage({
  notify: toast,
  confirm: ({ title, message, confirmButtonText }) => confirmDialog(title, message, { primaryText: confirmButtonText || '确定', danger: true })
})

const openKey = ref('')
const visibleModules = computed(() => modules.value.filter((item) => Number(item.size_bytes || 0) > 0))
const hasBreakdown = (module) => Array.isArray(module.breakdown) && module.breakdown.length > 0

// 占总量的比例；很小的模块也留一点宽度，看得见
function share(module) {
  const all = Number(total.value.size_bytes || 0)
  const size = Number(module?.size_bytes || 0)
  if (all <= 0 || size <= 0) return '0%'
  return `${Math.max(0.6, (size / all) * 100)}%`
}
</script>

<style scoped>
.st-page {
  max-width: 1040px;
  padding-bottom: 48px;
}
.st-head {
  display: flex;
  align-items: flex-start;
  justify-content: space-between;
  gap: 16px;
  margin-bottom: 20px;
}
.st-head__title {
  margin: 0;
  color: var(--f-text-1);
  font: 600 28px/36px var(--f-font-display);
}
.st-head__sub {
  margin: 2px 0 0;
  color: var(--f-text-2);
  font: 400 13px/18px var(--f-font);
}

.st-overview {
  padding: 20px 24px;
  border: 1px solid var(--f-card-stroke);
  border-radius: var(--f-radius-overlay);
  background: var(--f-card);
  background-clip: padding-box;
}
.st-overview__top {
  display: flex;
  align-items: flex-end;
  justify-content: space-between;
  gap: 16px;
  margin-bottom: 12px;
}
.st-overview__label {
  display: block;
  color: var(--f-text-2);
  font: 400 13px/18px var(--f-font);
}
.st-overview__size {
  color: var(--f-text-1);
  font: 600 32px/40px var(--f-font-display);
  font-variant-numeric: tabular-nums;
}
.st-overview__files {
  margin-left: 10px;
  color: var(--f-text-2);
  font: 400 13px/18px var(--f-font);
}
.st-overview__disk {
  color: var(--f-text-2);
  font: 400 13px/18px var(--f-font);
}
.st-overview__disk strong { color: var(--f-text-1); font-weight: 600; }
.st-bar {
  display: flex;
  gap: 2px;
  height: 12px;
  overflow: hidden;
  border-radius: 6px;
  background: var(--f-control-stroke);
}
.st-bar__seg { flex: none; min-width: 3px; height: 100%; }
.st-legend {
  display: flex;
  flex-wrap: wrap;
  gap: 6px 16px;
  margin: 10px 0 0;
  padding: 0;
  list-style: none;
  color: var(--f-text-2);
  font: 400 12px/16px var(--f-font-small);
}
.st-legend li { display: inline-flex; align-items: center; gap: 6px; }
.st-legend i { width: 8px; height: 8px; border-radius: 50%; }
.st-facts {
  display: grid;
  grid-template-columns: repeat(auto-fit, minmax(140px, 1fr));
  gap: 12px;
  margin: 18px 0 0;
  padding-top: 16px;
  border-top: 1px solid var(--f-divider, var(--f-card-stroke));
}
.st-facts dt { color: var(--f-text-2); font: 400 12px/16px var(--f-font-small); }
.st-facts dd { margin: 2px 0 0; color: var(--f-text-1); font: 600 15px/20px var(--f-font); font-variant-numeric: tabular-nums; }

.st-info {
  display: flex;
  gap: 12px;
  margin-top: 12px;
  margin-bottom: 24px;
  padding: 12px 16px;
  border: 1px solid var(--f-card-stroke);
  border-radius: var(--f-radius-control);
  background: var(--f-card);
  color: var(--f-text-1);
  font: 400 13px/20px var(--f-font);
}
.st-info .f-glyph { margin-top: 2px; color: var(--f-accent); }
.st-info p { margin: 0; }

.st-loading,
.st-rank__empty {
  display: flex;
  align-items: center;
  justify-content: center;
  gap: 12px;
  padding: 32px 16px;
  color: var(--f-text-2);
  font: 400 13px/20px var(--f-font);
}

.st-modules { display: flex; flex-direction: column; gap: 4px; }
.st-module {
  border: 1px solid var(--f-card-stroke);
  border-radius: var(--f-radius-control);
  background: var(--f-card);
  background-clip: padding-box;
}
.st-module__row {
  display: flex;
  align-items: center;
  gap: 16px;
  padding: 14px 16px;
}
.st-module__dot { flex: none; width: 12px; height: 12px; border-radius: 50%; }
.st-module__copy { flex: 1; min-width: 0; }
.st-module__line {
  display: flex;
  justify-content: space-between;
  gap: 12px;
  color: var(--f-text-1);
  font: 400 14px/20px var(--f-font);
}
.st-module__line strong { font-weight: 600; }
.st-module__size { font-weight: 600; font-variant-numeric: tabular-nums; }
.st-module__meter,
.st-breakdown__meter {
  height: 4px;
  margin: 6px 0;
  overflow: hidden;
  border-radius: 2px;
  background: var(--f-control-stroke);
}
.st-module__meter span,
.st-breakdown__meter span { display: block; height: 100%; border-radius: 2px; }
.st-module__desc {
  margin: 0;
  overflow: hidden;
  color: var(--f-text-2);
  font: 400 12px/16px var(--f-font-small);
  white-space: nowrap;
  text-overflow: ellipsis;
}
.st-module__actions { display: flex; align-items: center; justify-content: flex-end; gap: 4px; min-width: 116px; }
.st-danger { color: var(--f-danger); }

.st-breakdown {
  display: grid;
  gap: 6px;
  padding: 10px 16px 14px 44px;
  border-top: 1px solid var(--f-card-stroke);
}
.st-breakdown__row {
  display: grid;
  grid-template-columns: 140px 1fr 80px 80px;
  align-items: center;
  gap: 12px;
  color: var(--f-text-2);
  font: 400 12px/16px var(--f-font-small);
}
.st-breakdown__meter { margin: 0; }
.st-breakdown__meter span { background: var(--f-accent); }
.st-breakdown__meter span.is-soft_ref { background: var(--f-text-3); }
.st-breakdown__files { text-align: right; }
.st-breakdown__size { color: var(--f-text-1); text-align: right; font-weight: 600; }

.st-rank-head {
  display: flex;
  align-items: center;
  justify-content: space-between;
}
.st-pills { display: flex; flex-wrap: wrap; gap: 6px; margin-bottom: 8px; }
.st-pill {
  display: inline-flex;
  align-items: center;
  gap: 6px;
  height: 30px;
  padding: 0 12px;
  border: 1px solid var(--f-control-stroke);
  border-radius: 15px;
  background: var(--f-control);
  color: var(--f-text-1);
  font: 400 13px/18px var(--f-font);
  cursor: default;
}
.st-pill:hover { background: var(--f-control-hover); }
.st-pill small { color: var(--f-text-2); font-size: 12px; }
.st-pill.is-active { border-color: transparent; background: var(--f-accent); color: var(--f-accent-text); }
.st-pill.is-active small { color: inherit; opacity: 0.8; }

.st-rank {
  border: 1px solid var(--f-card-stroke);
  border-radius: var(--f-radius-control);
  background: var(--f-card);
  background-clip: padding-box;
  overflow: hidden;
}
.st-rank__row {
  display: flex;
  align-items: center;
  gap: 14px;
  width: 100%;
  padding: 10px 16px;
  border: 0;
  border-top: 1px solid var(--f-card-stroke);
  background: transparent;
  color: var(--f-text-1);
  text-align: left;
  font: inherit;
}
.st-rank__row:first-child { border-top: 0; }
.st-rank__row.is-link { cursor: default; }
.st-rank__row.is-link:hover { background: var(--f-subtle-hover); }
.st-rank__index {
  flex: none;
  width: 22px;
  color: var(--f-text-3);
  font: 600 13px/18px var(--f-font);
  font-variant-numeric: tabular-nums;
  text-align: right;
}
.st-rank__main { flex: 1; min-width: 0; display: flex; flex-direction: column; }
.st-rank__main strong,
.st-rank__main small { overflow: hidden; white-space: nowrap; text-overflow: ellipsis; }
.st-rank__main strong { font: 400 14px/20px var(--f-font); }
.st-rank__main small { color: var(--f-text-2); font: 400 12px/16px var(--f-font-small); }
.st-rank__size { font: 600 13px/18px var(--f-font); font-variant-numeric: tabular-nums; }
.st-rank__chevron { color: var(--f-text-2); font-size: 12px; }
</style>
