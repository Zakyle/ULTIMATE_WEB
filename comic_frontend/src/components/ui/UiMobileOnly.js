// 只在手机版出现的 Vant 组件（顶部导航栏等）：桌面版直接不渲染。
// 桌面版有自己的入口（标题栏的返回、页面标题、操作栏），这些组件留在模板里只给手机版用。
// 所有属性、事件、插槽原样交给对应的 Vant 组件。
import { defineComponent, h } from 'vue'
import { NavBar } from 'vant'
import { desktopUi } from '@/desktop/desktopUi'

function mobileOnly(name, VantComponent) {
  return defineComponent({
    name,
    inheritAttrs: false,
    setup(_, { attrs, slots }) {
      return () => (desktopUi.value ? null : h(VantComponent, attrs, slots))
    }
  })
}

export const UiNavBar = mobileOnly('UiNavBar', NavBar)
