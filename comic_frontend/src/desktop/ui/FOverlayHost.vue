<template>
  <teleport to="body">
    <!-- 菜单 -->
    <div
      v-if="menuState.open"
      class="f-menu-catcher"
      @pointerdown.self="closeMenu"
      @contextmenu.prevent.self="closeMenu"
      @wheel.passive="closeMenu"
    >
      <FMenuList
        :key="menuState.key"
        :items="menuState.items"
        :point="menuState.anchor ? null : { x: menuState.x, y: menuState.y }"
        :anchor="menuState.anchor"
        root
        @close="closeMenu"
      />
    </div>

    <!-- 对话框 -->
    <transition name="f-dialog">
      <div v-if="dialogState.open" :key="dialogState.key" class="f-dialog-smoke is-ask" @keydown.esc.stop="finishDialog('close')">
        <div
          ref="dialogRef"
          class="f-dialog"
          role="dialog"
          aria-modal="true"
          :aria-label="dialogState.options.title"
          tabindex="-1"
        >
          <div class="f-dialog__body">
            <h2 v-if="dialogState.options.title" class="f-dialog__title">{{ dialogState.options.title }}</h2>
            <p v-if="dialogState.options.content" class="f-dialog__content">{{ dialogState.options.content }}</p>
          </div>
          <div class="f-dialog__footer">
            <FButton
              v-if="dialogState.options.primaryText"
              :variant="dialogState.options.danger ? 'standard' : 'accent'"
              :class="{ 'f-btn--danger': dialogState.options.danger }"
              data-autofocus
              data-role="primary"
              @click="finishDialog('primary')"
            >
              {{ dialogState.options.primaryText }}
            </FButton>
            <FButton v-if="dialogState.options.secondaryText" @click="finishDialog('secondary')">
              {{ dialogState.options.secondaryText }}
            </FButton>
            <FButton v-if="dialogState.options.closeText" data-role="close" @click="finishDialog('close')">
              {{ dialogState.options.closeText }}
            </FButton>
          </div>
        </div>
      </div>
    </transition>

    <!-- 提示条 -->
    <div class="f-toasts" aria-live="polite">
      <transition-group name="f-toast">
        <div v-for="item in toastState.items" :key="item.id" class="f-toast" :class="`is-${item.kind}`" role="status">
          <FSpinner v-if="item.kind === 'loading'" class="f-toast__icon" size="16" />
          <i v-else class="f-glyph f-toast__icon" aria-hidden="true">{{ toastGlyph(item.kind) }}</i>
          <span>{{ item.text }}</span>
        </div>
      </transition-group>
    </div>

    <!-- 悬停提示 -->
    <div v-if="tipState.open && tipState.rect" class="f-tip" :style="tipStyle" role="tooltip">{{ tipState.text }}</div>
  </teleport>
</template>

<script setup>
import { computed, nextTick, onMounted, onUnmounted, ref, watch } from 'vue'
import FButton from './FButton.vue'
import FMenuList from './FMenuList.vue'
import FSpinner from './FSpinner.vue'
import { closeMenu, dialogState, finishDialog, hideTip, menuState, tipState, toastState } from './overlays'

const TOAST_GLYPHS = { info: '\uE946', success: '\uE73E', error: '\uE783', warning: '\uE7BA' }
const toastGlyph = (kind) => TOAST_GLYPHS[kind] || TOAST_GLYPHS.info

const dialogRef = ref(null)

watch(() => dialogState.open, async (open) => {
  if (!open) return
  await nextTick()
  const target = dialogRef.value?.querySelector('[data-autofocus]') || dialogRef.value
  target?.focus()
})

// 提示放在元素下方，放不下就放上方；左右不出屏幕
const tipStyle = computed(() => {
  const rect = tipState.rect
  const width = Math.min(320, Math.max(40, tipState.text.length * 13 + 18))
  const left = Math.min(window.innerWidth - width - 8, Math.max(8, rect.left + rect.width / 2 - width / 2))
  const below = rect.bottom + 8 + 32 < window.innerHeight
  return {
    left: `${left}px`,
    maxWidth: '320px',
    top: below ? `${rect.bottom + 8}px` : 'auto',
    bottom: below ? 'auto' : `${window.innerHeight - rect.top + 8}px`
  }
})

function onWindowChange() {
  closeMenu()
  hideTip()
}

onMounted(() => {
  window.addEventListener('resize', onWindowChange)
  window.addEventListener('blur', onWindowChange)
  window.addEventListener('scroll', hideTip, { passive: true, capture: true })
})
onUnmounted(() => {
  window.removeEventListener('resize', onWindowChange)
  window.removeEventListener('blur', onWindowChange)
  window.removeEventListener('scroll', hideTip, { capture: true })
})
</script>

<style>
/* 层级：页面自己的弹窗 3100 < 看图层 3200 < 菜单 3240 < 确认框 3250 < 悬停提示 3260 < 提示条 3300。
   菜单和确认框随时可能从弹窗里弹出来，必须盖在它上面 */
.f-menu-catcher {
  position: fixed;
  inset: 0;
  z-index: 3240;
}

.f-dialog-smoke {
  position: fixed;
  inset: 0;
  z-index: 3100;
  display: grid;
  place-items: center;
  /* 在对话框上滚到头时，后面的页面不要跟着滚 */
  overflow: hidden;
  overscroll-behavior: contain;
  background: var(--f-smoke);
}
.f-dialog-smoke.is-ask { z-index: 3250; }
.f-dialog {
  width: min(548px, calc(100vw - 48px));
  min-width: 320px;
  border: 1px solid var(--f-flyout-stroke);
  border-radius: var(--f-radius-overlay);
  background: var(--f-flyout-solid);
  box-shadow: var(--f-shadow-dialog);
  overflow: hidden;
  outline: none;
  /* 内容多时正文滚动，底部按钮一直看得见 */
  display: flex;
  flex-direction: column;
  max-height: calc(100vh - 48px);
}
.f-dialog__body { flex: 1 1 auto; min-height: 0; overflow: auto; overscroll-behavior: contain; padding: 24px; }
.f-dialog__footer { flex: none; }
.f-dialog__title {
  margin: 0 0 12px;
  font: 600 20px/28px var(--f-font-display);
  color: var(--f-text-1);
}
.f-dialog__content {
  margin: 0;
  color: var(--f-text-1);
  white-space: pre-line;
}
.f-dialog__footer {
  display: grid;
  grid-auto-columns: 1fr;
  grid-auto-flow: column;
  gap: 8px;
  padding: 24px;
  border-top: 1px solid var(--f-card-stroke);
  background: var(--f-layer-solid);
}
.f-btn--danger { background: var(--f-danger); border-color: transparent; color: #fff; }
.f-btn--danger:hover:not(:disabled) { background: var(--f-danger); filter: brightness(1.08); }
html[data-theme='dark'] .f-btn--danger { color: #000; }

.f-dialog-enter-active { transition: opacity var(--f-fast) var(--f-ease); }
.f-dialog-enter-active .f-dialog { transition: transform var(--f-normal) var(--f-ease); }
.f-dialog-enter-from { opacity: 0; }
.f-dialog-enter-from .f-dialog { transform: scale(1.05); }
.f-dialog-leave-active { transition: opacity 83ms linear; }
.f-dialog-leave-to { opacity: 0; }

.f-tip {
  position: fixed;
  z-index: 3260;
  padding: 5px 8px 7px;
  border: 1px solid var(--f-flyout-stroke);
  border-radius: var(--f-radius-control);
  background: var(--f-flyout-solid);
  box-shadow: var(--f-shadow-tip);
  color: var(--f-text-1);
  font: 400 12px/16px var(--f-font-small);
  pointer-events: none;
  animation: f-tip-in var(--f-fast) var(--f-ease);
}
@keyframes f-tip-in { from { opacity: 0; } }

.f-toasts {
  position: fixed;
  left: 50%;
  bottom: 32px;
  z-index: 3300;
  display: flex;
  flex-direction: column;
  align-items: center;
  gap: 8px;
  transform: translateX(-50%);
  pointer-events: none;
}
.f-toast {
  display: flex;
  align-items: center;
  gap: 12px;
  max-width: min(560px, calc(100vw - 64px));
  padding: 10px 16px;
  border: 1px solid var(--f-flyout-stroke);
  border-radius: var(--f-radius-overlay);
  background: var(--f-flyout-solid);
  box-shadow: var(--f-shadow-flyout);
  color: var(--f-text-1);
  font: 400 14px/20px var(--f-font);
}
.f-toast__icon { color: var(--f-accent); font-size: 16px; }
.f-toast.is-success .f-toast__icon { color: var(--f-success); }
.f-toast.is-error .f-toast__icon { color: var(--f-danger); }
.f-toast.is-warning .f-toast__icon { color: var(--f-caution); }
.f-toast-enter-active { transition: opacity var(--f-fast) var(--f-ease), transform var(--f-normal) var(--f-ease); }
.f-toast-leave-active { transition: opacity 120ms linear; }
.f-toast-enter-from { opacity: 0; transform: translateY(12px); }
.f-toast-leave-to { opacity: 0; }
</style>
