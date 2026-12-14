<template>
  <div
    v-if="desktopUi"
    class="ui-cell"
    :class="{ 'is-interactive': interactive, 'is-disabled': disabled, 'is-center': center }"
    :role="interactive ? 'button' : undefined"
    :tabindex="interactive && !disabled ? 0 : undefined"
    :aria-disabled="disabled || undefined"
    @click="onClick"
    @keydown.enter="onClick"
  >
    <span v-if="$slots.icon || iconGlyph" class="ui-cell__icon">
      <slot name="icon"><i class="f-glyph" aria-hidden="true">{{ iconGlyph }}</i></slot>
    </span>
    <span class="ui-cell__main">
      <span v-if="title || $slots.title" class="ui-cell__title"><slot name="title">{{ title }}</slot></span>
      <span v-if="label || $slots.label" class="ui-cell__label"><slot name="label">{{ label }}</slot></span>
    </span>
    <span v-if="hasValue || $slots.value || $slots.default" class="ui-cell__value">
      <slot name="value"><slot>{{ value }}</slot></slot>
    </span>
    <slot name="right-icon">
      <i v-if="isLink" class="f-glyph ui-cell__arrow" aria-hidden="true">&#xE76C;</i>
    </slot>
    <slot name="extra" />
  </div>
  <van-cell
    v-else
    :title="title"
    :value="value"
    :label="label"
    :icon="icon"
    :is-link="isLink"
    :clickable="clickable"
    :to="to"
    :center="center"
    :border="border"
    @click="emit('click', $event)"
  >
    <template v-for="name in passSlots" :key="name" #[name]><slot :name="name" /></template>
  </van-cell>
</template>

<script setup>
// 单元格：桌面版是 Fluent 列表行（左图标、标题和说明，右边值和箭头，可点时有悬停），手机版照旧 van-cell。
// to 是路由地址（点了跳转）；icon 是 Vant 图标名；插槽 title / label / value / icon / right-icon / extra 同 Vant。
import { computed, useSlots } from 'vue'
import { useRouter } from 'vue-router'
import { desktopUi } from '@/desktop/desktopUi'
import { vantGlyph } from './vantGlyphs'

const props = defineProps({
  title: { type: [String, Number], default: '' },
  value: { type: [String, Number], default: '' },
  label: { type: String, default: '' },
  icon: { type: String, default: '' },
  isLink: { type: Boolean, default: false },
  clickable: { type: Boolean, default: null },
  to: { type: [String, Object], default: undefined },
  center: { type: Boolean, default: false },
  border: { type: Boolean, default: true },
  disabled: { type: Boolean, default: false }
})
const emit = defineEmits(['click'])
const router = useRouter()
const slots = useSlots()

const iconGlyph = computed(() => vantGlyph(props.icon))
const hasValue = computed(() => props.value !== '' && props.value !== null && props.value !== undefined)
const interactive = computed(() => props.clickable ?? (props.isLink || Boolean(props.to)))
const passSlots = computed(() => ['title', 'label', 'value', 'icon', 'right-icon', 'extra', 'default'].filter((name) => slots[name]))

function onClick(event) {
  if (props.disabled) return
  emit('click', event)
  if (props.to) router.push(props.to)
}
</script>

<style>
.ui-cell {
  display: flex;
  align-items: center;
  gap: 12px;
  min-height: 44px;
  padding: 10px 16px;
  color: var(--f-text-1);
  font: 400 14px/20px var(--f-font);
}
.ui-cell + .ui-cell { border-top: 1px solid var(--f-divider, var(--f-card-stroke)); }
.ui-cell.is-interactive { cursor: default; }
.ui-cell.is-interactive:hover { background: var(--f-subtle-hover); }
.ui-cell.is-interactive:active { background: var(--f-subtle-pressed); }
.ui-cell.is-interactive:focus-visible { outline: 2px solid var(--f-focus-outer, var(--f-accent)); outline-offset: -2px; }
.ui-cell.is-disabled { opacity: 0.5; }
.ui-cell__icon { display: inline-flex; flex: none; color: var(--f-text-2); font-size: 16px; }
.ui-cell__main { display: flex; flex: 1; flex-direction: column; min-width: 0; }
.ui-cell__title { overflow: hidden; text-overflow: ellipsis; }
.ui-cell__label { margin-top: 2px; color: var(--f-text-2); font-size: 12px; line-height: 16px; }
.ui-cell__value { display: inline-flex; flex: none; align-items: center; gap: 8px; max-width: 50%; color: var(--f-text-2); }
.ui-cell__arrow { flex: none; color: var(--f-text-3); font-size: 12px; }
</style>
