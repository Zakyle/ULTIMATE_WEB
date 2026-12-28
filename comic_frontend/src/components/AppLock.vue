<template>
  <Transition name="app-lock">
    <div v-if="shown" class="app-lock" role="dialog" aria-modal="true" :aria-label="heading">
      <!-- 桌面窗口的标题栏是网页画的，锁着时也要能拖动、最小化、关闭 -->
      <header v-if="desktopCaps?.custom_titlebar" class="app-lock__bar">
        <button type="button" aria-label="最小化" @click="desktopWindowCommand('minimize')">
          <svg viewBox="0 0 10 10"><path d="M0 5.5h10" /></svg>
        </button>
        <button type="button" aria-label="最大化 / 还原" @click="desktopWindowCommand('toggle_maximize')">
          <svg viewBox="0 0 10 10"><path d="M.5.5h9v9h-9z" /></svg>
        </button>
        <button type="button" class="is-close" aria-label="关闭" @click="desktopWindowCommand('close')">
          <svg viewBox="0 0 10 10"><path d="M0 0l10 10M10 0L0 10" /></svg>
        </button>
      </header>

      <form v-if="forgot" class="app-lock__forgot" @submit.prevent="resetByPassword">
        <h1>忘记锁屏码</h1>
        <p v-if="forgot === 'loading'">正在连接电脑…</p>
        <template v-else-if="forgot === 'password'">
          <p>输入项目密码（登录 Ultimate 用的那个），去掉这台设备上的锁屏码。</p>
          <input
            ref="passwordRef"
            v-model="password"
            type="password"
            placeholder="项目密码"
            aria-label="项目密码"
            autocomplete="current-password"
          >
          <p class="app-lock__message is-error" role="alert">{{ message }}</p>
          <button type="submit" class="app-lock__primary" :disabled="!password || busy">去掉锁屏码</button>
        </template>
        <p v-else>{{ forgot === 'none' ? forgotHint() : '连不上电脑，稍后再试。' }}</p>
        <button type="button" class="app-lock__link" @click="closeForgot">返回</button>
      </form>

      <div v-else class="app-lock__panel">
        <div class="app-lock__head">
          <svg class="app-lock__icon" viewBox="0 0 24 24" aria-hidden="true">
            <rect x="5" y="10.5" width="14" height="10" rx="2.5" /><path d="M8 10.5V7.5a4 4 0 0 1 8 0v3" />
          </svg>
          <h1>{{ heading }}</h1>
          <div class="app-lock__dots" :class="{ 'is-wrong': wrong }" :aria-label="`已输入 ${code.length} 位，共 ${length} 位`">
            <i v-for="n in length" :key="n" :class="{ 'is-on': n <= code.length }" />
          </div>
          <p class="app-lock__message" :class="{ 'is-error': error }" role="status">{{ hint }}</p>
        </div>
        <div class="app-lock__pad">
          <button v-for="n in 9" :key="n" type="button" :disabled="wait > 0" @click="press(String(n))">{{ n }}</button>
          <span />
          <button type="button" :disabled="wait > 0" @click="press('0')">0</button>
          <button type="button" class="is-plain" aria-label="删除一位" @click="erase">
            <svg viewBox="0 0 24 24"><path d="M9 5h10a2 2 0 0 1 2 2v10a2 2 0 0 1-2 2H9l-6-7zM12 9.5l5 5M17 9.5l-5 5" /></svg>
          </button>
        </div>
        <div class="app-lock__foot">
          <button v-if="appLock.locked" type="button" class="app-lock__link" @click="openForgot">忘记锁屏码</button>
          <template v-else>
            <button v-if="step === 'new'" type="button" class="app-lock__link" @click="switchLength">
              改用 {{ otherLength }} 位数字
            </button>
            <button type="button" class="app-lock__link" @click="closeLockPrompt">取消</button>
          </template>
        </div>
      </div>
    </div>
  </Transition>
</template>

<script setup>
// 锁屏和设置锁屏码的界面（桌面端、浏览器）。单独挂在页面最外层，不属于主界面。
import { computed, nextTick, onUnmounted, ref, watch } from 'vue'
import {
  PIN_LENGTHS, appLock, checkPin, closeLockPrompt, forgotHint, lockWaitSeconds, onLockKey, removePin, savePin, unlock
} from '@/runtime/appLock'
import { desktopCaps, desktopWindowCommand } from '@/runtime/desktopShell'

const code = ref('')
/** check 核对现在的，new 输新的，again 再输一次 */
const step = ref('check')
const length = ref(4)
const first = ref('')
const message = ref('')
const error = ref(false)
const wrong = ref(false)
const wait = ref(0)

const shown = computed(() => appLock.locked || Boolean(appLock.prompt))
const otherLength = computed(() => PIN_LENGTHS.find((n) => n !== length.value))
const heading = computed(() => {
  if (step.value === 'new') return '设置锁屏码'
  if (step.value === 'again') return '再输一次'
  return appLock.locked ? '输入锁屏码' : '输入现在的锁屏码'
})
const hint = computed(() => {
  if (wait.value <= 0) return message.value
  const minutes = Math.floor(wait.value / 60)
  return `错太多次了，${minutes ? `${minutes} 分 ` : ''}${wait.value % 60} 秒后再试`
})

function start(next) {
  step.value = next
  code.value = ''
  length.value = next === 'check' ? appLock.length : length.value
}

function say(text, isError = false) {
  message.value = text
  error.value = isError
}

// ---------- 输错太多次的倒计时
let timer = 0
function tick() {
  clearTimeout(timer)
  wait.value = step.value === 'check' ? lockWaitSeconds() : 0
  if (wait.value > 0 && shown.value) timer = setTimeout(tick, 500)
}
onUnmounted(() => clearTimeout(timer))

// ---------- 按键
let wrongTimer = 0
function fail(text) {
  code.value = ''
  say(text, true)
  wrong.value = false
  void nextTick(() => {
    wrong.value = true
    clearTimeout(wrongTimer)
    wrongTimer = setTimeout(() => { wrong.value = false }, 450)
  })
}

function press(digit) {
  if (wait.value > 0 || code.value.length >= length.value) return
  if (error.value) say('')
  code.value += digit
  // 先让最后一个点亮起来再判断
  if (code.value.length === length.value) setTimeout(submit, 80)
}

function erase() {
  code.value = code.value.slice(0, -1)
}

function submit() {
  const pin = code.value
  if (!shown.value || pin.length !== length.value) return
  if (step.value === 'new') {
    first.value = pin
    say('')
    start('again')
    return
  }
  if (step.value === 'again') {
    if (pin !== first.value) {
      start('new')
      fail('两次输的不一样，重新设一个')
    } else if (savePin(pin)) {
      closeLockPrompt()
    } else {
      start('new')
      fail('浏览器不让保存设置，用不了锁屏码')
    }
    return
  }
  if (!checkPin(pin)) {
    fail('锁屏码不对')
    tick()
    return
  }
  if (appLock.locked) unlock()
  else if (appLock.prompt === 'disable') {
    removePin()
    closeLockPrompt()
  } else {
    say('')
    start('new')
  }
}

function switchLength() {
  length.value = otherLength.value
  code.value = ''
}

onUnmounted(onLockKey((event) => {
  if (forgot.value) {
    if (event.key === 'Escape') closeForgot()
    return
  }
  if (/^\d$/.test(event.key)) press(event.key)
  else if (event.key === 'Backspace') erase()
  else if (event.key === 'Escape' && !appLock.locked) closeLockPrompt()
  else return
  event.preventDefault()
}))

// ---------- 忘了：用项目密码去掉
const forgot = ref('')
const password = ref('')
const passwordRef = ref(null)
const busy = ref(false)

async function openForgot() {
  forgot.value = 'loading'
  password.value = ''
  say('')
  try {
    const { getAuthStatus } = await import('@/api/auth')
    const res = await getAuthStatus({ silentToast: true })
    if (forgot.value !== 'loading') return
    forgot.value = res?.data?.enabled ? 'password' : 'none'
    await nextTick()
    passwordRef.value?.focus()
  } catch (_) {
    if (forgot.value === 'loading') forgot.value = 'offline'
  }
}

function closeForgot() {
  forgot.value = ''
  say('')
}

async function resetByPassword() {
  if (!password.value || busy.value) return
  busy.value = true
  say('')
  try {
    const { verifyProjectPassword } = await import('@/api/auth')
    const res = await verifyProjectPassword(password.value)
    if (res?.data?.valid) removePin()
    else say('项目密码不对', true)
  } catch (error) {
    say(error?.response?.status === 429 ? error.response.data?.msg || '密码输错太多次，稍后再试' : '连不上电脑，稍后再试', true)
  } finally {
    busy.value = false
    password.value = ''
  }
}

// 锁上、打开设置时从头开始。放在最后：一打开就锁着时马上执行，要用到上面的变量
watch(() => [appLock.locked, appLock.prompt], () => {
  if (!shown.value) return
  forgot.value = ''
  first.value = ''
  say('')
  length.value = appLock.enabled ? appLock.length : 4
  start(!appLock.locked && appLock.prompt === 'set' ? 'new' : 'check')
  tick()
}, { immediate: true })
</script>

<style>
/* 锁着时后面的页面整个不显示，也点不到 */
html.ulw-locked body > :not(.app-lock-root) { visibility: hidden !important; }
html.ulw-locked, html.ulw-locked body { overflow: hidden !important; }
</style>

<style scoped>
.app-lock {
  position: fixed;
  inset: 0;
  z-index: 2147483000;
  display: grid;
  place-items: center;
  overflow: auto;
  padding: calc(24px + env(safe-area-inset-top, 0px)) 20px calc(24px + env(safe-area-inset-bottom, 0px));
  /* 桌面端用了壁纸、亚克力时 --surface-0 是透明的，锁屏必须是实色 */
  background: var(--f-base-solid, var(--surface-0));
  color: var(--text-strong);
  font-family: var(--font-sans);
  user-select: none;
  -webkit-user-select: none;
  touch-action: manipulation;
}
.app-lock-leave-active { transition: opacity var(--motion-base) var(--ease-standard); }
.app-lock-leave-to { opacity: 0; }

.app-lock button { font-family: inherit; color: inherit; border: 0; background: transparent; cursor: pointer; }
.app-lock button:focus-visible { outline: 2px solid var(--brand-600); outline-offset: 2px; }
.app-lock svg { fill: none; stroke: currentColor; stroke-width: 1.6; stroke-linecap: round; stroke-linejoin: round; }

.app-lock__bar {
  position: absolute;
  inset: 0 0 auto 0;
  display: flex;
  justify-content: flex-end;
  height: 48px;
  app-region: drag;
}
.app-lock__bar button { width: 46px; height: 32px; app-region: no-drag; border-radius: 0; cursor: default; }
.app-lock__bar button:hover { background: var(--surface-hover); }
.app-lock__bar .is-close:hover { background: #c42b1c; color: #fff; }
.app-lock__bar svg { width: 10px; height: 10px; stroke-width: 1; }

.app-lock__panel {
  display: flex;
  flex-direction: column;
  align-items: center;
  gap: 28px;
}
.app-lock__head { display: flex; flex-direction: column; align-items: center; }
.app-lock__icon { width: 34px; height: 34px; color: var(--brand-600); }
.app-lock h1 { margin: 14px 0 22px; font-size: 20px; line-height: 28px; font-weight: 600; }
.app-lock__dots { display: flex; gap: 18px; height: 14px; }
.app-lock__dots i {
  width: 14px;
  height: 14px;
  border: 1.5px solid var(--text-tertiary);
  border-radius: 50%;
  transition: background-color var(--motion-fast), border-color var(--motion-fast);
}
.app-lock__dots i.is-on { background: var(--brand-600); border-color: var(--brand-600); }
.app-lock__dots.is-wrong { animation: app-lock-shake 0.42s var(--ease-standard); }
@keyframes app-lock-shake {
  20%, 60% { transform: translateX(-9px); }
  40%, 80% { transform: translateX(9px); }
}
.app-lock__message {
  min-height: 20px;
  margin: 16px 0 0;
  color: var(--text-secondary);
  font-size: 14px;
  line-height: 20px;
  font-variant-numeric: tabular-nums;
}
.app-lock__message.is-error { color: var(--danger-500); }

.app-lock__pad { display: grid; grid-template-columns: repeat(3, 72px); gap: 14px 22px; }
.app-lock__pad button {
  display: grid;
  place-items: center;
  height: 72px;
  padding: 0;
  border-radius: 50%;
  background: var(--surface-3);
  box-shadow: var(--shadow-ring);
  font-size: 27px;
  font-weight: 400;
  transition: background-color var(--motion-fast), opacity var(--motion-fast);
}
.app-lock__pad button:hover { background: var(--surface-1); }
.app-lock__pad button:active { background: var(--surface-sunken); }
.app-lock__pad button:disabled { opacity: 0.4; cursor: default; }
.app-lock__pad .is-plain { background: transparent; box-shadow: none; color: var(--text-secondary); }
.app-lock__pad .is-plain:hover { background: var(--surface-hover); }
.app-lock__pad svg { width: 26px; height: 26px; stroke-width: 1.5; }

.app-lock__foot { display: flex; gap: 12px; }
.app-lock .app-lock__link { padding: 8px 12px; border-radius: var(--radius-sm); color: var(--brand-600); font-size: 14px; }
.app-lock .app-lock__link:hover { background: var(--surface-hover); }

.app-lock__forgot {
  display: flex;
  flex-direction: column;
  align-items: stretch;
  gap: 12px;
  width: min(360px, 100%);
  text-align: center;
}
.app-lock__forgot h1 { margin: 0; }
.app-lock__forgot p { margin: 0; color: var(--text-secondary); font-size: 14px; line-height: 22px; user-select: text; -webkit-user-select: text; }
.app-lock__forgot input {
  height: 44px;
  padding: 0 14px;
  border: 1px solid var(--border-strong);
  border-radius: var(--radius-md);
  background: var(--surface-3);
  color: var(--text-strong);
  font: inherit;
  font-size: 16px;
}
.app-lock .app-lock__forgot input:focus { border-color: var(--brand-600); box-shadow: var(--focus-ring); outline: none; }
.app-lock .app-lock__primary {
  height: 44px;
  border-radius: var(--radius-md);
  background: var(--brand-600);
  color: var(--text-on-brand);
  font-size: 15px;
}
.app-lock .app-lock__primary:disabled { opacity: 0.5; cursor: default; }

/* 横着拿的手机、很矮的窗口：左边标题，右边键盘 */
@media (max-height: 620px) {
  .app-lock__pad { grid-template-columns: repeat(3, 58px); gap: 9px 18px; }
  .app-lock__pad button { height: 58px; font-size: 23px; }
  .app-lock__panel { gap: 16px; }
  .app-lock h1 { margin: 8px 0 14px; }
  .app-lock__message { margin-top: 10px; }
}
@media (max-height: 480px) and (min-width: 560px) {
  .app-lock__panel { display: grid; grid-template-columns: 240px auto; align-items: center; column-gap: 48px; row-gap: 0; }
  .app-lock__pad { grid-column: 2; grid-row: 1 / 3; }
  .app-lock__head { align-self: end; }
  .app-lock__foot { justify-content: center; align-self: start; }
}
@media (prefers-reduced-motion: reduce) {
  .app-lock__dots.is-wrong { animation: none; }
}
</style>
