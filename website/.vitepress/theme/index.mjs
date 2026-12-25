import DefaultTheme from 'vitepress/theme-without-fonts'
import { defineAsyncComponent } from 'vue'
import BoardJson from './components/BoardJson.vue'
import BoardList from './components/BoardList.vue'
import DesktopList from './components/DesktopList.vue'
import DeviceScreen from './components/DeviceScreen.vue'
import HomePage from './components/HomePage.vue'
import Releases from './components/Releases.vue'
import Screenshot from './components/Screenshot.vue'
import Source from './components/Source.vue'
import SystemList from './components/SystemList.vue'
import WiringDrawing from './components/WiringDrawing.vue'
import './style.css'

export default {
  extends: DefaultTheme,
  enhanceApp({ app }) {
    app.component('BoardJson', BoardJson)
    app.component('BoardList', BoardList)
    app.component('DesktopList', DesktopList)
    app.component('DeviceScreen', DeviceScreen)
    app.component('HomePage', HomePage)
    app.component('Releases', Releases)
    app.component('Screenshot', Screenshot)
    app.component('Source', Source)
    app.component('SystemList', SystemList)
    app.component('WiringDrawing', WiringDrawing)
    app.component('FlashTool', defineAsyncComponent(() => import('./components/FlashTool.vue')))
  },
}
