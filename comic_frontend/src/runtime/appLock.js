// 锁屏码：打开 Ultimate、离开或太久没操作后，要输数字才能继续看。每台设备各设各的，只存在这台设备上。
// - 安卓 App：由外壳原生锁（能盖住播放器和阅读器，还能用指纹），这里只管设置项
// - iOS App：锁和设置都在 App 里，网页不参与
// - 桌面端、浏览器：网页自己锁。它挡的是路过的人，不是加密：能翻浏览器数据的人绕得过去
import { computed, reactive } from 'vue'
import { isAndroidShell } from './androidShell'
import { isIosApp } from './iosShell'
import { desktopReady, isDesktopShell, lockDesktopMiniPlayer, unlockDesktopMiniPlayer } from './desktopShell'
import { hashPin, randomSalt } from '@/utils/pinHash'

const CONFIG_KEY = 'ulw.lock'
const FAIL_KEY = 'ulw.lock.fail'
/** 这个标签页上次有操作的时间：刷新网页不用再输一次；关掉窗口就没了 */
const SEEN_KEY = 'ulw.lock.seen'
const TITLE = 'Ultimate'

export const PIN_LENGTHS = [4, 6]
const FREE_TRIES = 5
const WAITS = [30, 60, 300, 900]

const bridge = isAndroidShell && typeof window.UltimateAndroid?.lock === 'function' ? window.UltimateAndroid : null

/** 旧版安卓 App 不会锁，也不给设置项；小窗跟着主窗口，不单独锁 */
const miniPage = typeof window !== 'undefined' && window.location.pathname.startsWith('/mini-player')
const webLock = typeof window !== 'undefined' && !isAndroidShell && !isIosApp && !miniPage

export const appLock = reactive({
  available: Boolean(bridge) || webLock,
  native: Boolean(bridge),
  enabled: false,
  length: 4,
  /** 分钟；0 = 一离开就锁，-1 = 只在打开时锁 */
  timeout: 5,
  locked: false,
  /** 正在设置：set 设新的，change 先核对旧的再设，disable 核对后关掉 */
  prompt: '',
  biometric: false,
  /** 这台设备能用的生物识别叫什么，空的是没有 */
  biometricName: '',
  /** 安卓：最近任务里不显示画面 */
  hideRecents: true,
  /** 桌面端：缩到托盘时锁上 */
  trayLock: true,
  /** 放视频时不算没操作 */
  playAwake: true,
  /** 系统的媒体卡片上不显示片名和封面；旧版安卓 App 没有这一项 */
  hideMedia: true,
  canHideMedia: webLock
})

/** 要不要对系统隐瞒正在放什么：设了锁屏码才有意义 */
export const hidesMedia = computed(() => appLock.enabled && appLock.hideMedia)

/** 设置页里的开关，桌面版和手机版设置页共用；只列这台设备上有用的 */
export const lockSwitches = computed(() => [
  appLock.native && appLock.biometricName && {
    key: 'biometric', glyph: '\uE928', title: `${appLock.biometricName}解锁`, description: '用这台设备里录好的，不用输锁屏码'
  },
  appLock.native && {
    key: 'hideRecents', glyph: '\uE727', title: '最近任务里隐藏画面', description: '切换应用时只显示空白，看不到正在看的内容'
  },
  !appLock.native && desktopReady.value && {
    key: 'trayLock', glyph: '\uE8A0', title: '缩到托盘时锁定', description: '关掉窗口、缩到托盘后，再打开要输锁屏码'
  },
  appLock.canHideMedia && {
    key: 'hideMedia', glyph: '\uE8D6', title: '隐藏正在播放的片名', description: '系统锁屏、通知栏和音量旁边的播放卡片只显示「Ultimate」，没有片名和封面'
  },
  !appLock.native && {
    key: 'playAwake', glyph: '\uE714', title: '放视频时不锁', description: '正在播放就不算没操作；关掉后到时间照样锁'
  }
].filter(Boolean))

export const LOCK_TIMEOUTS = bridge
  ? [
      { value: 0, label: '一离开就锁' },
      { value: 1, label: '离开 1 分钟后' },
      { value: 5, label: '离开 5 分钟后' },
      { value: 15, label: '离开 15 分钟后' },
      { value: 60, label: '离开 1 小时后' }
    ]
  : [
      { value: 0, label: '一离开就锁' },
      { value: 1, label: '1 分钟没操作' },
      { value: 5, label: '5 分钟没操作' },
      { value: 15, label: '15 分钟没操作' },
      { value: 30, label: '30 分钟没操作' },
      { value: 60, label: '1 小时没操作' },
      { value: -1, label: '只在打开时锁' }
    ]

export const lockTimeoutLabel = () => LOCK_TIMEOUTS.find((item) => item.value === appLock.timeout)?.label || ''

export const lockDescription = () => (bridge
  ? '打开 App 或离开一会儿再回来时要输锁屏码。只对这台设备有效'
  : '打开 Ultimate 或太久没操作时要输锁屏码。只对这台设备有效')

// ---------- 读写

function read(store, key) {
  try {
    return JSON.parse(store.getItem(key) || 'null')
  } catch (_) {
    return null
  }
}

function write(store, key, value) {
  try {
    if (value === null) store.removeItem(key)
    else store.setItem(key, JSON.stringify(value))
    return true
  } catch (_) {
    return false
  }
}

function applyConfig() {
  const saved = read(localStorage, CONFIG_KEY)
  appLock.enabled = Boolean(saved?.hash && saved.salt)
  if (!appLock.enabled) return
  appLock.length = PIN_LENGTHS.includes(saved.length) ? saved.length : 4
  appLock.timeout = LOCK_TIMEOUTS.some((item) => item.value === saved.timeout) ? saved.timeout : 5
  appLock.trayLock = saved.trayLock !== false
  appLock.playAwake = saved.playAwake !== false
  appLock.hideMedia = saved.hideMedia !== false
}

function applyNative(state) {
  if (!state) return
  appLock.enabled = Boolean(state.enabled)
  appLock.timeout = Number(state.timeout) || 0
  appLock.biometric = Boolean(state.biometric)
  appLock.biometricName = String(state.biometricName || '')
  appLock.hideRecents = state.hideRecents !== false
  appLock.canHideMedia = 'hideMedia' in state
  appLock.hideMedia = state.hideMedia !== false
}

function native(type, extra = {}) {
  try {
    return JSON.parse(bridge.lock(JSON.stringify({ type, ...extra })) || 'null')
  } catch (_) {
    return null
  }
}

// ---------- 核对

/** 输错太多次，还要等几秒 */
export function lockWaitSeconds() {
  const until = Number(read(localStorage, FAIL_KEY)?.until) || 0
  // 系统时间被往回调过时，最多也只等一轮
  return Math.max(0, Math.min(WAITS[WAITS.length - 1], Math.ceil((until - Date.now()) / 1000)))
}

export function checkPin(pin) {
  if (lockWaitSeconds() > 0) return false
  const saved = read(localStorage, CONFIG_KEY)
  if (saved?.hash && hashPin(pin, saved.salt) === saved.hash) {
    write(localStorage, FAIL_KEY, null)
    return true
  }
  const count = (Number(read(localStorage, FAIL_KEY)?.count) || 0) + 1
  const wait = count < FREE_TRIES ? 0 : WAITS[Math.min(count - FREE_TRIES, WAITS.length - 1)]
  write(localStorage, FAIL_KEY, { count, until: wait ? Date.now() + wait * 1000 : 0 })
  return false
}

const options = () => ({ timeout: appLock.timeout, trayLock: appLock.trayLock, playAwake: appLock.playAwake, hideMedia: appLock.hideMedia })

/** 存不下来（浏览器禁了本地存储）时返回 false */
export function savePin(pin) {
  const salt = randomSalt()
  const saved = write(localStorage, CONFIG_KEY, { salt, hash: hashPin(pin, salt), length: pin.length, ...options() })
  if (!saved) return false
  write(localStorage, FAIL_KEY, null)
  applyConfig()
  seen(true)
  return true
}

export function removePin() {
  write(localStorage, CONFIG_KEY, null)
  write(localStorage, FAIL_KEY, null)
  applyConfig()
  unlock()
}

// ---------- 设置项

export function openLockPrompt(kind) {
  if (bridge) native(kind)
  else appLock.prompt = kind
}

export function closeLockPrompt() {
  appLock.prompt = ''
}

/** key：timeout 或 lockSwitches 里的 */
export function setLockOption(key, value) {
  if (bridge) {
    applyNative(native(key, { value }))
    return
  }
  const saved = read(localStorage, CONFIG_KEY)
  if (saved && write(localStorage, CONFIG_KEY, { ...saved, [key]: value })) appLock[key] = value
}

export function lockNow() {
  if (bridge) {
    native('now')
    return
  }
  for (const media of document.querySelectorAll('video, audio')) media.pause()
  lock(true)
}

// ---------- 锁上 / 解开

let lastActive = 0
let seenAt = 0
let title = ''
let waiting = []

function seen(force = false) {
  lastActive = Date.now()
  if (!force && lastActive - seenAt < 5000) return
  seenAt = lastActive
  write(sessionStorage, SEEN_KEY, lastActive)
}

/** byHand：点的「立即锁定」，桌面端正在放的小窗也收起来 */
function lock(byHand = false) {
  if (!appLock.enabled || appLock.locked) return
  appLock.locked = true
  lockDesktopMiniPlayer(byHand)
  appLock.prompt = ''
  write(sessionStorage, SEEN_KEY, null)
  document.documentElement.classList.add('ulw-locked')
  document.activeElement?.blur?.()
  // 全屏的画面在最上层，不退出会盖住锁屏
  if (document.fullscreenElement) document.exitFullscreen?.().catch(() => {})
  title = document.title
  document.title = TITLE
}

export function unlock() {
  if (!appLock.locked) return
  appLock.locked = false
  document.documentElement.classList.remove('ulw-locked')
  if (document.title === TITLE && title) document.title = title
  unlockDesktopMiniPlayer()
  seen(true)
  const callbacks = waiting
  waiting = []
  callbacks.forEach((fn) => fn())
}

/** 没锁就马上执行，锁着就等解开：没解锁前页面内容不加载 */
export function whenUnlocked(fn) {
  if (appLock.locked) waiting.push(fn)
  else fn()
}

function playing() {
  return Array.from(document.querySelectorAll('video, audio')).some((media) => !media.paused && !media.ended)
}

/** 太久没操作就锁上；在放视频不算没操作 */
function checkIdle() {
  if (!appLock.enabled || appLock.locked || appLock.timeout <= 0) return
  if (Date.now() - lastActive < appLock.timeout * 60_000) return
  if (appLock.playAwake && playing()) seen()
  else lock()
}

/** 有操作（自动翻页也算） */
export function noteActivity() {
  if (!appLock.enabled || appLock.locked) return
  checkIdle()
  if (!appLock.locked) seen()
}

// ---------- 锁着或正在设置时，按键只给数字键盘，不让后面的页面收到

let keyHandler = null

export function onLockKey(handler) {
  keyHandler = handler
  return () => { if (keyHandler === handler) keyHandler = null }
}

function guardKeys(event) {
  if (!appLock.locked && !appLock.prompt) return
  // 忘记锁屏码时要在输入框里打字
  const typing = event.target?.matches?.('input')
  event.stopImmediatePropagation()
  if (event.type === 'keydown' && !typing && !event.ctrlKey && !event.metaKey && !event.altKey) keyHandler?.(event)
}

function setupWebLock() {
  applyConfig()
  if (appLock.enabled) {
    const last = Number(read(sessionStorage, SEEN_KEY)) || 0
    const away = Date.now() - last
    // 刚刷新过的不用再输；桌面端重启服务要等一会儿，放宽些
    const grace = appLock.timeout > 0 ? appLock.timeout * 60_000 : appLock.timeout < 0 ? 300_000 : 10_000
    if (!last || away < 0 || away > grace) lock()
    else seen(true)
  }
  for (const type of ['keydown', 'keyup', 'keypress']) window.addEventListener(type, guardKeys, true)
  for (const type of ['pointerdown', 'pointermove', 'keydown', 'wheel', 'touchstart', 'scroll']) {
    window.addEventListener(type, noteActivity, { capture: true, passive: true })
  }
  setInterval(() => {
    if (appLock.enabled && !appLock.locked && appLock.playAwake && playing()) seen()
    checkIdle()
  }, 10_000)

  // 刷新、跳走时也会变成不可见，那不算离开
  let leaving = false
  window.addEventListener('pagehide', () => {
    leaving = true
    if (appLock.enabled && !appLock.locked) seen(true)
  })
  window.addEventListener('pageshow', () => { leaving = false })
  document.addEventListener('visibilitychange', () => {
    if (!document.hidden) checkIdle()
    else if (!leaving && appLock.timeout === 0) lock()
  })
  // 桌面端：最小化只在「一离开就锁」时锁，缩到托盘还看单独的开关
  window.addEventListener('ulw-desktop-away', (event) => {
    if (appLock.timeout === 0 || (event.detail === 'tray' && appLock.trayLock)) lock()
  })
  // 别的标签页改了设置
  window.addEventListener('storage', (event) => {
    if (event.key !== CONFIG_KEY && event.key !== null) return
    applyConfig()
    if (!appLock.enabled) unlock()
    else if (!appLock.locked) seen(true)
  })
}

if (bridge) {
  applyNative(native('state'))
  window.addEventListener('ulw-lock-state', (event) => applyNative(event.detail))
} else if (webLock) {
  setupWebLock()
} else if (miniPage) {
  // 小窗自己不锁，只要知道该不该藏片名
  applyConfig()
  window.addEventListener('storage', (event) => {
    if (event.key === CONFIG_KEY || event.key === null) applyConfig()
  })
}

/** 忘了怎么办：没设项目密码时只能清掉这台设备上的记录 */
export const forgotHint = () => (isDesktopShell()
  ? '没有设项目密码。从托盘退出 Ultimate，再按 Win+R 运行 Ultimate.exe --reset-lock（要带完整路径），锁屏码就会去掉。'
  : '没有设项目密码。在浏览器设置里清除这个网站的数据，锁屏码就会去掉（这台设备上的其他网页设置也会清掉）。')
