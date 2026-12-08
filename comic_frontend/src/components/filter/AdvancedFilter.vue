<template>
  <div class="advanced-filter">
    <div class="af-header">
      <div class="af-header__title">
        <span class="filter-title">筛选</span>
        <span v-if="summaryChips.length" class="af-header__count">已选 {{ summaryChips.length }} 项</span>
      </div>
      <button v-if="summaryChips.length" type="button" class="btn-clear" @click="handleClear">
        全部清除
      </button>
    </div>

    <div v-if="summaryChips.length" class="selected-items">
      <span
        v-for="chip in summaryChips"
        :key="chip.key"
        class="selected-badge"
        :class="chip.tone"
      >
        <span class="selected-badge__group">{{ chip.group }}</span>{{ chip.label }}
        <button type="button" class="close-btn" :aria-label="`移除 ${chip.group}${chip.label}`" @click="chip.remove()">×</button>
      </span>
    </div>

    <!-- 快速条件：阅读状态 / 版本 / 评分，选项少，直接平铺 -->
    <div class="af-quick">
      <div v-if="showReadingFilter" class="af-row">
        <span class="af-row__label" title="已读：翻到最后（超过 10 页的读到 95% 也算）；在读：翻过第 1 页；未读：还在第 1 页">阅读状态</span>
        <div class="af-row__chips">
          <button
            v-for="option in readingOptions"
            :key="option.value"
            type="button"
            class="af-chip"
            :class="[`is-${option.value}`, { active: currentReadingStatus.includes(option.value) }]"
            :title="option.tip"
            @click="toggleReadingStatus(option.value)"
          >
            {{ option.label }}<span v-if="countOf('reading', option.value) !== null" class="count">{{ countOf('reading', option.value) }}</span>
          </button>
        </div>
      </div>

      <template v-if="general">
        <div v-for="group in MEDIA_FILTERS" :key="group.key" class="af-row">
          <span class="af-row__label">{{ group.label }}</span>
          <div class="af-row__chips">
            <button
              v-for="option in group.options"
              :key="option.value"
              type="button"
              class="af-chip"
              :class="{ active: media[group.key].includes(option.value) }"
              @click="toggleMedia(group.key, option.value)"
            >
              {{ option.label }}
            </button>
          </div>
        </div>
      </template>

      <div v-if="enhanced && !general" class="af-row">
        <span class="af-row__label" :title="isVideoMode ? '按原始文件名识别，详情页手动改过以手动为准' : '按标题识别（[中国翻訳]、[無修正] 等），详情页手动改过以手动为准'">版本</span>
        <div class="af-row__chips">
          <button
            v-for="option in badgeOptions"
            :key="option.value"
            type="button"
            class="af-chip"
            :class="{ active: currentBadges.includes(option.value) }"
            :title="option.tip"
            @click="toggleBadge(option.value)"
          >
            {{ option.label }}<span v-if="countOf('badge', option.value) !== null" class="count">{{ countOf('badge', option.value) }}</span>
          </button>
        </div>
      </div>

      <div class="af-row">
        <span class="af-row__label" title="我的评分满分 5 分">我的评分</span>
        <div class="af-row__chips">
          <button
            v-for="option in scoreOptions"
            :key="option.key"
            type="button"
            class="af-chip"
            :class="{ active: isScoreOptionActive(option) }"
            :title="option.tip"
            @click="selectScoreOption(option)"
          >
            {{ option.label }}<span v-if="option.key === 'unrated' && countOf('unrated') !== null" class="count">{{ countOf('unrated') }}</span>
          </button>
        </div>
      </div>
    </div>

    <!-- 选项多的条件：用页签切换 -->
    <div class="filter-tabs" role="tablist">
      <button
        v-for="tab in tabs"
        :key="tab.id"
        type="button"
        role="tab"
        class="tab-btn"
        :class="{ active: activeTab === tab.id }"
        :aria-selected="activeTab === tab.id"
        @click="activeTab = tab.id"
      >
        {{ tab.name }}<span v-if="tab.selected" class="tab-btn__badge">{{ tab.selected }}</span>
      </button>
    </div>

    <div class="filter-content">
      <div v-show="activeTab === 'tags'" class="tab-panel">
        <input v-model="tagSearch" type="search" placeholder="搜索标签…" class="search-input" />
        <div class="chips-grid">
          <span
            v-for="tag in filteredSortedTags"
            :key="tag.id"
            class="tag-item"
            :class="getTagType(tag.id)"
            @click="toggleTag(tag.id)"
          >
            <span v-if="isIncludeTag(tag.id)" class="tag-mark">+</span>
            <span v-else-if="isExcludeTag(tag.id)" class="tag-mark">−</span>
            {{ tag.name }}
            <span v-if="showTagCount" class="count">{{ tag[tagCountKey] || 0 }}</span>
          </span>
        </div>
        <div v-if="filteredSortedTags.length === 0" class="empty-hint">没有匹配的标签</div>
        <div class="hint-text">单击「包含」，再次单击「排除」，第三次取消；包含的标签需同时具备</div>
      </div>

      <div v-show="activeTab === 'authors'" class="tab-panel">
        <input v-model="authorSearch" type="search" :placeholder="`搜索${authorLabel}...`" class="search-input" />
        <div class="chips-grid">
          <span
            v-for="author in filteredAuthors"
            :key="author"
            class="author-item"
            :class="{ selected: selectedAuthors.includes(author) }"
            @click="toggleIn('selectedAuthors', author)"
          >
            {{ author }}
          </span>
        </div>
        <div v-if="filteredAuthors.length === 0" class="empty-hint">暂无{{ authorLabel }}</div>
      </div>

      <div v-if="isVideoMode" v-show="activeTab === 'makers'" class="tab-panel">
        <input v-model="makerSearch" type="search" placeholder="搜索片商…" class="search-input" />
        <div class="chips-grid">
          <span
            v-for="maker in filteredMakers"
            :key="maker"
            class="author-item"
            :class="{ selected: selectedMakers.includes(maker) }"
            @click="toggleIn('selectedMakers', maker)"
          >
            {{ maker }}
          </span>
        </div>
        <div v-if="filteredMakers.length === 0" class="empty-hint">暂无片商</div>
      </div>

      <div v-if="enhanced" v-show="activeTab === 'series'" class="tab-panel">
        <input v-model="seriesSearch" type="search" placeholder="搜索系列…" class="search-input" />
        <div class="chips-grid">
          <span
            v-for="option in filteredSeries"
            :key="option.name"
            class="author-item"
            :class="{ selected: selectedSeries.includes(option.name) }"
            @click="toggleIn('selectedSeries', option.name)"
          >
            {{ option.name }}<span v-if="option.count" class="count">{{ option.count }}</span>
          </span>
        </div>
        <div v-if="filteredSeries.length === 0" class="empty-hint">暂无系列</div>
        <div v-if="!isVideoMode" class="hint-text">没填系列的漫画按标题里的「(原作)」自动识别</div>
      </div>

      <div v-show="activeTab === 'lists'" class="tab-panel">
        <div class="chips-grid">
          <span
            v-for="list in lists"
            :key="list.id"
            class="list-item"
            :class="{ selected: selectedListIds.includes(list.id) }"
            @click="toggleIn('selectedListIds', list.id)"
          >
            {{ list.name }}
            <span class="count">{{ list.item_count || 0 }}</span>
          </span>
        </div>
        <div v-if="lists.length === 0" class="empty-hint">暂无清单</div>
        <div v-else class="hint-text">选多个清单时，在任一清单里即可</div>
      </div>
    </div>
  </div>
</template>

<script setup>
import { ref, computed, watch } from 'vue'
import { MEDIA_FILTERS, emptyMediaFilters } from '@/utils/videoKind'

/**
 * 筛选面板（本地库 / 清单详情 / 预览库 / 标签管理共用）。
 * 基础条件：标签（包含 / 排除）、作者或演员、片商（视频）、清单、最低评分、仅未读。
 * 传 enhanced 后启用新条件：阅读状态三态（取代 unreadOnly）、版本标签、未评分、系列，并显示 facets 里的数量。
 */
const NO_BADGE = '__none__'
const COMIC_BADGES = ['汉化', '无修正']
const VIDEO_BADGES = ['LTX去码', '普通去码', '无码']
const SCORE_STEPS = [2, 3, 3.5, 4, 4.5, 5]

const props = defineProps({
  tags: { type: Array, default: () => [] },
  authors: { type: Array, default: () => [] },
  lists: { type: Array, default: () => [] },
  includeTags: { type: Array, default: () => [] },
  excludeTags: { type: Array, default: () => [] },
  selectedAuthors: { type: Array, default: () => [] },
  // 片商（仅视频）
  makers: { type: Array, default: () => [] },
  selectedMakers: { type: Array, default: () => [] },
  selectedListIds: { type: Array, default: () => [] },
  minScore: { type: Number, default: 0 },
  // 以下三个保留给旧调用方，新面板用评分快捷项
  minScoreMin: { type: Number, default: 0 },
  minScoreMax: { type: Number, default: 5 },
  minScoreStep: { type: Number, default: 0.5 },
  unreadOnly: { type: Boolean, default: false },
  showTagCount: { type: Boolean, default: true },
  isVideoMode: { type: Boolean, default: false },
  // ---- enhanced 模式 ----
  enhanced: { type: Boolean, default: false },
  readingStatus: { type: Array, default: () => [] },
  badges: { type: Array, default: () => [] },
  unratedOnly: { type: Boolean, default: false },
  selectedSeries: { type: Array, default: () => [] },
  // 普通视频：没有演员、片商、系列、版本，多出时长、清晰度、横竖屏
  general: { type: Boolean, default: false },
  media: { type: Object, default: () => emptyMediaFilters() },
  // 后端 filter_facets：{ series: [{name,count}], badges: [{name,count}], reading_status: {unread,reading,read}, unrated }
  facets: { type: Object, default: () => ({}) }
})

const emit = defineEmits([
  'update:includeTags',
  'update:excludeTags',
  'update:selectedAuthors',
  'update:selectedMakers',
  'update:selectedListIds',
  'update:minScore',
  'update:unreadOnly',
  'update:readingStatus',
  'update:badges',
  'update:unratedOnly',
  'update:selectedSeries',
  'update:media',
  'change'
])

const activeTab = ref('tags')
const tagSearch = ref('')
const authorSearch = ref('')
const makerSearch = ref('')
const seriesSearch = ref('')

const authorLabel = computed(() => (props.isVideoMode ? '演员' : '作者'))
const showReadingFilter = computed(() => !props.isVideoMode)

const READING_LABELS = { unread: '未读', reading: '在读', read: '已读' }
const readingOptions = computed(() => {
  const all = [
    { value: 'unread', label: '未读', tip: '还停在第 1 页' },
    { value: 'reading', label: '在读', tip: '翻过第 1 页但还没读完' },
    { value: 'read', label: '已读', tip: '翻到最后一页（超过 10 页的读到 95% 也算）' }
  ]
  return props.enhanced ? all : all.slice(0, 1)
})

// 非 enhanced 模式下，阅读状态只有「未读」一项，对应 unreadOnly
const currentReadingStatus = computed(() => {
  if (props.enhanced) return props.readingStatus || []
  return props.unreadOnly ? ['unread'] : []
})

const badgeOptions = computed(() => {
  const names = props.isVideoMode ? VIDEO_BADGES : COMIC_BADGES
  return [
    ...names.map((name) => ({ value: name, label: name, tip: `带「${name}」标签` })),
    { value: NO_BADGE, label: '无标记', tip: '没有任何版本标签' }
  ]
})
const currentBadges = computed(() => props.badges || [])

const scoreOptions = computed(() => {
  const options = [{ key: 'any', label: '不限', tip: '不按评分筛选' }]
  if (props.enhanced) options.push({ key: 'unrated', label: '未评分', tip: '还没打过分的' })
  SCORE_STEPS.forEach((value) => {
    options.push({
      key: `min-${value}`,
      value,
      label: value >= 5 ? '5 分' : `≥ ${value}`,
      tip: value >= 5 ? '只看满分' : `我的评分不低于 ${value} 分`
    })
  })
  // 旧状态里的最低分不在快捷项里时也显示出来，免得看不到当前条件
  const current = normalizedMinScore.value
  if (current > 0 && !SCORE_STEPS.includes(current)) {
    options.push({ key: `min-${current}`, value: current, label: `≥ ${current}`, tip: `我的评分不低于 ${current} 分` })
  }
  return options
})

const normalizedMinScore = computed(() => normalizeMinScoreValue(props.minScore))

function isScoreOptionActive(option) {
  if (option.key === 'unrated') return props.enhanced && props.unratedOnly
  if (option.key === 'any') return normalizedMinScore.value <= 0 && !(props.enhanced && props.unratedOnly)
  return normalizedMinScore.value === option.value
}

function facetCount(list, name) {
  const row = (Array.isArray(list) ? list : []).find((item) => item?.name === name)
  return row ? Number(row.count) || 0 : null
}

function countOf(kind, value) {
  const facets = props.facets || {}
  if (!props.enhanced) return null
  if (kind === 'reading') {
    const counts = facets.reading_status
    return counts && value in counts ? Number(counts[value]) || 0 : null
  }
  if (kind === 'badge') return facetCount(facets.badges, value)
  if (kind === 'unrated') return Number.isFinite(Number(facets.unrated)) && facets.unrated !== undefined ? Number(facets.unrated) : null
  return null
}

const seriesOptions = computed(() => {
  const rows = Array.isArray(props.facets?.series) ? props.facets.series : []
  const known = new Set(rows.map((row) => row.name))
  // 从详情页跳过来的系列可能不在列表里（例如统计还没刷新），补上
  const extra = (props.selectedSeries || []).filter((name) => !known.has(name)).map((name) => ({ name, count: 0 }))
  return [...extra, ...rows]
})

const filteredSeries = computed(() => {
  const keyword = seriesSearch.value.trim().toLowerCase()
  if (!keyword) return seriesOptions.value
  return seriesOptions.value.filter((row) => String(row.name).toLowerCase().includes(keyword))
})

const tabs = computed(() => [
  { id: 'tags', name: '标签', selected: props.includeTags.length + props.excludeTags.length },
  ...(props.general ? [] : [{ id: 'authors', name: authorLabel.value, selected: props.selectedAuthors.length }]),
  ...(props.isVideoMode && !props.general ? [{ id: 'makers', name: '片商', selected: props.selectedMakers.length }] : []),
  ...(props.enhanced && !props.general ? [{ id: 'series', name: '系列', selected: props.selectedSeries.length }] : []),
  { id: 'lists', name: '清单', selected: props.selectedListIds.length }
])

watch(tabs, (value) => {
  if (!value.some((tab) => tab.id === activeTab.value)) {
    activeTab.value = 'tags'
  }
})

const tagCountKey = computed(() => (props.isVideoMode ? 'video_count' : 'comic_count'))

function isRecentImportTag(tag) {
  const tagId = String(tag?.id || '').toLowerCase()
  const tagName = String(tag?.name || '').trim()
  return tagName === '最近导入' || tagId === 'tag_recent_import' || tagId === 'tag_video_recent_import'
}

const sortedTags = computed(() => {
  return [...props.tags].sort((a, b) => {
    const recentA = isRecentImportTag(a) ? 1 : 0
    const recentB = isRecentImportTag(b) ? 1 : 0
    if (recentA !== recentB) return recentB - recentA
    const countA = a[tagCountKey.value] || 0
    const countB = b[tagCountKey.value] || 0
    if (countA !== countB) return countB - countA
    return String(a?.name || '').localeCompare(String(b?.name || ''), 'zh-CN')
  })
})

const filteredSortedTags = computed(() => {
  const keyword = String(tagSearch.value || '').trim().toLowerCase()
  if (!keyword) return sortedTags.value
  return sortedTags.value.filter((tag) => {
    const name = String(tag?.name || '').toLowerCase()
    const id = String(tag?.id || '').toLowerCase()
    return name.includes(keyword) || id.includes(keyword)
  })
})

const filteredAuthors = computed(() => {
  const keyword = authorSearch.value.trim().toLowerCase()
  if (!keyword) return props.authors
  return props.authors.filter((author) => String(author).toLowerCase().includes(keyword))
})

const filteredMakers = computed(() => {
  const keyword = makerSearch.value.trim().toLowerCase()
  if (!keyword) return props.makers
  return props.makers.filter((maker) => String(maker).toLowerCase().includes(keyword))
})

function tagName(id) {
  return props.tags.find((tag) => tag.id === id)?.name || id
}

function listName(id) {
  return props.lists.find((list) => list.id === id)?.name || id
}

function badgeLabel(value) {
  return value === NO_BADGE ? '无标记' : value
}

const summaryChips = computed(() => {
  const chips = []
  currentReadingStatus.value.forEach((value) => {
    chips.push({ key: `rs-${value}`, group: '阅读：', label: READING_LABELS[value] || value, tone: 'danger', remove: () => toggleReadingStatus(value) })
  })
  if (props.enhanced) {
    currentBadges.value.forEach((value) => {
      chips.push({ key: `badge-${value}`, group: '版本：', label: badgeLabel(value), tone: 'info', remove: () => toggleBadge(value) })
    })
    if (props.unratedOnly) {
      chips.push({ key: 'unrated', group: '评分：', label: '未评分', tone: 'info', remove: () => commit({ unratedOnly: false }) })
    }
  }
  if (props.general) {
    MEDIA_FILTERS.forEach(({ key, label, options }) => {
      options.filter((option) => props.media[key].includes(option.value)).forEach((option) => {
        chips.push({ key: `${key}-${option.value}`, group: `${label}：`, label: option.label, tone: 'info', remove: () => toggleMedia(key, option.value) })
      })
    })
  }
  if (normalizedMinScore.value > 0) {
    chips.push({ key: 'min-score', group: '评分：', label: `≥ ${normalizedMinScore.value}`, tone: 'info', remove: () => commit({ minScore: 0 }) })
  }
  props.includeTags.forEach((id) => {
    chips.push({ key: `in-${id}`, group: '包含：', label: tagName(id), tone: 'success', remove: () => commit({ includeTags: props.includeTags.filter((item) => item !== id) }) })
  })
  props.excludeTags.forEach((id) => {
    chips.push({ key: `ex-${id}`, group: '排除：', label: tagName(id), tone: 'danger', remove: () => commit({ excludeTags: props.excludeTags.filter((item) => item !== id) }) })
  })
  props.selectedAuthors.forEach((name) => {
    chips.push({ key: `au-${name}`, group: `${authorLabel.value}：`, label: name, tone: 'primary', remove: () => toggleIn('selectedAuthors', name) })
  })
  if (props.isVideoMode) {
    props.selectedMakers.forEach((name) => {
      chips.push({ key: `mk-${name}`, group: '片商：', label: name, tone: 'primary', remove: () => toggleIn('selectedMakers', name) })
    })
  }
  if (props.enhanced) {
    props.selectedSeries.forEach((name) => {
      chips.push({ key: `se-${name}`, group: '系列：', label: name, tone: 'primary', remove: () => toggleIn('selectedSeries', name) })
    })
  }
  props.selectedListIds.forEach((id) => {
    chips.push({ key: `li-${id}`, group: '清单：', label: listName(id), tone: 'warning', remove: () => toggleIn('selectedListIds', id) })
  })
  return chips
})

function isIncludeTag(tagId) {
  return props.includeTags.includes(tagId)
}

function isExcludeTag(tagId) {
  return props.excludeTags.includes(tagId)
}

function getTagType(tagId) {
  if (isIncludeTag(tagId)) return 'success'
  if (isExcludeTag(tagId)) return 'danger'
  return ''
}

function snapshot() {
  return {
    includeTags: props.includeTags,
    excludeTags: props.excludeTags,
    selectedAuthors: props.selectedAuthors,
    selectedMakers: props.selectedMakers,
    selectedListIds: props.selectedListIds,
    selectedSeries: props.selectedSeries,
    minScore: normalizedMinScore.value,
    unreadOnly: props.unreadOnly,
    readingStatus: props.readingStatus,
    badges: props.badges,
    unratedOnly: props.unratedOnly
  }
}

// 统一出口：逐项发 update:xxx，再发一次带完整状态的 change
function commit(patch) {
  Object.entries(patch).forEach(([key, value]) => emit(`update:${key}`, value))
  const state = { ...snapshot(), ...patch }
  emit('change', {
    includeTags: state.includeTags,
    excludeTags: state.excludeTags,
    authors: state.selectedAuthors,
    makers: state.selectedMakers,
    listIds: state.selectedListIds,
    series: state.selectedSeries,
    minScore: normalizeMinScoreValue(state.minScore),
    unreadOnly: Boolean(state.unreadOnly),
    readingStatus: state.readingStatus,
    badges: state.badges,
    unratedOnly: Boolean(state.unratedOnly)
  })
}

function toggleIn(key, value) {
  const current = props[key] || []
  commit({ [key]: current.includes(value) ? current.filter((item) => item !== value) : [...current, value] })
}

function toggleTag(tagId) {
  let nextInclude = [...props.includeTags]
  let nextExclude = [...props.excludeTags]
  if (isIncludeTag(tagId)) {
    nextInclude = nextInclude.filter((id) => id !== tagId)
    nextExclude.push(tagId)
  } else if (isExcludeTag(tagId)) {
    nextExclude = nextExclude.filter((id) => id !== tagId)
  } else {
    nextInclude.push(tagId)
  }
  commit({ includeTags: nextInclude, excludeTags: nextExclude })
}

function toggleReadingStatus(value) {
  if (!props.enhanced) {
    commit({ unreadOnly: !props.unreadOnly })
    return
  }
  const current = props.readingStatus || []
  let next = current.includes(value) ? current.filter((item) => item !== value) : [...current, value]
  // 三种全选等于不筛
  if (next.length === readingOptions.value.length) next = []
  next = readingOptions.value.map((option) => option.value).filter((item) => next.includes(item))
  commit({ readingStatus: next, unreadOnly: false })
}

function toggleMedia(key, value) {
  const current = props.media[key]
  emit('update:media', {
    ...props.media,
    [key]: current.includes(value) ? current.filter((item) => item !== value) : [...current, value]
  })
}

function toggleBadge(value) {
  const current = currentBadges.value
  const next = current.includes(value) ? current.filter((item) => item !== value) : [...current, value]
  commit({ badges: badgeOptions.value.map((option) => option.value).filter((item) => next.includes(item)) })
}

function selectScoreOption(option) {
  if (option.key === 'any') {
    commit(props.enhanced ? { minScore: 0, unratedOnly: false } : { minScore: 0 })
  } else if (option.key === 'unrated') {
    commit({ minScore: 0, unratedOnly: !props.unratedOnly })
  } else {
    const next = normalizedMinScore.value === option.value ? 0 : option.value
    commit(props.enhanced ? { minScore: next, unratedOnly: false } : { minScore: next })
  }
}

function normalizeMinScoreValue(value) {
  const score = Number(value)
  if (!Number.isFinite(score) || score <= 0) return 0
  return Math.min(props.minScoreMax || 5, score)
}

function handleClear() {
  const patch = {
    includeTags: [],
    excludeTags: [],
    selectedAuthors: [],
    selectedMakers: [],
    selectedListIds: [],
    minScore: 0,
    unreadOnly: false
  }
  if (props.enhanced) {
    Object.assign(patch, { readingStatus: [], badges: [], unratedOnly: false, selectedSeries: [] })
  }
  if (props.general) emit('update:media', emptyMediaFilters())
  commit(patch)
}
</script>

<style scoped>
.advanced-filter {
  display: flex;
  flex-direction: column;
  gap: 14px;
  background: var(--surface-2);
  border-radius: var(--radius-md);
  padding: 16px;
  border: 1px solid var(--border-soft);
}

.af-header {
  display: flex;
  justify-content: space-between;
  align-items: center;
}

.af-header__title {
  display: flex;
  align-items: baseline;
  gap: 8px;
}

.filter-title {
  font-size: 16px;
  font-weight: 600;
  color: var(--text-strong);
}

.af-header__count {
  font-size: 12px;
  color: var(--brand-600);
  font-weight: 600;
}

.btn-clear {
  padding: 4px 12px;
  border: 1px solid var(--border-soft);
  border-radius: var(--radius-xs);
  background: var(--surface-3);
  color: var(--text-secondary);
  font-size: 13px;
  cursor: pointer;
}

.btn-clear:hover {
  background: var(--action-hover-bg);
  color: var(--text-primary);
}

.selected-items {
  display: flex;
  flex-wrap: wrap;
  gap: 6px;
  padding-bottom: 12px;
  border-bottom: 1px solid var(--border-soft);
}

.selected-badge {
  display: inline-flex;
  align-items: center;
  gap: 2px;
  padding: 3px 4px 3px 10px;
  border-radius: var(--radius-full);
  font-size: 12px;
  background: var(--surface-3);
  color: var(--text-primary);
}

.selected-badge__group {
  opacity: 0.7;
}

.selected-badge.success { background: rgb(var(--brand-rgb) / 0.16); color: var(--brand-600); }
.selected-badge.danger { background: rgba(222, 91, 109, 0.16); color: #e5484d; }
.selected-badge.primary { background: rgba(82, 196, 26, 0.16); color: #3f9b14; }
.selected-badge.warning { background: rgba(250, 173, 20, 0.18); color: #c98200; }
.selected-badge.info { background: rgba(114, 92, 255, 0.14); color: #6a55e6; }

.close-btn {
  width: 18px;
  height: 18px;
  padding: 0;
  border: 0;
  border-radius: 50%;
  background: transparent;
  color: inherit;
  font-size: 14px;
  line-height: 1;
  cursor: pointer;
}

.close-btn:hover {
  background: rgba(0, 0, 0, 0.08);
}

.af-quick {
  display: flex;
  flex-direction: column;
  gap: 10px;
  padding-bottom: 14px;
  border-bottom: 1px solid var(--border-soft);
}

.af-row {
  display: flex;
  align-items: flex-start;
  gap: 12px;
}

.af-row__label {
  flex: 0 0 64px;
  padding-top: 5px;
  font-size: 13px;
  font-weight: 600;
  color: var(--text-secondary);
  cursor: help;
}

.af-row__chips {
  display: flex;
  flex-wrap: wrap;
  gap: 6px;
  min-width: 0;
}

.af-chip {
  display: inline-flex;
  align-items: center;
  gap: 4px;
  padding: 5px 12px;
  border: 1px solid var(--border-soft);
  border-radius: var(--radius-full);
  background: var(--surface-3);
  color: var(--text-primary);
  font-size: 13px;
  cursor: pointer;
  transition: background-color 0.15s, border-color 0.15s, color 0.15s;
}

.af-chip:hover {
  background: var(--action-hover-bg);
}

.af-chip.active {
  border-color: var(--brand-500);
  background: var(--brand-500);
  color: #fff;
}

.af-chip.active .count {
  color: rgba(255, 255, 255, 0.82);
}

.filter-tabs {
  display: flex;
  flex-wrap: wrap;
  gap: 8px;
}

.tab-btn {
  display: inline-flex;
  align-items: center;
  gap: 6px;
  padding: 6px 16px;
  border: 1px solid var(--border-soft);
  border-radius: var(--radius-xl);
  background: var(--surface-3);
  color: var(--text-secondary);
  font-size: 14px;
  cursor: pointer;
}

.tab-btn:hover {
  background: var(--action-hover-bg);
}

.tab-btn.active {
  border-color: var(--brand-500);
  background: var(--brand-500);
  color: #fff;
}

.tab-btn__badge {
  min-width: 18px;
  height: 18px;
  padding: 0 5px;
  border-radius: var(--radius-full);
  background: rgba(255, 255, 255, 0.9);
  color: var(--brand-600);
  font-size: 11px;
  font-weight: 700;
  line-height: 18px;
  text-align: center;
}

.tab-btn:not(.active) .tab-btn__badge {
  background: var(--brand-500);
  color: #fff;
}

.filter-content {
  min-height: 180px;
}

.tab-panel {
  display: flex;
  flex-direction: column;
  gap: 10px;
}

.chips-grid {
  display: flex;
  flex-wrap: wrap;
  gap: 8px;
  max-height: 300px;
  overflow-y: auto;
}

.tag-item,
.author-item,
.list-item {
  display: inline-flex;
  align-items: center;
  gap: 4px;
  padding: 6px 14px;
  border-radius: var(--radius-lg);
  font-size: 13px;
  cursor: pointer;
  background: var(--surface-3);
  color: var(--text-primary);
  transition: background-color 0.15s;
}

.tag-item:hover,
.author-item:hover,
.list-item:hover {
  background: var(--action-hover-bg);
}

.tag-item.success {
  background: rgb(var(--brand-rgb) / 0.18);
  color: var(--brand-600);
}

.tag-item.danger {
  background: rgba(222, 91, 109, 0.18);
  color: #e5484d;
  text-decoration: line-through;
}

.tag-mark {
  font-weight: 800;
}

.author-item.selected,
.list-item.selected {
  background: var(--brand-500);
  color: #fff;
}

.author-item.selected .count,
.list-item.selected .count {
  color: rgba(255, 255, 255, 0.82);
}

.count {
  font-size: 11px;
  color: var(--text-tertiary);
  font-variant-numeric: tabular-nums;
}

.search-input {
  width: 100%;
  padding: 8px 12px;
  border: 1px solid var(--border-soft);
  background: var(--surface-3);
  color: var(--text-primary);
  border-radius: var(--radius-sm);
  font-size: 14px;
  outline: none;
}

.search-input:focus {
  border-color: var(--brand-500);
  box-shadow: 0 0 0 2px rgb(var(--brand-rgb) / 0.2);
}

.empty-hint,
.hint-text {
  font-size: 12px;
  color: var(--text-tertiary);
}

.chips-grid::-webkit-scrollbar {
  width: 4px;
}

.chips-grid::-webkit-scrollbar-thumb {
  background: rgba(122, 148, 205, 0.4);
  border-radius: 2px;
}

@media (max-width: 768px) {
  .advanced-filter {
    padding: 12px;
  }

  .af-row {
    flex-direction: column;
    gap: 6px;
  }

  .af-row__label {
    flex-basis: auto;
    padding-top: 0;
  }
}
</style>
