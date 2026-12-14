<template>
  <section v-if="desktopUi" class="ui-cell-group" :class="{ 'is-inset': inset }">
    <h3 v-if="title || $slots.title" class="ui-cell-group__title"><slot name="title">{{ title }}</slot></h3>
    <div class="ui-cell-group__body"><slot /></div>
  </section>
  <van-cell-group v-else :title="title" :inset="inset" :border="border">
    <template v-if="$slots.title" #title><slot name="title" /></template>
    <slot />
  </van-cell-group>
</template>

<script setup>
// 单元格分组：桌面版是 Fluent 的圆角列表卡片（标题在卡片上方），手机版照旧 van-cell-group。
import { desktopUi } from '@/desktop/desktopUi'

defineProps({
  title: { type: String, default: '' },
  inset: { type: Boolean, default: false },
  border: { type: Boolean, default: true }
})
</script>

<style>
.ui-cell-group + .ui-cell-group { margin-top: 16px; }
.ui-cell-group__title {
  margin: 0 0 8px;
  color: var(--f-text-1);
  font: 600 14px/20px var(--f-font);
}
.ui-cell-group__body {
  overflow: hidden;
  border: 1px solid var(--f-card-stroke);
  border-radius: var(--f-radius-overlay, 8px);
  background: var(--f-card);
}
</style>
