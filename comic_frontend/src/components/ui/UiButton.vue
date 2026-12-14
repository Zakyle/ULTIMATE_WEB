<template>
  <FButton
    v-if="desktopUi"
    class="ui-button"
    :variant="variant"
    :glyph="glyph"
    :type="nativeType"
    :disabled="disabled"
    :loading="loading"
    :compact="compact"
    :danger="type === 'danger'"
    :block="block"
  >
    <template v-if="$slots.default || text" #default><slot>{{ text }}</slot></template>
  </FButton>
  <van-button
    v-else
    :type="type"
    :size="size"
    :plain="plain"
    :block="block"
    :round="round"
    :square="square"
    :icon="icon"
    :loading="loading"
    :disabled="disabled"
    :native-type="nativeType"
    :text="text"
  >
    <slot />
  </van-button>
</template>

<script setup>
// 按钮：桌面版是 Fluent 按钮（FButton），手机版照旧 van-button。属性用 Vant 的写法：
//   type primary → 强调色实心（plain 时是普通按钮）；danger → 红字 / 红底；size small / mini → 紧凑
//   icon 是 Vant 图标名，桌面版换成对应的 Fluent 图标
import { computed } from 'vue'
import FButton from '@/desktop/ui/FButton.vue'
import { desktopUi } from '@/desktop/desktopUi'
import { vantGlyph } from './vantGlyphs'

const props = defineProps({
  type: { type: String, default: 'default' },
  size: { type: String, default: 'normal' },
  plain: { type: Boolean, default: false },
  block: { type: Boolean, default: false },
  round: { type: Boolean, default: false },
  square: { type: Boolean, default: false },
  icon: { type: String, default: '' },
  loading: { type: Boolean, default: false },
  disabled: { type: Boolean, default: false },
  nativeType: { type: String, default: 'button' },
  text: { type: String, default: '' }
})

const variant = computed(() => {
  if (props.type === 'primary' && !props.plain) return 'accent'
  if (props.type === 'danger' && !props.plain) return 'accent'
  return 'standard'
})
const compact = computed(() => props.size === 'small' || props.size === 'mini')
const glyph = computed(() => vantGlyph(props.icon))
</script>
