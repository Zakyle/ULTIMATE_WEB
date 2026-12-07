import { defineStore } from 'pinia'
import { notifyDesktopTheme } from '@/runtime/desktopShell'
import { syncThemeColor } from '@/runtime/homeScreen'
import { notifyAndroidTheme } from '@/runtime/androidShell'
import { ref, computed } from 'vue'
import {
  APP_THEME,
  DEFAULT_CONFIG,
  PAGE_MODE,
  BACKGROUND,
  LIST_PAGE_SIZE_OPTIONS,
  PAGE_TURN_EFFECTS,
  STORAGE_KEYS
} from '@/utils'
import { getDocumentElement, getWindow } from '@/runtime/browser'
import { getItem, setItem } from '@/utils/storage'
import { configApi } from '@/api'

export const useConfigStore = defineStore('config', () => {
  const defaultPageMode = ref(DEFAULT_CONFIG.PAGE_MODE)
  const defaultBackground = ref(DEFAULT_CONFIG.BACKGROUND)
  // 应用界面主题：只保存在本机（不同设备可以各自选择），不再跟随阅读页背景色
  const appTheme = ref(DEFAULT_CONFIG.APP_THEME)
  const autoHideToolbar = ref(DEFAULT_CONFIG.AUTO_HIDE_TOOLBAR)
  const showPageNumber = ref(DEFAULT_CONFIG.SHOW_PAGE_NUMBER)
  const autoDownloadPreviewImportAssets = ref(DEFAULT_CONFIG.AUTO_DOWNLOAD_PREVIEW_IMPORT_ASSETS)
  const singlePageBrowsing = ref(DEFAULT_CONFIG.SINGLE_PAGE_BROWSING)
  const showFloatingModeSwitch = ref(DEFAULT_CONFIG.SHOW_FLOATING_MODE_SWITCH)
  const listPageSize = ref(DEFAULT_CONFIG.LIST_PAGE_SIZE)
  const leftRightReadingReversed = ref(DEFAULT_CONFIG.LEFT_RIGHT_READING_REVERSED)
  // 翻页效果：只保存在本机（手机 / 电脑可以各自选）
  const pageTurnEffect = ref(DEFAULT_CONFIG.PAGE_TURN_EFFECT)
  const debugMode = ref(DEFAULT_CONFIG.DEBUG_MODE)
  const loading = ref(false)

  const normalizePageMode = (mode) => {
    if (Object.values(PAGE_MODE).includes(mode)) {
      return mode
    }
    return DEFAULT_CONFIG.PAGE_MODE
  }

  const normalizeBackground = (background) => {
    if (background === BACKGROUND.EYE_PROTECTION) {
      return BACKGROUND.SEPIA
    }
    if (
      background === BACKGROUND.WHITE ||
      background === BACKGROUND.DARK ||
      background === BACKGROUND.SEPIA
    ) {
      return background
    }
    return DEFAULT_CONFIG.BACKGROUND
  }

  const normalizePageTurnEffect = (effect) => (
    PAGE_TURN_EFFECTS.includes(effect) ? effect : DEFAULT_CONFIG.PAGE_TURN_EFFECT
  )

  const normalizeListPageSize = (size) => {
    const normalized = Number(size)
    if (LIST_PAGE_SIZE_OPTIONS.includes(normalized)) {
      return normalized
    }
    return DEFAULT_CONFIG.LIST_PAGE_SIZE
  }

  const normalizeAppTheme = (theme) => {
    if (Object.values(APP_THEME).includes(theme)) {
      return theme
    }
    return DEFAULT_CONFIG.APP_THEME
  }

  // 旧版本中界面主题由阅读背景色决定；升级时据此推断，保证老用户升级后外观不变
  const legacyThemeFromBackground = (background) => {
    const normalized = normalizeBackground(background)
    if (normalized === BACKGROUND.DARK) return APP_THEME.DARK
    if (normalized === BACKGROUND.SEPIA) return APP_THEME.SEPIA
    return APP_THEME.LIGHT
  }

  let systemDarkQuery = null
  const getSystemDarkQuery = () => {
    if (systemDarkQuery) return systemDarkQuery
    const win = getWindow()
    if (!win || typeof win.matchMedia !== 'function') return null
    systemDarkQuery = win.matchMedia('(prefers-color-scheme: dark)')
    const onSystemThemeChange = () => {
      if (appTheme.value === APP_THEME.SYSTEM) applyAppTheme()
    }
    if (typeof systemDarkQuery.addEventListener === 'function') {
      systemDarkQuery.addEventListener('change', onSystemThemeChange)
    } else if (typeof systemDarkQuery.addListener === 'function') {
      systemDarkQuery.addListener(onSystemThemeChange)
    }
    return systemDarkQuery
  }

  const resolveTheme = () => {
    const theme = normalizeAppTheme(appTheme.value)
    if (theme === APP_THEME.SYSTEM) {
      return getSystemDarkQuery()?.matches ? 'dark' : 'light'
    }
    return theme
  }

  // 参数仅为兼容旧调用方保留，主题只由 appTheme 决定
  const applyAppTheme = () => {
    const rootElement = getDocumentElement()
    if (!rootElement) return
    const theme = resolveTheme()
    rootElement.setAttribute('data-theme', theme)
    rootElement.style.colorScheme = theme === 'dark' ? 'dark' : 'light'
    notifyDesktopTheme(theme)
    notifyAndroidTheme(theme)
    syncThemeColor()
  }

  const config = computed(() => ({
    defaultPageMode: defaultPageMode.value,
    defaultBackground: defaultBackground.value,
    appTheme: appTheme.value,
    autoHideToolbar: autoHideToolbar.value,
    showPageNumber: showPageNumber.value,
    autoDownloadPreviewImportAssets: autoDownloadPreviewImportAssets.value,
    singlePageBrowsing: singlePageBrowsing.value,
    showFloatingModeSwitch: showFloatingModeSwitch.value,
    listPageSize: listPageSize.value,
    leftRightReadingReversed: leftRightReadingReversed.value,
    pageTurnEffect: pageTurnEffect.value,
    debugMode: debugMode.value
  }))

  const isLeftRightMode = computed(() => defaultPageMode.value === PAGE_MODE.LEFT_RIGHT)
  const isUpDownMode = computed(() => defaultPageMode.value === PAGE_MODE.UP_DOWN)

  const backgroundStyle = computed(() => {
    const colors = {
      [BACKGROUND.WHITE]: '#ffffff',
      [BACKGROUND.DARK]: '#1a1a1a',
      [BACKGROUND.SEPIA]: '#c7edcc',
      [BACKGROUND.EYE_PROTECTION]: '#c7edcc'
    }
    return {
      backgroundColor: colors[defaultBackground.value] || colors[BACKGROUND.WHITE]
    }
  })

  const backgroundName = computed(() => {
    const names = {
      [BACKGROUND.WHITE]: '白色',
      [BACKGROUND.DARK]: '深色',
      [BACKGROUND.SEPIA]: '护眼色',
      [BACKGROUND.EYE_PROTECTION]: '护眼色'
    }
    return names[defaultBackground.value] || '白色'
  })

  const pageModeName = computed(() => (isLeftRightMode.value ? '左右翻页' : '上下翻页'))
  function loadConfig() {
    const saved = getItem(STORAGE_KEYS.CONFIG, null)
    if (!saved) {
      applyAppTheme()
      return
    }

    defaultPageMode.value = normalizePageMode(saved.defaultPageMode ?? DEFAULT_CONFIG.PAGE_MODE)
    defaultBackground.value = normalizeBackground(saved.defaultBackground ?? DEFAULT_CONFIG.BACKGROUND)
    appTheme.value = saved.appTheme
      ? normalizeAppTheme(saved.appTheme)
      : legacyThemeFromBackground(defaultBackground.value)
    autoHideToolbar.value = saved.autoHideToolbar ?? DEFAULT_CONFIG.AUTO_HIDE_TOOLBAR
    showPageNumber.value = saved.showPageNumber ?? DEFAULT_CONFIG.SHOW_PAGE_NUMBER
    autoDownloadPreviewImportAssets.value = (
      saved.autoDownloadPreviewImportAssets ??
      DEFAULT_CONFIG.AUTO_DOWNLOAD_PREVIEW_IMPORT_ASSETS
    )
    singlePageBrowsing.value = saved.singlePageBrowsing ?? DEFAULT_CONFIG.SINGLE_PAGE_BROWSING
    showFloatingModeSwitch.value = (
      saved.showFloatingModeSwitch ??
      DEFAULT_CONFIG.SHOW_FLOATING_MODE_SWITCH
    ) !== false
    listPageSize.value = normalizeListPageSize(
      saved.listPageSize ??
      saved.pageSize ??
      DEFAULT_CONFIG.LIST_PAGE_SIZE
    )
    leftRightReadingReversed.value = Boolean(
      saved.leftRightReadingReversed ??
      saved.left_right_reading_reversed ??
      DEFAULT_CONFIG.LEFT_RIGHT_READING_REVERSED
    )
    pageTurnEffect.value = normalizePageTurnEffect(saved.pageTurnEffect)
    applyAppTheme()
  }

  async function loadConfigFromServer() {
    loading.value = true
    try {
      const res = await configApi.get()
      if (res.code !== 200 || !res.data) {
        return false
      }

      const serverConfig = res.data
      defaultPageMode.value = normalizePageMode(serverConfig.default_page_mode ?? DEFAULT_CONFIG.PAGE_MODE)
      defaultBackground.value = normalizeBackground(serverConfig.default_background ?? DEFAULT_CONFIG.BACKGROUND)
      autoHideToolbar.value = serverConfig.auto_hide_toolbar ?? DEFAULT_CONFIG.AUTO_HIDE_TOOLBAR
      showPageNumber.value = serverConfig.show_page_number ?? DEFAULT_CONFIG.SHOW_PAGE_NUMBER
      autoDownloadPreviewImportAssets.value = (
        serverConfig.auto_download_preview_assets_for_preview_import ??
        DEFAULT_CONFIG.AUTO_DOWNLOAD_PREVIEW_IMPORT_ASSETS
      )
      singlePageBrowsing.value = (
        serverConfig.single_page_browsing ??
        DEFAULT_CONFIG.SINGLE_PAGE_BROWSING
      )
      listPageSize.value = normalizeListPageSize(
        serverConfig.list_page_size ??
        serverConfig.page_size ??
        listPageSize.value
      )
      leftRightReadingReversed.value = Boolean(
        serverConfig.left_right_reading_reversed ??
        serverConfig.leftRightReadingReversed ??
        leftRightReadingReversed.value
      )
      debugMode.value = Boolean(serverConfig.debug_mode ?? DEFAULT_CONFIG.DEBUG_MODE)
      saveConfig()
      return true
    } catch (error) {
      console.error('[Config] load config from server failed:', error)
      return false
    } finally {
      loading.value = false
    }
  }

  function saveConfig() {
    setItem(STORAGE_KEYS.CONFIG, config.value)
  }

  async function saveConfigToServer() {
    try {
      const payload = {
        default_page_mode: defaultPageMode.value,
        default_background: defaultBackground.value,
        auto_hide_toolbar: autoHideToolbar.value,
        show_page_number: showPageNumber.value,
        auto_download_preview_assets_for_preview_import: autoDownloadPreviewImportAssets.value,
        single_page_browsing: singlePageBrowsing.value,
        debug_mode: debugMode.value
      }
      const res = await configApi.update(payload)
      return res.code === 200
    } catch (error) {
      console.error('[Config] save config to server failed:', error)
      return false
    }
  }

  function setPageMode(mode) {
    defaultPageMode.value = normalizePageMode(mode)
    saveConfig()
  }

  function togglePageMode() {
    const newMode = isLeftRightMode.value ? PAGE_MODE.UP_DOWN : PAGE_MODE.LEFT_RIGHT
    setPageMode(newMode)
  }

  // 只影响阅读页背景，不再改变整个应用的界面主题（界面主题见 setAppTheme）
  function setBackground(background) {
    defaultBackground.value = normalizeBackground(background)
    saveConfig()
  }

  function setAppTheme(theme) {
    appTheme.value = normalizeAppTheme(theme)
    saveConfig()
    applyAppTheme()
  }

  function toggleBackground() {
    const backgrounds = [BACKGROUND.WHITE, BACKGROUND.DARK, BACKGROUND.SEPIA]
    const currentIndex = backgrounds.indexOf(defaultBackground.value)
    const nextIndex = (currentIndex + 1) % backgrounds.length
    setBackground(backgrounds[nextIndex])
  }

  function setAutoHideToolbar(value) {
    autoHideToolbar.value = !!value
    saveConfig()
  }

  function setShowPageNumber(value) {
    showPageNumber.value = !!value
    saveConfig()
  }

  function setAutoDownloadPreviewImportAssets(value) {
    autoDownloadPreviewImportAssets.value = !!value
    saveConfig()
  }

  function setPageTurnEffect(value) {
    pageTurnEffect.value = normalizePageTurnEffect(value)
    saveConfig()
  }

  function setSinglePageBrowsing(value) {
    singlePageBrowsing.value = !!value
    saveConfig()
  }

  function setShowFloatingModeSwitch(value) {
    showFloatingModeSwitch.value = value !== false
    saveConfig()
  }

  function setListPageSize(size) {
    listPageSize.value = normalizeListPageSize(size)
    saveConfig()
  }

  function setLeftRightReadingReversed(value) {
    leftRightReadingReversed.value = !!value
    saveConfig()
  }

  async function resetConfig() {
    defaultPageMode.value = DEFAULT_CONFIG.PAGE_MODE
    defaultBackground.value = DEFAULT_CONFIG.BACKGROUND
    appTheme.value = DEFAULT_CONFIG.APP_THEME
    autoHideToolbar.value = DEFAULT_CONFIG.AUTO_HIDE_TOOLBAR
    showPageNumber.value = DEFAULT_CONFIG.SHOW_PAGE_NUMBER
    autoDownloadPreviewImportAssets.value = DEFAULT_CONFIG.AUTO_DOWNLOAD_PREVIEW_IMPORT_ASSETS
    singlePageBrowsing.value = DEFAULT_CONFIG.SINGLE_PAGE_BROWSING
    showFloatingModeSwitch.value = DEFAULT_CONFIG.SHOW_FLOATING_MODE_SWITCH
    listPageSize.value = DEFAULT_CONFIG.LIST_PAGE_SIZE
    leftRightReadingReversed.value = DEFAULT_CONFIG.LEFT_RIGHT_READING_REVERSED
    debugMode.value = DEFAULT_CONFIG.DEBUG_MODE
    saveConfig()
    applyAppTheme()
    await saveConfigToServer()
  }

  function updateConfig(newConfig) {
    if (newConfig.defaultPageMode !== undefined) {
      setPageMode(newConfig.defaultPageMode)
    }
    if (newConfig.defaultBackground !== undefined) {
      setBackground(newConfig.defaultBackground)
    }
    if (newConfig.appTheme !== undefined) {
      setAppTheme(newConfig.appTheme)
    }
    if (newConfig.autoHideToolbar !== undefined) {
      setAutoHideToolbar(newConfig.autoHideToolbar)
    }
    if (newConfig.showPageNumber !== undefined) {
      setShowPageNumber(newConfig.showPageNumber)
    }
    if (newConfig.autoDownloadPreviewImportAssets !== undefined) {
      setAutoDownloadPreviewImportAssets(newConfig.autoDownloadPreviewImportAssets)
    }
    if (newConfig.singlePageBrowsing !== undefined) {
      setSinglePageBrowsing(newConfig.singlePageBrowsing)
    }
    if (newConfig.listPageSize !== undefined) {
      setListPageSize(newConfig.listPageSize)
    }
    if (newConfig.leftRightReadingReversed !== undefined) {
      setLeftRightReadingReversed(newConfig.leftRightReadingReversed)
    }
    if (newConfig.debugMode !== undefined) {
      debugMode.value = Boolean(newConfig.debugMode)
      saveConfig()
    }
  }

  loadConfig()

  return {
    defaultPageMode,
    defaultBackground,
    appTheme,
    autoHideToolbar,
    showPageNumber,
    autoDownloadPreviewImportAssets,
    singlePageBrowsing,
    showFloatingModeSwitch,
    listPageSize,
    leftRightReadingReversed,
    pageTurnEffect,
    debugMode,
    loading,

    config,
    isLeftRightMode,
    isUpDownMode,
    backgroundStyle,
    backgroundName,
    pageModeName,

    loadConfig,
    applyAppTheme,
    loadConfigFromServer,
    saveConfig,
    saveConfigToServer,
    setPageMode,
    togglePageMode,
    setBackground,
    setAppTheme,
    toggleBackground,
    setAutoHideToolbar,
    setShowPageNumber,
    setAutoDownloadPreviewImportAssets,
    setSinglePageBrowsing,
    setPageTurnEffect,
    setShowFloatingModeSwitch,
    setListPageSize,
    setLeftRightReadingReversed,
    resetConfig,
    updateConfig
  }
})
