<template>
  <div class="pc-page">
    <div v-if="loading" class="pc-loading"><FSpinner /> 正在加载插件配置…</div>
    <FEmpty
      v-else-if="!row"
      glyph="&#xEA86;"
      title="插件不存在或尚未加载"
    >
      <template #actions>
        <FButton @click="router.push({ name: 'ThirdPartyConfig' })">返回插件列表</FButton>
      </template>
    </FEmpty>

    <template v-else>
      <header class="pc-head">
        <span class="pc-head__icon f-glyph" aria-hidden="true">&#xEA86;</span>
        <div class="pc-head__main">
          <h1 class="pc-head__title">{{ row.label }}</h1>
          <p class="pc-head__meta">{{ summaryMeta }}</p>
        </div>
        <FToggle
          v-if="row.hasEnabled"
          :model-value="row.enabled"
          :disabled="store.isEnabledSaving(row.key)"
          @update:model-value="store.setPluginEnabled(row, $event)"
        >{{ row.enabled ? '已启用' : '未启用' }}</FToggle>
      </header>

      <section class="f-settings-group">
        <h2 class="f-settings-group__title">插件配置</h2>
        <div v-if="editableFields.length > 0" class="pc-card">
          <template v-for="field in editableFields" :key="field.key">
            <div v-if="field.type === 'boolean'" class="pc-switch">
              <span class="f-field__label">{{ field.label }}</span>
              <FToggle v-model="form[field.key]">{{ form[field.key] ? '开' : '关' }}</FToggle>
            </div>
            <label v-else-if="field.type === 'textarea'" class="f-field">
              <span class="f-field__label">{{ field.label }}</span>
              <textarea
                v-model="form[field.key]"
                class="pc-textarea"
                rows="4"
                spellcheck="false"
                :placeholder="field.placeholder || ''"
              />
            </label>
            <FTextBox
              v-else
              v-model="form[field.key]"
              :type="field.type === 'password' ? 'password' : (field.type === 'number' ? 'number' : 'text')"
              :label="field.label"
              :placeholder="field.placeholder || ''"
            />
          </template>
          <div class="pc-card__foot">
            <FButton @click="resetForm">还原</FButton>
            <FButton variant="accent" :disabled="store.isConfigSaving(row.key)" @click="saveConfig">
              <FSpinner v-if="store.isConfigSaving(row.key)" size="16" />
              保存配置
            </FButton>
          </div>
        </div>
        <FSettingsCard v-else glyph="&#xE946;" title="这个插件没有可编辑的配置项" />
      </section>

      <section v-if="row.actions.length > 0" class="f-settings-group">
        <h2 class="f-settings-group__title">操作</h2>
        <FSettingsCard
          v-for="action in row.actions"
          :key="action.key || action.label"
          glyph="&#xE8A7;"
          :title="action.label || action.key || '执行动作'"
          :description="action.description || ''"
        >
          <FButton @click="runAction(action)">打开</FButton>
        </FSettingsCard>
      </section>

      <section v-if="row.extension" class="f-settings-group">
        <h2 class="f-settings-group__title">扩展管理</h2>
        <p class="f-settings-group__note">更新和删除只处理扩展代码，已保存的平台配置和安装链接会保留；重启应用后生效</p>
        <FSettingsCard glyph="&#xE74C;" title="扩展代码" :description="extensionMeta">
          <FButton v-if="row.canUpdate" :disabled="extensionBusy" @click="store.reinstallExtension(row.pluginId)">更新插件</FButton>
          <FButton class="pc-danger" :disabled="extensionBusy" @click="store.deleteExtension(row.pluginId)">删除插件</FButton>
        </FSettingsCard>
      </section>
    </template>
  </div>
</template>

<script setup>
// 桌面版单个插件的配置页：数据和保存都在 thirdParty store，和手机版共用
import { computed, onMounted, ref, watch } from 'vue'
import { useRoute, useRouter } from 'vue-router'
import { useThirdPartyStore } from '@/stores/thirdParty'
import { openExternalUrl } from '@/runtime/browser'
import { resolveBackendApiUrl } from '@/runtime/endpoint'
import FButton from '@/desktop/ui/FButton.vue'
import FEmpty from '@/desktop/ui/FEmpty.vue'
import FSettingsCard from '@/desktop/ui/FSettingsCard.vue'
import FSpinner from '@/desktop/ui/FSpinner.vue'
import FTextBox from '@/desktop/ui/FTextBox.vue'
import FToggle from '@/desktop/ui/FToggle.vue'
import { toast } from '@/desktop/ui/overlays'

defineOptions({ name: 'ThirdPartyPluginConfigDesktop' })

const store = useThirdPartyStore()
const route = useRoute()
const router = useRouter()

const pluginKey = computed(() => String(route.params.pluginKey || ''))
const row = computed(() => store.rowForConfigKey(pluginKey.value))
const loading = computed(() => !store.loaded && store.loading)
const form = ref({})

const editableFields = computed(() => {
  const current = row.value
  if (!current) return []
  return current.fields.filter((field) => !(current.hasEnabled && String(field?.key || '') === current.enabledField))
})

function sourceText(sourceType) {
  if (sourceType === 'gist') return 'Gist 安装'
  if (sourceType === 'github') return 'GitHub 安装'
  return '内置插件'
}

const summaryMeta = computed(() => {
  const current = row.value
  if (!current) return ''
  return [current.version ? `v${current.version}` : '', sourceText(current.sourceType), current.pluginId || '']
    .filter(Boolean).join(' · ')
})

const extensionMeta = computed(() => {
  const current = row.value
  if (!current?.extension) return ''
  const parts = [`来源：${sourceText(current.sourceType)}`]
  if (current.version) parts.push(`版本 ${current.version}`)
  if (current.extension.directory) parts.push(`目录 ${current.extension.directory}`)
  return parts.join(' · ')
})

const extensionBusy = computed(() => (row.value?.pluginId ? store.isExtensionBusy(row.value.pluginId) : false))

function resetForm() {
  form.value = store.buildFieldForm(row.value)
}
watch([() => row.value?.key || '', () => store.loaded], resetForm, { immediate: true })

async function saveConfig() {
  if (!row.value) return
  await store.savePluginConfig(row.value.key, { ...form.value })
}

function runAction(action) {
  const kind = String(action?.kind || '').trim().toLowerCase()
  const rawUrl = String(action?.url || '').trim()
  if (kind !== 'open_url' || !rawUrl) {
    toast('当前动作暂不支持', 'error')
    return
  }
  const url = /^https?:\/\//i.test(rawUrl) ? rawUrl : resolveBackendApiUrl(rawUrl)
  if (!openExternalUrl(url, '_blank')) toast('浏览器拦截了弹窗，请允许后重试', 'error')
}

onMounted(() => {
  store.loadConfig()
})
</script>

<style scoped>
.pc-page {
  max-width: 1040px;
  padding-bottom: 48px;
}
.pc-loading {
  display: flex;
  align-items: center;
  gap: 12px;
  padding: 48px 0;
  color: var(--f-text-2);
  font: 400 14px/20px var(--f-font);
}
.pc-head {
  display: flex;
  align-items: center;
  gap: 16px;
  margin-bottom: 24px;
}
.pc-head__icon {
  display: grid;
  place-items: center;
  width: 48px;
  height: 48px;
  border-radius: var(--f-radius-overlay);
  background: color-mix(in srgb, var(--f-accent) 14%, transparent);
  color: var(--f-accent);
  font-size: 22px;
}
.pc-head__main { flex: 1; min-width: 0; }
.pc-head__title {
  margin: 0;
  color: var(--f-text-1);
  font: 600 28px/36px var(--f-font-display);
}
.pc-head__meta {
  margin: 0;
  color: var(--f-text-2);
  font: 400 13px/18px var(--f-font);
}

.pc-card {
  display: flex;
  flex-direction: column;
  gap: 16px;
  padding: 16px 20px;
  border: 1px solid var(--f-card-stroke);
  border-radius: var(--f-radius-overlay);
  background: var(--f-card);
  background-clip: padding-box;
}
.pc-card > * { max-width: 640px; }
.pc-card__foot {
  display: flex;
  justify-content: flex-end;
  gap: 8px;
  max-width: none;
  margin-top: 4px;
}
.pc-switch {
  display: flex;
  align-items: center;
  justify-content: space-between;
}
.pc-textarea {
  box-sizing: border-box;
  width: 100%;
  min-height: 88px;
  padding: 6px 10px;
  border: 1px solid var(--f-control-stroke);
  border-bottom-color: var(--f-control-stroke);
  border-radius: var(--f-radius-control);
  background: var(--f-control);
  color: var(--f-text-1);
  font: 400 13px/20px Consolas, "Cascadia Mono", monospace;
  resize: vertical;
  outline: none;
}
.pc-textarea:hover { background: var(--f-control-hover); }
.pc-textarea:focus {
  background: var(--f-layer-solid);
  border-bottom: 2px solid var(--f-accent);
}
.pc-danger { color: var(--f-danger); }
</style>
