<template>
  <transition name="read-done">
    <div v-if="show" class="read-done" :class="{ 'is-raised': raised }" role="dialog" aria-label="读完确认" @click.stop>
      <div class="read-done__text">
        <strong>这本读完了吗？</strong>
        <span>标为已读后，进度不再变化</span>
      </div>
      <button type="button" class="read-done__btn" :disabled="busy" @click="$emit('later')">还没有</button>
      <button type="button" class="read-done__btn is-primary" :disabled="busy" @click="$emit('confirm')">读完了</button>
    </div>
  </transition>
</template>

<script setup>
// 读到最后一页时底部弹出的确认，不挡翻页；翻回前面会自己收起
defineProps({
  show: Boolean,
  busy: Boolean,
  // 阅读器菜单开着时往上让
  raised: Boolean
})
defineEmits(['confirm', 'later'])
</script>

<style scoped>
/* 固定深色，和阅读器的菜单一致 */
.read-done {
  position: fixed;
  bottom: calc(32px + env(safe-area-inset-bottom, 0px));
  left: 50%;
  z-index: 1100;
  display: flex;
  align-items: center;
  gap: 8px;
  width: max-content;
  max-width: calc(100vw - 24px);
  padding: 12px 12px 12px 18px;
  transform: translateX(-50%);
  border: 1px solid rgba(255, 255, 255, 0.14);
  border-radius: 14px;
  background: rgba(32, 32, 35, 0.96);
  box-shadow: 0 10px 34px rgba(0, 0, 0, 0.5);
  color: #f2f2f2;
}

.read-done.is-raised {
  bottom: calc(150px + env(safe-area-inset-bottom, 0px));
}

.read-done__text {
  display: flex;
  flex-direction: column;
  gap: 2px;
  min-width: 0;
  margin-right: 10px;
  font-size: 12px;
  line-height: 1.4;
  color: #b5b5b8;
}

.read-done__text strong {
  color: #fff;
  font-size: 15px;
  font-weight: 600;
}

.read-done__btn {
  flex: none;
  min-width: 76px;
  height: 36px;
  padding: 0 14px;
  border: 0;
  border-radius: 8px;
  background: rgba(255, 255, 255, 0.12);
  color: #f2f2f2;
  font-size: 14px;
  cursor: pointer;
}

.read-done__btn:hover {
  background: rgba(255, 255, 255, 0.18);
}

.read-done__btn.is-primary {
  background: var(--brand-500);
  color: #fff;
  font-weight: 600;
}

.read-done__btn.is-primary:hover {
  filter: brightness(1.08);
}

.read-done__btn:disabled {
  opacity: 0.6;
}

.read-done-enter-active,
.read-done-leave-active {
  transition: opacity 0.2s ease, transform 0.2s ease;
}

.read-done-enter-from,
.read-done-leave-to {
  opacity: 0;
  transform: translate(-50%, 16px);
}
</style>
