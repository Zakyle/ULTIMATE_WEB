<template>
  <div class="empty-state" :class="{ compact }">
    <div class="empty-visual" aria-hidden="true">
      <div class="empty-glow" />
      <div class="empty-icon">
        <span v-if="icon" class="empty-emoji">{{ icon }}</span>
        <AppIcon v-else name="inbox" :size="compact ? 24 : 30" :stroke-width="1.6" />
      </div>
    </div>
    <h3 class="empty-title">{{ title }}</h3>
    <p v-if="description" class="empty-description">{{ description }}</p>
    <div v-if="$slots.action" class="empty-action">
      <slot name="action"></slot>
    </div>
  </div>
</template>

<script setup>
import AppIcon from '@/components/common/AppIcon.vue'

defineProps({
  // 传入 emoji / 文字时直接显示；默认使用线性图标
  icon: {
    type: String,
    default: ''
  },
  title: {
    type: String,
    default: '暂无数据'
  },
  description: {
    type: String,
    default: '当前列表为空'
  },
  compact: {
    type: Boolean,
    default: false
  }
})
</script>

<style scoped>
.empty-state {
  display: flex;
  flex-direction: column;
  align-items: center;
  justify-content: center;
  padding: 72px 24px;
  text-align: center;
  animation: emptyIn 520ms var(--ease-out) both;
}

.empty-state.compact {
  padding: 32px 20px;
}

.empty-visual {
  position: relative;
  margin-bottom: 20px;
}

.empty-glow {
  position: absolute;
  inset: -18px;
  border-radius: 50%;
  background: radial-gradient(circle, rgb(var(--brand-rgb) / 0.16) 0%, transparent 70%);
}

.empty-icon {
  position: relative;
  display: grid;
  place-items: center;
  width: 72px;
  height: 72px;
  border: 1px solid var(--border-soft);
  border-radius: var(--radius-xl);
  background: var(--surface-3);
  color: var(--brand-600);
  box-shadow: var(--shadow-md);
  transform: rotate(-4deg);
}

.compact .empty-icon {
  width: 52px;
  height: 52px;
  border-radius: var(--radius-lg);
}

.empty-emoji {
  font-size: 28px;
  line-height: 1;
}

.compact .empty-emoji {
  font-size: 22px;
}

.compact .empty-visual {
  margin-bottom: 14px;
}

.empty-title {
  margin: 0 0 6px;
  color: var(--text-strong);
  font-size: 18px;
  font-weight: 650;
  letter-spacing: -0.01em;
}

.compact .empty-title {
  font-size: 15px;
}

.empty-description {
  max-width: 320px;
  margin: 0;
  color: var(--text-tertiary);
  font-size: 14px;
  line-height: 1.6;
}

.compact .empty-description {
  font-size: 13px;
}

.empty-action {
  margin-top: 20px;
}

.compact .empty-action {
  margin-top: 12px;
}

@keyframes emptyIn {
  from {
    opacity: 0;
    transform: translateY(8px);
  }

  to {
    opacity: 1;
    transform: none;
  }
}
</style>
