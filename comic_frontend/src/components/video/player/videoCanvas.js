/*
 * 盖在视频上的画布：实时 HDR（hdrVideo.js）和插帧（smoothVideo.js）都画在这里，可以同时开。
 * 取视频帧 →（插帧）→ 显示（普通 / HDR）。
 *
 * iOS 上把视频帧交给 WebGPU 的几种办法各有毛病（有的系统版本会旋转、裁切或全黑），所以按顺序试，
 * 和 2D 画布画出来的缩略图对一下，对不上就换下一种；最后一种（先画到 2D 画布）最慢但一定对。
 */
import { onBeforeUnmount, ref, watch } from 'vue'
import { HDR_LEVELS, createHdrOutput } from './hdrVideo'
import { ENOUGH_FPS, createSmoother, loadSmoothEngine, smoothSize } from './smoothVideo'

// ---------- 着色器

const VS = /* wgsl */`
struct V { @builtin(position) pos: vec4f, @location(0) uv: vec2f }
@vertex fn vs(@builtin(vertex_index) i: u32) -> V {
  let p = vec2f(f32((i << 1u) & 2u), f32(i & 2u));
  var o: V;
  o.pos = vec4f(p * 2.0 - 1.0, 0.0, 1.0);
  o.uv = vec2f(p.x, 1.0 - p.y);
  return o;
}
@group(0) @binding(1) var smp: sampler;
`
const IMPORT_CODE = VS + /* wgsl */`
@group(0) @binding(0) var src: texture_external;
@fragment fn fs(v: V) -> @location(0) vec4f { return vec4f(textureSampleBaseClampToEdge(src, smp, v.uv).rgb, 1.0); }
`
const COPY_CODE = VS + /* wgsl */`
@group(0) @binding(0) var src: texture_2d<f32>;
@fragment fn fs(v: V) -> @location(0) vec4f { return vec4f(textureSampleLevel(src, smp, v.uv, 0.0).rgb, 1.0); }
`
const THUMB_W = 64
const THUMB_H = 36
const THUMB_CODE = VS + /* wgsl */`
@group(0) @binding(0) var src: texture_2d<f32>;
@fragment fn fs(v: V) -> @location(0) vec4f {
  var sum = vec3f(0.0);
  for (var y = 0; y < 8; y++) {
    for (var x = 0; x < 8; x++) {
      let offset = (vec2f(f32(x), f32(y)) - 3.5) / 8.0 / vec2f(${THUMB_W}.0, ${THUMB_H}.0);
      sum += textureSampleLevel(src, smp, v.uv + offset, 0.0).rgb;
    }
  }
  return vec4f(sum / 64.0, 1.0);
}
`

function createPainter(device) {
  const sampler = device.createSampler({ magFilter: 'linear', minFilter: 'linear' })
  const pipes = new Map()
  return function paint(encoder, code, resource, view, format) {
    const key = format + code
    if (!pipes.has(key)) {
      const module = device.createShaderModule({ code })
      pipes.set(key, device.createRenderPipeline({
        layout: 'auto',
        vertex: { module, entryPoint: 'vs' },
        fragment: { module, entryPoint: 'fs', targets: [{ format }] }
      }))
    }
    const pipe = pipes.get(key)
    const pass = encoder.beginRenderPass({ colorAttachments: [{ view, loadOp: 'clear', storeOp: 'store', clearValue: [0, 0, 0, 1] }] })
    pass.setPipeline(pipe)
    pass.setBindGroup(0, device.createBindGroup({
      layout: pipe.getBindGroupLayout(0),
      entries: [{ binding: 0, resource }, { binding: 1, resource: sampler }]
    }))
    pass.draw(3)
    pass.end()
  }
}

/** 不做 HDR 时的输出 */
function createPlainOutput(device, canvas, paint) {
  const context = canvas.getContext('webgpu')
  const format = navigator.gpu.getPreferredCanvasFormat()
  context.configure({ device, format, alphaMode: 'opaque' })
  return {
    draw(texture) {
      const encoder = device.createCommandEncoder()
      paint(encoder, COPY_CODE, texture.createView(), context.getCurrentTexture().createView(), format)
      device.queue.submit([encoder.finish()])
    },
    reset() {},
    close() { context.unconfigure() }
  }
}

// ---------- 取帧

const PATHS = ['frame', 'element', 'canvas']
let goodPath = 0 // 这台设备上对得上的办法，下次直接用

/** 缩略图（RGBA）→ 16×9 块的平均亮度 */
function toBlocks(data) {
  const out = new Array(144).fill(0)
  for (let y = 0; y < THUMB_H; y += 1) {
    for (let x = 0; x < THUMB_W; x += 1) {
      const i = (y * THUMB_W + x) * 4
      out[(y >> 2) * 16 + (x >> 2)] += (0.2126 * data[i] + 0.7152 * data[i + 1] + 0.0722 * data[i + 2]) / 255 / 16
    }
  }
  return out
}

/** 'same' / 'different' / 'unknown'（画面太平，比不出来） */
function comparePictures(a, b) {
  const mean = (list) => list.reduce((sum, v) => sum + v, 0) / list.length
  const ma = mean(a)
  const mb = mean(b)
  let ab = 0
  let aa = 0
  let bb = 0
  let gap = 0
  for (let i = 0; i < a.length; i += 1) {
    ab += (a[i] - ma) * (b[i] - mb)
    aa += (a[i] - ma) ** 2
    bb += (b[i] - mb) ** 2
    gap += Math.abs(a[i] - b[i]) / a.length
  }
  if (Math.sqrt(aa / a.length) < 0.03) return gap > 0.2 ? 'different' : 'unknown'
  // 两边可能差一帧，别太较真；旋转、裁切会掉到 0.5 以下
  return ab / Math.sqrt(aa * bb || 1) > 0.85 && gap < 0.12 ? 'same' : 'different'
}

function createFrameSource(device, video, paint) {
  let path = goodPath
  let surface = null

  return {
    get name() { return PATHS[path] },
    /** 换下一种办法；没有了返回 false */
    next() {
      path += 1
      return path < PATHS.length
    },
    good() { goodPath = path },
    /** 最后一种不用核对 */
    get sure() { return PATHS[path] === 'canvas' },

    write(texture) {
      const { width, height } = texture
      if (PATHS[path] === 'canvas') {
        if (!surface || surface.width !== width || surface.height !== height) {
          surface = document.createElement('canvas')
          surface.width = width
          surface.height = height
        }
        surface.getContext('2d', { alpha: false }).drawImage(video, 0, 0, width, height)
        device.queue.copyExternalImageToTexture({ source: surface }, { texture }, [width, height])
        return
      }
      const frame = PATHS[path] === 'frame' ? new VideoFrame(video) : null
      try {
        const encoder = device.createCommandEncoder()
        paint(encoder, IMPORT_CODE, device.importExternalTexture({ source: frame || video }), texture.createView(), texture.format)
        device.queue.submit([encoder.finish()])
      } finally {
        frame?.close()
      }
    },

    /** 刚写进 texture 的画面和视频现在的画面对一下 */
    async check(texture) {
      // 分两次缩小，一次缩 30 倍会有锯齿，细节多的画面会对不上
      const half = document.createElement('canvas')
      half.width = THUMB_W * 8
      half.height = THUMB_H * 8
      const halfPen = half.getContext('2d', { alpha: false })
      halfPen.imageSmoothingQuality = 'high'
      halfPen.drawImage(video, 0, 0, half.width, half.height)
      const small = document.createElement('canvas')
      small.width = THUMB_W
      small.height = THUMB_H
      const pen = small.getContext('2d', { alpha: false, willReadFrequently: true })
      pen.imageSmoothingQuality = 'high'
      pen.drawImage(half, 0, 0, THUMB_W, THUMB_H)
      const expected = toBlocks(pen.getImageData(0, 0, THUMB_W, THUMB_H).data)

      const thumb = device.createTexture({ size: [THUMB_W, THUMB_H], format: 'rgba8unorm', usage: GPUTextureUsage.RENDER_ATTACHMENT | GPUTextureUsage.COPY_SRC })
      const buffer = device.createBuffer({ size: THUMB_W * 4 * THUMB_H, usage: GPUBufferUsage.COPY_DST | GPUBufferUsage.MAP_READ })
      try {
        const encoder = device.createCommandEncoder()
        paint(encoder, THUMB_CODE, texture.createView(), thumb.createView(), 'rgba8unorm')
        encoder.copyTextureToBuffer({ texture: thumb }, { buffer, bytesPerRow: THUMB_W * 4 }, [THUMB_W, THUMB_H])
        device.queue.submit([encoder.finish()])
        await buffer.mapAsync(GPUMapMode.READ)
        return comparePictures(expected, toBlocks(new Uint8Array(buffer.getMappedRange())))
      } finally {
        buffer.destroy()
        thumb.destroy()
      }
    }
  }
}

/** 从视频帧的时间戳量出帧率 */
function createFpsMeter() {
  let last = null
  let gaps = []
  return {
    reset() {
      last = null
      gaps = []
    },
    add({ mediaTime, presentedFrames }) {
      const count = last ? presentedFrames - last.presentedFrames : 0
      const gap = count > 0 ? (mediaTime - last.mediaTime) / count : 0
      last = { mediaTime, presentedFrames }
      if (gap > 0.004 && gap < 0.2 && gaps.length < 15) gaps.push(gap)
    },
    /** 还没量够返回 0 */
    get fps() {
      if (gaps.length < 15) return 0
      return 1 / [...gaps].sort((a, b) => a - b)[7]
    }
  }
}

// ---------- 会话

const HDR_MAX_SIDE = 2200

/**
 * @param want { hdr, smooth } 开哪些
 * @param hooks { level() HDR 强度, onShown(bool), onSmooth({ state, from, to }), onFail('hdr' | 'smooth' | 'all', 文字), onLost() }
 */
function createSession(video, canvas, want, hooks) {
  let dead = false
  let kit = null // 插帧引擎
  let device = null
  let output = null
  let source = null
  let still = null // 不经过插帧、直接显示的那一帧
  let smoother = null
  let smootherKey = ''
  const meter = createFpsMeter()

  let frameRequest = 0
  let busy = 0
  let shown = false
  let verified = false
  let checking = false
  let misses = 0
  let errors = 0
  let switchedAt = -1000

  function setShown(value) {
    if (shown === value) return
    shown = value
    hooks.onShown(value)
  }

  function fail(what, message, error) {
    if (dead) return
    if (error) console.warn('[video]', what, error)
    destroy()
    hooks.onFail(what, message)
  }

  function nextPath(error) {
    if (dead) return
    console.warn('[video]', source.name, error)
    if (error?.name === 'SecurityError') {
      fail('all', '这个视频源不允许处理画面')
      return
    }
    switchedAt = performance.now()
    misses = 0
    errors = 0
    verified = false
    setShown(false)
    if (!source.next()) fail('all', '这台设备处理不了这个视频')
    else requestAnimationFrame(drawStill)
  }

  async function init() {
    if (want.smooth) {
      hooks.onSmooth({ state: 'loading' })
      try {
        kit = await loadSmoothEngine()
      } catch (error) {
        fail('smooth', '插帧组件加载失败', error)
        return
      }
      device = kit.device
    } else {
      const adapter = await navigator.gpu.requestAdapter()
      if (!adapter) throw new Error('没有可用的 GPU')
      device = await adapter.requestDevice()
    }
    if (dead) {
      if (!kit) device.destroy()
      return
    }
    device.lost.then(() => {
      if (dead) return
      destroy()
      hooks.onLost()
    })
    device.addEventListener('uncapturederror', onGpuError)

    const paint = createPainter(device)
    source = createFrameSource(device, video, paint)
    if (want.hdr) {
      try {
        output = createHdrOutput(device, canvas, hooks.level)
      } catch (error) {
        fail('hdr', '这台设备不支持网页 HDR', error)
        return
      }
    } else output = createPlainOutput(device, canvas, paint)

    video.addEventListener('emptied', onEmptied)
    video.addEventListener('seeking', onJump)
    video.addEventListener('seeked', drawStill)
    video.addEventListener('pause', onPause)
    schedule()
    drawStill()
  }

  function onGpuError(event) {
    event.preventDefault()
    // 一帧可能连报好几个错，只算一次；已经显示正常的，偶尔一次不管
    if (dead || performance.now() - switchedAt < 500) return
    switchedAt = performance.now()
    errors += 1
    if (!verified || errors >= 3) nextPath(event.error)
    else console.warn('[video]', event.error)
  }

  function onEmptied() {
    setShown(false)
    verified = false
    misses = 0
    meter.reset()
    output.reset()
    stopSmoother()
  }

  function onJump() {
    smoother?.pause()
  }

  function onPause() {
    smoother?.pause()
    drawStill()
  }

  function schedule() {
    if (dead) return
    frameRequest = video.requestVideoFrameCallback((now, meta) => {
      schedule()
      meter.add(meta)
      if (want.smooth && !video.paused && !video.seeking) {
        startSmoother()
        if (smoother?.feed(meta.mediaTime)) return
      }
      drawStill()
    })
  }

  // ---------- 插帧

  function startSmoother() {
    if (!meter.fps || !video.videoWidth) return
    const fps = meter.fps
    const rate = video.playbackRate || 1
    const [width, height] = smoothSize(video.videoWidth, video.videoHeight)
    const key = `${width}x${height}@${rate}`
    if (smootherKey === key) return
    stopSmoother()
    smootherKey = key
    if (fps * rate > ENOUGH_FPS) {
      hooks.onSmooth({ state: 'enough', from: Math.round(fps * rate) })
      return
    }
    hooks.onSmooth({ state: 'loading' })
    smoother = createSmoother(kit, { width, height, fps, rate }, {
      write: take,
      present(texture) {
        resize(texture.width, texture.height)
        output.draw(texture, 0.12)
        if (verified) setShown(true)
      },
      onState: (state, rates) => hooks.onSmooth({ state, ...rates }),
      onFail: (message, error) => fail('smooth', message, error)
    })
  }

  function stopSmoother() {
    smoother?.destroy()
    smoother = null
    smootherKey = ''
  }

  // ---------- 取帧、显示

  function resize(width, height) {
    if (canvas.width !== width) canvas.width = width
    if (canvas.height !== height) canvas.height = height
  }

  /** 当前视频帧写进 texture，顺便核对。成功返回 true */
  function take(texture) {
    try {
      source.write(texture)
    } catch (error) {
      nextPath(error)
      return false
    }
    if (!verified) {
      if (source.sure) accept()
      else if (!checking) check(texture)
    }
    return true
  }

  /** 不插帧时：有新的一帧就画出来 */
  function drawStill() {
    if (dead || !output || busy >= 2 || video.readyState < 2 || !video.videoWidth) return
    // 只开了插帧、现在又没在插：露出原来的视频。暂停、跳进度时接着画，免得颜色跳一下
    if (!want.hdr && !(shown && (video.paused || video.seeking))) {
      setShown(false)
      return
    }
    const scale = Math.min(1, HDR_MAX_SIDE / Math.max(video.videoWidth, video.videoHeight))
    const width = Math.max(1, Math.round(video.videoWidth * scale))
    const height = Math.max(1, Math.round(video.videoHeight * scale))
    if (!still || still.width !== width || still.height !== height) {
      still?.destroy()
      const { RENDER_ATTACHMENT, TEXTURE_BINDING, COPY_DST } = GPUTextureUsage
      still = device.createTexture({ size: [width, height], format: 'rgba16float', usage: RENDER_ATTACHMENT | TEXTURE_BINDING | COPY_DST })
    }
    if (!take(still)) return
    try {
      resize(width, height)
      output.draw(still, 0.22)
    } catch (error) {
      fail(want.hdr ? 'hdr' : 'smooth', '画面显示出错，已换回原片', error)
      return
    }
    busy += 1
    const release = () => { busy -= 1 }
    device.queue.onSubmittedWorkDone().then(release, release)
  }

  function accept() {
    verified = true
    source.good()
    if (shown || !want.hdr) return
    setShown(true)
    requestAnimationFrame(drawStill) // 画布刚显示出来，暂停时也要有画面
  }

  async function check(texture) {
    checking = true
    const tried = source.name
    try {
      const result = await source.check(texture)
      if (dead || source.name !== tried) return
      if (result === 'same') accept()
      else if (result === 'different') {
        misses += 1
        if (misses >= 2) nextPath(new Error('画面对不上'))
      }
    } catch (error) {
      if (!dead && source.name === tried) nextPath(error)
    } finally {
      checking = false
      // 暂停着就不会有新的一帧，自己再来一次（画面太平比不出来的不用急）
      if (!dead && !verified && misses > 0 && video.paused) requestAnimationFrame(drawStill)
    }
  }

  function destroy() {
    if (dead) return
    dead = true
    video.removeEventListener('emptied', onEmptied)
    video.removeEventListener('seeking', onJump)
    video.removeEventListener('seeked', drawStill)
    video.removeEventListener('pause', onPause)
    video.cancelVideoFrameCallback?.(frameRequest)
    stopSmoother()
    device?.removeEventListener('uncapturederror', onGpuError)
    try {
      output?.close()
      still?.destroy()
    } catch (_) {
      // 设备已丢失
    }
    if (!kit) device?.destroy() // 插帧引擎的设备整页共用，留着
  }

  init().catch((error) => fail('all', '这台设备处理不了视频画面', error))

  return { destroy, redraw: drawStill }
}

const STABLE_MS = 10000
const RETRY_MS = 800

/**
 * hdr / smooth 为真时在 canvas 上画。
 * 返回 { shown 画面已盖上, hdrError, smoothError, smoothState: { state, from, to 帧率 } }，state：loading 准备中、on 已生效、
 * enough 帧率够高不用补、slow 屏幕刷新率被系统限低
 */
export function useVideoCanvas({ video, canvas, hdr, smooth, level }) {
  const shown = ref(false)
  const hdrError = ref('')
  const smoothError = ref('')
  const smoothState = ref({ state: '' })
  let session = null
  let turn = 0
  let startedAt = 0
  let quickLosses = 0
  let retryTimer = 0

  function setError(what, message) {
    if (what !== 'smooth' && hdr.value) hdrError.value = message
    if (what !== 'hdr' && smooth.value) smoothError.value = message
  }

  function stop() {
    clearTimeout(retryTimer)
    document.removeEventListener('visibilitychange', retry)
    turn += 1
    session?.destroy()
    session = null
    shown.value = false
    smoothState.value = { state: '' }
  }

  function start() {
    stop()
    const want = { hdr: hdr.value && !hdrError.value, smooth: smooth.value && !smoothError.value }
    if (!(want.hdr || want.smooth) || !video.value || !canvas.value) return
    startedAt = Date.now()
    const ticket = turn
    const mine = (run) => (...args) => { if (turn === ticket) run(...args) }
    session = createSession(video.value, canvas.value, want, {
      level: () => HDR_LEVELS[level.value] || HDR_LEVELS.standard,
      onShown: mine((value) => { shown.value = value }),
      onSmooth: mine((value) => { smoothState.value = value }),
      onFail: mine((what, message) => {
        setError(what, message)
        start() // 坏了一个，另一个接着开
      }),
      // 切到后台太久，系统会收回 GPU：回来后重新开始
      onLost: mine(() => {
        quickLosses = Date.now() - startedAt < STABLE_MS ? quickLosses + 1 : 0
        stop()
        if (quickLosses >= 3) setError('all', '画面处理中断了，关掉再打开试试')
        else retryTimer = setTimeout(retry, RETRY_MS)
      })
    })
  }

  function retry() {
    document.removeEventListener('visibilitychange', retry)
    if (document.hidden) document.addEventListener('visibilitychange', retry)
    else start()
  }

  watch(hdr, () => { hdrError.value = '' }, { flush: 'sync' })
  watch(smooth, () => { smoothError.value = '' }, { flush: 'sync' })
  watch([hdr, smooth, canvas], () => {
    quickLosses = 0
    start()
  }, { flush: 'post' })
  watch(level, () => session?.redraw())
  onBeforeUnmount(stop)

  return { shown, hdrError, smoothError, smoothState }
}
