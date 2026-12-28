<template>
  <div class="set-page">
    <header class="set-head">
      <div class="set-hero">
        <img class="set-hero__icon" :src="appIconUrl" alt="" draggable="false">
        <div class="set-hero__copy">
          <h1 class="set-head__title">设置</h1>
          <p class="set-hero__meta">Ultimate {{ appVersion }} · {{ themeLabel }} · {{ accentLabel }}</p>
        </div>
      </div>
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
        <h2 class="f-settings-group__title">外观</h2>
        <FSettingsCard glyph="&#xE790;" title="界面主题" description="应用整体的深浅色；只保存在这台设备" default-expanded>
          <span class="set-now">{{ themeLabel }}</span>
          <template #body>
            <div class="set-themes" role="radiogroup" aria-label="界面主题">
              <button
                v-for="item in THEME_CARDS"
                :key="item.value"
                type="button"
                role="radio"
                class="set-theme"
                :class="{ 'is-active': configStore.appTheme === item.value }"
                :aria-checked="configStore.appTheme === item.value"
                @click="selectOption('appTheme', item.value)"
              >
                <span class="set-theme__frame" aria-hidden="true">
                  <span
                    v-for="mode in item.previews"
                    :key="mode"
                    class="set-theme__preview"
                    :class="[`tp-${mode}`, { 'is-half': item.previews.length > 1 }]"
                  >
                    <span class="tp-bar"><i class="tp-logo" /><i class="tp-search" /></span>
                    <span class="tp-body">
                      <span class="tp-nav"><i class="is-on" /><i /><i /><i /></span>
                      <span class="tp-main"><i /><i /><i /><i /><i /><i /></span>
                    </span>
                  </span>
                </span>
                <span class="set-theme__label">
                  <i class="set-radio" aria-hidden="true" />
                  {{ item.label }}
                </span>
              </button>
            </div>
          </template>
        </FSettingsCard>
        <FSettingsCard glyph="&#xE771;" title="主题颜色" description="按钮、选中项、进度条和导航高亮的颜色。可以跟随 Windows 强调色，也可以自己挑" default-expanded>
          <span class="set-now">
            <i class="set-dot" :style="{ background: accentColor }" />
            {{ accentLabel }}
          </span>
          <template #body>
            <div class="set-swatches" role="radiogroup" aria-label="主题颜色">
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
                :style="preset.value === 'system' ? null : { '--swatch': preset.value }"
                @click="setAccentChoice(preset.value)"
              >
                <i v-if="accentChoice === preset.value" class="f-glyph" aria-hidden="true">&#xE73E;</i>
              </button>
              <span class="set-swatches__sep" aria-hidden="true" />
              <label
                v-tip="'自定义颜色'"
                class="set-swatch is-custom"
                :class="{ 'is-active': customAccent }"
                :style="customAccent ? { '--swatch': accentChoice } : null"
              >
                <i class="f-glyph" aria-hidden="true">{{ customAccent ? '\uE73E' : '\uE790' }}</i>
                <input
                  type="color"
                  class="set-swatch__input"
                  aria-label="自定义颜色"
                  :value="customAccent ? accentChoice : '#d6336c'"
                  @input="setAccentChoice($event.target.value)"
                >
              </label>
            </div>
            <div class="set-accent-sample" aria-hidden="true">
              <span class="sample-btn">主要按钮</span>
              <span class="sample-pill">已选中</span>
              <span class="sample-bar"><i /></span>
              <span class="sample-link">链接文字</span>
            </div>
          </template>
        </FSettingsCard>
        <FSettingsCard
          v-if="tabletLayoutSelectable"
          glyph="&#xE70A;"
          title="平板使用桌面布局"
          description="宽屏、侧边导航，和电脑上一样；关掉换回手机布局。切换后页面会重新载入，只保存在这台设备"
        >
          <FToggle :model-value="tabletDesktop" @update:model-value="onTabletLayout">{{ tabletDesktop ? '开' : '关' }}</FToggle>
        </FSettingsCard>
        <!-- 桌面端能力是页面渲染后才报上来的：用 key 让卡片在可用时重建，默认展开才会生效 -->
        <FSettingsCard
          :key="backdropAvailable ? 'material-on' : 'material-off'"
          glyph="&#xE81E;"
          title="窗口背景"
          :description="backdropAvailable ? '窗口背景透出桌面，或者铺一张自己选的壁纸；卡片和文字不受影响' : '铺一张自己选的壁纸；卡片和文字不受影响'"
          default-expanded
        >
          <span class="set-now">{{ backdropLabel }}</span>
          <template #body>
            <div class="set-material" role="radiogroup" aria-label="窗口背景">
              <button
                v-for="item in backdropOptions"
                :key="item.value"
                type="button"
                role="radio"
                class="set-material__item"
                :class="[`is-${item.value}`, { 'is-active': backdropKind === item.value }]"
                :aria-checked="backdropKind === item.value"
                @click="chooseBackdrop(item.value)"
              >
                <span
                  class="set-material__swatch"
                  :style="item.value === 'wallpaper' && wallpaperUrl ? { backgroundImage: `url(&quot;${wallpaperUrl}&quot;)` } : null"
                  aria-hidden="true"
                />
                <span class="set-material__copy">
                  <span class="set-material__title">{{ item.label }}</span>
                  <span class="set-material__desc">{{ item.description }}</span>
                </span>
              </button>
            </div>
            <input ref="wallpaperInput" type="file" accept="image/*" hidden aria-label="选择壁纸图片" @change="onWallpaperFile">
            <div v-if="backdropKind === 'wallpaper'" class="set-wallpaper">
              <FButton :disabled="savingWallpaper" @click="wallpaperInput.click()">更换图片</FButton>
              <FButton :disabled="savingWallpaper" @click="onWallpaperRemove">移除壁纸</FButton>
            </div>
            <label class="set-slider" :class="{ 'is-disabled': backdropKind === 'none' }">
              <span class="set-slider__label">{{ transparencyLabel }}透明程度</span>
              <span class="set-slider__hint">更实</span>
              <input
                type="range"
                min="0"
                max="100"
                step="5"
                :aria-label="`${transparencyLabel}透明程度`"
                :disabled="backdropKind === 'none'"
                :value="backdropTransparency"
                :style="{ '--fill': `${backdropTransparency}%` }"
                @input="setBackdropTransparency($event.target.value)"
              >
              <span class="set-slider__hint">更透</span>
              <span class="set-slider__value">{{ backdropTransparency }}%</span>
            </label>
            <label v-if="backdropKind === 'wallpaper'" class="set-slider">
              <span class="set-slider__label">壁纸模糊程度</span>
              <span class="set-slider__hint">清晰</span>
              <input
                type="range"
                min="0"
                :max="MAX_BLUR"
                step="2"
                aria-label="壁纸模糊程度"
                :value="wallpaperBlur"
                :style="{ '--fill': `${wallpaperBlur / MAX_BLUR * 100}%` }"
                @input="setWallpaperBlur($event.target.value)"
              >
              <span class="set-slider__hint">模糊</span>
              <span class="set-slider__value">{{ wallpaperBlur }}</span>
            </label>
            <p class="set-material__note">每种背景各记一份透明程度，切换时自动换成对应的值；壁纸图片只保存在这台设备</p>
          </template>
        </FSettingsCard>
      </section>

      <section v-if="appLock.available" class="f-settings-group">
        <h2 class="f-settings-group__title">锁屏</h2>
        <FSettingsCard glyph="&#xE72E;" title="锁屏码" :description="lockDescription()">
          <FToggle :key="lockToggleKey" :model-value="appLock.enabled" @update:model-value="onLockToggle">{{ appLock.enabled ? '开' : '关' }}</FToggle>
        </FSettingsCard>
        <template v-if="appLock.enabled">
          <FSettingsCard glyph="&#xE916;" title="自动锁定" :description="lockTimeoutNote">
            <FComboBox :model-value="appLock.timeout" :options="LOCK_TIMEOUTS" aria-label="自动锁定" @change="setLockOption('timeout', $event)" />
          </FSettingsCard>
          <FSettingsCard v-for="item in lockSwitches" :key="item.key" :glyph="item.glyph" :title="item.title" :description="item.description">
            <FToggle :model-value="appLock[item.key]" @update:model-value="setLockOption(item.key, $event)">{{ appLock[item.key] ? '开' : '关' }}</FToggle>
          </FSettingsCard>
          <FSettingsCard glyph="&#xE8D7;" title="更改锁屏码" description="先输现在的，再设新的">
            <FButton @click="openLockPrompt('change')">更改</FButton>
            <FButton @click="lockNow">立即锁定</FButton>
          </FSettingsCard>
        </template>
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
          v-if="isAndroidShell"
          glyph="&#xE896;"
          title="App 更新"
          :description="androidUpdateReady ? `现在是 ${androidUpdate.current}，电脑上有 ${androidUpdate.latest}` : `当前版本 ${androidUpdate.current}`"
        >
          <FButton :variant="androidUpdateReady ? 'accent' : 'standard'" :disabled="androidUpdate.downloading" @click="checkAndroidUpdateNow">{{ androidUpdate.downloading ? '正在下载…' : androidUpdateReady ? '更新' : '检查更新' }}</FButton>
        </FSettingsCard>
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
import { computed, onMounted, ref } from 'vue'
import { useSystemConfig } from '@/composables/useSystemConfig'
import { ACCENT_PRESETS, accentChoice, isCustomAccent, setAccentChoice } from '@/desktop/accent'
import {
  BACKDROP_OPTIONS, backdropAvailable, backdropKind, backdropOptions, backdropTransparency, clearWallpaper,
  setBackdropKind, setBackdropTransparency, transparencyKind
} from '@/desktop/backdrop'
import {
  MAX_BLUR, loadWallpaper, saveWallpaper, setWallpaperBlur, wallpaperBlur, wallpaperUrl
} from '@/desktop/wallpaper'
import FButton from '@/desktop/ui/FButton.vue'
import FComboBox from '@/desktop/ui/FComboBox.vue'
import FPrefList from '@/desktop/ui/FPrefList.vue'
import FSettingsCard from '@/desktop/ui/FSettingsCard.vue'
import FSpinner from '@/desktop/ui/FSpinner.vue'
import FTextBox from '@/desktop/ui/FTextBox.vue'
import FToggle from '@/desktop/ui/FToggle.vue'
import { setTabletLayout, tabletLayoutSelectable, tabletWantsDesktop } from '@/desktop/tabletLayout'
import { isAndroidShell } from '@/runtime/androidShell'
import {
  LOCK_TIMEOUTS, appLock, lockDescription, lockNow, lockSwitches, openLockPrompt, setLockOption
} from '@/runtime/appLock'
import { androidUpdate, androidUpdateReady, checkAndroidUpdateNow } from '@/runtime/androidUpdate'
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

// 主题颜色：当前选中的预设或自定义颜色；跟随系统时显示实际生效的颜色
const customAccent = computed(() => isCustomAccent(accentChoice.value))
const accentLabel = computed(() => (
  customAccent.value
    ? `自定义 ${accentChoice.value.toUpperCase()}`
    : ACCENT_PRESETS.find((item) => item.value === accentChoice.value)?.label || '跟随系统'
))
const accentColor = computed(() => (accentChoice.value === 'system' ? 'var(--f-accent)' : accentChoice.value))

// 界面主题：四张预览卡片，「跟随系统」左浅右深
const THEME_CARDS = [
  { value: 'system', label: '跟随系统', previews: ['light', 'dark'] },
  { value: 'light', label: '浅色', previews: ['light'] },
  { value: 'dark', label: '深色', previews: ['dark'] },
  { value: 'sepia', label: '护眼色', previews: ['sepia'] }
]
const themeLabel = computed(() => THEME_CARDS.find((item) => item.value === configStore.appTheme)?.label || '跟随系统')

const appIconUrl = `${import.meta.env.BASE_URL || '/'}app-icon-192.png`
const backdropLabel = computed(() => BACKDROP_OPTIONS.find((item) => item.value === backdropKind.value)?.label || '')
const transparencyLabel = computed(() => BACKDROP_OPTIONS.find((item) => item.value === transparencyKind.value)?.label || '')

// 自选壁纸：还没有图片时点卡片直接选图；以前选过的图片留着，切回来不用重选
const wallpaperInput = ref(null)
const savingWallpaper = ref(false)
onMounted(loadWallpaper)

function chooseBackdrop(kind) {
  if (kind === 'wallpaper' && !wallpaperUrl.value) wallpaperInput.value.click()
  else setBackdropKind(kind)
}

async function onWallpaperFile(event) {
  const file = event.target.files?.[0]
  event.target.value = '' // 再选同一张也能触发
  if (!file) return
  savingWallpaper.value = true
  try {
    await saveWallpaper(file)
    await setBackdropKind('wallpaper')
  } catch (error) {
    toast(error?.message || '壁纸保存失败')
  } finally {
    savingWallpaper.value = false
  }
}

async function onWallpaperRemove() {
  try {
    await clearWallpaper()
  } catch (_) {
    toast('壁纸移除失败，请再试一次')
  }
}

const appVersion = String(import.meta.env.VITE_APP_VERSION || '').trim()

// 锁屏码：开关要等输完锁屏码才真的变，先弹回原来的位置
const lockToggleKey = ref(0)
function onLockToggle(on) {
  lockToggleKey.value += 1
  openLockPrompt(on ? 'set' : 'disable')
}
const lockTimeoutNote = computed(() => (appLock.native
  ? '离开 App 多久后再回来要输锁屏码'
  : `多久没操作就锁上。${desktopReady.value ? '退出后' : '关掉网页'}再打开一定要输锁屏码`))

// 平板布局：换了要重新载入，路由按当前布局选页面组件
const tabletDesktop = tabletWantsDesktop()
function onTabletLayout(on) {
  setTabletLayout(on ? 'desktop' : 'mobile')
  window.location.reload()
}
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

/* 页头 */
.set-hero {
  display: flex;
  align-items: center;
  gap: 16px;
  margin-bottom: 18px;
}
.set-hero__icon {
  width: 56px;
  height: 56px;
  border-radius: 14px;
  box-shadow: 0 6px 18px rgb(214 51 108 / 0.28), 0 1px 3px rgb(0 0 0 / 0.12);
}
.set-hero .set-head__title { margin: 0; }
.set-hero__meta {
  margin: 2px 0 0;
  color: var(--f-text-2);
  font: 400 13px/18px var(--f-font);
}

.set-now {
  display: inline-flex;
  align-items: center;
  gap: 8px;
  color: var(--f-text-2);
  font: 400 14px/20px var(--f-font);
}
.set-dot {
  width: 14px;
  height: 14px;
  border-radius: 50%;
  box-shadow: inset 0 0 0 1px rgb(0 0 0 / 0.12);
}

/* 主题预览卡片 */
.set-themes {
  display: grid;
  grid-template-columns: repeat(4, minmax(0, 168px));
  gap: 16px;
}
.set-theme {
  display: flex;
  flex-direction: column;
  gap: 10px;
  padding: 0;
  border: 0;
  background: none;
  color: var(--f-text-1);
  text-align: left;
  cursor: default;
}
.set-theme__frame {
  position: relative;
  display: block;
  aspect-ratio: 16 / 10;
  border-radius: 10px;
  overflow: hidden;
  box-shadow: 0 0 0 1px var(--f-card-stroke), 0 2px 6px rgb(0 0 0 / 0.08);
  transition: box-shadow var(--f-fast) var(--f-ease), transform var(--f-fast) var(--f-ease);
}
.set-theme:hover .set-theme__frame { transform: translateY(-2px); box-shadow: 0 0 0 1px var(--f-card-stroke), 0 8px 18px rgb(0 0 0 / 0.12); }
.set-theme.is-active .set-theme__frame { box-shadow: 0 0 0 2px var(--f-accent), 0 6px 16px color-mix(in srgb, var(--f-accent) 28%, transparent); }
.set-theme__preview {
  --tp-bg: #f6f6f6;
  --tp-card: #ffffff;
  --tp-line: rgba(0, 0, 0, 0.08);
  --tp-ink: rgba(0, 0, 0, 0.14);
  position: absolute;
  inset: 0;
  display: flex;
  flex-direction: column;
  background: var(--tp-bg);
}
.set-theme__preview.tp-dark {
  --tp-bg: #161616;
  --tp-card: #2a2a2a;
  --tp-line: rgba(255, 255, 255, 0.08);
  --tp-ink: rgba(255, 255, 255, 0.2);
}
.set-theme__preview.tp-sepia {
  --tp-bg: #f1e9d8;
  --tp-card: #fbf6ec;
  --tp-line: rgba(80, 50, 20, 0.1);
  --tp-ink: rgba(80, 50, 20, 0.18);
}
.set-theme__preview.is-half + .set-theme__preview.is-half { clip-path: polygon(62% 0, 100% 0, 100% 100%, 38% 100%); }
.tp-bar {
  display: flex;
  align-items: center;
  gap: 6px;
  height: 16%;
  padding: 0 7%;
  border-bottom: 1px solid var(--tp-line);
}
.tp-logo { width: 9px; height: 9px; border-radius: 3px; background: linear-gradient(135deg, #ff8a5b, #e5407a 55%, #7b4fd6); }
.tp-search { width: 38%; height: 7px; margin-left: 18%; border-radius: 4px; background: var(--tp-ink); opacity: 0.6; }
.tp-body { display: flex; flex: 1; }
.tp-nav {
  display: flex;
  flex-direction: column;
  gap: 5px;
  width: 26%;
  padding: 8px 6px;
}
.tp-nav i { height: 5px; border-radius: 3px; background: var(--tp-ink); }
.tp-nav i.is-on { background: color-mix(in srgb, var(--f-accent) 70%, transparent); }
.tp-main {
  display: grid;
  flex: 1;
  grid-template-columns: repeat(3, 1fr);
  gap: 6px;
  padding: 8px 9px 8px 2px;
}
.tp-main i { border-radius: 4px; background: var(--tp-card); box-shadow: 0 0 0 1px var(--tp-line); }
.set-theme__label {
  display: flex;
  align-items: center;
  gap: 8px;
  font: 400 14px/20px var(--f-font);
}
.set-radio {
  width: 16px;
  height: 16px;
  border: 1px solid var(--f-control-strong-stroke, var(--f-text-3));
  border-radius: 50%;
  transition: border var(--f-fast) var(--f-ease);
}
.set-theme.is-active .set-radio { border: 5px solid var(--f-accent); }
.set-theme.is-active .set-theme__label { font-weight: 600; }

/* 主题颜色 */
.set-swatches {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  gap: 10px;
}
.set-swatches__sep {
  width: 1px;
  height: 24px;
  margin: 0 4px;
  background: var(--f-divider);
}
.set-swatch {
  position: relative;
  display: grid;
  place-items: center;
  width: 34px;
  height: 34px;
  padding: 0;
  border: 0;
  border-radius: 50%;
  background: var(--swatch, transparent);
  color: #fff;
  font-size: 13px;
  cursor: default;
  box-shadow: inset 0 0 0 1px rgb(0 0 0 / 0.1);
  transition: transform var(--f-fast) var(--f-ease), box-shadow var(--f-fast) var(--f-ease);
}
.set-swatch:hover { transform: scale(1.1); }
.set-swatch.is-active { box-shadow: 0 0 0 2px var(--f-card), 0 0 0 4px var(--swatch, var(--f-accent)); }
.set-swatch.is-system {
  background: conic-gradient(from 45deg, #0078d4, #8764b8, #e3008c, #ca5010, #107c10, #038387, #0078d4);
}
.set-swatch.is-custom:not(.is-active) {
  background: var(--f-control);
  color: var(--f-text-2);
  box-shadow: inset 0 0 0 1px var(--f-control-stroke);
}
.set-swatch__input {
  position: absolute;
  inset: 0;
  width: 100%;
  height: 100%;
  opacity: 0;
  cursor: default;
}
.set-accent-sample {
  display: flex;
  align-items: center;
  gap: 16px;
  margin-top: 18px;
  padding: 14px 16px;
  border-radius: 8px;
  background: var(--f-subtle-hover);
  font: 400 13px/18px var(--f-font);
}
.sample-btn {
  padding: 5px 14px;
  border-radius: var(--f-radius-control);
  background: var(--f-accent);
  color: var(--f-accent-text);
}
.sample-pill {
  padding: 4px 12px;
  border-radius: 14px;
  background: color-mix(in srgb, var(--f-accent) 14%, transparent);
  color: var(--f-accent-fg, var(--f-accent));
  font-weight: 600;
}
.sample-bar {
  width: 140px;
  height: 4px;
  border-radius: 2px;
  background: var(--f-control-stroke);
  overflow: hidden;
}
.sample-bar i { display: block; width: 62%; height: 100%; background: var(--f-accent); }
.sample-link { color: var(--f-accent-fg, var(--f-accent)); text-decoration: underline; }

/* 窗口材质 */
.set-material {
  display: grid;
  grid-template-columns: repeat(auto-fill, minmax(210px, 1fr));
  gap: 12px;
}
.set-material__item {
  display: flex;
  align-items: center;
  gap: 12px;
  padding: 10px 12px;
  border: 1px solid var(--f-control-stroke);
  border-radius: 8px;
  background: var(--f-control);
  color: var(--f-text-1);
  text-align: left;
  cursor: default;
  transition: border-color var(--f-fast) var(--f-ease), background var(--f-fast) var(--f-ease);
}
.set-material__item:hover { background: var(--f-control-hover); }
.set-material__item.is-active {
  border-color: var(--f-accent);
  box-shadow: inset 0 0 0 1px var(--f-accent);
}
.set-material__swatch {
  flex: none;
  width: 40px;
  height: 40px;
  border-radius: 8px;
  box-shadow: inset 0 0 0 1px rgb(0 0 0 / 0.08);
}
.is-acrylic .set-material__swatch {
  background:
    linear-gradient(135deg, rgb(255 255 255 / 0.55), rgb(255 255 255 / 0.2)),
    radial-gradient(circle at 25% 30%, #ff9a76 0 18%, transparent 40%),
    radial-gradient(circle at 75% 70%, #7b8cff 0 20%, transparent 45%),
    #d9d4e8;
  filter: saturate(1.2);
}
.is-mica .set-material__swatch {
  background: linear-gradient(135deg, #e9e4ef, #dfe7ef);
}
.is-wallpaper .set-material__swatch {
  background: linear-gradient(180deg, #8ec5ff 0 45%, #ffd9a8 60%, #5f8f6b 61%) center / cover;
}
.is-none .set-material__swatch {
  background: var(--f-card-solid);
}
.set-material__copy { display: flex; flex-direction: column; min-width: 0; }
.set-material__title { font: 600 14px/20px var(--f-font); }
.set-material__desc { color: var(--f-text-2); font: 400 12px/16px var(--f-font); }

.set-wallpaper { display: flex; gap: 8px; margin-top: 16px; }
.set-slider {
  display: flex;
  align-items: center;
  gap: 12px;
  max-width: 680px;
  margin-top: 18px;
  font: 400 13px/18px var(--f-font);
}
.set-slider.is-disabled { opacity: 0.45; }
.set-slider__label { min-width: 96px; color: var(--f-text-1); white-space: nowrap; }
.set-material__note {
  margin: 8px 0 0;
  color: var(--f-text-3);
  font-size: 12px;
  line-height: 16px;
}
.set-slider__hint { color: var(--f-text-3); font-size: 12px; }
.set-slider__value { min-width: 40px; color: var(--f-text-2); text-align: right; font-variant-numeric: tabular-nums; }
.set-slider input[type='range'] {
  flex: 1;
  height: 4px;
  border-radius: 2px;
  background: linear-gradient(90deg, var(--f-accent) var(--fill, 50%), var(--f-control-strong-stroke, rgba(0, 0, 0, 0.45)) var(--fill, 50%));
  appearance: none;
  cursor: default;
}
.set-slider input[type='range']::-webkit-slider-thumb {
  width: 20px;
  height: 20px;
  border: 5px solid var(--f-card-solid);
  border-radius: 50%;
  background: var(--f-accent);
  box-shadow: 0 0 0 1px var(--f-control-stroke), 0 1px 3px rgb(0 0 0 / 0.2);
  appearance: none;
  transition: border-width var(--f-fast) var(--f-ease);
}
.set-slider input[type='range']:hover::-webkit-slider-thumb { border-width: 4px; }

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
