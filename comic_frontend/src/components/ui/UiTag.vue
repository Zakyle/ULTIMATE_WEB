<template>
  <span
    v-if="desktopUi"
    class="ui-tag"
    :class="[`is-${type}`, `is-${size || 'small'}`, { 'is-plain': plain }]"
    :style="color ? { '--ui-tag-color': color } : undefined"
  >
    <span class="ui-tag__text"><slot /></span>
    <button
      v-if="closeable"
      type="button"
      class="ui-tag__close f-glyph"
      aria-label="移除"
      @click.stop="emit('close', $event)"
    >&#xE711;</button>
  </span>
  <van-tag
    v-else
    :type="type"
    :size="size"
    :plain="plain"
    :color="color"
    :closeable="closeable"
    @close="emit('close', $event)"
  >
    <slot />
  </van-tag>
</template>

<script setup>
// 标签：桌面版是 Fluent 风格的小标签（type 决定颜色，plain 是描边），手机版照旧 van-tag。
// closeable 时右侧有 ×，点了发 close。@click / role / tabindex 等透传到根元素。
import { desktopUi } from '@/desktop/desktopUi'

defineProps({
  type: { type: String, default: 'default' },
  size: { type: String, default: undefined },
  plain: { type: Boolean, default: false },
  color: { type: String, default: undefined },
  closeable: { type: Boolean, default: false }
})
const emit = defineEmits(['close'])
</script>

<style>
.ui-tag {
  --ui-tag-color: var(--f-text-2);
  display: inline-flex;
  align-items: center;
  gap: 4px;
  max-width: 100%;
  height: 22px;
  padding: 0 8px;
  border: 1px solid transparent;
  border-radius: 4px;
  background: var(--f-control);
  color: var(--f-text-1);
  font: 400 12px/16px var(--f-font);
  white-space: nowrap;
  vertical-align: middle;
}
.ui-tag.is-medium { height: 24px; font-size: 12px; }
.ui-tag.is-large { height: 28px; padding: 0 10px; font-size: 13px; }
.ui-tag__text { overflow: hidden; text-overflow: ellipsis; }
.ui-tag.is-primary { --ui-tag-color: var(--f-accent-fg); }
.ui-tag.is-success { --ui-tag-color: var(--f-success); }
.ui-tag.is-danger { --ui-tag-color: var(--f-danger); }
.ui-tag.is-warning { --ui-tag-color: var(--f-caution); }
.ui-tag:not(.is-default) {
  background: color-mix(in srgb, var(--ui-tag-color) 14%, transparent);
  color: var(--ui-tag-color);
}
.ui-tag.is-plain {
  border-color: color-mix(in srgb, var(--ui-tag-color) 55%, transparent);
  background: transparent;
  color: var(--ui-tag-color);
}
.ui-tag.is-plain.is-default { --ui-tag-color: var(--f-text-2); }
.ui-tag__close {
  display: grid;
  place-items: center;
  width: 16px;
  height: 16px;
  margin-right: -4px;
  padding: 0;
  border: 0;
  border-radius: 3px;
  background: transparent;
  color: inherit;
  font-size: 8px;
  cursor: default;
}
.ui-tag__close:hover { background: var(--f-subtle-hover); }
</style>
