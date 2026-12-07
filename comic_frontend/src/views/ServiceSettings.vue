<template>
  <div class="service-settings desktop-page-shell">
    <van-nav-bar title="服务设置" left-text="返回" left-arrow @click-left="$router.back()" />

    <div v-if="!desktopReady" class="empty-hint">
      服务设置只能在 Ultimate 桌面端里修改。
    </div>

    <van-skeleton v-else-if="!form" title :row="10" class="settings-skeleton" />

    <template v-else>
      <div class="status-bar">
        <span class="dot" :class="{ warn: state.attach }" />
        <div class="status-text">
          <div>{{ state.attach ? '当前连接的服务不是桌面端启动的，修改后需要到启动它的地方重启' : `服务运行中 · ${state.url}` }}</div>
          <div class="status-path" :title="state.config_path">配置文件：{{ state.config_path }}</div>
        </div>
        <van-button size="small" plain @click="openDesktopConfigFolder">配置文件夹</van-button>
        <van-button size="small" plain @click="openDesktopLogs">日志</van-button>
      </div>

      <section class="settings-section">
        <div class="section-heading">
          <div>
            <h2>手机 / 局域网访问</h2>
          </div>
          <span class="section-note">手机、平板用浏览器访问的入口</span>
        </div>
        <div class="settings-card">
          <div class="row">
            <div class="copy">
              <span class="label">允许手机等局域网设备访问</span>
              <span class="desc">关闭后只有这台电脑能打开</span>
            </div>
            <van-switch :model-value="lanEnabled" @update:model-value="setLan" />
          </div>
          <div class="row">
            <div class="copy">
              <span class="label">监听地址</span>
              <span class="desc">0.0.0.0 表示所有网卡；只填 127.0.0.1 就仅本机</span>
            </div>
            <input v-model.trim="form.host" class="input" spellcheck="false">
          </div>
          <div class="row">
            <div class="copy">
              <span class="label">访问端口</span>
              <span class="desc">浏览器 / 手机打开的地址就是这个端口</span>
            </div>
            <input v-model.trim="form.frontend_port" class="input port" inputmode="numeric">
          </div>
          <div class="row">
            <div class="copy">
              <span class="label">使用 HTTPS</span>
              <span class="desc">手机上用摄像头、剪贴板等功能需要 HTTPS；证书留空时程序自动生成自签名证书</span>
            </div>
            <van-switch v-model="form.https" />
          </div>
          <template v-if="form.https">
            <div class="row">
              <div class="copy"><span class="label">证书文件</span></div>
              <div class="path-input">
                <input v-model.trim="form.cert" class="input" placeholder="留空自动生成" spellcheck="false">
                <van-button size="small" plain @click="pick('cert', 'file')">浏览</van-button>
              </div>
            </div>
            <div class="row">
              <div class="copy"><span class="label">私钥文件</span></div>
              <div class="path-input">
                <input v-model.trim="form.key" class="input" placeholder="留空自动生成" spellcheck="false">
                <van-button size="small" plain @click="pick('key', 'file')">浏览</van-button>
              </div>
            </div>
          </template>
        </div>
      </section>

      <section class="settings-section">
        <div class="section-heading">
          <div>
            <h2>后端端口</h2>
          </div>
          <span class="section-note">只在本机监听，由访问端口转发</span>
        </div>
        <div class="settings-card">
          <div v-if="!form.auth_enabled" class="row">
            <div class="copy">
              <span class="label">后端端口</span>
              <span class="desc">一般不用改，被别的程序占用时换一个</span>
            </div>
            <input v-model.trim="form.backend_port" class="input port" inputmode="numeric">
          </div>
          <template v-else>
            <div class="row">
              <div class="copy">
                <span class="label">隐私空间端口</span>
                <span class="desc">设置了项目密码后，两个空间各用一个后端</span>
              </div>
              <input v-model.trim="form.private_port" class="input port" inputmode="numeric">
            </div>
            <div class="row">
              <div class="copy"><span class="label">正常空间端口</span></div>
              <input v-model.trim="form.normal_port" class="input port" inputmode="numeric">
            </div>
          </template>
        </div>
      </section>

      <section class="settings-section">
        <div class="section-heading">
          <div>
            <h2>数据目录</h2>
          </div>
          <span class="section-note">资料库、封面、缓存都放在这里</span>
        </div>
        <div class="settings-card">
          <div class="row">
            <div class="copy"><span class="label">正常空间</span></div>
            <div class="path-input">
              <input v-model.trim="form.data_dir" class="input" spellcheck="false">
              <van-button size="small" plain @click="pick('data_dir', 'folder')">浏览</van-button>
            </div>
          </div>
          <div class="row">
            <div class="copy">
              <span class="label">隐私空间</span>
              <span class="desc">相对路径按正常空间目录的上一级计算</span>
            </div>
            <div class="path-input">
              <input v-model.trim="form.private_data_dir" class="input" spellcheck="false">
              <van-button size="small" plain @click="pick('private_data_dir', 'folder')">浏览</van-button>
            </div>
          </div>
          <div class="row">
            <div class="copy">
              <span class="label">把现有数据复制到新目录</span>
              <span class="desc">换了目录时打开；旧目录保留不删，数据很多时复制需要一段时间，期间服务暂停</span>
            </div>
            <van-switch v-model="form.migrate" />
          </div>
        </div>
      </section>

      <div class="actions">
        <van-button plain :loading="saving === 'save'" :disabled="Boolean(saving)" @click="save(false)">仅保存</van-button>
        <van-button
          type="primary"
          :loading="saving === 'restart'"
          :disabled="Boolean(saving) || state.attach"
          @click="save(true)"
        >
          保存并重启服务
        </van-button>
      </div>
    </template>
  </div>
</template>

<script setup>
import { computed, onMounted, ref, watch } from 'vue'
import { showConfirmDialog, showFailToast, showSuccessToast, showToast } from 'vant'
import {
  desktopReady,
  loadServiceSettings,
  openDesktopConfigFolder,
  openDesktopLogs,
  pickServiceSettingsPath,
  saveServiceSettings
} from '@/runtime/desktopShell'

defineOptions({ name: 'ServiceSettings' })

const state = ref({})
const form = ref(null)
const saving = ref('')

const lanEnabled = computed(() => !['127.0.0.1', 'localhost', '::1'].includes(String(form.value?.host || '')))

function setLan(on) {
  form.value.host = on ? '0.0.0.0' : '127.0.0.1'
}

async function load() {
  if (!desktopReady.value) return
  const result = await loadServiceSettings()
  if (!result) {
    showFailToast('读取服务配置失败')
    return
  }
  state.value = result
  form.value = { ...result.form, frontend_port: String(result.form.frontend_port) }
}

async function pick(field, kind) {
  const path = await pickServiceSettingsPath(kind, form.value[field] || '')
  if (path) form.value[field] = path
}

async function save(restart) {
  if (restart && form.value.migrate) {
    try {
      await showConfirmDialog({
        title: '迁移数据',
        message: '会先停止服务，把现有数据复制到新目录，然后按新设置重启。数据多时需要一段时间，确定继续吗？'
      })
    } catch (_) {
      return
    }
  }
  saving.value = restart ? 'restart' : 'save'
  try {
    const result = await saveServiceSettings({ ...form.value }, restart)
    if (!result.ok) {
      showFailToast({ message: result.message || '保存失败', duration: 3000 })
      return
    }
    if (restart) showToast({ message: result.message, duration: 0, forbidClick: true })
    else showSuccessToast(result.message)
  } finally {
    if (!restart) saving.value = ''
  }
}

onMounted(load)
watch(desktopReady, (ready) => { if (ready && !form.value) load() })
</script>

<style scoped>
/* 版式和系统设置一致：标题栏贴顶，内容左右缩进 12px */
.service-settings {
  min-height: 95vh;
  min-height: 95dvh;
  padding: 0 0 calc(24px + env(safe-area-inset-bottom, 0px));
}

.empty-hint {
  padding: 48px 16px;
  color: var(--text-tertiary);
  text-align: center;
}

.settings-skeleton {
  padding: 24px 0;
}

.status-bar {
  display: flex;
  align-items: center;
  gap: 10px;
  margin: 12px 12px 0;
  padding: 12px 16px;
  border: 1px solid var(--border-soft);
  border-radius: var(--radius-lg);
  background: var(--surface-2);
  font-size: 13px;
  color: var(--text-primary);
}

.dot {
  flex: none;
  width: 8px;
  height: 8px;
  border-radius: 50%;
  background: #30a46c;
}

.dot.warn {
  background: #f5a524;
}

.status-text {
  flex: 1;
  min-width: 0;
}

.status-path {
  margin-top: 2px;
  color: var(--text-tertiary);
  font-size: 12px;
  white-space: nowrap;
  overflow: hidden;
  text-overflow: ellipsis;
}

.settings-section {
  margin: 16px 12px 0;
}

.section-heading {
  display: flex;
  align-items: baseline;
  justify-content: space-between;
  gap: 12px;
  padding: 0 12px 8px;
}

.section-heading h2 {
  margin: 0;
  color: var(--text-primary);
  font-size: 14px;
  font-weight: 600;
  line-height: 1.4;
  letter-spacing: 0.01em;
}

.section-note {
  color: var(--text-tertiary);
  font-size: 12px;
  white-space: nowrap;
}

.settings-card {
  overflow: hidden;
  border: 1px solid var(--border-soft);
  border-radius: var(--radius-lg);
  background: var(--surface-2);
  box-shadow: var(--shadow-sm);
}

.row {
  display: flex;
  align-items: center;
  gap: 16px;
  min-height: 58px;
  padding: 10px 16px;
}

.row + .row {
  border-top: 1px solid var(--border-soft);
}

.copy {
  flex: 0 1 300px;
  min-width: 0;
  display: flex;
  flex-direction: column;
  gap: 3px;
}

.label {
  color: var(--text-primary);
  font-size: 14px;
}

.desc {
  color: var(--text-tertiary);
  font-size: 12px;
  line-height: 1.5;
}

.row > .van-switch {
  margin-left: auto;
}

.input {
  flex: 1;
  min-width: 0;
  height: 34px;
  padding: 0 10px;
  border: 1px solid var(--border-soft);
  border-radius: var(--radius-sm);
  background: var(--surface-1);
  color: var(--text-primary);
  font: inherit;
  font-size: 13px;
  outline: none;
}

.input:focus {
  border-color: var(--brand-500, #6d5dfc);
}

.input.port {
  flex: 0 0 120px;
  margin-left: auto;
}

.path-input {
  flex: 1;
  min-width: 0;
  display: flex;
  align-items: center;
  gap: 8px;
}

.actions {
  display: flex;
  justify-content: flex-end;
  gap: 10px;
  padding: 16px 12px 8px;
}
</style>
