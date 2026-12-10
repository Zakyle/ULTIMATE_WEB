<template>
  <DesktopShell v-if="desktopUi" />
  <MainLayout v-else />
</template>

<script setup>
// 电脑上用桌面版外壳（Fluent），手机、平板和 App 里用移动版布局
import DesktopShell from '@/desktop/DesktopShell.vue'
import MainLayout from '@/layouts/MainLayout.vue'
import { desktopUi } from '@/desktop/desktopUi'
</script>
