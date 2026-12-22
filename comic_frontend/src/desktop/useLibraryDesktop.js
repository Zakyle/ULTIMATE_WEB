// 本地库 / 预览库在桌面版上的鼠标键盘操作：右键菜单、框选、快捷键。
// 移动版上全部不生效（右键 / 长按交给系统，键盘不监听）。
import { showToast } from '@/composables/vantFeedback'
import { desktopUi } from './desktopUi'
import { useMarqueeSelect } from './useMarqueeSelect'
import { dialogState, menuState, showMenu } from './ui/overlays'
import { desktopReady, openLocalItem } from '@/runtime/desktopShell'
import { isTypingTarget } from '@/composables/useAppNav'
import { applyReadingState, comicReadingStatus, READING_ACTION_LABELS, READING_STATUS_LABELS, readingAction } from '@/utils'
import { useComicStore, useRecommendationStore } from '@/stores'

const G = {
  open: '',
  play: '',
  read: '',
  heart: '',
  heartOff: '',
  select: '',
  list: '',
  folder: '',
  external: '',
  copy: '',
  status: '\uE73E',
  trash: ''
}

async function copyText(text) {
  try {
    await navigator.clipboard.writeText(text)
    showToast('已复制')
  } catch (_) {
    showToast('复制失败')
  }
}

export function useLibraryDesktop({ browse, rootEl, isLocal, emit }) {
  const {
    isManageMode,
    selectedIds,
    pagedItems,
    isVideoMode,
    isFavorited,
    isAllItemsSelected,
    onItemClick,
    toggleSelection,
    toggleSelectAllItems,
    exitManageMode,
    openBatchListPopup,
    toggleFavorite,
    batchMoveToTrash
  } = browse

  const isSelected = (item) => selectedIds.value.includes(item.id)

  function ensureManage() {
    if (!isManageMode.value) isManageMode.value = true
  }

  /** 右键的这一项不在已选里时，只选它（和资源管理器一样） */
  function selectOnly(item) {
    ensureManage()
    pagedItems.value.forEach((other) => {
      if (other.id !== item.id && isSelected(other)) toggleSelection(other)
    })
    if (!isSelected(item)) toggleSelection(item)
  }

  async function reveal(item, action) {
    const result = await openLocalItem(isVideoMode.value ? 'video' : 'comic', item.id, { action })
    if (!result?.ok) showToast(result?.message || '打开失败')
  }

  /** 漫画：改一本或几本的阅读状态 */
  async function setReadingStatus(items, status) {
    const store = isLocal ? useComicStore() : useRecommendationStore()
    let failed = 0
    for (const item of items) {
      const data = await store.setReadingStatus(item.id, status)
      if (data) applyReadingState(item, data)
      else failed += 1
    }
    const label = READING_STATUS_LABELS[status]
    showToast(failed ? `${failed} 本没有保存成功` : items.length > 1 ? `${items.length} 本已改为${label}` : `已改为${label}`)
  }

  function readingStatusItem(items) {
    const current = items.length === 1 ? comicReadingStatus(items[0]) : ''
    return {
      label: '阅读状态',
      glyph: G.status,
      children: Object.entries(READING_STATUS_LABELS).map(([value, label]) => ({
        label,
        checked: value === current,
        onClick: () => value !== current && setReadingStatus(items, value)
      }))
    }
  }

  function onCardContextMenu(event, item) {
    if (!desktopUi.value) return
    const video = isVideoMode.value
    const favorited = Boolean(isFavorited?.(item))
    // 多选状态下右键已选中的项：菜单针对整批
    if (isManageMode.value && isSelected(item) && selectedIds.value.length > 1) {
      const count = selectedIds.value.length
      showMenu(event, [
        { label: `已选 ${count} 项`, disabled: true },
        { divider: true },
        { label: '加入清单…', glyph: G.list, onClick: openBatchListPopup },
        // 选中的可能不在这一页上，只有都在时才能一起改
        video || pagedItems.value.filter(isSelected).length !== count ? null : readingStatusItem(pagedItems.value.filter(isSelected)),
        { label: '取消选择', glyph: G.select, shortcut: 'Esc', onClick: exitManageMode },
        { divider: true },
        { label: `将 ${count} 项移入回收站`, glyph: G.trash, danger: true, shortcut: 'Delete', onClick: batchMoveToTrash }
      ])
      return
    }
    const title = String(item.title || item.name || '').trim()
    const code = String(item.code || '').trim()
    const localDesktop = isLocal && desktopReady.value
    showMenu(event, [
      { label: '打开详情', glyph: G.open, onClick: () => (isManageMode.value ? exitAndOpen(item) : onItemClick(item)) },
      video
        ? { label: '播放', glyph: G.play, onClick: () => emit('play', item) }
        : { label: READING_ACTION_LABELS[readingAction(item)], glyph: G.read, onClick: () => emit('direct-read', item) },
      localDesktop && video ? { label: '用外部播放器播放', glyph: G.external, onClick: () => reveal(item, 'play') } : null,
      { divider: true },
      { label: favorited ? '取消收藏' : '收藏', glyph: favorited ? G.heartOff : G.heart, onClick: () => toggleFavorite(item) },
      {
        label: '加入清单…',
        glyph: G.list,
        onClick: () => {
          selectOnly(item)
          openBatchListPopup()
        }
      },
      video ? null : readingStatusItem([item]),
      { label: isSelected(item) ? '取消选择' : '选择', glyph: G.select, onClick: () => { ensureManage(); toggleSelection(item) } },
      { divider: true },
      localDesktop ? { label: '在资源管理器中显示', glyph: G.folder, onClick: () => reveal(item, 'reveal') } : null,
      {
        label: '复制',
        glyph: G.copy,
        children: [
          title ? { label: '标题', onClick: () => copyText(title) } : null,
          code ? { label: `番号 ${code}`, onClick: () => copyText(code) } : null,
          { label: 'ID', onClick: () => copyText(String(item.id)) }
        ].filter(Boolean)
      },
      { divider: true },
      {
        label: '移入回收站',
        glyph: G.trash,
        danger: true,
        shortcut: 'Delete',
        onClick: () => {
          selectOnly(item)
          batchMoveToTrash()
        }
      }
    ].filter(Boolean))
  }

  function exitAndOpen(item) {
    exitManageMode()
    onItemClick(item)
  }

  // ---------- 框选
  let marqueeBase = null

  function onMarqueeSelect(ids, { additive, final }) {
    if (marqueeBase === null) {
      marqueeBase = additive && isManageMode.value ? new Set(selectedIds.value.map(String)) : new Set()
    }
    const wanted = new Set([...marqueeBase, ...ids])
    if (wanted.size) ensureManage()
    pagedItems.value.forEach((item) => {
      const want = wanted.has(String(item.id))
      if (want !== isSelected(item)) toggleSelection(item)
    })
    if (final) {
      marqueeBase = null
      if (!selectedIds.value.length) exitManageMode()
    }
  }

  const marquee = useMarqueeSelect({
    container: rootEl,
    enabled: () => desktopUi.value,
    onSelect: onMarqueeSelect
  })

  // ---------- 快捷键：Ctrl+A 全选，Esc 退出多选，Delete 移入回收站
  async function onKeydown(event) {
    if (!desktopUi.value || menuState.open || dialogState.open || isTypingTarget(event.target)) return
    // 还有 Vant 弹层开着（筛选、加入清单等）时不抢键盘
    if ([...document.querySelectorAll('.van-overlay, .van-popup')].some((el) => el.offsetParent !== null || getComputedStyle(el).position === 'fixed' && el.getClientRects().length)) return
    if ((event.ctrlKey || event.metaKey) && event.key.toLowerCase() === 'a') {
      event.preventDefault()
      ensureManage()
      if (!isAllItemsSelected.value) await toggleSelectAllItems()
    } else if (event.key === 'Escape' && isManageMode.value) {
      event.preventDefault()
      exitManageMode()
    } else if (event.key === 'Delete' && isManageMode.value && selectedIds.value.length) {
      event.preventDefault()
      batchMoveToTrash()
    }
  }

  let bound = false
  function bindKeys() {
    if (bound) return
    bound = true
    window.addEventListener('keydown', onKeydown)
  }
  function unbindKeys() {
    bound = false
    window.removeEventListener('keydown', onKeydown)
  }

  return { marquee, onCardContextMenu, bindKeys, unbindKeys }
}
