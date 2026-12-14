<template>
  <teleport v-if="desktopUi" to="body">
    <transition name="f-dialog" @after-enter="emit('opened')" @after-leave="emit('closed')">
      <div
        v-if="show"
        class="f-dialog-smoke ui-modal-smoke"
        @pointerdown.self="closeOnClickOverlay && close()"
        @keydown.esc.stop="close"
      >
        <div
          ref="panelRef"
          class="f-dialog ui-modal"
          :class="attrs.class"
          :style="desktopStyle"
          role="dialog"
          aria-modal="true"
          tabindex="-1"
        >
          <slot />
        </div>
      </div>
    </transition>
  </teleport>
  <van-popup
    v-else
    v-bind="attrs"
    :show="show"
    :position="position"
    :round="round"
    :teleport="teleport"
    :close-on-click-overlay="closeOnClickOverlay"
    @update:show="emit('update:show', $event)"
    @opened="emit('opened')"
    @closed="emit('closed')"
  >
    <slot />
  </van-popup>
</template>

<script setup>
// 自定义内容的弹窗：桌面版是居中的 Fluent 对话框外壳（内容、按钮都由插槽自己画，Esc / 点遮罩关闭），
// 手机版照旧 van-popup（position / round / teleport / style 等原样传过去）。
// 桌面版不用手机版的 style（底部弹层的高度没有意义），要指定尺寸用 desktop-style。
// 组件上的 class 在桌面版加在对话框面板上，但父组件的 scoped 样式够不到它，样式请写在插槽内容上。
// 有固定「确定 / 取消」底栏的表单弹层用 AdaptiveSheet。
import { nextTick, ref, useAttrs, watch } from 'vue'
import { desktopUi } from '@/desktop/desktopUi'

defineOptions({ inheritAttrs: false })
const props = defineProps({
  show: { type: Boolean, default: false },
  closeOnClickOverlay: { type: Boolean, default: true },
  position: { type: String, default: 'center' },
  round: { type: Boolean, default: false },
  teleport: { type: [String, Object], default: undefined },
  desktopStyle: { type: [String, Object], default: undefined }
})
const emit = defineEmits(['update:show', 'opened', 'closed'])
const attrs = useAttrs()
const panelRef = ref(null)

function close() {
  emit('update:show', false)
}

watch(() => props.show, async (value) => {
  if (!value || !desktopUi.value) return
  await nextTick()
  panelRef.value?.focus()
})
</script>

<style>
.ui-modal {
  width: auto;
  max-width: calc(100vw - 48px);
}
</style>
