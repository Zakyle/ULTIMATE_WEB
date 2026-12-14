<template>
  <i
    v-if="desktopUi && glyph"
    class="f-glyph ui-icon"
    :style="iconStyle"
    aria-hidden="true"
  >{{ glyph }}</i>
  <van-icon v-else :name="name" :size="size" :color="color" />
</template>

<script setup>
// 图标：桌面版用 Segoe Fluent Icons（vantGlyphs.js 里的对照表），手机版照旧 van-icon。
// class / title / @click 等直接透传到根元素。
import { computed } from 'vue'
import { desktopUi } from '@/desktop/desktopUi'
import { vantGlyph } from './vantGlyphs'

const props = defineProps({
  name: { type: String, default: '' },
  size: { type: [Number, String], default: undefined },
  color: { type: String, default: undefined }
})

const glyph = computed(() => vantGlyph(props.name))
const iconStyle = computed(() => {
  const style = {}
  if (props.size !== undefined && props.size !== '') {
    style.fontSize = typeof props.size === 'number' || /^\d+(\.\d+)?$/.test(String(props.size)) ? `${props.size}px` : props.size
  }
  if (props.color) style.color = props.color
  return style
})
</script>

<style>
.ui-icon {
  display: inline-flex;
  align-items: center;
  justify-content: center;
  font-style: normal;
  line-height: 1;
}
</style>
