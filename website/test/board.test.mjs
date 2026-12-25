import assert from 'node:assert/strict'
import { readdirSync, readFileSync } from 'node:fs'
import { test } from 'node:test'
import { checkBoard, decodeBoard, emptyPart, encodeBoard, isUnset, listPins, parseBoard, PARTITION_SIZE, withCardRequest } from '../flasher/board.mjs'

const directory = new URL('../boards/', import.meta.url)
const files = readdirSync(directory).filter((name) => name.endsWith('.json'))
const read = (name) => JSON.parse(readFileSync(new URL(name, directory)))
const dongle = () => read('lilygo-t-dongle-s3.json').board

/** The settings with one value changed, as `display.width`. */
function changed(path, value) {
  const board = dongle()
  const keys = path.split('.')
  const last = keys.pop()
  const target = keys.reduce((object, key) => object[key], board)
  if (value === undefined) delete target[last]
  else target[last] = value
  return board
}
const errorsAt = (board) => checkBoard(board).errors.map((error) => error.path)

for (const name of files) {
  test(`${name} is complete and valid`, () => {
    const entry = read(name)
    assert.deepEqual(checkBoard(entry.board).errors, [])
    assert.deepEqual(decodeBoard(encodeBoard(entry.board)), entry.board)
    assert.equal(typeof entry.tested, 'boolean')
    for (const key of ['order', 'summary', 'sources']) assert.ok(entry[key], key)
    if (entry.example) return
    for (const key of ['vendor', 'facts', 'notes', 'flashing', 'links', 'picture']) assert.ok(entry[key], key)
    assert.ok(readFileSync(new URL(`../public/boards/${entry.picture.file}`, import.meta.url)).length)
  })
}

test('only the LILYGO T-Dongle-S3 counts as tested, and it comes first', () => {
  const entries = files.map(read).sort((a, b) => a.order - b.order)
  assert.deepEqual(entries.map((entry) => entry.tested), [true, ...entries.slice(1).map(() => false)])
  assert.equal(entries[0].board.name, 'LILYGO T-Dongle-S3')
})

test('refuses pins that are taken or do not exist', () => {
  for (const pin of [19, 20, 22, 25, 26, 32, 49, -1, 1.5, null, '4']) assert.deepEqual(errorsAt(changed('button', pin)), ['button'], String(pin))
})

test('refuses a pin that is used twice, also across parts', () => {
  const { errors } = checkBoard(changed('sd.clk', 5))
  assert.deepEqual(errors, [{ path: 'sd.clk', message: 'GPIO 5 is already used by Display: Clock.' }])
})

test('allows unconnected pins only where the firmware does', () => {
  for (const key of ['cs', 'reset', 'backlight']) assert.deepEqual(errorsAt(changed(`display.${key}`, -1)), [])
  for (const key of ['mosi', 'clk', 'dc']) assert.deepEqual(errorsAt(changed(`display.${key}`, -1)), [`display.${key}`])
})

test('needs all four data lines of the card, or one', () => {
  assert.deepEqual(errorsAt(changed('sd.d2', -1)), ['sd.d1'])
  const board = dongle()
  Object.assign(board.sd, { d1: -1, d2: -1, d3: -1 })
  assert.deepEqual(errorsAt(board), [])
})

test('checks the limits of the display', () => {
  assert.deepEqual(errorsAt(changed('display.width', 159)), ['display.width'])
  assert.deepEqual(errorsAt(changed('display.height', 321)), ['display.height'])
  assert.deepEqual(errorsAt(changed('display.clock_mhz', 81)), ['display.clock_mhz'])
  assert.deepEqual(errorsAt(changed('display.backlight_on', 2)), ['display.backlight_on'])
  assert.deepEqual(errorsAt(changed('display.backlight_on', '1')), ['display.backlight_on'])
  assert.deepEqual(errorsAt(changed('display.driver', 'toString')), ['display.driver'])
})

test('refuses missing and unknown settings', () => {
  assert.deepEqual(errorsAt(changed('led', undefined)), ['led'])
  assert.deepEqual(errorsAt(changed('display.dc', undefined)), ['display.dc'])
  assert.deepEqual(errorsAt(changed('sd.speed', 4)), ['sd.speed'])
  assert.deepEqual(errorsAt(changed('extra', 1)), ['extra'])
  assert.deepEqual(errorsAt(changed('led.type', 'neon')), ['led.type'])
  assert.deepEqual(errorsAt([]), [''])
})

test('a board may have no display, LED and card', () => {
  const result = checkBoard({ name: 'Bare', button: 0, display: null, led: null, sd: null })
  assert.deepEqual(result.errors, [])
  assert.deepEqual(result.warnings.map((warning) => warning.path), ['sd'])
})

test('warns about pins that may cause trouble', () => {
  const pins = (path, pin) => checkBoard(changed(path, pin)).warnings.map((warning) => warning.path)
  for (const pin of [0, 45, 46, 33, 37, 43, 44]) {
    const board = changed('led.data', pin)
    if (pin === 0) board.button = 13
    assert.ok(checkBoard(board).warnings.some((warning) => warning.path === 'led.data'), String(pin))
  }
  assert.deepEqual(pins('button', 0), ['display.mosi'])
})

test('counts the name in bytes', () => {
  assert.deepEqual(errorsAt(changed('name', 'ä'.repeat(20))), [])
  assert.deepEqual(errorsAt(changed('name', 'ä'.repeat(20) + 'a')), ['name'])
})

test('fills the partition with erased bytes after the text', () => {
  const partition = encodeBoard(dongle())
  const text = JSON.stringify(dongle())
  assert.equal(partition.length, PARTITION_SIZE)
  assert.equal(new TextDecoder().decode(partition.subarray(0, text.length)), text)
  assert.ok(partition.subarray(text.length).every((byte) => byte === 0xff))
  assert.throws(() => encodeBoard(changed('button', 19)), /USB/)
})

test('asks for the card behind the settings, also when there are none', () => {
  const request = withCardRequest(encodeBoard(dongle()))
  assert.equal(new TextDecoder().decode(request.subarray(3072, 3076)), 'CARD')
  assert.deepEqual(decodeBoard(request), dongle())
  const empty = withCardRequest(new Uint8Array(4096).fill(0xff))
  assert.ok(isUnset(empty))
  // The firmware clears the request by writing zeros.
  empty.fill(0, 3072, 3076)
  assert.ok(isUnset(empty))
  assert.deepEqual(withCardRequest(empty).subarray(3076), new Uint8Array(1020).fill(0xff))
  assert.ok(!isUnset(request))
})

test('an erased or damaged partition has no settings', () => {
  assert.equal(decodeBoard(new Uint8Array(4096).fill(0xff)), null)
  assert.equal(decodeBoard(new Uint8Array(4096)), null)
})

test('reads pasted settings and whole board files', () => {
  assert.deepEqual(parseBoard(JSON.stringify(dongle())), dongle())
  assert.deepEqual(parseBoard(JSON.stringify(read('lilygo-t-dongle-s3.json'))), dongle())
  assert.throws(() => parseBoard('{'), /not valid JSON/)
  assert.throws(() => parseBoard('{"a":1}'), /does not contain/)
})

test('lists every pin once', () => {
  assert.deepEqual(listPins(dongle()).map((row) => row.pin), [0, 3, 5, 4, 2, 1, 38, 40, 39, 12, 16, 14, 17, 21, 18])
})

test('a new part only lacks its pins', () => {
  const board = { ...dongle(), sd: emptyPart('sd', 'spi') }
  assert.deepEqual(errorsAt(board), ['sd.clk', 'sd.mosi', 'sd.miso', 'sd.cs'])
  assert.equal(emptyPart('sd', 'spi', dongle().sd).clk, 12)
  assert.equal(emptyPart('display').clock_mhz, 40)
})
