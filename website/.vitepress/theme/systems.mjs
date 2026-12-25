/** Turns the catalog of the app into what the page about systems shows. */

const KEYS = { alt: 'Alt', ctrl: 'Ctrl', super: 'Super', win: 'Windows', enter: 'Enter' }
const STARTS = {
  windows: 'opens the Run window',
  run: 'opens the run dialog',
  terminal: 'opens a terminal',
  console: 'You sign in on a text console',
}

const keyName = (key) => KEYS[key] ?? key.toUpperCase()

/** "Debian 13 with KDE Plasma and Xfce (virtual machine, 2026-12-24)", one line for each version. */
function describeTests(tests, nameOf) {
  const groups = new Map()
  for (const { desktop, version, on } of tests) {
    const key = `${version}\n${on}`
    if (!groups.has(key)) groups.set(key, { version, on, desktops: [] })
    if (desktop !== 'console') groups.get(key).desktops.push(nameOf(desktop))
  }
  const list = new Intl.ListFormat('en')
  return [...groups.values()].map(({ version, on, desktops }) => `${version}${desktops.length ? ` with ${list.format(desktops)}` : ''} (${on})`)
}

export function describeCatalog({ families, desktops, systems }) {
  const byId = new Map(desktops.map((desktop) => [desktop.id, desktop]))
  const find = (id) => {
    if (!byId.has(id)) throw new Error(`the catalog has no desktop ${id}`)
    return byId.get(id)
  }
  const nameOf = (id) => find(id).name
  const allTests = systems.flatMap((system) => system.tested)

  return {
    desktops: desktops.map(({ id, name, keys, command, note, read = [] }) => {
      if (!STARTS[command]) throw new Error(`the start ${command} of ${id} has no description`)
      return {
        id,
        name,
        keys: keys?.map(keyName).join('+') ?? null,
        start: STARTS[command],
        note: note ?? null,
        // Which system it was tried on does not matter for the keys and the command.
        tested: [...new Set(allTests.filter((test) => test.desktop === id).map(({ version }) => version))],
        read,
      }
    }),
    families: families
      .map((family) => ({
        ...family,
        systems: systems
          .filter((system) => system.family === family.id)
          .map(({ id, name, desktops: ids, note, search = [], tested, read = [] }) => ({
            id,
            name,
            desktops: ids.map(nameOf).filter((desktop) => desktop !== name),
            note: note ?? null,
            tested: describeTests(tested, nameOf),
            read,
            words: [id, name, family.name, ...search, ...ids, ...ids.map(nameOf)].join(' ').toLowerCase(),
          })),
      }))
      .filter((family) => family.systems.length),
  }
}

/** As in the app: every word has to be somewhere. */
export function matches(system, search) {
  return search
    .toLowerCase()
    .split(/\s+/)
    .every((word) => system.words.includes(word))
}
