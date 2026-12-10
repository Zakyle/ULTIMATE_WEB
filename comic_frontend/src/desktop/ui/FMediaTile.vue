<template>
  <article
    class="f-tile"
    :class="{ 'is-selectable': selectable, 'is-selected': selected }"
    :role="selectable ? 'checkbox' : 'button'"
    :aria-checked="selectable ? selected : undefined"
    :aria-label="title"
    tabindex="0"
    @click="emit('click', $event)"
    @dblclick="emit('open', $event)"
    @keydown.space.prevent.self="emit('click', $event)"
    @keydown.enter.prevent.self="emit(selectable ? 'open' : 'click', $event)"
  >
    <div class="f-tile__cover" :style="{ aspectRatio: aspect }">
      <img
        v-if="src"
        :src="src"
        alt=""
        loading="lazy"
        decoding="async"
        draggable="false"
        :style="{ objectFit: fit }"
      >
      <span v-else class="f-tile__placeholder f-glyph" aria-hidden="true">&#xE8B9;</span>
      <span v-if="selectable" class="f-tile__check f-glyph" aria-hidden="true" @click.stop="emit('check', $event)">&#xE73E;</span>
      <span v-if="badge" class="f-tile__badge" :class="badgeClass">{{ badge }}</span>
      <div v-if="$slots.tools" class="f-tile__tools" @click.stop>
        <slot name="tools" />
      </div>
      <slot name="overlay" />
    </div>
    <h3 class="f-tile__title" :title="title">{{ title }}</h3>
    <p v-if="subtitle || $slots.subtitle" class="f-tile__sub">
      <slot name="subtitle">{{ subtitle }}</slot>
    </p>
  </article>
</template>

<script setup>
// 桌面版封面卡片：封面 + 标题 + 副标题。selectable 时左上角有勾选框（悬停或有选中项时出现），
// 点击由页面决定（通常是切换选中）；悬停工具按钮放 tools 插槽。
// 父元素加 .f-tiles-selecting 时所有勾选框常显。
defineProps({
  src: { type: String, default: '' },
  title: { type: String, default: '' },
  subtitle: { type: String, default: '' },
  aspect: { type: String, default: '3 / 4' },
  fit: { type: String, default: 'cover' },
  badge: { type: String, default: '' },
  badgeClass: { type: String, default: '' },
  selectable: { type: Boolean, default: false },
  selected: { type: Boolean, default: false }
})
// check：点了左上角的勾选框（页面里点卡片是打开、点勾是选中时用）
const emit = defineEmits(['click', 'open', 'check'])
</script>

<style>
.f-tiles {
  display: grid;
  grid-template-columns: repeat(auto-fill, minmax(var(--f-tile-min, 160px), 1fr));
  gap: 20px 16px;
}
.f-tiles.is-video { --f-tile-min: 250px; }

.f-tile {
  min-width: 0;
  border-radius: var(--f-radius-overlay);
  outline: none;
  cursor: default;
}
.f-tile:focus-visible .f-tile__cover { box-shadow: 0 0 0 2px var(--f-text-1); }
.f-tile__cover {
  position: relative;
  overflow: hidden;
  border-radius: var(--f-radius-overlay);
  background: var(--f-subtle-hover);
  box-shadow: 0 0 0 1px var(--f-card-stroke);
  transition: box-shadow var(--f-fast) var(--f-ease), transform var(--f-normal) var(--f-ease);
}
.f-tile:hover .f-tile__cover {
  box-shadow: 0 0 0 1px var(--f-card-stroke), var(--f-shadow-flyout);
  transform: translateY(-2px);
}
.f-tile.is-selected .f-tile__cover { box-shadow: 0 0 0 3px var(--f-accent); }
.f-tile__cover img {
  display: block;
  width: 100%;
  height: 100%;
}
.f-tile__placeholder {
  position: absolute;
  inset: 0;
  display: grid;
  place-items: center;
  color: var(--f-text-3);
  font-size: 28px;
}
.f-tile__check {
  position: absolute;
  top: 8px;
  left: 8px;
  display: grid;
  place-items: center;
  width: 22px;
  height: 22px;
  border: 1px solid rgb(255 255 255 / 0.9);
  border-radius: var(--f-radius-control);
  background: rgb(0 0 0 / 0.35);
  color: transparent;
  font-size: 12px;
  opacity: 0;
  transition: opacity var(--f-fast) var(--f-ease), background var(--f-fast) var(--f-ease);
}
.f-tile:hover .f-tile__check,
.f-tiles-selecting .f-tile__check { opacity: 1; }
.f-tile.is-selected .f-tile__check {
  border-color: var(--f-accent);
  background: var(--f-accent);
  color: var(--f-accent-text);
  opacity: 1;
}
.f-tile__badge {
  position: absolute;
  top: 8px;
  right: 8px;
  padding: 1px 6px 2px;
  border-radius: var(--f-radius-control);
  background: rgb(0 0 0 / 0.55);
  color: #fff;
  font: 400 11px/16px var(--f-font-small);
  backdrop-filter: blur(8px);
}
.f-tile__tools {
  position: absolute;
  right: 6px;
  bottom: 6px;
  display: flex;
  gap: 4px;
  opacity: 0;
  transition: opacity var(--f-fast) var(--f-ease);
}
.f-tile:hover .f-tile__tools,
.f-tile:focus-within .f-tile__tools { opacity: 1; }
.f-tile__tools .f-btn {
  border-color: transparent;
  background: rgb(0 0 0 / 0.55);
  color: #fff;
  backdrop-filter: blur(8px);
}
.f-tile__tools .f-btn:hover { background: rgb(0 0 0 / 0.75); }
.f-tile__title {
  display: -webkit-box;
  margin: 8px 2px 0;
  overflow: hidden;
  color: var(--f-text-1);
  font: 400 13px/18px var(--f-font);
  -webkit-box-orient: vertical;
  -webkit-line-clamp: 2;
}
.f-tile__sub {
  margin: 2px 2px 0;
  overflow: hidden;
  color: var(--f-text-3);
  font: 400 12px/16px var(--f-font-small);
  white-space: nowrap;
  text-overflow: ellipsis;
}
</style>
