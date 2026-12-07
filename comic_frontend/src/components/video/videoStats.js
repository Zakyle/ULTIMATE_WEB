export function formatWatchDuration(seconds) {
  const total = Math.max(0, Math.floor(Number(seconds) || 0))
  if (total < 60) return `${total} 秒`
  const minutes = Math.floor(total / 60)
  if (minutes < 60) return `${minutes} 分钟`
  return `${(minutes / 60).toFixed(minutes < 600 ? 1 : 0).replace(/\.0$/, '')} 小时`
}

export function getCompositeScore(video) {
  const composite = video?.composite_score
  return composite && Number.isFinite(Number(composite.score)) ? composite : null
}

/** 「综合评分」一行后面的说明：来源评分 · 点开次数 · 观看时长 */
export function compositeScoreHint(video) {
  const composite = getCompositeScore(video)
  if (!composite) return ''
  const label = video.source_page?.label || 'JavDB'
  const rating = Number(composite.source_rating || 0)
  const people = Number(composite.source_rating_count || 0)
  return [
    rating > 0 ? `${label} ${rating.toFixed(2)}${people > 0 ? `（${people} 人）` : ''}` : `暂无 ${label} 评分`,
    `点开 ${composite.view_count || 0} 次`,
    `观看 ${formatWatchDuration(composite.watch_seconds)}`
  ].join(' · ')
}

/** 上报点开 / 观看时长后，用接口返回的最新数据刷新详情页上的评分 */
export function mergeActivityScore(video, response) {
  const data = response?.data
  if (!video || !data?.composite_score) return
  video.composite_score = data.composite_score
}
