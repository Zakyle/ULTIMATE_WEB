/** 「导入」页的分栏：日常用文件夹同步，一次性导入放最后 */
export const IMPORT_TAB_LABELS = { sync: '文件夹同步', id: 'ID 导入', local: '一次性导入' }

/** 网址里指定了分栏就用它；带着要导入的路径进来时打开一次性导入；其余默认文件夹同步 */
export function importTabFromQuery(query = {}) {
  const tab = String(query.tab || '')
  if (Object.hasOwn(IMPORT_TAB_LABELS, tab)) return tab
  return query.source_path ? 'local' : 'sync'
}
