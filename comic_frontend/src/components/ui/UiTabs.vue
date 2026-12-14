<template>
  <div v-if="desktopUi" class="ui-tabs">
    <div class="f-pivot ui-tabs__nav" role="tablist">
      <button
        v-for="tab in tabs"
        :key="tab.key"
        type="button"
        role="tab"
        class="f-pivot__item"
        :class="{ 'is-active': tab.name === active }"
        :aria-selected="tab.name === active"
        :disabled="tab.disabled"
        @click="select(tab.name)"
      >{{ tab.title }}</button>
    </div>
    <slot />
  </div>
  <van-tabs v-else :active="active" :shrink="shrink" :sticky="sticky" @update:active="select">
    <slot />
  </van-tabs>
</template>

<script setup>
// 标签页：桌面版是 Fluent 的 Pivot（文字标签 + 下划线），手机版照旧 van-tabs。
// v-model:active 是当前 UiTab 的 name（没给 name 时是序号），用法同 Vant。
import { computed, provide, reactive } from 'vue'
import { desktopUi } from '@/desktop/desktopUi'
import { TABS_KEY } from './tabs'

const props = defineProps({
  active: { type: [String, Number], default: 0 },
  shrink: { type: Boolean, default: false },
  sticky: { type: Boolean, default: false }
})
const emit = defineEmits(['update:active', 'change'])

// 子标签在 setup 时按顺序登记（模板顺序）
const registered = reactive([])
const tabs = computed(() => registered.map((tab, index) => ({ ...tab, name: tab.name ?? index })))

function select(name) {
  if (name === props.active) return
  emit('update:active', name)
  emit('change', name)
}

provide(TABS_KEY, {
  register(tab) {
    registered.push(tab)
    return () => {
      const index = registered.indexOf(tab)
      if (index >= 0) registered.splice(index, 1)
    }
  },
  isActive(tab) {
    const index = registered.indexOf(tab)
    return (tab.name ?? index) === props.active
  }
})
</script>
