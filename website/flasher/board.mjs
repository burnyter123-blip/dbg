/**
 * The board settings: which pins and which display a board has. The firmware reads them from the
 * flash partition "board" and refuses the same things (firmware/components/core/board.c).
 */

export const PARTITION_SIZE = 4096
export const JSON_MAX = 2048
export const NAME_MAX = 40
export const NO_PIN = -1
/** Behind the settings. With it, the firmware starts once to fill the SD card, see card.mjs. */
const CARD_REQUEST = { offset: 3072, text: 'CARD' }

const ERASED = 0xff

const pin = (key, label) => ({ key, label, type: 'pin' })
const optionalPin = (key, label) => ({ ...pin(key, label), optional: true })
const number = (key, label, minimum, maximum, unit) => ({ key, label, type: 'number', minimum, maximum, unit })
const flag = (key, label, hint) => ({ key, label, type: 'flag', hint })
const choice = (key, label, options) => ({ key, label, type: 'choice', options })

const DISPLAY = [
  choice('driver', 'Controller', { st7735: 'ST7735', st7789: 'ST7789' }),
  number('width', 'Width', 160, 320, 'px'),
  number('height', 'Height', 80, 320, 'px'),
  number('clock_mhz', 'SPI clock', 1, 80, 'MHz'),
  number('offset_x', 'Offset X', 0, 320, 'px'),
  number('offset_y', 'Offset Y', 0, 320, 'px'),
  flag('swap_xy', 'Swap X and Y', 'Turns the picture by 90 degrees'),
  flag('mirror_x', 'Mirror X'),
  flag('mirror_y', 'Mirror Y'),
  flag('bgr', 'Blue and red swapped', 'BGR instead of RGB'),
  flag('invert', 'Colours inverted', 'Most IPS panels need this'),
  pin('mosi', 'Data (MOSI)'),
  pin('clk', 'Clock'),
  optionalPin('cs', 'Chip select'),
  pin('dc', 'Data/command'),
  optionalPin('reset', 'Reset'),
  optionalPin('backlight', 'Backlight'),
  choice('backlight_on', 'Backlight is on at', { 0: 'Low', 1: 'High' }),
]

/** The fields of each part, by its type. The form, the pin table and the checks all come from here. */
export const PARTS = {
  display: { label: 'Display', kinds: { '': DISPLAY } },
  led: {
    label: 'LED',
    kinds: {
      apa102: [pin('data', 'Data'), pin('clock', 'Clock')],
      ws2812: [pin('data', 'Data')],
    },
  },
  sd: {
    label: 'SD card',
    kinds: {
      sdmmc: [
        pin('clk', 'Clock'),
        pin('cmd', 'Command'),
        pin('d0', 'Data 0'),
        optionalPin('d1', 'Data 1'),
        optionalPin('d2', 'Data 2'),
        optionalPin('d3', 'Data 3'),
      ],
      spi: [pin('clk', 'Clock'), pin('mosi', 'Data to the card (MOSI)'), pin('miso', 'Data from the card (MISO)'), pin('cs', 'Chip select')],
    },
  },
}

export const KIND_LABELS = {
  apa102: 'APA102 (data and clock)',
  ws2812: 'WS2812 (data only)',
  sdmmc: 'SDMMC',
  spi: 'SPI',
}

/** The fields of a part as it is set now. Empty for a type that does not exist. */
export function fieldsOf(part, value) {
  const { kinds } = PARTS[part]
  return (kinds[''] ?? kinds[value?.type]) || []
}

/** Why nothing can be connected to this pin, or null. */
export function pinProblem(value) {
  if (!Number.isInteger(value) || value < 0 || value > 48) return 'Enter a GPIO from 0 to 48.'
  if (value === 19 || value === 20) return `GPIO ${value} belongs to USB.`
  if (value >= 22 && value <= 25) return `GPIO ${value} does not exist on the ESP32-S3.`
  if (value >= 26 && value <= 32) return `GPIO ${value} belongs to the flash memory.`
  return null
}

function pinWarning(value, path) {
  if (value === 0 && path !== 'button') return 'GPIO 0 decides at power-on whether the chip starts. It is usually the BOOT button.'
  if (value === 3 || value === 45 || value === 46)
    return `GPIO ${value} is read at power-on. What is connected must not pull it to the wrong level.`
  if (value >= 33 && value <= 37) return `GPIO ${value} is taken on boards with octal PSRAM, such as those with an ESP32-S3R8.`
  if (value === 43 || value === 44) return `GPIO ${value} carries the serial log.`
  return null
}

const isObject = (value) => typeof value === 'object' && value !== null && !Array.isArray(value)
const bytes = (text) => new TextEncoder().encode(text).length

/**
 * Checks everything at once.
 * @returns {{errors: {path: string, message: string}[], warnings: {path: string, message: string}[]}}
 */
export function checkBoard(board) {
  const errors = []
  const warnings = []
  const usedBy = new Map()
  const fail = (path, message) => errors.push({ path, message })

  if (!isObject(board)) {
    fail('', 'The settings must be a JSON object.')
    return { errors, warnings }
  }

  function checkPin(path, label, value, optional) {
    if (optional && value === NO_PIN) return
    const problem = pinProblem(value)
    if (problem) return fail(path, problem)
    if (usedBy.has(value)) return fail(path, `GPIO ${value} is already used by ${usedBy.get(value)}.`)
    usedBy.set(value, label)
    const warning = pinWarning(value, path)
    if (warning) warnings.push({ path, message: warning })
  }

  function checkKeys(prefix, value, known) {
    for (const key of Object.keys(value)) {
      if (!known.includes(key)) fail(prefix + key, `"${prefix + key}" is not a known setting.`)
    }
  }

  function checkField(prefix, partLabel, field, value) {
    const path = prefix + field.key
    if (value === undefined) return fail(path, `"${path}" is missing.`)
    switch (field.type) {
      case 'pin':
        return checkPin(path, `${partLabel}: ${field.label}`, value, field.optional)
      case 'number':
        if (!Number.isInteger(value) || value < field.minimum || value > field.maximum)
          fail(path, `Enter a whole number from ${field.minimum} to ${field.maximum}.`)
        return
      case 'flag':
        if (typeof value !== 'boolean') fail(path, `"${path}" must be true or false.`)
        return
      case 'choice': {
        const isNumeric = field.key === 'backlight_on'
        if (typeof value !== (isNumeric ? 'number' : 'string') || !Object.hasOwn(field.options, value))
          fail(path, `"${path}" must be ${Object.keys(field.options).join(' or ')}.`)
      }
    }
  }

  checkKeys('', board, ['name', 'button', ...Object.keys(PARTS)])

  if (typeof board.name !== 'string') fail('name', '"name" must be text.')
  else if (bytes(board.name) > NAME_MAX) fail('name', `The name may have at most ${NAME_MAX} bytes.`)
  else if (!board.name.trim()) warnings.push({ path: 'name', message: 'Without a name the boards are hard to tell apart.' })

  if (board.button === undefined) fail('button', '"button" is missing.')
  else checkPin('button', 'Button', board.button, false)

  for (const [part, { label, kinds }] of Object.entries(PARTS)) {
    const value = board[part]
    if (value === null) continue
    if (value === undefined) {
      fail(part, `"${part}" is missing. Use null if the board has none.`)
      continue
    }
    if (!isObject(value)) {
      fail(part, `"${part}" must be an object or null.`)
      continue
    }
    const hasType = !kinds['']
    const fields = fieldsOf(part, value)
    if (hasType && !Object.hasOwn(kinds, value.type)) {
      fail(`${part}.type`, `"${part}.type" must be ${Object.keys(kinds).join(' or ')}.`)
      continue
    }
    checkKeys(`${part}.`, value, [...(hasType ? ['type'] : []), ...fields.map((field) => field.key)])
    for (const field of fields) checkField(`${part}.`, label, field, value[field.key])
  }

  if (isObject(board.sd) && board.sd.type === 'sdmmc') {
    const lines = [board.sd.d1, board.sd.d2, board.sd.d3]
    const missing = lines.filter((line) => line === NO_PIN).length
    if (missing !== 0 && missing !== 3) fail('sd.d1', 'Set data 1 to 3 all, or none of them for one data line.')
  }
  if (board.sd === null)
    warnings.push({ path: 'sd', message: 'Without an SD card the dongle cannot carry the agent or the rescue system. Only keyboard and mouse work.' })
  if (isObject(board.display) && board.display.backlight === NO_PIN)
    warnings.push({ path: 'display.backlight', message: 'The backlight must then always have power.' })

  if (!errors.length && bytes(JSON.stringify(board)) > JSON_MAX) fail('', `The settings may have at most ${JSON_MAX} bytes.`)
  return { errors, warnings }
}

/** Reads settings that somebody has pasted or chosen as a file. A file from website/boards works too. */
export function parseBoard(text) {
  let value
  try {
    value = JSON.parse(text)
  } catch {
    throw new Error('This is not valid JSON.')
  }
  if (isObject(value) && isObject(value.board)) value = value.board
  if (!isObject(value) || !('button' in value)) throw new Error('This JSON does not contain board settings.')
  return value
}

/** The content of the flash partition. */
export function encodeBoard(board) {
  const { errors } = checkBoard(board)
  if (errors.length) throw new Error(`These board settings are not valid. ${errors[0].message}`)
  const partition = new Uint8Array(PARTITION_SIZE).fill(ERASED)
  partition.set(new TextEncoder().encode(JSON.stringify(board)))
  return partition
}

/** The same partition with the request to fill the SD card at the next start. */
export function withCardRequest(partition) {
  const next = partition.slice()
  next.fill(ERASED, CARD_REQUEST.offset)
  next.set(new TextEncoder().encode(CARD_REQUEST.text), CARD_REQUEST.offset)
  return next
}

/** What a device has now: its settings, or null when the partition is empty or unreadable. */
export function decodeBoard(partition) {
  const end = partition.indexOf(ERASED)
  const text = new TextDecoder().decode(partition.subarray(0, end < 0 ? partition.length : end))
  try {
    const board = JSON.parse(text)
    return checkBoard(board).errors.length ? null : board
  } catch {
    return null
  }
}

/** Whether settings were never written, so that the firmware uses its built-in ones. */
export const isUnset = (partition) => partition.subarray(0, CARD_REQUEST.offset).every((byte) => byte === ERASED)

/** Every pin of the board, in the order of the form. Unconnected ones have the pin -1. */
export function listPins(board) {
  const rows = [{ part: 'Button', label: 'Button', path: 'button', pin: board.button }]
  for (const [part, { label }] of Object.entries(PARTS)) {
    if (!board[part]) continue
    for (const field of fieldsOf(part, board[part])) {
      if (field.type === 'pin') rows.push({ part: label, label: field.label, path: `${part}.${field.key}`, pin: board[part][field.key] })
    }
  }
  return rows
}

/** A part with usable starting values, for when it is switched on or changes its type. */
export function emptyPart(part, type, previous = {}) {
  const value = part === 'display' ? {} : { type }
  for (const field of fieldsOf(part, value)) {
    if (field.key in previous) value[field.key] = previous[field.key]
    else if (field.type === 'pin') value[field.key] = field.optional ? NO_PIN : null
    else if (field.type === 'flag') value[field.key] = false
    else if (field.type === 'number') value[field.key] = field.minimum
    else value[field.key] = field.key === 'backlight_on' ? 1 : Object.keys(field.options)[0]
  }
  if (part === 'display' && !('clock_mhz' in previous)) value.clock_mhz = 40
  return value
}
