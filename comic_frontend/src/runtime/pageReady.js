// 同一页里换内容（进出文件夹）要等数据：滚动、切页动画都等内容换好了再动。
let pending = null

/** 内容换好时 promise 完成。 */
export function holdPage(promise) {
  const mine = Promise.resolve(promise).catch(() => {}).then(() => {
    if (pending === mine) pending = null
  })
  pending = mine
}

/** 等内容换好，最多等 timeout 毫秒。 */
export function pageReady(timeout = 1000) {
  return Promise.race([pending, new Promise((resolve) => setTimeout(resolve, pending ? timeout : 0))])
}

/** 只是在同一个列表里进出文件夹 */
export function isFolderMove(to, from) {
  return to.path === from.path && String(to.query.folder || '') !== String(from.query.folder || '')
}
