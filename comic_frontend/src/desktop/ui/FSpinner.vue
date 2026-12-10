<template>
  <svg class="f-spinner" :width="size" :height="size" viewBox="0 0 16 16" role="progressbar" aria-label="加载中">
    <circle cx="8" cy="8" r="6.5" />
  </svg>
</template>

<script setup>
// Fluent 的不确定进度环
defineProps({ size: { type: [Number, String], default: 32 } })
</script>

<style>
.f-spinner {
  flex: none;
  fill: none;
  stroke: var(--f-accent, currentColor);
  stroke-width: 1.5;
  stroke-linecap: round;
  animation: f-spin 1.4s linear infinite;
}
.f-spinner circle {
  stroke-dasharray: 1 40.8;
  transform-origin: center;
  animation: f-spin-dash 1.4s var(--f-ease, ease) infinite;
}
.f-btn .f-spinner { stroke: currentColor; }
@keyframes f-spin { to { transform: rotate(360deg); } }
@keyframes f-spin-dash {
  0% { stroke-dasharray: 1 40.8; stroke-dashoffset: 0; }
  50% { stroke-dasharray: 26 15.8; stroke-dashoffset: -8; }
  100% { stroke-dasharray: 1 40.8; stroke-dashoffset: -40.8; }
}
</style>
