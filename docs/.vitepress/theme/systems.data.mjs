import { readFileSync } from 'node:fs'
import { describeCatalog } from './systems.mjs'

/** The app, Claude's tools and this website share the file. */
export default {
  watch: ['../../../rdbg/crates/rdbg-app-core/catalog.json'],
  load: ([path]) => describeCatalog(JSON.parse(readFileSync(path, 'utf8'))),
}
