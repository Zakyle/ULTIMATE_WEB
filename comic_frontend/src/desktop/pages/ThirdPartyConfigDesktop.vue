<template>
  <div class="tp-page">
    <header class="tp-head">
      <h1 class="tp-head__title">第三方平台</h1>
      <p class="tp-head__sub">搜索、导入和补全信息用到的平台插件。开关即时生效，点条目进入配置</p>
    </header>

    <section class="f-settings-group">
      <h2 class="f-settings-group__title">插件</h2>
      <div v-if="!store.loaded && store.loading" class="tp-loading"><FSpinner /> 正在加载插件…</div>
      <template v-else-if="store.pluginRows.length > 0">
        <FSettingsCard
          v-for="row in store.pluginRows"
          :key="row.key"
          glyph="&#xEA86;"
          :title="row.label"
          :description="pluginMeta(row)"
          :to="{ name: 'ThirdPartyPluginConfig', params: { pluginKey: row.key } }"
        >
          <FToggle
            v-if="row.hasEnabled"
            :model-value="row.enabled"
            :disabled="store.isEnabledSaving(row.key)"
            @update:model-value="store.setPluginEnabled(row, $event)"
          >{{ row.enabled ? '开' : '关' }}</FToggle>
        </FSettingsCard>
      </template>
      <FEmpty v-else glyph="&#xEA86;" title="暂无可配置的第三方平台" />
    </section>

    <section v-if="store.pendingExtensions.length > 0" class="f-settings-group">
      <h2 class="f-settings-group__title">待重启生效</h2>
      <p class="f-settings-group__note">已安装，当前进程还没有加载</p>
      <FSettingsCard
        v-for="item in store.pendingExtensions"
        :key="item.plugin_id"
        glyph="&#xE895;"
        :title="item.name || item.plugin_id"
        :description="pendingLabel(item)"
      >
        <FButton
          v-if="item.source?.url"
          :disabled="store.isExtensionBusy(item.plugin_id)"
          @click="store.reinstallExtension(item.plugin_id)"
        >更新</FButton>
        <FButton
          v-tip="'删除扩展代码'"
          variant="subtle"
          glyph="&#xE74D;"
          aria-label="删除扩展代码"
          :disabled="store.isExtensionBusy(item.plugin_id)"
          @click="store.deleteExtension(item.plugin_id)"
        />
      </FSettingsCard>
    </section>

    <section class="f-settings-group">
      <h2 class="f-settings-group__title">安装扩展包</h2>
      <p class="f-settings-group__note">安装后需要重启应用才会生效</p>
      <FSettingsCard glyph="&#xE8B5;" title="本地扩展包" description="选择一个 .zip 安装">
        <FButton variant="accent" :disabled="store.installingPackage" @click="extensionFileInput?.click()">
          <FSpinner v-if="store.installingPackage" size="16" />
          选择 .zip
        </FButton>
      </FSettingsCard>
      <FSettingsCard glyph="&#xE774;" title="从 GitHub 安装" description="仓库地址或 Gist 链接">
        <FTextBox
          v-model="githubExtensionUrl"
          class="tp-url"
          placeholder="https://github.com/…"
          aria-label="仓库或 Gist 链接"
          @keydown.enter="installGithubExtension"
        />
        <FButton :disabled="store.installingGithub || !githubExtensionUrl.trim()" @click="installGithubExtension">
          <FSpinner v-if="store.installingGithub" size="16" />
          安装
        </FButton>
      </FSettingsCard>
      <FSettingsCard
        v-for="item in store.savedExtensionSources"
        :key="`source-${item.plugin_id}`"
        glyph="&#xE71B;"
        :title="item.plugin_id"
        :description="sourceLabel(item)"
      >
        <FButton :disabled="store.isExtensionBusy(item.plugin_id)" @click="store.reinstallExtension(item.plugin_id)">重新安装</FButton>
      </FSettingsCard>
      <input
        ref="extensionFileInput"
        class="tp-file"
        type="file"
        accept=".zip,application/zip"
        @change="installSelectedExtension"
      />
    </section>

    <section class="f-settings-group">
      <h2 class="f-settings-group__title">隐私空间可用范围</h2>
      <p class="f-settings-group__note">插件代码和配置仍由正常空间统一管理；这里只控制哪些插件能在隐私空间参与搜索、导入和播放</p>
      <FSettingsCard
        v-for="plugin in store.authorizablePlugins"
        :key="plugin.plugin_id"
        :title="plugin.name || plugin.plugin_id"
        :description="plugin.plugin_id"
      >
        <FToggle
          :model-value="store.isPrivatePluginEnabled(plugin.plugin_id)"
          @update:model-value="store.setPrivatePluginEnabled(plugin.plugin_id, $event)"
        >{{ store.isPrivatePluginEnabled(plugin.plugin_id) ? '允许' : '不允许' }}</FToggle>
      </FSettingsCard>
      <div class="tp-actions">
        <FButton
          variant="accent"
          :disabled="store.savingSpaceAccess || store.authorizablePlugins.length === 0"
          @click="store.saveSpaceAccess()"
        >
          <FSpinner v-if="store.savingSpaceAccess" size="16" />
          保存隐私空间授权
        </FButton>
      </div>
    </section>
  </div>
</template>

<script setup>
// 桌面版第三方平台配置：数据和操作都在 thirdParty store，和手机版共用
import { onMounted, ref } from 'vue'
import { useThirdPartyStore } from '@/stores/thirdParty'
import FButton from '@/desktop/ui/FButton.vue'
import FEmpty from '@/desktop/ui/FEmpty.vue'
import FSettingsCard from '@/desktop/ui/FSettingsCard.vue'
import FSpinner from '@/desktop/ui/FSpinner.vue'
import FTextBox from '@/desktop/ui/FTextBox.vue'
import FToggle from '@/desktop/ui/FToggle.vue'
import { vTip } from '@/desktop/ui/overlays'

defineOptions({ name: 'ThirdPartyConfigDesktop' })

const store = useThirdPartyStore()
const extensionFileInput = ref(null)
const githubExtensionUrl = ref('')

function pluginMeta(row) {
  const parts = []
  if (row.version) parts.push(`v${row.version}`)
  if (row.sourceType === 'gist') parts.push('Gist 安装')
  else if (row.sourceType === 'github') parts.push('GitHub 安装')
  else parts.push('内置')
  if (row.pluginId) parts.push(row.pluginId)
  return parts.join(' · ')
}

function pendingLabel(item) {
  return [item?.version ? `v${item.version}` : '', '重启应用后生效'].filter(Boolean).join(' · ')
}

function sourceLabel(item) {
  if (item?.type === 'gist') return '已保存的 Gist 安装来源'
  const repo = [item?.owner, item?.repo].filter(Boolean).join('/')
  return repo ? `GitHub · ${repo}` : '已保存安装来源'
}

async function installSelectedExtension(event) {
  const file = event?.target?.files?.[0]
  if (!file) return
  await store.installExtensionPackage(file)
  if (event?.target) event.target.value = ''
}

async function installGithubExtension() {
  if (!githubExtensionUrl.value.trim()) return
  const installed = await store.installExtensionFromGithub(githubExtensionUrl.value)
  if (installed) githubExtensionUrl.value = ''
}

onMounted(() => {
  store.loadConfig()
})
</script>

<style scoped>
.tp-page {
  max-width: 1040px;
  padding-bottom: 48px;
}
.tp-head__title {
  margin: 0;
  color: var(--f-text-1);
  font: 600 28px/36px var(--f-font-display);
}
.tp-head__sub {
  margin: 2px 0 20px;
  color: var(--f-text-2);
  font: 400 13px/18px var(--f-font);
}
.tp-loading {
  display: flex;
  align-items: center;
  gap: 12px;
  padding: 24px 16px;
  color: var(--f-text-2);
  font: 400 14px/20px var(--f-font);
}
.tp-url { width: 320px; }
.tp-file { display: none; }
.tp-actions {
  display: flex;
  justify-content: flex-end;
  margin-top: 8px;
}
</style>
