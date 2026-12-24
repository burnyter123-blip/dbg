const files = import.meta.glob('../../boards/*.json', { eager: true, import: 'default' })

const entries = Object.entries(files)
  .map(([path, entry]) => ({ id: path.split('/').pop().replace('.json', ''), ...entry }))
  .sort((a, b) => a.order - b.order)

/** Boards one can buy. */
export const boards = entries.filter((entry) => !entry.example)
/** Everything the custom form can start from. */
export const presets = entries

export const TESTED = 'Tested by us'
export const UNTESTED = "From the manufacturer's documentation, not tested by us"
