// 锁屏码的加盐散列。用局域网 http 地址打开时浏览器不给 crypto.subtle，所以自己算 SHA-256。

const K = new Uint32Array(64)
const START = new Uint32Array(8)

// 常数：前 64 个质数立方根、前 8 个质数平方根的小数部分
{
  const fraction = (value) => ((value - Math.floor(value)) * 0x100000000) >>> 0
  let count = 0
  for (let n = 2; count < 64; n += 1) {
    let prime = true
    for (let d = 2; d * d <= n; d += 1) if (n % d === 0) { prime = false; break }
    if (!prime) continue
    if (count < 8) START[count] = fraction(Math.sqrt(n))
    K[count] = fraction(Math.cbrt(n))
    count += 1
  }
}

const rotate = (x, n) => (x >>> n) | (x << (32 - n))

export function sha256(bytes) {
  const blocks = Math.ceil((bytes.length + 9) / 64)
  const data = new Uint8Array(blocks * 64)
  data.set(bytes)
  data[bytes.length] = 0x80
  const view = new DataView(data.buffer)
  view.setUint32(data.length - 4, bytes.length * 8)
  const h = Uint32Array.from(START)
  const w = new Uint32Array(64)
  for (let offset = 0; offset < data.length; offset += 64) {
    for (let i = 0; i < 16; i += 1) w[i] = view.getUint32(offset + i * 4)
    for (let i = 16; i < 64; i += 1) {
      const a = w[i - 15]
      const b = w[i - 2]
      w[i] = w[i - 16] + w[i - 7] + (rotate(a, 7) ^ rotate(a, 18) ^ (a >>> 3)) + (rotate(b, 17) ^ rotate(b, 19) ^ (b >>> 10))
    }
    const s = Uint32Array.from(h)
    for (let i = 0; i < 64; i += 1) {
      const sum1 = rotate(s[4], 6) ^ rotate(s[4], 11) ^ rotate(s[4], 25)
      const t1 = (s[7] + sum1 + ((s[4] & s[5]) ^ (~s[4] & s[6])) + K[i] + w[i]) | 0
      const sum0 = rotate(s[0], 2) ^ rotate(s[0], 13) ^ rotate(s[0], 22)
      const t2 = (sum0 + ((s[0] & s[1]) ^ (s[0] & s[2]) ^ (s[1] & s[2]))) | 0
      s.copyWithin(1, 0, 7)
      s[4] += t1
      s[0] = t1 + t2
    }
    for (let i = 0; i < 8; i += 1) h[i] += s[i]
  }
  const out = new Uint8Array(32)
  const outView = new DataView(out.buffer)
  h.forEach((value, i) => outView.setUint32(i * 4, value))
  return out
}

export const toHex = (bytes) => Array.from(bytes, (b) => b.toString(16).padStart(2, '0')).join('')

export function randomSalt() {
  return toHex(crypto.getRandomValues(new Uint8Array(16)))
}

const ROUNDS = 5000

export function hashPin(pin, salt) {
  const seed = new TextEncoder().encode(`${salt}:${pin}`)
  let value = sha256(seed)
  const block = new Uint8Array(32 + seed.length)
  block.set(seed, 32)
  for (let i = 0; i < ROUNDS; i += 1) {
    block.set(value)
    value = sha256(block)
  }
  return toHex(value)
}
