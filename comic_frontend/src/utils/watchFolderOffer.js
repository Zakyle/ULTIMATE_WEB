import { showConfirmDialog, showFailToast, showSuccessToast } from '@/composables/vantFeedback'
import { localLibraryApi } from '@/api/localLibrary'

function normalizePath(value) {
  return String(value || '').trim().replace(/[\\/]+$/, '').replace(/\\/g, '/').toLowerCase()
}

/**
 * 手动「本地导入」成功后，询问是否把同一目录登记为同步文件夹。
 * 只在引用导入时调用（同步文件夹只支持引用导入）；目录已在同步列表里则不打扰。
 * 返回 true 表示已登记。
 */
export async function offerWatchFolder({ contentType, path, groupingMode, videoKind }) {
  const sourcePath = String(path || '').trim()
  if (!sourcePath) return false

  try {
    const overview = (await localLibraryApi.getWatchOverview())?.data || {}
    const target = normalizePath(sourcePath)
    const exists = (overview.folders || []).some(
      folder => folder.content_type === contentType && normalizePath(folder.path) === target
    )
    if (exists) return false
  } catch {
    return false
  }

  const label = contentType === 'video' ? '视频' : '漫画'
  try {
    await showConfirmDialog({
      title: '设为同步文件夹？',
      message: `以后放进「${sourcePath}」的新${label}会自动以引用方式导入本地库（文件保留在原位置），文件被删除时也会提醒你清理。`,
      confirmButtonText: '设为同步',
      cancelButtonText: '不用了'
    })
  } catch {
    return false
  }

  try {
    const payload = { contentType, path: sourcePath }
    if (groupingMode) payload.groupingMode = groupingMode
    if (videoKind) payload.videoKind = videoKind
    const folder = (await localLibraryApi.addWatchFolder(payload))?.data
    // 刚导入过，首次同步基本都会跳过；跑一次只是为了让列表显示「已同步」
    if (folder?.id) void localLibraryApi.syncWatchFolder(folder.id).catch(() => {})
    showSuccessToast('已设为同步文件夹')
    return true
  } catch (error) {
    showFailToast(error?.message || '设置失败')
    return false
  }
}
