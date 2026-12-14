<template>
  <FEmpty v-if="desktopUi" class="ui-empty" :glyph="glyph || ''" :title="description">
    <slot />
  </FEmpty>
  <van-empty v-else :description="description" :image="image" :image-size="imageSize">
    <slot />
  </van-empty>
</template>

<script setup>
// 空状态：桌面版 Fluent 空状态（FEmpty，Vant 的 description 当主文字），手机版照旧 van-empty。
import FEmpty from '@/desktop/ui/FEmpty.vue'
import { desktopUi } from '@/desktop/desktopUi'

defineProps({
  description: { type: String, default: '' },
  image: { type: String, default: undefined },
  imageSize: { type: [Number, String], default: undefined },
  /** 桌面版的图标（Segoe Fluent Icons 字符），默认是「信息」 */
  glyph: { type: String, default: '' }
})
</script>
