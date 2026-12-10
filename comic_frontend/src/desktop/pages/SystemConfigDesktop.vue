<template>
  <div class="set-page">
    <header class="set-head">
      <h1 class="set-head__title">设置</h1>
      <nav class="set-tabs" role="tablist" aria-label="设置分类">
        <button
          v-for="item in TABS"
          :key="item.key"
          type="button"
          role="tab"
          class="set-tab"
          :class="{ 'is-active': activeTab === item.key }"
          :aria-selected="activeTab === item.key"
          @click="selectTab(item.key)"
        >{{ item.label }}</button>
      </nav>
    </header>

    <!-- ========== 通用 ========== -->
    <div v-if="activeTab === 'general'" class="set-panel" role="tabpanel">
      <section class="f-settings-group">
        <h2 class="f-settings-group__title">个性化</h2>
        <FSettingsCard glyph="&#xE790;" title="界面主题" description="应用整体外观，可以跟随系统深浅色；只保存在这台设备">
          <FComboBox :model-value="configStore.appTheme" :options="dropdownColumnMap.appTheme" aria-label="界面主题" @change="selectOption('appTheme', $event)" />
        </FSettingsCard>
        <FSettingsCard glyph="&#xE771;" title="强调色" description="按钮、选中项和进度条的颜色。默认跟随 Windows 设置里的强调色" default-expanded>
          <span class="set-accent-now">
            <i class="set-swatch is-small" :style="{ background: accentColor }" />
            {{ accentLabel }}
          </span>
          <template #body>
            <div class="set-swatches" role="radiogroup" aria-label="强调色">
              <button
                v-for="preset in ACCENT_PRESETS"
                :key="preset.value"
                v-tip="preset.label"
                type="button"
                role="radio"
                class="set-swatch"
                :class="{ 'is-active': accentChoice === preset.value, 'is-system': preset.value === 'system' }"
                :aria-checked="accentChoice === preset.value"
                :aria-label="preset.label"
                :style="preset.value === 'system' ? null : { background: preset.value }"
                @click="setAccentChoice(preset.value)"
              >
                <i v-if="accentChoice === preset.value" class="f-glyph" aria-hidden="true">&#xE73E;</i>
              </button>
            </div>
          </template>
        </FSettingsCard>
      </section>

      <section class="f-settings-group">
        <h2 class="f-settings-group__title">列表与内容</h2>
        <FSettingsCard glyph="&#xE8FD;" title="列表分页数量" description="本地库、预览库等列表每页显示多少条">
          <FComboBox :model-value="dropdownValueMap.pageSize" :options="dropdownColumnMap.pageSize" aria-label="列表分页数量" @change="selectOption('pageSize', $event)" />
        </FSettingsCard>
        <FSettingsCard glyph="&#xE8A9;" title="视频分 P 每页数量" description="视频详情页的分 P、选集和文件夹播放列表，超过就分页；只保存在这台设备">
          <FComboBox :model-value="dropdownValueMap.episodePageSize" :options="dropdownColumnMap.episodePageSize" aria-label="视频分 P 每页数量" @change="selectOption('episodePageSize', $event)" />
        </FSettingsCard>
        <FSettingsCard glyph="&#xE91B;" title="视频预览图数量" description="打开视频详情页时截几张，已经截好的不变">
          <FComboBox :model-value="dropdownValueMap.previewCount" :options="dropdownColumnMap.previewCount" aria-label="视频预览图数量" @change="selectOption('previewCount', $event)" />
        </FSettingsCard>
      </section>

      <section class="f-settings-group">
        <h2 class="f-settings-group__title">平台与诊断</h2>
        <FSettingsCard glyph="&#xE9D9;" title="详细日志" description="开启后记录更完整的诊断日志；关闭时只保留错误和重要操作">
          <FToggle :model-value="debugModeValue" @update:model-value="onDebugMode">{{ debugModeValue ? '开' : '关' }}</FToggle>
        </FSettingsCard>
        <FSettingsCard
          v-if="isNormalSpace"
          glyph="&#xE71B;"
          title="第三方平台"
          description="搜索、导入和补全信息用到的平台插件"
          to="/config/third-party"
        />
      </section>

      <section class="f-settings-group">
        <h2 class="f-settings-group__title">服务与数据</h2>
        <FSettingsCard
          glyph="&#xE72E;"
          title="项目密码"
          :description="canChangeProjectPassword ? '修改登录密码，保存后立即生效' : '只有正常空间可以修改'"
        >
          <template #body>
            <div class="set-form">
              <FTextBox v-model="projectPassword" type="password" label="新密码" placeholder="输入新的登录密码" :disabled="!canChangeProjectPassword" />
              <FTextBox v-model="projectPasswordConfirm" type="password" label="确认密码" placeholder="再输入一次" :disabled="!canChangeProjectPassword" />
              <div class="set-form__actions">
                <FButton variant="accent" :disabled="!canChangeProjectPassword || savingProjectPassword" @click="saveProjectPassword">
                  保存密码
                </FButton>
              </div>
            </div>
          </template>
        </FSettingsCard>

        <FSettingsCard
          v-if="desktopReady"
          glyph="&#xE968;"
          title="服务设置"
          description="数据目录、端口、手机和局域网访问"
          to="/service-settings"
        />
        <FSettingsCard v-else glyph="&#xE8B7;" title="数据目录" :description="runtimeDataDir || '正在读取当前运行目录'">
          <template #body>
            <div class="set-form">
              <p class="set-note">修改后会重启服务；选择迁移会同时移动现有数据。</p>
              <dl class="set-paths">
                <dt>当前运行目录</dt><dd><code>{{ runtimeDataDir || '读取中…' }}</code></dd>
                <template v-if="resolvedDataDir && resolvedDataDir !== runtimeDataDir">
                  <dt>待生效目录</dt><dd><code>{{ resolvedDataDir }}</code></dd>
                </template>
              </dl>
              <FTextBox v-model="systemDataDir" label="数据目录" placeholder="例如 D:\MyData\ULTIMATE" />
              <div class="set-form__actions">
                <FButton variant="accent" :disabled="Boolean(savingSystemConfigMode)" @click="saveSystemDataDirWithMigration">保存并迁移数据</FButton>
                <FButton :disabled="Boolean(savingSystemConfigMode)" @click="saveSystemDataDirWithoutMigration">只改路径，不迁移</FButton>
              </div>
            </div>
          </template>
        </FSettingsCard>

        <FSettingsCard glyph="&#xE713;" title="配置文件目录" :description="selectedConfigDir || runtimeConfigDir || '正在读取当前配置目录'">
          <template #body>
            <div class="set-form">
              <p class="set-note">会迁移 server_config.json 和 third_party_config.json，保存后自动重启服务。</p>
              <dl class="set-paths">
                <dt>当前运行目录</dt><dd><code>{{ runtimeConfigDir || '读取中…' }}</code></dd>
                <template v-if="selectedConfigDir && selectedConfigDir !== runtimeConfigDir">
                  <dt>重启后生效</dt><dd><code>{{ selectedConfigDir }}</code></dd>
                </template>
                <dt>默认目录</dt><dd><code>{{ defaultConfigDir || '-' }}</code>（来源：{{ configDirSourceLabel }}）</dd>
              </dl>
              <FTextBox v-model="configDirInput" label="配置目录" placeholder="例如 C:\Users\用户名\AppData\Roaming\ULTIMATE_WEB" />
              <div class="set-form__actions">
                <FButton variant="accent" :disabled="savingConfigDir" @click="saveConfigDir">保存并迁移配置文件</FButton>
              </div>
            </div>
          </template>
        </FSettingsCard>
      </section>
    </div>

    <!-- ========== 漫画 ========== -->
    <div v-else-if="activeTab === 'comic'" class="set-panel" role="tabpanel">
      <p class="set-panel__note">画面、色彩、翻页操作和自动阅读只保存在这台设备，阅读时也能在菜单的「设置」里调。</p>
      <section class="f-settings-group">
        <h2 class="f-settings-group__title">翻页方式</h2>
        <FSettingsCard title="默认翻页模式" description="上下滚动、从左往右或从右往左翻页">
          <FComboBox :model-value="dropdownValueMap.pageMode" :options="dropdownColumnMap.pageMode" aria-label="默认翻页模式" @change="selectOption('pageMode', $event)" />
        </FSettingsCard>
        <FSettingsCard title="单页浏览" description="阅读页每次只显示一页（仍然可以缩放、拖动和翻页）">
          <FToggle :model-value="singlePageBrowsingValue" @update:model-value="onSinglePage">{{ singlePageBrowsingValue ? '开' : '关' }}</FToggle>
        </FSettingsCard>
        <FSettingsCard title="翻页效果" description="点按、方向键、按钮和滚轮翻页时的过渡；滑动手势始终跟手">
          <FComboBox :model-value="dropdownValueMap.pageTurn" :options="dropdownColumnMap.pageTurn" aria-label="翻页效果" @change="selectOption('pageTurn', $event)" />
        </FSettingsCard>
      </section>

      <section v-for="group in READER_SCHEMA" :key="group.title" class="f-settings-group">
        <h2 class="f-settings-group__title">{{ group.title }}</h2>
        <FPrefList :items="group.items" :values="readerPrefs" @change="setReaderPref" />
      </section>

      <section v-if="semanticSupported" class="f-settings-group">
        <h2 class="f-settings-group__title">检索与识图</h2>
        <FSettingsCard glyph="&#xE721;" title="语义检索" description="本地库搜关键词时改用语义索引排序；关闭时用默认的索引查询">
          <FToggle
            :model-value="searchEngine === 'semantic'"
            :disabled="savingSearchEngine"
            @update:model-value="updateSearchEngine"
          >{{ searchEngine === 'semantic' ? '开' : '关' }}</FToggle>
        </FSettingsCard>
        <FSettingsCard
          v-if="searchEngine === 'semantic'"
          glyph="&#xE8F1;"
          title="语义索引"
          :description="semanticIndexLabel"
        >
          <FButton :disabled="rebuildingSemantic || semanticRebuildingState" @click="rebuildSemanticIndex">
            <FSpinner v-if="rebuildingSemantic || semanticRebuildingState" size="16" />
            重建索引
          </FButton>
          <template #body>
            <dl class="set-paths set-paths--stats">
              <dt>已入库</dt><dd>{{ semanticIndex.doc_count || 0 }} 本</dd>
              <dt>梗概 / 速览覆盖</dt><dd>{{ semanticIndex.vibe_covered || 0 }} / {{ semanticIndex.catalog_covered || 0 }}</dd>
              <dt>标签词表</dt><dd>{{ semanticIndex.tag_vocabulary || 0 }} 条（含同义词）</dd>
              <dt>向量召回</dt><dd>{{ semanticVectorLabel }}</dd>
              <dt>关键词索引</dt><dd>{{ semanticKeywordLabel }}</dd>
            </dl>
            <p class="set-note">{{ semanticHint }}</p>
          </template>
        </FSettingsCard>

        <FSettingsCard glyph="&#xE91B;" title="识图补全（多模态模型）" :description="visionSummary">
          <template #body>
            <div class="set-form">
              <p class="set-note">读封面和目录页 → 模型写气质梗概、收录速览和标签 → 生成草稿；确认后才写回漫画。</p>
              <label class="f-field">
                <span class="f-field__label">服务商预设</span>
                <FComboBox
                  :model-value="visionProviderId"
                  :options="visionProviderOptions"
                  aria-label="服务商预设"
                  @change="applyVisionProvider"
                />
              </label>
              <p v-if="visionProvider?.note" class="set-note">{{ visionProvider.note }}</p>
              <dl v-if="visionProvider" class="set-paths">
                <dt>接口地址</dt><dd><code>{{ visionForm.base_url }}</code></dd>
              </dl>
              <FTextBox v-else v-model="visionForm.base_url" label="Base URL" placeholder="https://api.example.com/v1" />
              <FTextBox
                v-model="visionForm.api_key"
                type="password"
                label="API Key"
                :placeholder="visionKeyPlaceholder"
                @focusout="refreshVisionModels"
              />
              <div class="set-form__row">
                <label v-if="visionModelOptions.length" class="f-field set-form__grow">
                  <span class="f-field__label">模型</span>
                  <FComboBox
                    v-model="visionForm.model"
                    :options="visionModelOptions.map((model) => ({ value: model, label: model }))"
                    aria-label="模型"
                  />
                </label>
                <FTextBox v-else v-model="visionForm.model" class="set-form__grow" label="模型" placeholder="例如 Qwen/Qwen2.5-VL-72B-Instruct" />
                <FButton :disabled="loadingVisionModels" @click="refreshVisionModels">
                  <FSpinner v-if="loadingVisionModels" size="16" />
                  刷新模型列表
                </FButton>
              </div>
              <p v-if="visionModelHint" class="set-note">{{ visionModelHint }}</p>
              <div class="set-form__row">
                <FTextBox v-model.number="visionForm.max_gap" class="set-form__grow" type="number" label="采样间隔上限（1–8 页）" />
                <FTextBox v-model.number="visionForm.max_images" class="set-form__grow" type="number" label="单本最多图片（1–96 张）" />
              </div>
              <div class="set-form__switch">
                <span>
                  <span class="f-field__label">识图前附带上下文文件</span>
                  <code class="set-form__path">{{ visionContextLabel }}</code>
                </span>
                <FToggle :model-value="visionForm.context_enabled" @update:model-value="visionForm.context_enabled = $event" />
              </div>
              <p class="set-note">
                文件内容作为 system 消息先于图片发送；改文件立即生效，保存配置后重新生成草稿即可。
                如果页面出现明显的未成年角色，任务里固定追加的硬性要求优先于这个文件，不生成性化描述。
              </p>
              <div class="set-form__actions">
                <FButton variant="accent" :disabled="savingVision" @click="saveVisionConfig">保存识图配置</FButton>
              </div>
            </div>
          </template>
        </FSettingsCard>
        <FSettingsCard glyph="&#xE9F5;" title="批量补全与待确认草稿" description="批量识图、失败重试和草稿写回都在任务中心" to="/import-tasks" />
      </section>
    </div>

    <!-- ========== 视频 ========== -->
    <div v-else class="set-panel" role="tabpanel">
      <p class="set-panel__note">播放相关设置只保存在这台设备，和播放器里改的是同一份。</p>
      <section v-for="group in PLAYER_SCHEMA" :key="group.title" class="f-settings-group">
        <h2 class="f-settings-group__title">{{ group.title }}</h2>
        <FPrefList :items="group.items" :values="playerPrefs" @change="updatePlayerPref" />
      </section>
    </div>

    <footer class="set-foot">
      <FButton glyph="&#xE777;" @click="confirmReset">{{ RESET_LABELS[activeTab] }}</FButton>
    </footer>
  </div>
</template>

<script setup>
// 桌面版系统设置：Windows 11 设置页的样式。数据和操作在 useSystemConfig，和手机版共用。
import { computed } from 'vue'
import { useSystemConfig } from '@/composables/useSystemConfig'
import { ACCENT_PRESETS, accentChoice, setAccentChoice } from '@/desktop/accent'
import FButton from '@/desktop/ui/FButton.vue'
import FComboBox from '@/desktop/ui/FComboBox.vue'
import FPrefList from '@/desktop/ui/FPrefList.vue'
import FSettingsCard from '@/desktop/ui/FSettingsCard.vue'
import FSpinner from '@/desktop/ui/FSpinner.vue'
import FTextBox from '@/desktop/ui/FTextBox.vue'
import FToggle from '@/desktop/ui/FToggle.vue'
import { confirmDialog, toast, vTip } from '@/desktop/ui/overlays'

defineOptions({ name: 'SystemConfigDesktop' })

const {
  TABS, RESET_LABELS, activeTab, selectTab,
  configStore, desktopReady,
  PLAYER_SCHEMA, playerPrefs, updatePlayerPref,
  READER_SCHEMA, readerPrefs, setReaderPref,
  singlePageBrowsingValue, debugModeValue,
  searchEngine, savingSearchEngine, rebuildingSemantic, semanticSupported, semanticIndex,
  semanticRebuildingState, semanticIndexLabel, semanticVectorLabel, semanticKeywordLabel, semanticHint,
  updateSearchEngine, rebuildSemanticIndex,
  visionForm, savingVision, visionProviders, visionProviderId, loadingVisionModels, visionModelHint,
  visionProvider, visionModelOptions, visionContextLabel, visionSummary, visionKeyPlaceholder,
  applyVisionProvider, refreshVisionModels, saveVisionConfig,
  dropdownColumnMap, dropdownValueMap, selectOption,
  systemDataDir, runtimeDataDir, resolvedDataDir, savingSystemConfigMode,
  configDirInput, runtimeConfigDir, selectedConfigDir, defaultConfigDir, configDirSourceLabel, savingConfigDir,
  projectPassword, projectPasswordConfirm, savingProjectPassword, isNormalSpace, canChangeProjectPassword,
  updateSinglePageBrowsing, updateDebugMode,
  saveSystemDataDirWithMigration, saveSystemDataDirWithoutMigration, saveConfigDir, saveProjectPassword,
  confirmReset
} = useSystemConfig({
  notify: toast,
  confirm: ({ title, message, confirmButtonText }) => confirmDialog(title, message, { primaryText: confirmButtonText || '确定' })
})

// 开关：先改值，再走原来的保存逻辑（它们读的是这两个 ref）
function onDebugMode(value) {
  debugModeValue.value = value
  updateDebugMode()
}
function onSinglePage(value) {
  singlePageBrowsingValue.value = value
  updateSinglePageBrowsing()
}

const visionProviderOptions = computed(() => [
  { value: '', label: '自定义 / 手动填写' },
  ...visionProviders.value.map((provider) => ({
    value: provider.id,
    label: `${provider.name}${provider.vision ? '' : '（不支持图片输入）'}`
  }))
])

// 强调色：当前选中的预设；跟随系统时显示实际生效的颜色
const accentLabel = computed(() => ACCENT_PRESETS.find((item) => item.value === accentChoice.value)?.label || '跟随系统')
const accentColor = computed(() => (accentChoice.value === 'system' ? 'var(--f-accent)' : accentChoice.value))
</script>

<style scoped>
.set-page {
  max-width: 1040px;
  padding-bottom: 48px;
}
.set-head__title {
  margin: 0 0 12px;
  color: var(--f-text-1);
  font: 600 28px/36px var(--f-font-display);
}
.set-tabs {
  display: flex;
  gap: 4px;
  margin-bottom: 24px;
}
.set-tab {
  position: relative;
  height: 36px;
  padding: 0 12px;
  border: 0;
  border-radius: var(--f-radius-control);
  background: transparent;
  color: var(--f-text-2);
  font: 400 14px/20px var(--f-font);
  cursor: default;
}
.set-tab:hover { background: var(--f-subtle-hover); color: var(--f-text-1); }
.set-tab.is-active { color: var(--f-text-1); font-weight: 600; }
.set-tab.is-active::after {
  content: '';
  position: absolute;
  left: 50%;
  bottom: 2px;
  width: 16px;
  height: 3px;
  border-radius: 2px;
  background: var(--f-accent);
  transform: translateX(-50%);
}
.set-panel { animation: set-in var(--f-normal) var(--f-ease); }
@keyframes set-in { from { opacity: 0; transform: translateY(8px); } }
.set-panel__note {
  margin: -8px 0 20px 2px;
  color: var(--f-text-2);
  font: 400 13px/18px var(--f-font);
}

/* 强调色 */
.set-accent-now {
  display: inline-flex;
  align-items: center;
  gap: 8px;
  color: var(--f-text-2);
  font: 400 14px/20px var(--f-font);
}
.set-swatches {
  display: flex;
  flex-wrap: wrap;
  gap: 8px;
}
.set-swatch {
  display: grid;
  place-items: center;
  width: 40px;
  height: 40px;
  padding: 0;
  border: 0;
  border-radius: var(--f-radius-control);
  color: #fff;
  font-size: 14px;
  cursor: default;
  box-shadow: inset 0 0 0 1px rgb(0 0 0 / 0.08);
  transition: transform var(--f-fast) var(--f-ease);
}
.set-swatch:hover { transform: scale(1.06); }
.set-swatch.is-active { box-shadow: 0 0 0 2px var(--f-layer-solid), 0 0 0 4px var(--f-text-1); }
.set-swatch.is-system {
  background: conic-gradient(from 45deg, #0078d4, #8764b8, #e3008c, #ca5010, #107c10, #038387, #0078d4);
}
.set-swatch.is-small {
  width: 16px;
  height: 16px;
  border-radius: 50%;
}

/* 展开区里的表单 */
.set-form {
  display: flex;
  flex-direction: column;
  gap: 16px;
  max-width: 640px;
}
.set-form__row {
  display: flex;
  align-items: flex-end;
  gap: 12px;
}
.set-form__grow { flex: 1; min-width: 0; }
.set-form__grow :deep(.f-combo) { width: 100%; }
.set-form__actions { display: flex; gap: 8px; }
.set-form__switch {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 16px;
}
.set-form__switch > span { display: flex; flex-direction: column; gap: 4px; min-width: 0; }
.set-form__path,
.set-paths code {
  color: var(--f-text-2);
  font: 400 12px/16px Consolas, "Cascadia Mono", monospace;
  overflow-wrap: anywhere;
}
.set-note {
  margin: 0;
  color: var(--f-text-2);
  font: 400 13px/20px var(--f-font);
}
.set-paths {
  display: grid;
  grid-template-columns: max-content 1fr;
  gap: 6px 16px;
  margin: 0;
  font: 400 13px/20px var(--f-font);
}
.set-paths dt { color: var(--f-text-2); }
.set-paths dd { margin: 0; color: var(--f-text-1); min-width: 0; }
.set-paths--stats { margin-bottom: 12px; }

.set-foot {
  display: flex;
  justify-content: flex-end;
  margin-top: 32px;
}
</style>
