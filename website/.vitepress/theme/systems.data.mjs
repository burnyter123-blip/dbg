import { readFileSync } from 'node:fs'
import { describeCatalog } from './systems.mjs'

export default {
  watch: ['../../../crates/app-core/catalog.json'],
  load: ([path]) => describeCatalog(JSON.parse(readFileSync(path, 'utf8'))),
}
