import { onActivated, reactive, watch } from 'vue'
import { useRoute } from 'vue-router'

/**
 * 被保留（keep-alive）的页面用它代替 useRoute：离开页面后地址变成别人的，
 * 这里仍停在自己最后一次的地址，后台不会拿别的页面的参数去加载。
 */
export function useOwnRoute() {
  const route = useRoute()
  const name = route.name
  const paramsKey = JSON.stringify(route.params)
  const snapshot = () => ({
    name: route.name,
    path: route.path,
    fullPath: route.fullPath,
    params: { ...route.params },
    query: { ...route.query }
  })
  const own = reactive(snapshot())
  watch(
    () => route.fullPath,
    () => {
      if (route.name === name && JSON.stringify(route.params) === paramsKey) Object.assign(own, snapshot())
    },
    { flush: 'sync' }
  )
  return own
}

/** 返回到被保留的页面时，在后台更新一次数据（首次进入由页面自己加载）。 */
export function onPageReturn(refresh) {
  let first = true
  onActivated(() => {
    if (first) {
      first = false
      return
    }
    refresh()
  })
}
