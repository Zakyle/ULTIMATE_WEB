#include <metal_stdlib>
using namespace metal;

struct VOut { float4 pos [[position]]; float2 uv; };

vertex VOut fullscreenVertex(uint i [[vertex_id]]) {
    float2 p = float2((i << 1) & 2, i & 2);
    VOut o;
    o.pos = float4(p * 2.0 - 1.0, 0.0, 1.0);
    o.uv = float2(p.x, 1.0 - p.y);
    return o;
}

constexpr sampler linearClamp(filter::linear, address::clamp_to_edge);

// ---------- YUV 转 RGB（顺带按视频自带的旋转信息转正）

struct YuvUniforms {
    float4 coeff;    // r_v, g_u, g_v, b_u
    float4 range;    // y 偏移, y 缩放, uv 缩放, 顺时针转几个 90°
};

fragment float4 yuvFragment(VOut in [[stage_in]],
                            texture2d<float> yTex [[texture(0)]],
                            texture2d<float> uvTex [[texture(1)]],
                            constant YuvUniforms &u [[buffer(0)]]) {
    float2 uv = in.uv;
    int turns = int(u.range.w);
    if (turns == 1) uv = float2(uv.y, 1.0 - uv.x);
    else if (turns == 2) uv = 1.0 - uv;
    else if (turns == 3) uv = float2(1.0 - uv.y, uv.x);
    float y = (yTex.sample(linearClamp, uv).r - u.range.x) * u.range.y;
    float2 c = (uvTex.sample(linearClamp, uv).rg - 128.0 / 255.0) * u.range.z;
    float3 rgb = float3(y + u.coeff.x * c.y, y - u.coeff.y * c.x - u.coeff.z * c.y, y + u.coeff.w * c.x);
    return float4(saturate(rgb), 1.0);
}

// ---------- 局部亮度：整帧缩成 64×36，再缩成 16×9 并和前几帧混合，避免亮度一跳一跳

constant float3 LUMA = float3(0.2126, 0.7152, 0.0722);

struct FinalUniforms {
    float peak;
    float sat;
    float seed;
    float ease;
    float hdr;
    float sharpen;
    float2 texel;
};

fragment float4 gridFragment(VOut in [[stage_in]], texture2d<float> src [[texture(0)]]) {
    float sum = 0.0;
    for (int y = 0; y < 4; y++)
        for (int x = 0; x < 4; x++)
            sum += dot(src.sample(linearClamp, in.uv + (float2(x, y) - 1.5) / 4.0 / float2(64.0, 36.0)).rgb, LUMA);
    return float4(sum / 16.0, 0.0, 0.0, 1.0);
}

fragment float4 localFragment(VOut in [[stage_in]], texture2d<float> grid [[texture(0)]],
                              constant FinalUniforms &u [[buffer(0)]]) {
    float sum = 0.0;
    for (int y = 0; y < 4; y++)
        for (int x = 0; x < 4; x++)
            sum += grid.sample(linearClamp, in.uv + (float2(x, y) - 1.5) / 2.5 / float2(16.0, 9.0)).r;
    return float4(sum / 16.0, 0.0, 0.0, u.ease);
}

// ---------- 输出：锐化 + SDR 转 HDR（只提亮高光、稍微加深色彩，暗部和肤色基本不动）

static float3 toLinear(float3 c) {
    return select(pow((c + 0.055) / 1.055, float3(2.4)), c / 12.92, c <= float3(0.04045));
}

// 肤色（红到橙黄的色相、中等饱和度）
static float skin(float3 g, float hi, float c) {
    if (c < 0.02 || g.r < hi || g.g < g.b) return 0.0;
    float hue = (g.g - g.b) / c;
    float s = c / max(hi, 0.001f);
    return smoothstep(0.08f, 0.25f, hue) * (1.0 - smoothstep(0.62f, 0.8f, hue))
         * smoothstep(0.1f, 0.2f, s) * (1.0 - smoothstep(0.55f, 0.7f, s));
}

static float3 toP3(float3 c) {
    return float3(dot(c, float3(0.8224621, 0.1775380, 0.0)),
                  dot(c, float3(0.0331942, 0.9668058, 0.0)),
                  dot(c, float3(0.0170827, 0.0723974, 0.9105199)));
}

fragment float4 finalFragment(VOut in [[stage_in]],
                              texture2d<float> src [[texture(0)]],
                              texture2d<float> local [[texture(1)]],
                              constant FinalUniforms &u [[buffer(0)]]) {
    float3 raw = src.sample(linearClamp, in.uv).rgb;
    if (u.sharpen > 0.0) {
        float3 n = src.sample(linearClamp, in.uv + float2(0.0, -u.texel.y)).rgb;
        float3 s = src.sample(linearClamp, in.uv + float2(0.0, u.texel.y)).rgb;
        float3 w = src.sample(linearClamp, in.uv + float2(-u.texel.x, 0.0)).rgb;
        float3 e = src.sample(linearClamp, in.uv + float2(u.texel.x, 0.0)).rgb;
        float3 lo = min(raw, min(min(n, s), min(w, e)));
        float3 hi = max(raw, max(max(n, s), max(w, e)));
        // 反差越大锐化越少，平坦处也不动，避免放大噪点和白边
        float contrast = dot(hi - lo, LUMA);
        float amount = u.sharpen * smoothstep(0.02f, 0.1f, contrast) * (1.0 - smoothstep(0.3f, 0.7f, contrast));
        raw = clamp(raw + dot(raw - (n + s + w + e) * 0.25, LUMA) * amount * 2.0, lo, hi);
    }
    raw = saturate(raw);
    if (u.hdr < 0.5) return float4(toP3(toLinear(raw)), 1.0);

    float hi = max(raw.r, max(raw.g, raw.b));
    float chroma = hi - min(raw.r, min(raw.g, raw.b));
    float face = skin(raw, hi, chroma);
    // 亮部拉开后会露出 8 位的色阶断层，先加一点噪点
    float noise = fract(sin(dot(in.pos.xy + u.seed, float2(12.9898, 78.233))) * 43758.5453) - 0.5;
    float3 lin = toLinear(saturate(raw + noise / 255.0 * smoothstep(0.5f, 0.8f, hi)));
    float y = dot(lin, LUMA);
    // 彩色灯光亮度算出来偏低，掺一点最亮通道
    float bright = pow(mix(y, max(lin.r, max(lin.g, lin.b)), 0.45f), 1.0f / 2.2f);

    float2 d = 0.5 / float2(16.0, 9.0);
    float around = (local.sample(linearClamp, in.uv + float2(-d.x, -d.y)).r
                  + local.sample(linearClamp, in.uv + float2(d.x, -d.y)).r
                  + local.sample(linearClamp, in.uv + float2(-d.x, d.y)).r
                  + local.sample(linearClamp, in.uv + d).r) * 0.25;
    float scene = 0.0;
    for (int j = 0; j < 3; j++)
        for (int i = 0; i < 4; i++)
            scene += local.sample(linearClamp, (float2(i, j) + 0.5) / float2(4.0, 3.0)).r;
    scene /= 12.0;

    // 小块高光提得多；大片白墙、天空、整体很亮的画面少提，不然刺眼
    float knee = mix(0.55f, 0.68f, smoothstep(0.35f, 0.85f, around));
    float h = pow(saturate((bright - knee) / (1.0f - knee)), 1.7f);
    float area = mix(1.0f, 0.4f, smoothstep(0.35f, 0.9f, around)) * mix(1.0f, 0.65f, smoothstep(0.3f, 0.7f, scene));
    float gain = 1.0 + (u.peak - 1.0) * h * area * (1.0 - 0.55 * face);
    float sat = 1.0 + u.sat * smoothstep(0.1f, 0.6f, chroma / max(hi, 0.001f)) * (1.0 - face);
    float3 color = max(mix(float3(y), lin, sat), float3(0.0)) * gain;
    return float4(max(toP3(color), float3(0.0)), 1.0);
}
