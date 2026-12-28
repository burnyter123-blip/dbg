import DefaultTheme from 'vitepress/theme-without-fonts'
import { defineAsyncComponent } from 'vue'
import BoardJson from './components/BoardJson.vue'
import BoardList from './components/BoardList.vue'
import DesktopList from './components/DesktopList.vue'
import DeviceScreen from './components/DeviceScreen.vue'
import HomePage from './components/HomePage.vue'
import Screenshot from './components/Screenshot.vue'
import Source from './components/Source.vue'
import SystemList from './components/SystemList.vue'
import WiringDrawing from './components/WiringDrawing.vue'
import './style.css'

const components = { BoardJson, BoardList, DesktopList, DeviceScreen, HomePage, Screenshot, Source, SystemList, WiringDrawing }

export default {
  extends: DefaultTheme,
  enhanceApp({ app }) {
    for (const [name, component] of Object.entries(components)) app.component(name, component)
    app.component('FlashTool', defineAsyncComponent(() => import('./components/FlashTool.vue')))
  },
}
