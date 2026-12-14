<template>
  <div v-if="desktopUi" v-show="active" class="ui-tab" role="tabpanel" :aria-label="title">
    <slot />
  </div>
  <van-tab v-else :title="title" :name="name" :disabled="disabled">
    <slot />
  </van-tab>
</template>

<script setup>
// 标签页里的一页：放在 UiTabs 里。桌面版只显示当前页（v-show，切走不销毁，同 Vant），手机版照旧 van-tab。
import { computed, inject, onBeforeUnmount, reactive, watch } from 'vue'
import { desktopUi } from '@/desktop/desktopUi'
import { TABS_KEY } from './tabs'

const props = defineProps({
  title: { type: String, default: '' },
  name: { type: [String, Number], default: undefined },
  disabled: { type: Boolean, default: false }
})

const parent = inject(TABS_KEY, null)
const entry = reactive({ key: Symbol('tab'), title: props.title, name: props.name, disabled: props.disabled })
watch(() => [props.title, props.name, props.disabled], ([title, name, disabled]) => {
  entry.title = title
  entry.name = name
  entry.disabled = disabled
})
const unregister = parent?.register(entry)
onBeforeUnmount(() => unregister?.())

const active = computed(() => (parent ? parent.isActive(entry) : true))
</script>
