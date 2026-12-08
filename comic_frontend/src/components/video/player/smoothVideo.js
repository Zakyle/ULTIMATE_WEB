/*
 * 实时插帧（iPhone / iPad）：用 FlyHigh 引擎（src/vendor/flyhigh）在相邻两帧之间算出中间的画面，30 帧补到 60 帧，24 帧补到 48 帧。
 * 引擎自带的 Pacer 决定每次屏幕刷新显示哪一帧、该算哪一帧；这里负责喂帧、显示、算不过来时降档或放弃。
 */
import { isIos } from '@/runtime/homeScreen'
import weightsUrl from '@/vendor/flyhigh/flyhighfg.weights?url'

export const smoothAvailable = isIos

const SCREEN_FPS = 60 // iOS 网页每秒最多刷新 60 次
/** 高于这个帧率就不用补了 */
export const ENOUGH_FPS = 45

/** 用不了的原因；能用返回空串 */
export function smoothUnavailableReason() {
  if (!window.isSecureContext) return '需要用 https 开头的地址打开'
  if (!navigator.gpu || !HTMLVideoElement.prototype.requestVideoFrameCallback) return '需要 iOS 26 或更新的系统'
  return ''
}

// ---------- 引擎：约 2.5 MB，第一次用到才下载；整个页面只能有一个

let loading = null

/** { fh, engine, model, device } */
export function loadSmoothEngine() {
  loading ??= (async () => {
    const [fh, { default: graph }, { default: manifest }, weights] = await Promise.all([
      import('@/vendor/flyhigh/flyhigh_web.js'),
      import('@/vendor/flyhigh/graph.json?raw'),
      import('@/vendor/flyhigh/flyhighfg.json?raw'),
      fetch(weightsUrl).then((response) => {
        if (response.status !== 200) throw new Error(`HTTP ${response.status}`)
        return response.arrayBuffer()
      })
    ])
    await fh.default()
    const engine = await fh.FhEngine.create({})
    const device = engine.device()
    device.lost.then(() => { loading = null })
    return { fh, engine, device, model: engine.loadModel(graph, manifest, new Uint8Array(weights)) }
  })().catch((error) => {
    loading = null
    throw error
  })
  return loading
}

// ---------- 插帧

const MAX_SIDE = 1920
const LINES = [480, 400, 320, 256] // 按多少行去找运动，越少越快
let startAt = 0 // 这台设备跑得动的档位，下次直接用

const INPUTS = 8
const OUTPUTS = 6
const HISTORY = 5 // 最近几帧可能还要显示，不能覆盖
const OUTPUT_HOLD_MS = 250
const GAP_MS = 250 // 两帧隔这么久就是跳进度了，中间不补

const CHECK_MS = 3000
const BAD_CHECKS = 3
const SLOW_SCREEN_HZ = 45
const SLOW_SCREEN_RETRY_MS = 15000

export function smoothSize(width, height) {
  const scale = Math.min(1, MAX_SIDE / Math.max(width, height))
  const even = (v) => Math.max(64, Math.round((v * scale) / 2) * 2)
  return [even(width), even(height)]
}

const wait = (ms) => new Promise((resolve) => setTimeout(resolve, ms))

/** 网页现在每秒刷新几次 */
async function screenHz() {
  await wait(300)
  return new Promise((resolve) => {
    let began = 0
    let count = -1
    const step = (now) => {
      began ||= now
      count += 1
      if (now - began < 1000) requestAnimationFrame(step)
      else resolve((count * 1000) / (now - began))
    }
    requestAnimationFrame(step)
  })
}

function streamOptions(width, height, lines) {
  const short = Math.min(width, height)
  if (lines >= short) return null
  const by8 = (v) => Math.round((v * lines) / short / 8) * 8
  return { width, height, internal: [by8(width), by8(height)], fastRender: true, linearT: true }
}

/**
 * @param kit loadSmoothEngine() 的结果
 * @param setup { width, height, fps, rate }
 * @param hooks { write(texture) 把当前视频帧写进去, present(texture) 显示, onState('on' | 'slow', { from, to } 帧率), onFail(文字, error) }
 */
export function createSmoother(kit, { width, height, fps, rate }, hooks) {
  const { fh, engine, model, device } = kit
  let dead = false
  let stream = null
  let pacer = null
  let choice = 0
  const ladder = LINES.map((lines) => streamOptions(width, height, lines)).filter(Boolean)
  if (!ladder.length) ladder.push({ width, height })
  const sourceFps = fps * rate
  const interval = 1000 / sourceFps
  // 固定倍数，画面只比声音慢约 50 毫秒。24 帧也能均匀补到 60，但要慢 100 毫秒，口型会对不上，所以只补到 48；
  // 调了倍速、凑不成两倍的才用 60
  const factor = Math.min(8, Math.floor((SCREEN_FPS + 1) / sourceFps))
  const targetFps = factor > 1 ? sourceFps * factor : SCREEN_FPS

  let busy = false
  let frameId = 0
  let lastTick = 0
  let recent = []
  let previous = -1
  let lastTime = -1
  let freeAt = []
  let resting = false
  let errors = 0
  let stats = null
  let bad = 0
  let slow = 0

  function fail(message, error) {
    if (dead) return
    destroy()
    hooks.onFail(message, error)
  }

  function setState(state) {
    hooks.onState(state, { from: Math.round(sourceFps), to: Math.round(targetFps) })
  }

  function oops(error) {
    if (dead) return
    console.warn('[smooth]', error)
    errors += 1
    if (errors >= 10) fail('插帧出错了，已换回原片', error)
  }

  /** 连着算几帧，看一帧要多少毫秒 */
  async function measure(target) {
    const a = target.nextInput([])
    const b = target.nextInput([a])
    const costs = []
    for (let i = 0; i < 10 && !dead; i += 1) {
      const began = performance.now()
      target.push(i % 2 ? b : a, i * interval)
      if (i > 0) target.generate(0.5, 0)
      await device.queue.onSubmittedWorkDone()
      if (i >= 3) costs.push(performance.now() - began)
    }
    target.reset()
    return costs.sort((x, y) => x - y)[costs.length >> 1] || 0
  }

  async function open(from) {
    for (choice = Math.min(from, ladder.length - 1); choice < ladder.length; choice += 1) {
      const next = engine.stream(model, ladder[choice], { mode: 'realtime', inputs: INPUTS, outputs: OUTPUTS })
      next.warmUp()
      await device.queue.onSubmittedWorkDone()
      const cost = dead ? 0 : await measure(next)
      if (dead) {
        next.free()
        return
      }
      // 留出解码、显示、发热降频的余量；最低一档放宽些
      const limit = interval * (choice < ladder.length - 1 ? 0.6 : 0.85)
      if (cost > limit) {
        next.free()
        continue
      }
      startAt = choice
      stream = next
      pacer = new fh.FhPacer({
        mode: factor > 1 ? { factor } : { target: SCREEN_FPS },
        low_latency: true, // 画面别比声音慢太多
        playback_rate: rate,
        // 用刚量的耗时。边播边量不准：手机闲下来会降频，量出来偏高，引擎会误以为算不过来而停掉插帧。
        // 也别估得太少，不然留的时间太紧，一有抖动就掉帧
        gpu_timestamps: false,
        pair_cost_seed_ms: Math.max(8, cost * 0.6),
        mid_cost_seed_ms: Math.max(6, cost * 0.4)
      })
      freeAt = new Array(OUTPUTS).fill(0)
      restart()
      setState('on')
      return
    }
    fail('这台设备算不过来，已换回原片')
  }

  function close(target, clock) {
    // 还有没算完的就等一下再放
    if (busy) setTimeout(close, 50, target, clock)
    else {
      try {
        target?.free()
        clock?.free()
      } catch (_) {
        // 设备已丢失
      }
    }
  }

  function reopen(steps = 1) {
    stopTicks()
    close(stream, pacer)
    const from = choice + steps
    stream = null
    pacer = null
    if (from >= ladder.length) fail('这台设备算不过来，已换回原片')
    else open(from).catch((error) => fail('插帧出错了，已换回原片', error))
  }

  /** 跳进度、暂停后重新开始：前后的画面接不上 */
  function restart() {
    if (!stream) return
    pacer.reset(performance.now())
    stream.reset()
    previous = -1
    recent = []
    lastTime = -1
    freeAt.fill(0)
    stats = null
  }

  function generate(now, requests) {
    for (const request of requests) {
      let out = freeAt.findIndex((t) => t <= now)
      if (out < 0) out = freeAt.indexOf(Math.min(...freeAt))
      freeAt[out] = Math.max(now, request.due_ms) + OUTPUT_HOLD_MS
      if (stream.generate(request.t, out)) pacer.generated(now, request.id, out)
      else {
        pacer.skipped(request.id)
        freeAt[out] = 0
      }
    }
  }

  /** 来了新的一帧。返回 false：现在没在插帧，调用方自己画 */
  function feed(mediaTime) {
    if (dead || !stream || resting) return false
    startTicks()
    if (busy) {
      if (stats) stats.missed += 1
      return true
    }
    take(mediaTime * 1000)
    return true
  }

  async function take(time) {
    busy = true
    const current = stream
    try {
      const now = performance.now()
      if (lastTime >= 0 && (time <= lastTime || time - lastTime > GAP_MS * rate)) restart()
      lastTime = time
      const slot = current.nextInput(recent)
      if (slot < 0) return
      if (!hooks.write(current.inputTexture(slot))) return
      let kind = 'motion'
      let motion
      if (previous >= 0) {
        const before = previous
        const result = await current.classify(before, slot) // 换场的地方不补
        if (dead || stream !== current || previous !== before) return
        kind = result.kind
        motion = result.motion
      }
      generate(now, pacer.sourceFrame(now, { id: slot, ptsMs: time, kind, motion }))
      if (pacer.wantsPair()) current.push(slot, time)
      else current.pushIdle(slot, time)
      previous = slot
      recent.push(slot)
      if (recent.length > HISTORY) recent.shift()
      if (stats) stats.frames += 1
    } catch (error) {
      oops(error)
    } finally {
      busy = false
    }
  }

  function startTicks() {
    if (frameId || !stream) return
    lastTick = 0
    stats = null
    frameId = requestAnimationFrame(tick)
  }

  function stopTicks() {
    cancelAnimationFrame(frameId)
    frameId = 0
  }

  function tick(now) {
    frameId = 0
    if (dead || !stream) return
    frameId = requestAnimationFrame(tick)
    try {
      if (lastTick && now - lastTick > 50) pacer.hostStall(now, now - lastTick)
      lastTick = now
      const todo = pacer.tick(now)
      stats ??= { at: now, ticks: 0, shown: 0, frames: 0, missed: 0 }
      stats.ticks += 1
      if (todo.present) {
        const { source, output } = todo.present.frame
        hooks.present(output === undefined ? stream.inputTexture(source) : stream.outputTexture(output))
        if (output !== undefined) freeAt[output] = 0
        stats.shown += 1
      }
      generate(now, todo.generate)
      if (now - stats.at >= CHECK_MS) check(now)
    } catch (error) {
      oops(error)
    }
  }

  function check(now) {
    const seconds = (now - stats.at) / 1000
    const { ticks, shown, frames, missed } = stats
    stats = null
    errors = 0
    slow = ticks / seconds < SLOW_SCREEN_HZ ? slow + 1 : 0
    if (slow >= 2) {
      slow = 0
      onSlowScreen(stream)
      return
    }
    if ((frames + missed) / seconds < sourceFps * 0.8) return // 视频自己在卡（缓冲）
    bad = slow === 0 && shown / seconds < Math.min(targetFps, ticks / seconds) * 0.8 ? bad + 1 : 0
    if (bad >= BAD_CHECKS) {
      bad = 0
      reopen()
    }
  }

  /** 屏幕刷新变慢：停下插帧再量一次。变快了就是插帧拖慢的，降档；还是慢就是低电量模式或过热，补了也显示不出来 */
  async function onSlowScreen(target) {
    resting = true
    stopTicks()
    restart()
    let hz = await screenHz()
    const ours = hz >= SLOW_SCREEN_HZ
    while (!dead && stream === target && hz < SLOW_SCREEN_HZ) {
      setState('slow')
      await wait(SLOW_SCREEN_RETRY_MS)
      hz = await screenHz()
    }
    if (dead || stream !== target) return
    resting = false
    if (ours) reopen(2) // 整个页面都拖慢了，降狠一点
    else setState('on')
  }

  /** 暂停、跳进度：停下来，画面由调用方画 */
  function pause() {
    stopTicks()
    restart()
  }

  function destroy() {
    if (dead) return
    dead = true
    stopTicks()
    close(stream, pacer)
    stream = null
    pacer = null
  }

  open(startAt).catch((error) => fail('插帧出错了，已换回原片', error))

  return { feed, pause, destroy }
}
