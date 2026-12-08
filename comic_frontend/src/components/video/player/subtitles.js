// 字幕：统一解析成 [{ start, end, text }]（秒）。支持 WebVTT / SRT / ASS(SSA)，ASS 的特效另见 assFonts。
// 播放器自己渲染字幕（不用 <track>），这样能调字号、整体延迟，控制栏出现时字幕自动上移。

function parseClock(value) {
  const parts = String(value).trim().replace(',', '.').split(':').map(Number)
  if (parts.some((n) => !Number.isFinite(n))) return NaN
  return parts.reduce((total, n) => total * 60 + n, 0)
}

function cleanText(text) {
  return text
    .replace(/<\/?(?:c|v|i|b|u|ruby|rt|lang)[^>]*>/gi, (tag) => (/^<\/?[ibu]>$/i.test(tag) ? tag : ''))
    .replace(/<(?![/]?[ibu]>)[^>]+>/gi, '')
    .replace(/\{\\[^}]*\}/g, '')
    .trim()
}

function parseCueBlocks(text) {
  const cues = []
  const blocks = text.replace(/\r\n?/g, '\n').split(/\n{2,}/)
  for (const block of blocks) {
    const lines = block.split('\n')
    const timeIndex = lines.findIndex((line) => line.includes('-->'))
    if (timeIndex < 0) continue
    const [rawStart, rawRest] = lines[timeIndex].split('-->')
    const start = parseClock(rawStart)
    const end = parseClock(String(rawRest).trim().split(/\s+/)[0])
    const body = cleanText(lines.slice(timeIndex + 1).join('\n'))
    if (Number.isFinite(start) && Number.isFinite(end) && body) cues.push({ start, end, text: body })
  }
  return cues
}

function parseAss(text) {
  const cues = []
  let fields = []
  let inEvents = false
  for (const raw of text.replace(/\r\n?/g, '\n').split('\n')) {
    const line = raw.trim()
    if (line.startsWith('[')) {
      inEvents = line.toLowerCase() === '[events]'
      continue
    }
    if (!inEvents) continue
    if (/^format:/i.test(line)) {
      fields = line.slice(7).split(',').map((f) => f.trim().toLowerCase())
      continue
    }
    if (!/^dialogue:/i.test(line) || !fields.length) continue
    const parts = []
    let rest = line.slice(9)
    for (let i = 0; i < fields.length - 1; i += 1) {
      const at = rest.indexOf(',')
      if (at < 0) break
      parts.push(rest.slice(0, at))
      rest = rest.slice(at + 1)
    }
    parts.push(rest)
    const row = Object.fromEntries(fields.map((f, i) => [f, parts[i] ?? '']))
    // 矢量绘图，不是文字
    if (/\{[^}]*\\p[1-9]/.test(row.text)) continue
    const body = String(row.text || '')
      .replace(/\{[^}]*\}/g, '')
      .replace(/\\[Nn]/g, '\n')
      .replace(/\\h/g, ' ')
      .trim()
    const start = parseClock(row.start)
    const end = parseClock(row.end)
    if (body && Number.isFinite(start) && Number.isFinite(end)) cues.push({ start, end, text: body })
  }
  return cues
}

function isAss(text, format) {
  const fmt = String(format || '').toLowerCase()
  return fmt === 'ass' || fmt === 'ssa' || /^\[script info\]/im.test(text)
}

/** format: vtt / srt / ass / ssa，不确定时按内容判断。 */
export function parseSubtitles(text, format = '') {
  const content = String(text || '').replace(/^﻿/, '')
  const cues = isAss(content, format) ? parseAss(content) : parseCueBlocks(content)
  return cues.sort((a, b) => a.start - b.start)
}

/** 特效字幕里用到的字体：{ names, bold }，bold 表示用到了粗体。 */
export function assFonts(text) {
  const names = new Set()
  let bold = /\\b[1-9]/.test(text)
  let fields = []
  let inStyles = false
  for (const raw of text.split(/\r\n?|\n/)) {
    const line = raw.trim()
    if (line.startsWith('[')) inStyles = /^\[v4\+? styles\+?\]/i.test(line)
    else if (inStyles && /^format:/i.test(line)) fields = line.slice(7).split(',').map((f) => f.trim().toLowerCase())
    else if (inStyles && /^style:/i.test(line)) {
      const parts = line.slice(6).split(',').map((v) => v.trim())
      names.add(parts[fields.indexOf('fontname')])
      const weight = Number(parts[fields.indexOf('bold')]) || 0
      if (weight === -1 || weight === 1 || weight > 400) bold = true
    }
  }
  for (const match of text.matchAll(/\\fn([^\\}]+)/g)) names.add(match[1].trim())
  return { names: [...names].filter(Boolean), bold }
}

/** 读本地选的字幕文件：{ cues, ass }。先按 UTF-8 解，乱码多（中文字幕常见 GBK）再试 GB18030。 */
export async function readSubtitleFile(file) {
  const buffer = await file.arrayBuffer()
  let text = new TextDecoder('utf-8').decode(buffer)
  if ((text.match(/�/g) || []).length > 5) {
    try {
      text = new TextDecoder('gb18030').decode(buffer)
    } catch (_) {
      // 不支持就用 UTF-8 的结果
    }
  }
  const ext = (file.name.split('.').pop() || '').toLowerCase()
  return { cues: parseSubtitles(text, ext), ass: isAss(text, ext) ? text : '' }
}

const ENTITIES = { amp: '&', lt: '<', gt: '>', nbsp: ' ', lrm: '', rlm: '' }

/** 一条字幕要显示的纯文字 */
export function cueText(cue) {
  return cue.text
    .replace(/<\/?[a-z][^>]*>/gi, '')
    .replace(/&(amp|lt|gt|nbsp|lrm|rlm);/g, (_, name) => ENTITIES[name])
}

const LANG_PATTERNS = {
  zh: /中文|中字|简体|繁体|简中|繁中|chinese|(?:^|[^a-z])(?:chi|zho|chs|cht|zh|sc|tc|gb|big5)(?:[^a-z]|$)/i,
  ja: /日语|日文|日本|japanese|(?:^|[^a-z])(?:jpn|ja|jp)(?:[^a-z]|$)/i,
  en: /英语|英文|english|(?:^|[^a-z])(?:eng|en)(?:[^a-z]|$)/i
}

/** 自动打开哪条字幕：先看首选语言，再看视频标的默认轨；同等条件下外挂文件优先（列表里排在前面）。 */
export function pickDefaultSubtitle(sources, lang) {
  const pattern = LANG_PATTERNS[lang]
  const score = (s) => (pattern?.test(`${s.lang || ''} ${s.label}`) ? 4 : 0) + (s.kind === 'external' ? 2 : 0) + (s.isDefault ? 1 : 0) - (s.forced ? 3 : 0)
  return sources
    .filter((s) => !s.disabled && (s.kind === 'external' || s.kind === 'embedded'))
    .reduce((best, s) => (!best || score(s) > score(best) ? s : best), null)
}

/** 二分找当前时间的字幕（可能有多条重叠）。 */
export function activeCues(cues, time) {
  if (!cues?.length) return []
  let lo = 0
  let hi = cues.length - 1
  while (lo < hi) {
    const mid = (lo + hi + 1) >> 1
    if (cues[mid].start <= time) lo = mid
    else hi = mid - 1
  }
  const out = []
  // 往前看几条，处理时间重叠的字幕
  for (let i = lo; i >= 0 && i > lo - 8; i -= 1) {
    const cue = cues[i]
    if (cue.start <= time && cue.end > time) out.unshift(cue)
  }
  return out
}
