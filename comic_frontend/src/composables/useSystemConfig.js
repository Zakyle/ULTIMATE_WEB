// 系统设置页的数据和操作，手机版和桌面版共用。
// 提示和确认由页面传进来：
//   notify(message, kind)                       kind: 'success' | 'error'
//   confirm({ title, message, confirmButtonText? }) → Promise<boolean>
import { computed, onMounted, ref } from 'vue'
import { useRoute, useRouter } from 'vue-router'

import { configApi } from '@/api/config'
import { semanticApi } from '@/api/semantic'
import { reloadPage } from '@/runtime/browser'
import { desktopReady } from '@/runtime/desktopShell'
import { useAuthStore, useConfigStore, useRuntimeStore } from '@/stores'
import { PLAYER_SCHEMA, readPlayerPrefs, resetPlayerPrefs, writePlayerPrefs } from '@/components/video/player/playerPrefs'
import { READER_SCHEMA, readerPrefs, resetReaderPrefs, setReaderPref } from '@/composables/readerPrefs'
import { useDevice } from '@/composables/useDevice'
import { EPISODE_PAGE_SIZE_OPTIONS, VIDEO_PREVIEW_COUNT_OPTIONS } from '@/utils/constants'

export function useSystemConfig({ notify, confirm }) {
  const notifyError = (message) => notify(message, 'error')
  const notifySuccess = (message) => notify(message, 'success')

  const configStore = useConfigStore()
  const authStore = useAuthStore()
  const runtimeStore = useRuntimeStore()
  const { isMobile } = useDevice()

  // 分类：通用 / 漫画 / 视频，记在地址里，刷新或返回后还在原来的分类
  const TABS = [
    { key: 'general', label: '通用' },
    { key: 'comic', label: '漫画' },
    { key: 'video', label: '视频' }
  ]
  const RESET_LABELS = { general: '重置全部设置', comic: '恢复漫画默认设置', video: '恢复播放器默认设置' }
  const route = useRoute()
  const router = useRouter()
  const activeTab = computed(() => (TABS.some((item) => item.key === route.query.tab) ? route.query.tab : 'general'))


  const playerPrefs = ref(readPlayerPrefs())

  function updatePlayerPref(key, value) {
    playerPrefs.value = writePlayerPrefs({ [key]: value })
  }

  const pageModeValue = ref('up_down')
  const singlePageBrowsingValue = ref(false)
  const pageSizeValue = ref(20)
  const leftRightReadingReversedValue = ref(false)
  const debugModeValue = ref(false)
  const pageSizeOptions = [20, 40, 60]

  // ---------- 检索方式（语义检索：仅桌面端可选） ----------
  const searchEngine = ref('catalog')
  const semanticStatus = ref({})
  const savingSearchEngine = ref(false)
  const rebuildingSemantic = ref(false)

  const semanticSupported = computed(() => !runtimeStore.isMobileCore)
  const semanticIndex = computed(() => semanticStatus.value?.index || {})
  const semanticRebuildingState = computed(() => Boolean(semanticStatus.value?.rebuild?.running))
  const semanticIndexLabel = computed(() => {
    if (semanticRebuildingState.value) return '构建中…'
    if (!semanticIndex.value.indexed) return '尚未建立'
    if (semanticIndex.value.stale) return '已过期（下次搜索自动重建）'
    return `已就绪 · ${String(semanticIndex.value.built_at || '').replace('T', ' ')}`
  })
  const semanticVectorLabel = computed(() => {
    if (!semanticIndex.value.embedder_available) return '不可用'
    if (!semanticIndex.value.vector_enabled) return `模型就绪（${semanticIndex.value.embed_dim || 0} 维）· 待重建`
    return `已启用 · ${semanticIndex.value.embed_dim || 0} 维`
  })
  const semanticKeywordLabel = computed(() => (
    semanticIndex.value.search_index === 'fts5_trigram_like' ? 'FTS5 trigram' : 'LIKE 扫描'
  ))
  const semanticHint = computed(() => {
    if (!semanticIndex.value.embedder_available) {
      return '未安装 fastembed：语义检索目前只有「标签 + 关键词」两路。需要向量召回时安装 comic_backend/requirements-semantic.txt 后重建索引。'
    }
    if (!semanticIndex.value.vector_enabled) {
      return '向量模型可用，点一次「重建语义索引」即可启用向量召回。'
    }
    const total = Number(semanticIndex.value.doc_count || 0)
    const covered = Number(semanticIndex.value.vibe_covered || 0)
    if (total > 0 && covered < total) {
      return `标签、关键词、向量三路按 RRF 融合。还有 ${total - covered} 本没有气质梗概（vibe），这几本的向量只从标题与标签里取信息。`
    }
    return '标签、关键词、向量三路结果按 RRF 融合排序；未建索引时自动回落到原来的关键词匹配。'
  })

  async function refreshSemanticStatus() {
    if (!semanticSupported.value) return
    try {
      const res = await semanticApi.getStatus()
      if (res?.code === 200) {
        semanticStatus.value = res.data || {}
      }
    } catch {
      semanticStatus.value = {}
    }
  }

  async function loadSemanticState() {
    if (!semanticSupported.value) return
    try {
      const res = await configApi.get()
      if (res?.code === 200 && res.data) {
        searchEngine.value = String(res.data.search_engine || 'catalog').toLowerCase()
      }
    } catch {
      searchEngine.value = 'catalog'
    }
    await refreshSemanticStatus()
  }

  async function updateSearchEngine(value) {
    const next = value ? 'semantic' : 'catalog'
    savingSearchEngine.value = true
    try {
      const res = await configApi.update({ search_engine: next })
      if (res?.code === 200) {
        searchEngine.value = next
        notifySuccess(next === 'semantic' ? '已切换到语义检索' : '已切回默认检索')
        await refreshSemanticStatus()
      } else {
        notifyError(res?.msg || '切换检索方式失败')
      }
    } catch {
      notifyError('切换检索方式失败')
    } finally {
      savingSearchEngine.value = false
    }
  }

  async function rebuildSemanticIndex() {
    rebuildingSemantic.value = true
    try {
      const res = await semanticApi.rebuild(true)
      if (res?.code !== 200) {
        notifyError(res?.msg || '重建语义索引失败')
        return
      }
      // 后台构建：轮询状态直到结束（首次带向量可能要下载模型）
      const deadline = Date.now() + 10 * 60 * 1000
      let finished = false
      while (Date.now() < deadline) {
        await new Promise(resolve => setTimeout(resolve, 1500))
        await refreshSemanticStatus()
        const rebuildState = semanticStatus.value?.rebuild || {}
        if (!rebuildState.running) {
          finished = true
          if (rebuildState.error) {
            notifyError(`重建失败：${rebuildState.error}`)
          } else {
            notifySuccess('语义索引已重建')
          }
          break
        }
      }
      if (!finished) {
        notifyError('重建仍在后台进行，可稍后回到本页查看状态')
      }
    } catch {
      notifyError('重建语义索引失败')
    } finally {
      rebuildingSemantic.value = false
    }
  }

  // ---------- 识图补全（VLM 草稿） ----------
  const visionForm = ref({ base_url: '', model: '', api_key: '', max_gap: 8, max_images: 48, context_enabled: true })
  const visionStatus = ref({})
  const savingVision = ref(false)
  const visionProviders = ref([])
  const visionProviderId = ref('')
  const visionLiveModels = ref([])
  const loadingVisionModels = ref(false)
  const visionModelHint = ref('')


  const visionProvider = computed(() => visionProviders.value.find(item => item.id === visionProviderId.value) || null)
  const visionModelOptions = computed(() => {
    const source = visionLiveModels.value.length
      ? visionLiveModels.value
      : ((visionProvider.value?.models) || [])
    const models = [...source]
    const current = String(visionForm.value.model || '').trim()
    if (current && !models.includes(current)) {
      models.unshift(current)
    }
    return models
  })
  const visionContext = computed(() => visionStatus.value?.context || {})
  const visionContextLabel = computed(() => {
    const ctx = visionContext.value
    if (!ctx.path) return '未找到内置上下文文件'
    if (!ctx.exists) return `文件缺失：${ctx.path}`
    return `${ctx.chars || 0} 字 · ${ctx.path}`
  })

  function applyVisionProvider(event) {
    const id = typeof event === 'string' ? event : event?.target?.value
    visionProviderId.value = id || ''
    visionLiveModels.value = []
    visionModelHint.value = ''
    const provider = visionProviders.value.find(item => item.id === visionProviderId.value)
    if (!provider) return
    visionForm.value.base_url = provider.base_url
    visionForm.value.model = (provider.models || [])[0] || ''
    if (visionForm.value.api_key || visionStatus.value?.configured) {
      refreshVisionModels()
    }
  }

  async function refreshVisionModels() {
    if (!semanticSupported.value || loadingVisionModels.value) return
    loadingVisionModels.value = true
    visionModelHint.value = ''
    try {
      const res = await semanticApi.fetchVisionModels({
        base_url: visionForm.value.base_url,
        api_key: visionForm.value.api_key,
      })
      if (res?.code === 200) {
        const data = res.data || {}
        visionLiveModels.value = data.models || []
        if (data.live) {
          visionModelHint.value = `已从接口拉取 ${visionLiveModels.value.length} 个模型`
          if (!visionForm.value.model && visionLiveModels.value.length) {
            visionForm.value.model = visionLiveModels.value[0]
          }
        } else {
          visionModelHint.value = data.error ? `拉取失败：${data.error}（显示预设模型）` : '显示预设模型'
        }
      } else {
        visionModelHint.value = res?.msg || '拉取模型列表失败'
      }
    } catch {
      visionModelHint.value = '拉取模型列表失败'
    } finally {
      loadingVisionModels.value = false
    }
  }

  const visionSummary = computed(() => (
    visionStatus.value?.configured ? `已配置 · ${visionStatus.value.model}` : '未配置'
  ))
  const visionKeyPlaceholder = computed(() => (
    visionStatus.value?.configured ? '已保存；留空表示不修改' : 'sk-...'
  ))

  async function loadVisionState() {
    if (!semanticSupported.value) return
    try {
      const res = await configApi.get()
      const vision = res?.code === 200 ? (res.data?.vision_config || {}) : {}
      visionForm.value = {
        base_url: vision.base_url || '',
        model: vision.model || '',
        api_key: '',
        max_gap: vision.max_gap || 8,
        max_images: vision.max_images || 48,
        context_enabled: vision.context_enabled !== false,
      }
      const matched = visionProviders.value.find(item => item.base_url === visionForm.value.base_url)
      visionProviderId.value = matched?.id || ''
    } catch {
      // 读取失败时保留表单原值
    }
    try {
      const res = await semanticApi.listDrafts()
      if (res?.code === 200) {
        visionStatus.value = res.data?.status || {}
      }
    } catch {
      // 读不到状态时按未配置显示
    }
  }

  async function loadVisionProviders() {
    if (!semanticSupported.value) return
    try {
      const res = await semanticApi.getVisionProviders()
      if (res?.code === 200) {
        visionProviders.value = res.data?.providers || []
        if (res.data?.context) {
          visionStatus.value = { ...visionStatus.value, context: res.data.context }
        }
      }
    } catch {
      visionProviders.value = []
    }
  }

  async function saveVisionConfig() {
    savingVision.value = true
    try {
      const payload = {
        base_url: visionForm.value.base_url,
        model: visionForm.value.model,
        max_gap: visionForm.value.max_gap,
        max_images: visionForm.value.max_images,
        context_enabled: visionForm.value.context_enabled,
      }
      if (String(visionForm.value.api_key || '').trim()) {
        payload.api_key = visionForm.value.api_key
      }
      const res = await configApi.update({ vision_config: payload })
      if (res?.code === 200) {
        notifySuccess('识图配置已保存')
        await loadVisionState()
        if (payload.api_key) {
          visionForm.value.api_key = ''
        }
        await refreshVisionModels()
      } else {
        notifyError(res?.msg || '保存识图配置失败')
      }
    } catch {
      notifyError('保存识图配置失败')
    } finally {
      savingVision.value = false
    }
  }


  const pageModeColumns = [
    { text: '上下翻页', value: 'up_down' },
    { text: '左→右翻页', value: 'left_right' },
    { text: '右→左翻页', value: 'left_right_reversed' },
  ]

  const pageSizeColumns = pageSizeOptions.map(s => ({ text: `每页 ${s} 条`, value: s }))
  const previewCountColumns = VIDEO_PREVIEW_COUNT_OPTIONS.map(n => ({ text: `${n} 张`, value: n }))

  const appThemeColumns = [
    { text: '跟随系统', value: 'system' },
    { text: '浅色', value: 'light' },
    { text: '深色', value: 'dark' },
    { text: '护眼色', value: 'sepia' },
  ]

  const pageTurnColumns = [
    { text: '无动画（即时切换）', value: 'none' },
    { text: '淡入', value: 'fade' },
    { text: '滑动', value: 'slide' },
  ]

  const dropdownColumnMap = {
    pageTurn: pageTurnColumns,
    pageMode: pageModeColumns,
    pageSize: pageSizeColumns,
    previewCount: previewCountColumns,
    episodePageSize: EPISODE_PAGE_SIZE_OPTIONS.map(n => ({ text: `每页 ${n} 条`, value: n })),
    appTheme: appThemeColumns,
  }

  const pageModeSelection = computed(() => {
    if (pageModeValue.value !== 'left_right') return 'up_down'
    return leftRightReadingReversedValue.value ? 'left_right_reversed' : 'left_right'
  })

  const dropdownValueMap = computed(() => ({
    pageTurn: configStore.pageTurnEffect,
    pageMode: pageModeSelection.value,
    pageSize: pageSizeValue.value,
    previewCount: configStore.videoPreviewCount,
    episodePageSize: configStore.episodePageSize,
    appTheme: configStore.appTheme,
  }))


  const pageModeLabel = computed(() => {
    const selected = pageModeColumns.find(option => option.value === pageModeSelection.value)
    return selected?.text || '上下翻页'
  })
  const pageSizeLabel = computed(() => `每页 ${pageSizeValue.value} 条`)
  const pageTurnLabel = computed(() => (
    pageTurnColumns.find(option => option.value === configStore.pageTurnEffect)?.text || '无动画（即时切换）'
  ))
  const appThemeLabel = computed(() => (
    appThemeColumns.find(option => option.value === configStore.appTheme)?.text || '跟随系统'
  ))

  const systemDataDir = ref('')
  const runtimeDataDir = ref('')
  const resolvedDataDir = ref('')
  const savingSystemConfigMode = ref('')
  const configDirInput = ref('')
  const runtimeConfigDir = ref('')
  const selectedConfigDir = ref('')
  const defaultConfigDir = ref('')
  const configDirSource = ref('')
  const savingConfigDir = ref(false)
  const projectPassword = ref('')
  const projectPasswordConfirm = ref('')
  const savingProjectPassword = ref(false)
  const isNormalSpace = computed(() => !authStore.enabled || authStore.mode === 'normal')
  const canChangeProjectPassword = computed(() => (
    authStore.authenticated && (authStore.mode === 'normal' || !authStore.enabled)
  ))

  const configDirSourceLabel = computed(() => {
    const source = String(configDirSource.value || '').toLowerCase()
    if (source === 'env') return '环境变量'
    if (source === 'persisted') return '用户设置'
    if (source === 'default') return '系统默认'
    return source || '-'
  })

  function initValues() {
    pageModeValue.value = configStore.defaultPageMode
    singlePageBrowsingValue.value = configStore.singlePageBrowsing
    pageSizeValue.value = configStore.listPageSize
    leftRightReadingReversedValue.value = configStore.leftRightReadingReversed
    debugModeValue.value = configStore.debugMode
  }


  // 下拉类设置改值：name 是 dropdownColumnMap 里的键
  async function selectOption(name, value) {
    if (name === 'pageMode') {
      if (pageModeSelection.value === value) return
      await updateReadingMode(value)
    } else if (name === 'pageSize') {
      if (pageSizeValue.value === value) return
      pageSizeValue.value = value
      configStore.setListPageSize(pageSizeValue.value)
    } else if (name === 'episodePageSize') {
      configStore.setEpisodePageSize(value)
    } else if (name === 'previewCount') {
      if (configStore.videoPreviewCount === value) return
      try {
        await configStore.setVideoPreviewCount(value)
      } catch (error) {
        notifyError(error?.message || '保存失败')
      }
    } else if (name === 'appTheme') {
      if (configStore.appTheme === value) return
      configStore.setAppTheme(value)
    } else if (name === 'pageTurn') {
      if (configStore.pageTurnEffect === value) return
      configStore.setPageTurnEffect(value)
    }
  }


  async function loadSystemConfig() {
    try {
      const response = await configApi.getSystemConfig()
      if (response.code !== 200 || !response.data) {
        return
      }

      systemDataDir.value = response.data.configured_data_dir || ''
      runtimeDataDir.value = response.data.current_runtime_data_dir || ''
      resolvedDataDir.value = response.data.resolved_data_dir || ''
    } catch (error) {
      notifyError(error?.message || '加载系统设置失败')
    }
  }

  async function loadConfigDirInfo() {
    try {
      const response = await configApi.getConfigDirInfo()
      if (response.code !== 200 || !response.data) {
        return
      }

      runtimeConfigDir.value = response.data.runtime_config_dir || ''
      selectedConfigDir.value = response.data.selected_config_dir || ''
      defaultConfigDir.value = response.data.default_config_dir || ''
      configDirSource.value = response.data.source || ''
      configDirInput.value = response.data.selected_config_dir || response.data.runtime_config_dir || ''
    } catch (error) {
      notifyError(error?.message || '加载配置目录信息失败')
    }
  }

  async function updateReadingMode(value) {
    const reversed = value === 'left_right_reversed'
    pageModeValue.value = value === 'up_down' ? 'up_down' : 'left_right'
    leftRightReadingReversedValue.value = reversed
    configStore.setPageMode(pageModeValue.value)
    configStore.setLeftRightReadingReversed(reversed)
    const ok = await configStore.saveConfigToServer()
    if (!ok) {
      notifyError('默认翻页模式保存失败')
    }
  }

  async function updateSinglePageBrowsing() {
    configStore.setSinglePageBrowsing(singlePageBrowsingValue.value)
    const ok = await configStore.saveConfigToServer()
    if (!ok) {
      notifyError('单页浏览设置保存失败')
    }
  }

  function updateFloatingModeSwitch(value) {
    // 纯客户端显示偏好，只写本地配置，不需要同步到服务端
    configStore.setShowFloatingModeSwitch(value)
  }

  async function updateDebugMode() {
    configStore.updateConfig({ debugMode: debugModeValue.value })
    const ok = await configStore.saveConfigToServer()
    if (!ok) {
      notifyError('详细日志保存失败')
      return
    }
    notifySuccess(debugModeValue.value ? '详细日志已开启' : '详细日志已关闭')
  }

  async function saveSystemDataDir({ migrateData }) {
    const value = String(systemDataDir.value || '').trim()
    if (!value) {
      notifyError('请填写数据目录')
      return
    }

    if (!(await confirm({
        title: migrateData ? '迁移数据' : '修改数据目录',
        message: migrateData
          ? '会把现有数据移动到新目录，并重启服务，确定继续吗？'
          : '只改数据目录的路径并重启服务，原目录里的数据不会移动，确定继续吗？',
        confirmButtonText: '继续',
        cancelButtonText: '取消',
      }))) return

    savingSystemConfigMode.value = migrateData ? 'migrate' : 'rebind'
    try {
      const response = await configApi.updateSystemConfig({
        data_dir: value,
        migrate_data: Boolean(migrateData),
        restart_now: true,
      })

      if (response.code === 200) {
        notifySuccess(
          migrateData
            ? '数据已迁移，服务正在重启，请稍后刷新页面'
            : '数据目录已保存，服务正在重启，请稍后刷新页面'
        )
        setTimeout(() => {
          reloadPage()
        }, 2800)
      } else {
        notifyError(response.msg || '保存失败')
      }
    } catch (error) {
      if (String(error?.message || '').includes('Network Error')) {
        notifySuccess('配置已提交，服务重启中，请稍后刷新页面')
        setTimeout(() => {
          reloadPage()
        }, 2800)
        return
      }
      notifyError(error?.message || '保存失败')
    } finally {
      savingSystemConfigMode.value = ''
    }
  }

  function saveSystemDataDirWithMigration() {
    return saveSystemDataDir({ migrateData: true })
  }

  function saveSystemDataDirWithoutMigration() {
    return saveSystemDataDir({ migrateData: false })
  }

  async function saveConfigDir() {
    const value = String(configDirInput.value || '').trim()
    if (!value) {
      notifyError('请填写配置目录')
      return
    }

    if (!(await confirm({
        title: '修改配置目录',
        message: '将迁移 server_config.json 和 third_party_config.json 到新目录，并重启服务，确定继续吗？',
        confirmButtonText: '继续',
        cancelButtonText: '取消',
      }))) return

    savingConfigDir.value = true
    try {
      const response = await configApi.updateConfigDir({
        config_dir: value,
        migrate_configs: true,
        restart_now: true,
      })

      if (response.code === 200) {
        notifySuccess('配置目录已保存，服务正在重启，请稍后刷新页面')
        setTimeout(() => {
          reloadPage()
        }, 2800)
      } else {
        notifyError(response.msg || '保存失败')
      }
    } catch (error) {
      if (String(error?.message || '').includes('Network Error')) {
        notifySuccess('配置目录已提交，服务重启中，请稍后刷新页面')
        setTimeout(() => {
          reloadPage()
        }, 2800)
        return
      }
      notifyError(error?.message || '保存失败')
    } finally {
      savingConfigDir.value = false
    }
  }

  async function saveProjectPassword() {
    if (!canChangeProjectPassword.value) {
      notifyError('请先进入正常空间')
      return
    }
    const password = String(projectPassword.value || '').trim()
    const confirm = String(projectPasswordConfirm.value || '').trim()
    if (!password) {
      notifyError('请输入新密码')
      return
    }
    if (password !== confirm) {
      notifyError('两次输入的密码不一致')
      return
    }

    savingProjectPassword.value = true
    try {
      const response = await authStore.changePassword(password)
      if (response?.code !== 200) {
        notifyError(response?.msg || '密码保存失败')
        return
      }
      projectPassword.value = ''
      projectPasswordConfirm.value = ''
      notifySuccess('项目密码已更新，请重启应用以启用双空间')
    } catch (error) {
      notifyError(error?.message || '密码保存失败')
    } finally {
      savingProjectPassword.value = false
    }
  }

  async function confirmReset() {
    const messages = {
      general: '确定将通用、漫画、视频的设置都恢复为默认值吗？',
      comic: '确定将漫画阅读设置恢复为默认值吗？语义检索和识图补全不受影响。',
      video: '确定将播放器设置恢复为默认值吗？'
    }
    const tab = activeTab.value
    if (!(await confirm({ title: RESET_LABELS[tab], message: messages[tab] }))) return

    if (tab !== 'video') {
      resetReaderPrefs()
      configStore.setPageTurnEffect('none')
    }
    if (tab !== 'comic') playerPrefs.value = resetPlayerPrefs()
    if (tab === 'comic') {
      configStore.setPageMode('up_down')
      configStore.setLeftRightReadingReversed(false)
      configStore.setSinglePageBrowsing(false)
      await configStore.saveConfigToServer()
    } else if (tab === 'general') {
      await configStore.resetConfig()
    }
    initValues()
    notifySuccess('已恢复默认设置')
  }

  onMounted(async () => {
    try {
      await authStore.checkStatus()
    } catch {
      // The router already handles unavailable startup status; keep settings usable when it recovers.
    }
    await configStore.loadConfigFromServer()
    initValues()
    // 语义检索只在桌面端出现；先拿到运行时能力再决定是否渲染该分区
    try {
      await runtimeStore.fetchRuntime()
    } catch {
      // 读取失败按桌面端处理：后端若确实不支持会在接口层拒绝
    }
    await Promise.all([
      loadSystemConfig(),
      loadConfigDirInfo(),
      loadSemanticState(),
      loadVisionState(),
      loadVisionProviders(),
    ])
  })

  function selectTab(key) {
    router.replace({ query: { ...route.query, tab: key } })
  }

  return {
    TABS, RESET_LABELS, activeTab, selectTab,
    configStore, authStore, isMobile, desktopReady,
    PLAYER_SCHEMA, playerPrefs, updatePlayerPref,
    READER_SCHEMA, readerPrefs, setReaderPref,
    singlePageBrowsingValue, debugModeValue,
    searchEngine, semanticStatus, savingSearchEngine, rebuildingSemantic, semanticSupported, semanticIndex,
    semanticRebuildingState, semanticIndexLabel, semanticVectorLabel, semanticKeywordLabel, semanticHint,
    updateSearchEngine, rebuildSemanticIndex,
    visionForm, visionStatus, savingVision, visionProviders, visionProviderId, loadingVisionModels, visionModelHint,
    visionProvider, visionModelOptions, visionContextLabel, visionSummary, visionKeyPlaceholder,
    applyVisionProvider, refreshVisionModels, saveVisionConfig,
    dropdownColumnMap, dropdownValueMap, selectOption,
    pageModeLabel, pageSizeLabel, pageTurnLabel, appThemeLabel,
    systemDataDir, runtimeDataDir, resolvedDataDir, savingSystemConfigMode,
    configDirInput, runtimeConfigDir, selectedConfigDir, defaultConfigDir, configDirSourceLabel, savingConfigDir,
    projectPassword, projectPasswordConfirm, savingProjectPassword, isNormalSpace, canChangeProjectPassword,
    updateSinglePageBrowsing, updateFloatingModeSwitch, updateDebugMode,
    saveSystemDataDirWithMigration, saveSystemDataDirWithoutMigration, saveConfigDir, saveProjectPassword,
    confirmReset
  }
}
