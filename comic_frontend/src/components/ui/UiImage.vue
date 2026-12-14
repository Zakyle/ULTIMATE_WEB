<template>
  <div v-if="desktopUi" class="ui-image" :class="{ 'is-loaded': loaded, 'is-error': failed }">
    <img
      v-if="src && !failed"
      class="ui-image__img"
      :src="src"
      :alt="alt"
      :style="{ objectFit: fit, objectPosition: position }"
      :loading="lazyLoad ? 'lazy' : undefined"
      draggable="false"
      @load="onLoad"
      @error="onError"
    >
    <span v-if="!loaded && !failed && $slots.loading" class="ui-image__placeholder"><slot name="loading" /></span>
    <span v-if="failed && $slots.error" class="ui-image__placeholder"><slot name="error" /></span>
  </div>
  <van-image
    v-else
    :src="src"
    :fit="fit"
    :position="position"
    :alt="alt"
    :lazy-load="lazyLoad"
    :show-loading="showLoading"
    @load="onLoad"
    @error="onError"
  >
    <template v-if="$slots.loading" #loading><slot name="loading" /></template>
    <template v-if="$slots.error" #error><slot name="error" /></template>
  </van-image>
</template>

<script setup>
// 图片：桌面版是普通 <img>（浏览器原生懒加载），手机版照旧 van-image。
// 根元素是包着 <img> 的盒子，v-cover-crop 指令、class、@click 照常放在组件上。
import { ref, watch } from 'vue'
import { desktopUi } from '@/desktop/desktopUi'

const props = defineProps({
  src: { type: String, default: '' },
  fit: { type: String, default: 'fill' },
  position: { type: String, default: undefined },
  alt: { type: String, default: '' },
  lazyLoad: { type: Boolean, default: false },
  showLoading: { type: Boolean, default: true }
})
const emit = defineEmits(['load', 'error'])
const loaded = ref(false)
const failed = ref(false)

watch(() => props.src, () => {
  loaded.value = false
  failed.value = false
})

function onLoad(event) {
  loaded.value = true
  emit('load', event)
}

function onError(event) {
  failed.value = true
  emit('error', event)
}
</script>

<style>
.ui-image {
  position: relative;
  display: block;
  overflow: hidden;
}
.ui-image__img {
  display: block;
  width: 100%;
  height: 100%;
}
.ui-image__placeholder {
  position: absolute;
  inset: 0;
  display: grid;
  place-items: center;
}
</style>
