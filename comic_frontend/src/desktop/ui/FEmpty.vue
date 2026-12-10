<template>
  <div class="f-empty">
    <i class="f-glyph f-empty__glyph" aria-hidden="true">{{ glyph }}</i>
    <p class="f-empty__title">{{ title }}</p>
    <p v-if="description" class="f-empty__desc">{{ description }}</p>
    <div v-if="$slots.default" class="f-empty__actions"><slot /></div>
  </div>
</template>

<script setup>
defineProps({
  glyph: { type: String, default: '' },
  title: { type: String, default: '' },
  description: { type: String, default: '' }
})
</script>

<style>
.f-empty {
  display: flex;
  flex-direction: column;
  align-items: center;
  padding: 72px 24px;
  text-align: center;
}
.f-empty__glyph {
  margin-bottom: 16px;
  color: var(--f-text-3);
  font-size: 40px;
}
.f-empty__title {
  margin: 0;
  color: var(--f-text-1);
  font: 600 16px/22px var(--f-font);
}
.f-empty__desc {
  margin: 6px 0 0;
  max-width: 420px;
  color: var(--f-text-2);
  font: 400 13px/20px var(--f-font);
}
.f-empty__actions {
  display: flex;
  gap: 8px;
  margin-top: 20px;
}
</style>
