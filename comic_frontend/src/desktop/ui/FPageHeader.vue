<template>
  <header class="f-page-head">
    <div class="f-page-head__text">
      <h1 class="f-page-head__title">
        <slot name="title">{{ title }}</slot>
      </h1>
      <p v-if="subtitle || $slots.subtitle" class="f-page-head__sub">
        <slot name="subtitle">{{ subtitle }}</slot>
      </p>
    </div>
    <div v-if="$slots.default" class="f-page-head__actions">
      <slot />
    </div>
  </header>
</template>

<script setup>
// 桌面版页面标题：大标题 + 一行说明，右侧放操作按钮
defineProps({
  title: { type: String, default: '' },
  subtitle: { type: String, default: '' }
})
</script>

<style>
.f-page-head {
  display: flex;
  align-items: flex-end;
  gap: 24px;
  margin-bottom: 20px;
}
.f-page-head__text { flex: 1; min-width: 0; }
.f-page-head__title {
  margin: 0;
  overflow: hidden;
  color: var(--f-text-1);
  font: 600 28px/36px var(--f-font-display);
  white-space: nowrap;
  text-overflow: ellipsis;
}
.f-page-head__sub {
  margin: 2px 0 0;
  color: var(--f-text-2);
  font: 400 13px/18px var(--f-font);
}
.f-page-head__actions {
  display: flex;
  flex: none;
  align-items: center;
  gap: 8px;
}
</style>
