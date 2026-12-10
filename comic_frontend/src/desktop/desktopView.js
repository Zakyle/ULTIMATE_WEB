// 路由按界面选页面：桌面版界面用 desktop/pages 下的桌面页，其余（手机、平板、App）用原来的页面。
// 包一层同名组件：keep-alive 按组件名缓存。
// 路由加载时先把当前界面要用的页面加载好，包装组件渲染时它已经是同步组件——
// 这样页面里的 onActivated 在第一次进入时也会触发（异步子组件挂载得晚，会错过）。
// 窗口宽度变化切换界面时，再按需加载另一边。
import { defineComponent, h, shallowRef, watch } from 'vue'
import { desktopUi } from './desktopUi'

export function desktopView(name, mobileLoader, desktopLoader) {
  const cache = new Map()
  const load = async (desktop) => {
    if (!cache.has(desktop)) {
      const module = await (desktop ? desktopLoader() : mobileLoader())
      cache.set(desktop, module.default || module)
    }
    return cache.get(desktop)
  }

  return async () => {
    await load(desktopUi.value)
    return defineComponent({
      name,
      inheritAttrs: false,
      setup(_, { attrs }) {
        const current = shallowRef(cache.get(desktopUi.value))
        if (!current.value) load(desktopUi.value).then((component) => { current.value = component })
        watch(desktopUi, async (desktop) => {
          current.value = await load(desktop)
        })
        return () => (current.value ? h(current.value, attrs) : null)
      }
    })
  }
}
