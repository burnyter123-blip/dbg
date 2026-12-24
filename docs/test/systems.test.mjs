import assert from 'node:assert/strict'
import { readFile } from 'node:fs/promises'
import { test } from 'node:test'
import { describeCatalog, matches } from '../.vitepress/theme/systems.mjs'

const catalog = JSON.parse(await readFile(new URL('../../rdbg/crates/rdbg-app-core/catalog.json', import.meta.url)))

test('shows every system and desktop of the catalog', () => {
  const { families, desktops } = describeCatalog(catalog)
  const systems = families.flatMap((family) => family.systems)
  assert.deepEqual(systems.map(({ id }) => id).sort(), catalog.systems.map(({ id }) => id).sort())
  assert.equal(desktops.length, catalog.desktops.length)
  for (const { id, tested, read } of systems) assert.ok(tested.length || read.length, `${id} has neither a test nor a source`)
})

test('says what was tested, and only that', () => {
  const desktop = (id, command, keys) => ({ id, name: id.toUpperCase(), command, keys, read: ['https://example.org'] })
  const on = 'virtual machine, 2026-01-02'
  const { families, desktops } = describeCatalog({
    families: [{ id: 'f', name: 'Family' }, { id: 'empty', name: 'Empty' }],
    desktops: [desktop('kde', 'run', ['alt', 'f2']), desktop('i3', 'terminal', ['super', 'enter']), desktop('console', 'console', null)],
    systems: [
      { id: 'a', name: 'A', family: 'f', desktops: ['kde', 'i3'], search: ['alpha'], read: [], tested: [{ desktop: 'kde', version: 'A 1', on }, { desktop: 'i3', version: 'A 1', on }] },
      { id: 'b', name: 'B', family: 'f', desktops: ['console'], read: [], tested: [{ desktop: 'console', version: 'B 2', on }] },
      { id: 'c', name: 'C', family: 'f', desktops: ['kde'], read: [], tested: [] },
    ],
  })
  assert.equal(families.length, 1)
  const [a, b, c] = families[0].systems
  assert.deepEqual(a.tested, [`A 1 with KDE and I3 (${on})`])
  assert.deepEqual(b.tested, [`B 2 (${on})`])
  assert.deepEqual(c.tested, [])
  assert.deepEqual(desktops.map(({ keys, tested }) => [keys, tested]), [['Alt+F2', ['A 1']], ['Super+Enter', ['A 1']], [null, ['B 2']]])
  assert.ok(matches(a, 'ALPHA kde') && matches(a, '') && !matches(a, 'alpha gnome'))
})
