<template>
  <div class="f-setting" :class="[attrs.class, { 'is-expanded': expanded, 'is-expander': expandable }]">
    <component
      :is="headerTag"
      class="f-setting__head"
      :class="{ 'is-clickable': clickable }"
      v-bind="headerAttrs"
      @click="onHeadClick"
    >
      <i v-if="glyph" class="f-glyph f-setting__icon" aria-hidden="true">{{ glyph }}</i>
      <span class="f-setting__copy">
        <span class="f-setting__title">{{ title }}</span>
        <span v-if="description || $slots.description" class="f-setting__desc">
          <slot name="description">{{ description }}</slot>
        </span>
      </span>
      <span v-if="$slots.default" class="f-setting__control" @click.stop>
        <slot />
      </span>
      <i v-if="expandable" class="f-glyph f-setting__chevron is-down" aria-hidden="true">&#xE70D;</i>
      <i v-else-if="clickable" class="f-glyph f-setting__chevron" aria-hidden="true">{{ external ? '' : '' }}</i>
    </component>
    <div v-if="expandable && expanded" class="f-setting__body">
      <slot name="body" />
    </div>
  </div>
</template>

<script setup>
// Windows 11 设置页的一行：图标 + 标题 + 说明 + 右侧控件。
//   可点击跳转：传 to（路由）或监听 click → 右侧显示 >
//   可展开：有 body 插槽时点标题行展开下面的内容（表单、说明等）
import { computed, ref, useAttrs, useSlots } from 'vue'
import { useRouter } from 'vue-router'

defineOptions({ inheritAttrs: false })

const props = defineProps({
  glyph: { type: String, default: '' },
  title: { type: String, required: true },
  description: { type: String, default: '' },
  to: { type: [String, Object], default: null },
  external: { type: Boolean, default: false },
  defaultExpanded: { type: Boolean, default: false }
})
// click 不声明成 emits：留在 attrs 里才能据此判断这一行可点
const attrs = useAttrs()
const slots = useSlots()
const router = useRouter()

const expandable = computed(() => Boolean(slots.body))
const clickable = computed(() => !expandable.value && Boolean(props.to || attrs.onClick))
const expanded = ref(props.defaultExpanded)

const headerTag = computed(() => (expandable.value || clickable.value ? 'button' : 'div'))
const headerAttrs = computed(() => {
  const base = { ...attrs }
  delete base.onClick
  delete base.class
  if (headerTag.value === 'button') {
    base.type = 'button'
    if (expandable.value) base['aria-expanded'] = expanded.value
  }
  return base
})

function onHeadClick(event) {
  if (expandable.value) {
    expanded.value = !expanded.value
    return
  }
  if (props.to) router.push(props.to)
  else attrs.onClick?.(event)
}

defineExpose({ expand: () => { expanded.value = true } })
</script>

<style>
.f-setting {
  border: 1px solid var(--f-card-stroke);
  border-radius: var(--f-radius-control);
  background: var(--f-card);
  background-clip: padding-box;
}
.f-setting + .f-setting { margin-top: 4px; }
.f-setting__head {
  display: flex;
  align-items: center;
  gap: 16px;
  width: 100%;
  min-height: 68px;
  padding: 12px 16px;
  border: 0;
  border-radius: inherit;
  background: transparent;
  color: var(--f-text-1);
  font: inherit;
  text-align: left;
}
button.f-setting__head { cursor: default; }
button.f-setting__head:hover { background: var(--f-card-hover); }
button.f-setting__head:active { background: var(--f-subtle-pressed); }
button.f-setting__head:focus-visible { outline: 2px solid var(--f-text-1); outline-offset: -2px; }
.f-setting__icon {
  flex: none;
  width: 20px;
  color: var(--f-text-1);
  font-size: 18px;
  text-align: center;
}
.f-setting__copy {
  flex: 1;
  display: flex;
  flex-direction: column;
  min-width: 0;
}
.f-setting__title { font: 400 14px/20px var(--f-font); }
.f-setting__desc {
  color: var(--f-text-2);
  font: 400 12px/16px var(--f-font-small);
  overflow-wrap: anywhere;
}
.f-setting__control {
  flex: none;
  display: flex;
  align-items: center;
  gap: 8px;
  max-width: 55%;
}
.f-setting__chevron {
  flex: none;
  color: var(--f-text-2);
  font-size: 12px;
  transition: transform var(--f-normal) var(--f-ease);
}
.f-setting.is-expanded .f-setting__chevron.is-down { transform: rotate(180deg); }
.f-setting.is-expanded .f-setting__head { border-radius: var(--f-radius-control) var(--f-radius-control) 0 0; }
.f-setting__body {
  padding: 16px 16px 16px 52px;
  border-top: 1px solid var(--f-card-stroke);
  animation: f-setting-open var(--f-normal) var(--f-ease);
}
@keyframes f-setting-open { from { opacity: 0; transform: translateY(-4px); } }

/* 分组标题 */
.f-settings-group + .f-settings-group { margin-top: 28px; }
.f-settings-group__title {
  margin: 0 0 8px 2px;
  color: var(--f-text-1);
  font: 600 14px/20px var(--f-font);
}
.f-settings-group__note {
  margin: -4px 0 8px 2px;
  color: var(--f-text-2);
  font: 400 12px/16px var(--f-font-small);
}
</style>
<style>
/* 设置行里的开关：文字「开 / 关」在开关左边，和 Windows 设置一致 */
.f-setting__control .f-toggle { flex-direction: row-reverse; }
.f-setting__control .f-toggle__label { min-width: 16px; color: var(--f-text-1); font: 400 14px/20px var(--f-font); }
</style>
