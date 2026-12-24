import DefaultTheme from 'vitepress/theme-without-fonts'
import { defineAsyncComponent } from 'vue'
import BoardJson from './components/BoardJson.vue'
import BoardList from './components/BoardList.vue'
import DeviceScreen from './components/DeviceScreen.vue'
import HomePage from './components/HomePage.vue'
import Screenshot from './components/Screenshot.vue'
import Source from './components/Source.vue'
import WiringDrawing from './components/WiringDrawing.vue'
import './style.css'

export default {
  extends: DefaultTheme,
  enhanceApp({ app }) {
    app.component('BoardJson', BoardJson)
    app.component('BoardList', BoardList)
    app.component('DeviceScreen', DeviceScreen)
    app.component('HomePage', HomePage)
    app.component('Screenshot', Screenshot)
    app.component('Source', Source)
    app.component('WiringDrawing', WiringDrawing)
    // Only loaded in the browser: Web Serial and esptool-js do not exist while the site is built.
    app.component('FlashTool', defineAsyncComponent(() => import('./components/FlashTool.vue')))
  },
}
