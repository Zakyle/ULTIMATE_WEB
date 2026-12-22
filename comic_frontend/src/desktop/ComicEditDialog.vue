<template>
  <FDialog v-model:open="show" title="编辑漫画信息" wide @primary="$emit('save')">
    <div class="ced">
      <aside class="ced-side">
        <img v-if="coverUrl" class="ced-cover" :src="coverUrl" alt="" draggable="false">
        <div v-else class="ced-cover" />
        <span v-if="comic?.total_page" class="ced-meta">{{ comic.total_page }} 页</span>
      </aside>

      <div class="ced-main">
        <UiField v-model="form.title" label="标题" type="textarea" :rows="1" :autosize="{ minHeight: 32, maxHeight: 92 }" placeholder="请输入标题" />

        <div class="ced-row">
          <FTextBox v-model="form.author" label="作者" placeholder="未知作者" />
          <FTextBox v-if="full" v-model="form.author_alias" label="作者别名" placeholder="没有可留空" />
        </div>

        <FTextBox
          v-if="full"
          v-model="form.series"
          label="系列"
          :placeholder="comic?.series_auto ? `留空则按标题识别：${comic.series_auto}` : '原作 / 系列名，没有可留空'"
        />

        <div class="ced-row">
          <div class="f-field">
            <span class="f-field__label">阅读状态</span>
            <div class="ced-seg" role="radiogroup" aria-label="阅读状态">
              <button
                v-for="(label, value) in READING_STATUS_LABELS"
                :key="value"
                type="button"
                role="radio"
                :aria-checked="form.readingStatus === value"
                :class="{ 'is-on': form.readingStatus === value }"
                @click="form.readingStatus = value"
              >{{ label }}</button>
            </div>
            <span class="f-dialog__hint">{{ READING_STATUS_HINTS[form.readingStatus] }}</span>
          </div>

          <div v-if="full" class="f-field">
            <span class="f-field__label ced-label">
              版本标签
              <FToggle :model-value="form.versionBadges.auto" @update:model-value="setAuto">按标题识别</FToggle>
            </span>
            <div class="ced-pills">
              <button
                v-for="badge in badges"
                :key="badge"
                type="button"
                :aria-pressed="shownBadges.includes(badge)"
                :class="{ 'is-on': shownBadges.includes(badge) }"
                :disabled="form.versionBadges.auto"
                @click="toggleBadge(badge)"
              ><i class="f-glyph" aria-hidden="true">{{ shownBadges.includes(badge) ? GLYPH_ON : GLYPH_ADD }}</i>{{ badge }}</button>
            </div>
          </div>
        </div>

        <UiField v-model="form.desc" label="简介" type="textarea" :rows="4" placeholder="没有简介" />
      </div>
    </div>

    <template #footer>
      <div class="ced-footer">
        <FButton v-if="canRefresh" :disabled="refreshing || saving" title="按标题到来源网站查找，更新作者、标签等信息" @click="$emit('refresh')">
          <FSpinner v-if="refreshing" size="16" />
          按标题更新信息
        </FButton>
        <span class="ced-footer__gap" />
        <FButton variant="accent" :disabled="saving || refreshing || !String(form.title || '').trim()" @click="$emit('save')">
          <FSpinner v-if="saving" size="16" />
          保存
        </FButton>
        <FButton :disabled="saving" @click="show = false">取消</FButton>
      </div>
    </template>
  </FDialog>
</template>

<script setup>
// 桌面版的漫画信息编辑：左边封面，右边字段。本地库和预览库共用，预览库没有别名、系列和版本标签（full 为假）。
import { computed } from 'vue'
import FButton from '@/desktop/ui/FButton.vue'
import FDialog from '@/desktop/ui/FDialog.vue'
import FSpinner from '@/desktop/ui/FSpinner.vue'
import FTextBox from '@/desktop/ui/FTextBox.vue'
import FToggle from '@/desktop/ui/FToggle.vue'
import { UiField } from '@/components/ui'
import { READING_STATUS_HINTS, READING_STATUS_LABELS } from '@/utils'

const GLYPH_ON = '\uE73E'
const GLYPH_ADD = '\uE710'
const show = defineModel('show', { type: Boolean, default: false })
const form = defineModel('form', { type: Object, required: true })
const props = defineProps({
  comic: { type: Object, default: null },
  coverUrl: { type: String, default: '' },
  full: { type: Boolean, default: false },
  badges: { type: Array, default: () => [] },
  canRefresh: { type: Boolean, default: false },
  refreshing: { type: Boolean, default: false },
  saving: { type: Boolean, default: false }
})
defineEmits(['save', 'refresh'])

const autoBadges = computed(() => props.comic?.name_badges_auto || [])
const shownBadges = computed(() => (form.value.versionBadges.auto ? autoBadges.value : form.value.versionBadges.badges))

function setAuto(auto) {
  // 从自动切到手动时，以识别结果为起点再改
  form.value.versionBadges = { auto, badges: auto ? form.value.versionBadges.badges : [...autoBadges.value] }
}

function toggleBadge(badge) {
  const on = shownBadges.value.includes(badge)
  form.value.versionBadges = {
    auto: false,
    badges: props.badges.filter((item) => (item === badge ? !on : shownBadges.value.includes(item)))
  }
}
</script>

<style scoped>
.ced {
  display: grid;
  grid-template-columns: 148px minmax(0, 1fr);
  gap: 24px;
  margin-top: 4px;
}

.ced-side {
  display: flex;
  flex-direction: column;
  align-items: center;
  gap: 8px;
}

.ced-cover {
  display: block;
  width: 148px;
  aspect-ratio: 5 / 7;
  border: 1px solid var(--f-card-stroke);
  border-radius: var(--f-radius-overlay);
  background: var(--f-control);
  box-shadow: var(--f-shadow-card);
  object-fit: cover;
}

.ced-meta {
  color: var(--f-text-2);
  font: 400 12px/16px var(--f-font-small);
}

.ced-main {
  display: flex;
  flex-direction: column;
  gap: 16px;
  min-width: 0;
}

.ced-main > .ui-field + .ui-field {
  margin-top: 0;
}

/* 焦点由输入框自己的底边表示，不要浏览器的粗框；标题会自己长高，不用手拉 */
.ced-main :deep(textarea:focus-visible) {
  outline: none;
}

.ced-main > .ui-field:first-child :deep(textarea) {
  resize: none;
}

.ced-row {
  display: grid;
  grid-template-columns: repeat(auto-fit, minmax(200px, 1fr));
  gap: 16px;
}

.ced-label {
  display: flex;
  align-items: center;
  justify-content: space-between;
}

.ced-label :deep(.f-toggle) {
  gap: 8px;
  color: var(--f-text-2);
  font-size: 12px;
}

.ced-seg {
  display: flex;
  height: 32px;
  padding: 2px;
  border: 1px solid var(--f-control-stroke);
  border-radius: var(--f-radius-control);
  background: var(--f-subtle-hover);
}

.ced-seg button {
  flex: 1;
  border: 1px solid transparent;
  border-radius: 3px;
  background: transparent;
  color: var(--f-text-2);
  font: 400 14px/20px var(--f-font);
}

.ced-seg button:hover {
  color: var(--f-text-1);
}

.ced-seg button.is-on {
  border-color: var(--f-accent);
  background: var(--f-accent);
  color: var(--f-accent-text);
  font-weight: 600;
}

.ced-pills {
  display: flex;
  flex-wrap: wrap;
  gap: 8px;
}

.ced-pills button {
  display: inline-flex;
  align-items: center;
  gap: 6px;
  height: 32px;
  padding: 0 14px 0 11px;
  border: 1px solid var(--f-control-stroke);
  border-radius: 16px;
  background: var(--f-control);
  color: var(--f-text-1);
  font: 400 14px/20px var(--f-font);
}

.ced-pills button .f-glyph {
  color: var(--f-text-2);
  font-size: 11px;
}

.ced-pills button:hover:not(:disabled) {
  background: var(--f-control-hover);
}

.ced-pills button.is-on {
  border-color: var(--f-accent);
  color: var(--f-accent);
}

.ced-pills button.is-on .f-glyph {
  color: inherit;
}

.ced-pills button:disabled {
  opacity: 0.55;
}

.ced-footer {
  display: flex;
  align-items: center;
  gap: 8px;
}

.ced-footer__gap {
  flex: 1;
}

.ced-footer :deep(.f-btn) {
  min-width: 96px;
}

@media (max-width: 640px) {
  .ced {
    grid-template-columns: minmax(0, 1fr);
  }

  .ced-side {
    display: none;
  }
}
</style>
