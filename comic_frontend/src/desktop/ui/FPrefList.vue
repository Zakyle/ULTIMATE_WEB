<template>
  <FSettingsCard
    v-for="item in visibleItems"
    :key="item.key"
    :title="item.label"
    :description="item.desc || ''"
    :data-pref="item.key"
  >
    <FToggle
      v-if="item.type === 'switch'"
      :model-value="Boolean(values[item.key])"
      :aria-label="item.label"
      @update:model-value="emit('change', item.key, $event)"
    >{{ values[item.key] ? '开' : '关' }}</FToggle>
    <FComboBox
      v-else-if="item.type === 'select'"
      :model-value="values[item.key]"
      :options="item.options"
      :aria-label="item.label"
      @change="emit('change', item.key, $event)"
    />
    <FSlider
      v-else
      :model-value="Number(values[item.key])"
      :min="item.min"
      :max="item.max"
      :step="item.step"
      :unit="item.unit || ''"
      :aria-label="item.label"
      @update:model-value="emit('change', item.key, $event)"
    />
  </FSettingsCard>
</template>

<script setup>
import { desktopUi } from '@/desktop/desktopUi'
// 按清单渲染的一组设置（阅读器、播放器共用的 schema）：开关 / 下拉 / 滑块，桌面版样式
import { computed } from 'vue'
import { isAndroidShell } from '@/runtime/androidShell'
import FComboBox from './FComboBox.vue'
import FSettingsCard from './FSettingsCard.vue'
import FSlider from './FSlider.vue'
import FToggle from './FToggle.vue'

const props = defineProps({
  items: { type: Array, required: true },
  values: { type: Object, required: true }
})
const emit = defineEmits(['change'])

const visibleItems = computed(() => props.items.filter((item) => (!item.androidOnly || isAndroidShell) && (!item.desktopOnly || desktopUi.value) && (!item.visible || item.visible(props.values))))
</script>
