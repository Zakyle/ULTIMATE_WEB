/*
 * 实时 HDR（SDR 转 HDR），iPhone / iPad 用：用 WebGPU 把每一帧重画到盖在视频上的 HDR 画布，
 * 只提亮高光、稍微加深色彩，暗部和肤色基本不动。需要 iOS 26+、https、HDR 屏。取帧和显示时机见 videoCanvas.js。
 */
import { isIos } from '@/runtime/homeScreen'

/** peak：高光最亮到普通白色的几倍；sat：加深色彩的程度 */
export const HDR_LEVELS = {
  soft: { label: '柔和', peak: 1.8, sat: 0.06 },
  standard: { label: '标准', peak: 2.8, sat: 0.12 },
  vivid: { label: '强烈', peak: 4.2, sat: 0.2 }
}

export const hdrAvailable = isIos

/** 用不了的原因；能用返回空串 */
export function hdrUnavailableReason() {
  if (!window.isSecureContext) return '需要用 https 开头的地址打开'
  if (!navigator.gpu || !HTMLVideoElement.prototype.requestVideoFrameCallback) return '需要 iOS 26 或更新的系统'
  if (!window.matchMedia('(dynamic-range: high)').matches) return '这块屏幕不支持 HDR'
  return ''
}

// ---------- 着色器

const GRID_W = 64
const GRID_H = 36
const LOCAL_W = 16
const LOCAL_H = 9

const COMMON = /* wgsl */`
const W = vec3f(0.2126, 0.7152, 0.0722);
struct V { @builtin(position) pos: vec4f, @location(0) uv: vec2f }
fn corner(i: u32) -> V {
  let p = vec2f(f32((i << 1u) & 2u), f32(i & 2u));
  var o: V;
  o.pos = vec4f(p * 2.0 - 1.0, 0.0, 1.0);
  o.uv = vec2f(p.x, 1.0 - p.y);
  return o;
}
`

const SOURCE = /* wgsl */`
@group(0) @binding(0) var src: texture_2d<f32>;
@group(0) @binding(1) var smp: sampler;
fn pick(uv: vec2f) -> vec3f { return textureSampleLevel(src, smp, uv, 0.0).rgb; }
`

// 整帧缩成 64×36 的亮度图
const GRID_CODE = COMMON + SOURCE + /* wgsl */`
@vertex fn vs(@builtin(vertex_index) i: u32) -> V { return corner(i); }
@fragment fn fs(v: V) -> @location(0) vec4f {
  var sum = 0.0;
  for (var y = 0; y < 4; y++) {
    for (var x = 0; x < 4; x++) {
      let offset = (vec2f(f32(x), f32(y)) - 1.5) / 4.0 / vec2f(${GRID_W}.0, ${GRID_H}.0);
      sum += dot(pick(v.uv + offset), W);
    }
  }
  return vec4f(sum / 16.0, 0.0, 0.0, 1.0);
}
`

// 再缩成 16×9：每块区域的平均亮度，和前几帧混合，避免亮度一跳一跳
const LOCAL_CODE = COMMON + /* wgsl */`
@group(0) @binding(0) var grid: texture_2d<f32>;
@group(0) @binding(1) var smp: sampler;
struct U { peak: f32, sat: f32, seed: f32, ease: f32 }
@group(0) @binding(2) var<uniform> u: U;
@vertex fn vs(@builtin(vertex_index) i: u32) -> V { return corner(i); }
@fragment fn fs(v: V) -> @location(0) vec4f {
  var sum = 0.0;
  for (var y = 0; y < 4; y++) {
    for (var x = 0; x < 4; x++) {
      let offset = (vec2f(f32(x), f32(y)) - 1.5) / 2.5 / vec2f(${LOCAL_W}.0, ${LOCAL_H}.0);
      sum += textureSampleLevel(grid, smp, v.uv + offset, 0.0).r;
    }
  }
  return vec4f(sum / 16.0, 0.0, 0.0, u.ease);
}
`

const HDR_CODE = COMMON + SOURCE + /* wgsl */`
struct U { peak: f32, sat: f32, seed: f32, ease: f32 }
@group(0) @binding(2) var<uniform> u: U;
@group(0) @binding(3) var local: texture_2d<f32>;

struct Out {
  @builtin(position) pos: vec4f,
  @location(0) uv: vec2f,
  @location(1) @interpolate(flat) scene: f32
}
@vertex fn vs(@builtin(vertex_index) i: u32) -> Out {
  let c = corner(i);
  var sum = 0.0;
  for (var y = 0; y < ${LOCAL_H}; y++) {
    for (var x = 0; x < ${LOCAL_W}; x++) { sum += textureLoad(local, vec2i(x, y), 0).r; }
  }
  var o: Out;
  o.pos = c.pos;
  o.uv = c.uv;
  o.scene = sum / ${LOCAL_W * LOCAL_H}.0;
  return o;
}

fn toLinear(c: vec3f) -> vec3f {
  return select(pow((c + 0.055) / 1.055, vec3f(2.4)), c / 12.92, c <= vec3f(0.04045));
}
fn toEncoded(c: vec3f) -> vec3f {
  return select(1.055 * pow(c, vec3f(1.0 / 2.4)) - 0.055, c * 12.92, c <= vec3f(0.0031308));
}
// 肤色（红→橙黄色相、中等饱和度）
fn skin(g: vec3f, hi: f32, c: f32) -> f32 {
  if (c < 0.02 || g.r < hi || g.g < g.b) { return 0.0; }
  let hue = (g.g - g.b) / c;
  let s = c / max(hi, 0.001);
  return smoothstep(0.08, 0.25, hue) * (1.0 - smoothstep(0.62, 0.8, hue))
    * smoothstep(0.1, 0.2, s) * (1.0 - smoothstep(0.55, 0.7, s));
}
const TO_P3 = mat3x3f(
  0.8224621, 0.0331942, 0.0170827,
  0.1775380, 0.9668058, 0.0723974,
  0.0, 0.0, 0.9105199
);

@fragment fn fs(v: Out) -> @location(0) vec4f {
  let raw = clamp(pick(v.uv), vec3f(0.0), vec3f(1.0));
  let hi = max(raw.r, max(raw.g, raw.b));
  let chroma = hi - min(raw.r, min(raw.g, raw.b));
  let face = skin(raw, hi, chroma);

  // 亮部拉开后会露出 8 位的色阶断层，先加一点噪点
  let noise = fract(sin(dot(v.pos.xy + u.seed, vec2f(12.9898, 78.233))) * 43758.5453) - 0.5;
  let g = clamp(raw + noise / 255.0 * smoothstep(0.5, 0.8, hi), vec3f(0.0), vec3f(1.0));

  let lin = toLinear(g);
  let y = dot(lin, W);
  // 彩色灯光亮度算出来偏低，掺一点最亮通道
  let bright = pow(mix(y, max(lin.r, max(lin.g, lin.b)), 0.45), 1.0 / 2.2);

  let d = 0.5 / vec2f(${LOCAL_W}.0, ${LOCAL_H}.0);
  let around = (textureSampleLevel(local, smp, v.uv + vec2f(-d.x, -d.y), 0.0).r
    + textureSampleLevel(local, smp, v.uv + vec2f(d.x, -d.y), 0.0).r
    + textureSampleLevel(local, smp, v.uv + vec2f(-d.x, d.y), 0.0).r
    + textureSampleLevel(local, smp, v.uv + vec2f(d.x, d.y), 0.0).r) / 4.0;

  // 小块高光提得多；大片白墙、天空、整体很亮的画面少提，不然刺眼
  let knee = mix(0.55, 0.68, smoothstep(0.35, 0.85, around));
  let h = pow(clamp((bright - knee) / (1.0 - knee), 0.0, 1.0), 1.7);
  let area = mix(1.0, 0.4, smoothstep(0.35, 0.9, around)) * mix(1.0, 0.65, smoothstep(0.3, 0.7, v.scene));
  let gain = 1.0 + (u.peak - 1.0) * h * area * (1.0 - 0.55 * face);

  let s = 1.0 + u.sat * smoothstep(0.1, 0.6, chroma / max(hi, 0.001)) * (1.0 - face);
  let color = max(mix(vec3f(y), lin, s), vec3f(0.0)) * gain;
  return vec4f(toEncoded(max(TO_P3 * color, vec3f(0.0))), 1.0);
}
`

// ---------- 显示

/** 把画面画成 HDR 的输出。level() 取当前强度 */
export function createHdrOutput(device, canvas, level) {
  const context = canvas.getContext('webgpu')
  context.configure({ device, format: 'rgba16float', colorSpace: 'display-p3', alphaMode: 'opaque', toneMapping: { mode: 'extended' } })
  const mode = context.getConfiguration?.()?.toneMapping?.mode
  if (mode && mode !== 'extended') throw new Error('画布不支持 HDR 输出')

  const makePipe = (code, blend) => {
    const module = device.createShaderModule({ code })
    return device.createRenderPipeline({
      layout: 'auto',
      vertex: { module, entryPoint: 'vs' },
      fragment: { module, entryPoint: 'fs', targets: [{ format: 'rgba16float', blend }] }
    })
  }
  const makeView = (width, height) => device.createTexture({
    size: [width, height],
    format: 'rgba16float',
    usage: GPUTextureUsage.RENDER_ATTACHMENT | GPUTextureUsage.TEXTURE_BINDING
  }).createView()

  const grid = makeView(GRID_W, GRID_H)
  const local = makeView(LOCAL_W, LOCAL_H)
  const sampler = device.createSampler({ magFilter: 'linear', minFilter: 'linear' })
  const uniform = device.createBuffer({ size: 16, usage: GPUBufferUsage.UNIFORM | GPUBufferUsage.COPY_DST })
  const gridPipe = makePipe(GRID_CODE)
  const hdrPipe = makePipe(HDR_CODE)
  const localPipe = makePipe(LOCAL_CODE, {
    color: { srcFactor: 'src-alpha', dstFactor: 'one-minus-src-alpha' },
    alpha: { srcFactor: 'one', dstFactor: 'zero' }
  })
  const bind = (pipe, resources) => device.createBindGroup({
    layout: pipe.getBindGroupLayout(0),
    entries: resources.map((resource, binding) => ({ binding, resource }))
  })
  const localGroup = bind(localPipe, [grid, sampler, { buffer: uniform }])
  let seed = 0
  let fresh = true

  return {
    /** ease：局部亮度跟上新画面的快慢，帧率越高越小 */
    draw(texture, ease) {
      const { peak, sat } = level()
      seed = (seed + 7.31) % 97
      device.queue.writeBuffer(uniform, 0, new Float32Array([peak, sat, seed, fresh ? 1 : ease]))
      fresh = false
      const source = texture.createView()
      const encoder = device.createCommandEncoder()
      const pass = (view, pipe, group, loadOp = 'clear') => {
        const p = encoder.beginRenderPass({ colorAttachments: [{ view, loadOp, storeOp: 'store', clearValue: [0, 0, 0, 1] }] })
        p.setPipeline(pipe)
        p.setBindGroup(0, group)
        p.draw(3)
        p.end()
      }
      pass(grid, gridPipe, bind(gridPipe, [source, sampler]))
      pass(local, localPipe, localGroup, 'load')
      pass(context.getCurrentTexture().createView(), hdrPipe, bind(hdrPipe, [source, sampler, { buffer: uniform }, local]))
      device.queue.submit([encoder.finish()])
    },
    /** 换了视频：亮度重新开始算 */
    reset() { fresh = true },
    close() { context.unconfigure() }
  }
}
