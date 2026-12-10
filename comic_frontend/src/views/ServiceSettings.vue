<template>
  <div class="svc-page">
    <header class="svc-head">
      <h1 class="svc-head__title">服务设置</h1>
      <p class="svc-head__sub">端口、手机和局域网访问、数据目录。改完点「保存并重启服务」生效</p>
    </header>

    <FEmpty
      v-if="!desktopReady"
      glyph="&#xE968;"
      title="只能在桌面端修改"
      description="服务设置要读写这台电脑上的配置文件，请在 Ultimate 桌面端里打开。"
    />
    <div v-else-if="!form" class="svc-loading"><FSpinner /></div>

    <template v-else>
      <div class="svc-status" :class="{ 'is-warn': state.attach }">
        <i class="f-glyph svc-status__icon" aria-hidden="true">{{ state.attach ? '' : '' }}</i>
        <div class="svc-status__text">
          <strong>{{ state.attach ? '当前连接的服务不是桌面端启动的' : `服务运行中 · ${state.url}` }}</strong>
          <span v-if="state.attach">修改后需要到启动它的地方重启</span>
          <span class="svc-status__path" :title="state.config_path">配置文件：{{ state.config_path }}</span>
        </div>
        <FButton glyph="&#xE838;" @click="openDesktopConfigFolder">配置文件夹</FButton>
        <FButton glyph="&#xE9D9;" @click="openDesktopLogs">日志</FButton>
      </div>

      <section class="f-settings-group">
        <h2 class="f-settings-group__title">手机和局域网访问</h2>
        <FSettingsCard glyph="&#xE8EA;" title="允许手机等局域网设备访问" description="关闭后只有这台电脑能打开">
          <FToggle :model-value="lanEnabled" @update:model-value="setLan">{{ lanEnabled ? '开' : '关' }}</FToggle>
        </FSettingsCard>
        <FSettingsCard glyph="&#xE968;" title="监听地址" description="0.0.0.0 表示所有网卡；填 127.0.0.1 就只有本机">
          <FTextBox v-model.trim="form.host" class="svc-input" :clearable="false" aria-label="监听地址" />
        </FSettingsCard>
        <FSettingsCard glyph="&#xE774;" title="访问端口" description="浏览器和手机打开的地址就是这个端口">
          <FTextBox v-model.trim="form.frontend_port" class="svc-input svc-input--port" :clearable="false" aria-label="访问端口" />
        </FSettingsCard>
        <FSettingsCard glyph="&#xE72E;" title="使用 HTTPS" description="手机上用摄像头、剪贴板等功能需要 HTTPS；证书留空时自动生成自签名证书">
          <FToggle v-model="form.https">{{ form.https ? '开' : '关' }}</FToggle>
        </FSettingsCard>
        <template v-if="form.https">
          <FSettingsCard title="证书文件" class="svc-sub">
            <FTextBox v-model.trim="form.cert" class="svc-input svc-input--path" placeholder="留空自动生成" aria-label="证书文件" />
            <FButton @click="pick('cert', 'file')">浏览</FButton>
          </FSettingsCard>
          <FSettingsCard title="私钥文件" class="svc-sub">
            <FTextBox v-model.trim="form.key" class="svc-input svc-input--path" placeholder="留空自动生成" aria-label="私钥文件" />
            <FButton @click="pick('key', 'file')">浏览</FButton>
          </FSettingsCard>
        </template>
      </section>

      <section class="f-settings-group">
        <h2 class="f-settings-group__title">后端端口</h2>
        <p class="f-settings-group__note">只在本机监听，由访问端口转发</p>
        <FSettingsCard v-if="!form.auth_enabled" glyph="&#xE703;" title="后端端口" description="一般不用改，被别的程序占用时换一个">
          <FTextBox v-model.trim="form.backend_port" class="svc-input svc-input--port" :clearable="false" aria-label="后端端口" />
        </FSettingsCard>
        <template v-else>
          <FSettingsCard glyph="&#xE703;" title="隐私空间端口" description="设置了项目密码后，两个空间各用一个后端">
            <FTextBox v-model.trim="form.private_port" class="svc-input svc-input--port" :clearable="false" aria-label="隐私空间端口" />
          </FSettingsCard>
          <FSettingsCard glyph="&#xE703;" title="正常空间端口">
            <FTextBox v-model.trim="form.normal_port" class="svc-input svc-input--port" :clearable="false" aria-label="正常空间端口" />
          </FSettingsCard>
        </template>
      </section>

      <section class="f-settings-group">
        <h2 class="f-settings-group__title">数据目录</h2>
        <p class="f-settings-group__note">资料库、封面、缓存都放在这里</p>
        <FSettingsCard glyph="&#xE8B7;" title="正常空间">
          <FTextBox v-model.trim="form.data_dir" class="svc-input svc-input--path" :clearable="false" aria-label="正常空间数据目录" />
          <FButton @click="pick('data_dir', 'folder')">浏览</FButton>
        </FSettingsCard>
        <FSettingsCard glyph="&#xE8B7;" title="隐私空间" description="相对路径按正常空间目录的上一级计算">
          <FTextBox v-model.trim="form.private_data_dir" class="svc-input svc-input--path" :clearable="false" aria-label="隐私空间数据目录" />
          <FButton @click="pick('private_data_dir', 'folder')">浏览</FButton>
        </FSettingsCard>
        <FSettingsCard glyph="&#xE8C8;" title="把现有数据复制到新目录" description="换了目录时打开；旧目录保留不删。数据很多时复制要一段时间，期间服务暂停">
          <FToggle v-model="form.migrate">{{ form.migrate ? '开' : '关' }}</FToggle>
        </FSettingsCard>
      </section>

      <footer class="svc-foot">
        <FButton :disabled="Boolean(saving)" @click="save(false)">仅保存</FButton>
        <FButton variant="accent" :disabled="Boolean(saving) || state.attach" @click="save(true)">
          <FSpinner v-if="saving === 'restart'" size="16" />
          保存并重启服务
        </FButton>
      </footer>
    </template>
  </div>
</template>

<script setup>
// 服务设置：只在 Ultimate 桌面端里出现（要读写本机配置文件、重启服务），直接用桌面版组件
import { computed, onMounted, ref, watch } from 'vue'
import {
  desktopReady,
  loadServiceSettings,
  openDesktopConfigFolder,
  openDesktopLogs,
  pickServiceSettingsPath,
  saveServiceSettings
} from '@/runtime/desktopShell'
import FButton from '@/desktop/ui/FButton.vue'
import FEmpty from '@/desktop/ui/FEmpty.vue'
import FSettingsCard from '@/desktop/ui/FSettingsCard.vue'
import FSpinner from '@/desktop/ui/FSpinner.vue'
import FTextBox from '@/desktop/ui/FTextBox.vue'
import FToggle from '@/desktop/ui/FToggle.vue'
import { confirmDialog, toast } from '@/desktop/ui/overlays'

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
    toast('读取服务配置失败', 'error')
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
    const ok = await confirmDialog(
      '迁移数据',
      '会先停止服务，把现有数据复制到新目录，然后按新设置重启。数据多时需要一段时间，确定继续吗？',
      { primaryText: '继续' }
    )
    if (!ok) return
  }
  saving.value = restart ? 'restart' : 'save'
  try {
    const result = await saveServiceSettings({ ...form.value }, restart)
    if (!result.ok) {
      toast(result.message || '保存失败', 'error', 4000)
      return
    }
    // 重启时页面会断开再连上，提示留着直到重新加载
    toast(result.message, restart ? 'info' : 'success', restart ? 120000 : 2600)
  } finally {
    if (!restart) saving.value = ''
  }
}

onMounted(load)
watch(desktopReady, (ready) => { if (ready && !form.value) load() })
</script>

<style scoped>
.svc-page {
  max-width: 1040px;
  padding-bottom: 48px;
}
.svc-head__title {
  margin: 0;
  color: var(--f-text-1);
  font: 600 28px/36px var(--f-font-display);
}
.svc-head__sub {
  margin: 2px 0 20px;
  color: var(--f-text-2);
  font: 400 13px/18px var(--f-font);
}
.svc-loading { display: grid; place-items: center; padding: 96px 0; }

.svc-status {
  display: flex;
  align-items: center;
  gap: 12px;
  margin-bottom: 28px;
  padding: 12px 16px;
  border: 1px solid var(--f-card-stroke);
  border-radius: var(--f-radius-control);
  background: var(--f-success-bg);
}
.svc-status.is-warn { background: var(--f-caution-bg); }
.svc-status__icon { color: var(--f-success); font-size: 16px; }
.svc-status.is-warn .svc-status__icon { color: var(--f-caution); }
.svc-status__text {
  flex: 1;
  display: flex;
  flex-direction: column;
  min-width: 0;
  color: var(--f-text-1);
  font: 400 13px/18px var(--f-font);
}
.svc-status__text strong { font-weight: 600; }
.svc-status__path {
  overflow: hidden;
  color: var(--f-text-2);
  font: 400 12px/16px var(--f-font-small);
  white-space: nowrap;
  text-overflow: ellipsis;
}

.svc-input { width: 200px; }
.svc-input--port { width: 110px; }
.svc-input--path { width: 340px; }
.svc-sub :deep(.f-setting__head) { padding-left: 52px; }

.svc-foot {
  display: flex;
  justify-content: flex-end;
  gap: 8px;
  margin-top: 28px;
}
</style>
