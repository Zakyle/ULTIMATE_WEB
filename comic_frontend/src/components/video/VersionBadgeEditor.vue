<template>
  <UiField label="版本标签" class="version-badge-field">
    <template #input>
      <div class="version-badge-editor">
        <UiCheckbox
          v-if="hasAutoSource"
          :model-value="modelValue.auto"
          shape="square"
          icon-size="16px"
          class="auto-toggle"
          @update:model-value="setAuto"
        >
          {{ autoLabel }}<span class="auto-hint">（{{ autoText }}）</span>
        </UiCheckbox>
        <UiCheckboxGroup
          :model-value="shownBadges"
          direction="horizontal"
          :disabled="modelValue.auto"
          @update:model-value="setBadges"
        >
          <UiCheckbox
            v-for="badge in badgeOptions"
            :key="badge"
            :name="badge"
            shape="square"
            icon-size="16px"
          >{{ badge }}</UiCheckbox>
        </UiCheckboxGroup>
      </div>
    </template>
  </UiField>
</template>

<script setup>
import { computed } from 'vue'
import { UiCheckbox, UiCheckboxGroup, UiField } from '@/components/ui'

/**
 * 「版本标签」编辑（视频 / 漫画共用，漫画传 badges / auto-label）：modelValue = { auto: Boolean, badges: String[] }。
 * auto 为 true 时按本地文件名识别（显示识别结果，不可勾选）；关掉后以手动勾选为准，可以全不勾 = 不显示。
 * 没有本地文件名可识别的视频（预览库）不显示「自动」选项，只能手动设置。
 */
const VIDEO_VERSION_BADGES = ['LTX去码', '普通去码', '无码']

const props = defineProps({
  modelValue: { type: Object, default: () => ({ auto: true, badges: [] }) },
  autoBadges: { type: Array, default: () => [] },
  hasAutoSource: { type: Boolean, default: true },
  badges: { type: Array, default: () => [] },
  autoLabel: { type: String, default: '按文件名自动识别' }
})
const emit = defineEmits(['update:modelValue'])

const badgeOptions = computed(() => (props.badges.length ? props.badges : VIDEO_VERSION_BADGES))
const autoText = computed(() => (props.autoBadges.length ? props.autoBadges.join('、') : '无'))
const shownBadges = computed(() => (props.modelValue.auto ? props.autoBadges : props.modelValue.badges))

function setAuto(auto) {
  // 从自动切到手动时，以当前识别结果为起点再改
  emit('update:modelValue', { auto, badges: auto ? props.modelValue.badges : [...props.autoBadges] })
}

function setBadges(badges) {
  emit('update:modelValue', { auto: false, badges: badgeOptions.value.filter(badge => badges.includes(badge)) })
}
</script>

<style scoped>
.version-badge-editor {
  display: flex;
  flex-direction: column;
  gap: 10px;
  width: 100%;
}

.auto-toggle {
  font-size: 13px;
}

.auto-hint {
  color: var(--text-tertiary);
}

.version-badge-editor :deep(.van-checkbox--horizontal) {
  margin-right: 14px;
  margin-bottom: 2px;
}
</style>
