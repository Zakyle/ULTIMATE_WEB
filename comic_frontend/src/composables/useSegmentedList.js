import { computed, ref, unref, watch } from 'vue'

/**
 * 章节 / 分P 太多时按区间分段显示（1-20、21-40 …）。
 *
 * - pageSize：一段几个，可以是 ref。
 * - 不超过一段时不分段，segments 为空，pagedItems 就是全部。
 * - activeIndex 返回当前章节 / 正在播放那一集在列表里的下标（找不到返回 -1），
 *   它变化时自动切到包含它的那一段；用户手动切段后，在下一次 activeIndex 变化前保持用户的选择。
 */
export function useSegmentedList(itemsRef, options = {}) {
  const pageSize = computed(() => Math.max(1, Number(unref(options.pageSize)) || 20))
  const activeIndexSource = typeof options.activeIndex === 'function' ? options.activeIndex : () => -1
  const labelFor = typeof options.label === 'function'
    ? options.label
    : (start, end) => (start === end ? `${start}` : `${start}-${end}`)

  const items = computed(() => {
    const raw = unref(itemsRef)
    return Array.isArray(raw) ? raw : []
  })

  const segmentCount = computed(() => Math.ceil(items.value.length / pageSize.value))

  const segments = computed(() => {
    if (segmentCount.value <= 1) return []
    return Array.from({ length: segmentCount.value }, (_, index) => {
      const start = index * pageSize.value + 1
      const end = Math.min(items.value.length, start + pageSize.value - 1)
      return { index, start, end, label: labelFor(start, end, items.value.slice(start - 1, end)) }
    })
  })

  const activeSegment = ref(0)

  function segmentOf(itemIndex) {
    const index = Number(itemIndex)
    if (!Number.isInteger(index) || index < 0) return -1
    return Math.floor(index / pageSize.value)
  }

  watch(
    [activeIndexSource, pageSize],
    ([itemIndex]) => {
      const target = segmentOf(itemIndex)
      if (target >= 0) activeSegment.value = target
    },
    { immediate: true }
  )

  watch(segmentCount, (count) => {
    if (activeSegment.value > Math.max(0, count - 1)) {
      activeSegment.value = Math.max(0, count - 1)
    }
  })

  const pagedItems = computed(() => {
    if (segmentCount.value <= 1) return items.value
    const start = activeSegment.value * pageSize.value
    return items.value.slice(start, start + pageSize.value)
  })

  function setSegment(index) {
    const target = Number(index)
    if (Number.isInteger(target) && target >= 0 && target < segmentCount.value) {
      activeSegment.value = target
    }
  }

  return {
    segments,
    activeSegment,
    pagedItems,
    setSegment
  }
}
