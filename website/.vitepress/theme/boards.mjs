const files = import.meta.glob('../../../firmware/boards/*.json', { eager: true, import: 'default' })

export const presets = Object.entries(files)
  .map(([path, entry]) => ({ id: path.split('/').pop().replace('.json', ''), ...entry }))
  .sort((a, b) => a.order - b.order)

export const boards = presets.filter((entry) => !entry.example)

export const TESTED = 'Tested by us'
export const UNTESTED = "From the manufacturer's documentation, not tested by us"
