<template>
  <button
    type="button"
    class="eyebrow-chip reading-status-chip"
    :class="`eyebrow-chip--${status}`"
    aria-haspopup="menu"
    title="点击更改阅读状态"
    @click="open"
  >
    {{ READING_STATUS_LABELS[status] }}
    <AppIcon name="chevron-down" :size="12" :stroke-width="2.4" />
    <UiActionSheet
      v-if="!desktopUi"
      v-model:show="showSheet"
      teleport="body"
      title="阅读状态"
      close-on-click-action
      :actions="sheetActions"
      @select="(action) => pick(action.value)"
    />
  </button>
</template>

<script setup>
// 详情页上的「未读 / 在读 / 已读」标签，点开可以改
import { computed, ref } from 'vue'
import AppIcon from '@/components/common/AppIcon.vue'
import { UiActionSheet } from '@/components/ui'
import { desktopUi } from '@/desktop/desktopUi'
import { showMenu } from '@/desktop/ui/overlays'
import { READING_STATUS_HINTS, READING_STATUS_LABELS } from '@/utils'

const props = defineProps({ status: { type: String, default: 'unread' } })
const emit = defineEmits(['change'])
const showSheet = ref(false)

const sheetActions = computed(() => Object.entries(READING_STATUS_LABELS).map(([value, name]) => ({
  name: value === props.status ? `${name}（现在）` : name,
  subname: READING_STATUS_HINTS[value],
  value
})))

function open(event) {
  if (!desktopUi.value) {
    showSheet.value = true
    return
  }
  showMenu(event.currentTarget, Object.entries(READING_STATUS_LABELS).map(([value, label]) => ({
    label,
    checked: value === props.status,
    onClick: () => pick(value)
  })))
}

function pick(value) {
  if (value !== props.status) emit('change', value)
}
</script>

<style scoped>
.reading-status-chip {
  gap: 3px;
  border: 0;
  font-family: inherit;
  cursor: pointer;
}

.reading-status-chip:hover {
  filter: brightness(0.94);
}
</style>
