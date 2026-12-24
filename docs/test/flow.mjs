/**
 * Goes through the flasher of the built site in headless Chrome, with a simulated ESP32-S3.
 *   node test/flow.mjs [--screenshots]
 */
import assert from 'node:assert/strict'
import { createHash } from 'node:crypto'
import { mkdir, mkdtemp, readFile, rm, stat } from 'node:fs/promises'
import { createServer } from 'node:http'
import { tmpdir } from 'node:os'
import { extname, join, normalize } from 'node:path'
import { fileURLToPath } from 'node:url'
import puppeteer from 'puppeteer-core'
import { decodeBoard } from '../flasher/board.mjs'
import { withFlashSize } from '../flasher/image.mjs'
import { release, table, TABLE_WITH_BOARD } from './firmware.mjs'

const here = fileURLToPath(new URL('.', import.meta.url))
const dist = join(here, '../.vitepress/dist')
const pictures = process.argv.includes('--screenshots') && join(here, 'screenshots')
const TYPES = { '.html': 'text/html', '.js': 'text/javascript', '.css': 'text/css', '.json': 'application/json', '.svg': 'image/svg+xml', '.webp': 'image/webp', '.woff2': 'font/woff2' }

const { manifest, card, files, onCard } = await release()
let firmware = {}

const server = createServer(async (request, response) => {
  const path = decodeURIComponent(new URL(request.url, 'http://x').pathname)
  if (path.startsWith('/firmware/')) {
    const data = firmware[path.slice('/firmware/'.length)]
    return response.writeHead(data ? 200 : 404).end(data)
  }
  let file = join(dist, normalize(path))
  if (path.endsWith('/')) file += 'index.html'
  else if (!extname(file)) file += '.html'
  try {
    await stat(file)
    response.writeHead(200, { 'content-type': TYPES[extname(file)] ?? 'application/octet-stream' }).end(await readFile(file))
  } catch {
    response.writeHead(404).end()
  }
})
await new Promise((done) => server.listen(0, '127.0.0.1', done))
const origin = `http://127.0.0.1:${server.address().port}`

const profile = await mkdtemp(join(tmpdir(), 'flasher-'))
// Chrome refuses to run as root with its sandbox, as in the container of the workflow.
const args = ['--no-first-run', ...(process.getuid?.() === 0 ? ['--no-sandbox'] : [])]
const browser = await puppeteer.launch({ executablePath: process.env.CHROME || '/usr/bin/google-chrome', userDataDir: profile, args })
if (pictures) await mkdir(pictures, { recursive: true })

const base64 = (bytes) => Buffer.from(bytes).toString('base64')
const WITH_FIRMWARE = { table: base64(TABLE_WITH_BOARD) }
const OLD_FIRMWARE = { table: base64(table([['nvs', 1, 2, 0x9000, 0x6000], ['factory', 0, 0, 0x10000, 0x177000]])) }

const cardWith = (paths) => Object.fromEntries(paths.map((path) => [path, base64(onCard[path])]))

function offer(change = {}) {
  firmware = { ...files, 'release.json': JSON.stringify({ version: manifest.version, date: '2026-01-02T03:04:05Z', url: null, manifest, card }), ...change }
}

/** One visit to the flasher. */
async function visit(setup, { width = 1280, height = 900, scheme = 'light' } = {}) {
  const context = await browser.createBrowserContext()
  const page = await context.newPage()
  const errors = []
  page.on('pageerror', (error) => errors.push(error.message))
  await page.setViewport({ width, height })
  await page.emulateMediaFeatures([{ name: 'prefers-color-scheme', value: scheme }])
  await page.exposeFunction('fakeMd5', (text) => [...createHash('md5').update(Buffer.from(text, 'base64')).digest()])
  await page.evaluateOnNewDocument((value) => (window.fakeBoard = value), setup)
  await page.evaluateOnNewDocument(await readFile(join(here, 'fake-esp32s3.js'), 'utf8'))
  await page.goto(`${origin}/flash`, { waitUntil: 'networkidle0' })
  await page.waitForSelector('.tool .choices')

  const self = {
    page,
    errors,
    text: () => page.$eval('.tool', (tool) => tool.innerText),
    see: (text, timeout = 15000) =>
      page.waitForFunction((wanted) => document.querySelector('.tool').innerText.includes(wanted), { timeout }, text).catch(async () => {
        throw new Error(`“${text}” did not appear. The page shows:\n${await self.text()}`)
      }),
    async click(text) {
      const button = await page.waitForSelector(`xpath/.//*[contains(@class,"tool")]//button[normalize-space()="${text}" and not(@disabled)]`, { timeout: 5000 })
      await button.click()
    },
    async choose(selector) {
      await page.$eval(selector, (input) => input.click())
    },
    async fill(selector, value) {
      await page.$eval(selector, (input, next) => {
        input.value = next
        input.dispatchEvent(new Event('input', { bubbles: true }))
      }, value)
    },
    async toWriting() {
      await self.click('Continue')
      await self.see('Check the pins')
      await self.click('Continue')
      await self.see('Connect the board')
      await self.click('Connect')
    },
    /** Writes the firmware and leaves the card alone. */
    async writeFirmware() {
      await self.see('Confirm what to write')
      if (await page.$eval('.tool', (tool) => tool.innerText.includes('With the rescue system'))) await self.tick('Fill the SD card')
      await self.click('Write the firmware')
    },
    async tick(name) {
      const input = await page.waitForSelector(`xpath/.//label[.//strong[normalize-space()="${name}"]]/input`)
      await input.evaluate((element) => element.click())
    },
    /** Writes the firmware and goes on to the card. */
    async toCard(button = 'Write the firmware and fill the card') {
      await self.toWriting()
      await self.click(button)
      await self.see('The board has restarted')
    },
    stored: () => page.evaluate(() => Object.fromEntries([...window.fakeState.stored].map(([path, data]) => [path, data.length]))),
    calls: async () => (await self.seen()).calls,
    flash: async (start, length) =>
      new Uint8Array(await page.evaluate((from, size) => Array.from(window.fakeState.flash.subarray(from, from + size)), start, length)),
    seen: () => page.evaluate(() => window.fakeState.seen),
    async shoot(name) {
      if (pictures) await page.screenshot({ path: join(pictures, `${name}.png`), fullPage: true })
    },
    async close() {
      assert.deepEqual(errors, [])
      await context.close()
    },
  }
  return self
}

const isUntouched = async (visitor) => (await visitor.seen()).writes.length === 0 && (await visitor.seen()).eraseAll === 0
const NVS = [0x9000, 0x6000]
const isKept = (bytes) => bytes.every((byte) => byte === 0xab)

const cases = {
  async 'writes the firmware, fills the card and keeps the paired devices'() {
    offer()
    const v = await visit({ isSlow: true, card: { isSlow: 40 } })
    await v.shoot('choose')
    await v.click('Continue')
    await v.see('Check the pins')
    await v.shoot('pins')
    await v.click('Continue')
    await v.shoot('connect')
    await v.click('Connect')
    await v.see('Confirm what to write')
    assert.ok(await isUntouched(v), 'nothing is written before the confirmation')
    assert.match(await v.text(), /16 MB of flash/)
    await v.shoot('confirm')
    await v.click('Write the firmware and fill the card')
    await v.see('Do not unplug the board')
    await v.page.waitForFunction(() => document.querySelector('.tool progress')?.value > 0.3)
    await v.shoot('writing')
    await v.see('The board has restarted')
    await v.shoot('card-port')
    await v.click('Continue')
    await v.see('Writing images/rescue.img')
    await v.shoot('card-writing')
    await v.see('The dongle is ready')
    await v.see('3 files were written to the card')
    assert.doesNotMatch(await v.text(), /Pair your phones and computers again/)
    await v.shoot('done')
    assert.deepEqual(await v.calls(), [
      'info', 'hash images/rescue.img', 'hash layouts/de.txt', 'hash rdbg.exe',
      'write layouts/de.txt', 'write rdbg.exe', 'write images/rescue.img', 'finish',
    ])
    assert.deepEqual(await v.flash(0, files['bootloader.bin'].length), await withFlashSize(files['bootloader.bin'], 16 * 1024 * 1024))
    assert.deepEqual(await v.flash(0x10000, files['rdbg_dongle.bin'].length), files['rdbg_dongle.bin'])
    assert.equal(decodeBoard(await v.flash(0x190000, 4096)).name, 'LILYGO T-Dongle-S3')
    assert.ok(isKept(await v.flash(...NVS)))
    assert.equal((await v.seen()).eraseAll, 0)
    await v.close()
  },

  async 'erases everything only when it is ticked'() {
    offer()
    const v = await visit(WITH_FIRMWARE)
    await v.toWriting()
    await v.see('those of the LILYGO T-Dongle-S3')
    await v.tick('Fill the SD card')
    await v.choose('.tool .erase input')
    await v.click('Erase and write')
    await v.see('The firmware is written')
    await v.see('Pair your phones and computers again')
    assert.equal((await v.seen()).eraseAll, 1)
    assert.ok((await v.flash(...NVS)).every((byte) => byte === 0xff))
    await v.close()
  },

  async 'writes only the settings'() {
    offer()
    const v = await visit({ ...WITH_FIRMWARE, settings: '{"name":"broken"}' })
    await v.page.click('.tool input[value="waveshare-esp32-s3-geek"]')
    await v.toWriting()
    await v.see('Not readable')
    await v.choose('.tool input[value="settings"]')
    await v.click('Write the settings')
    await v.see('The settings are written')
    assert.deepEqual((await v.seen()).writes, [[0x190000, 4096]])
    assert.equal(decodeBoard(await v.flash(0x190000, 4096)).name, 'Waveshare ESP32-S3-GEEK')
    await v.close()
  },

  async 'offers the settings alone only to firmware that reads them'() {
    offer()
    const v = await visit(OLD_FIRMWARE)
    await v.toWriting()
    await v.see('Not possible: the board has no firmware that reads them.')
    assert.ok(await v.page.$('.tool input[value="settings"]:disabled'))
    await v.close()
  },

  async 'says when there is no release'() {
    firmware = { 'release.json': '{"manifest":null}' }
    const v = await visit(WITH_FIRMWARE)
    await v.see('There is no firmware release yet')
    await v.shoot('no-release')
    await v.toWriting()
    await v.see('Confirm what to write')
    assert.ok(await v.page.$('.tool input[value="firmware"]:disabled'))
    await v.click('Write the settings')
    await v.see('The settings are written')
    await v.close()
  },

  async 'refuses a file that does not match its checksum'() {
    offer({ 'rdbg_dongle.bin': files['rdbg_dongle.bin'].slice().fill(0, 5, 6).fill(1, 6, 7) })
    const v = await visit({})
    await v.toWriting()
    await v.writeFirmware()
    await v.see('does not match its checksum')
    assert.ok(await isUntouched(v))
    // The board is still connected, so it can be tried again.
    offer()
    await v.writeFirmware()
    await v.see('The firmware is written')
    await v.close()
  },

  async 'refuses another chip'() {
    offer()
    const v = await visit({ chipId: 5 })
    await v.toWriting()
    await v.see('This is not an ESP32-S3', 30000)
    assert.match(await v.text(), /ESP32-C3/)
    assert.ok(await isUntouched(v))
    await v.shoot('wrong-chip')
    await v.close()
  },

  async 'refuses less than 4 MB of flash'() {
    offer()
    const v = await visit({ sizeCode: 0x15 })
    await v.toWriting()
    await v.see('The flash memory is too small')
    await v.close()
  },

  async 'explains an unplugged board while writing'() {
    offer()
    const v = await visit({ unplugAtBlock: 8 })
    await v.toWriting()
    await v.writeFirmware()
    await v.see('The connection was lost while writing')
    await v.shoot('error')
    await v.click('Connect again')
    await v.see('Connect the board')
    await v.close()
  },

  async 'notices data that was written wrongly'() {
    offer()
    const v = await visit({})
    await v.toWriting()
    await v.see('Confirm what to write')
    await v.page.evaluate(() => (window.fakeBoard.hasBadFlash = true))
    await v.writeFirmware()
    await v.see('The written data is not correct')
    await v.close()
  },

  async 'explains a port that is in use'() {
    offer()
    const v = await visit({ isBusy: true })
    await v.toWriting()
    await v.see('The port is in use')
    await v.close()
  },

  async 'explains a dongle that is not in flashing mode'() {
    offer()
    const v = await visit({ productId: 0x4007 })
    await v.toWriting()
    await v.see('The dongle is not in flashing mode')
    await v.close()
  },

  async 'does nothing when no port is chosen'() {
    offer()
    const v = await visit({ isCancelled: true })
    await v.toWriting()
    await v.click('Connect')
    assert.equal(await v.page.$('.tool .problem'), null)
    await v.close()
  },

  async 'checks custom settings and writes them'() {
    offer()
    const v = await visit({})
    await v.page.click('.tool input[value="custom"]')
    await v.click('Continue')
    await v.see('Set up your board')
    await v.page.select('#preset', 'diy-devkitc-1')
    await v.see('The settings are valid')
    await v.fill('#field-display-mosi', '19')
    await v.fill('#field-sd-clk', '12')
    await v.see('GPIO 19 belongs to USB.')
    await v.see('GPIO 12 is already used by Display: Clock.')
    await v.shoot('custom-errors')
    await v.click('Continue')
    assert.equal(await v.page.evaluate(() => document.activeElement.id), 'field-display-mosi')
    await v.fill('#field-display-mosi', '11')
    await v.fill('#field-sd-clk', '5')
    await v.page.select('#field-sd-type', 'sdmmc')
    await v.see('2 mistakes to correct')
    await v.fill('#field-sd-cmd', '6')
    await v.fill('#field-sd-d0', '7')
    await v.fill('#field-name', 'My board')
    await v.see('The settings are valid')
    await v.click('Continue')
    await v.click('Connect')
    await v.see('My board')
    await v.writeFirmware()
    await v.see('The firmware is written')
    const written = decodeBoard(await v.flash(0x190000, 4096))
    assert.deepEqual(written.sd, { type: 'sdmmc', clk: 5, cmd: 6, d0: 7, d1: -1, d2: -1, d3: -1 })
    await v.close()
  },

  async 'imports settings, and refuses what the form cannot show'() {
    offer()
    const v = await visit({})
    await v.page.click('.tool input[value="custom"]')
    await v.click('Continue')
    await v.choose('.tool .transfer summary')
    await v.fill('#pasted', '{"button":0,"speed":3}')
    await v.click('Use these settings')
    await v.see('"speed" is not a known setting.')
    await v.fill('#pasted', JSON.stringify({ name: 'Bare', button: 4, display: null, led: { type: 'ws2812', data: 48 }, sd: null }))
    await v.click('Use these settings')
    await v.see('1 warning')
    assert.equal(await v.page.$eval('#field-led-data', (input) => input.value), '48')
    await v.close()
  },

  async 'works with the keyboard alone'() {
    offer()
    const v = await visit({})
    const press = async (...keys) => {
      for (const key of keys) await v.page.keyboard.press(key)
    }
    await v.page.focus('.tool input[type="radio"]')
    await press('ArrowDown', 'Enter')
    await v.see('We have not tried them on this board')
    assert.equal(await v.page.evaluate(() => document.activeElement.tagName), 'H2')
    await press('Tab', 'Tab', 'Enter')
    await v.see('Connect the board')
    await press('Tab', 'Tab', 'Enter')
    await v.see('Confirm what to write')
    await v.page.focus('.tool .end .main')
    await press('Enter')
    await v.see('The board has restarted')
    await v.page.focus('.tool .end .main')
    await press('Enter')
    await v.see('The dongle is ready')
    await v.close()
  },

  async 'updates an installed dongle and skips what is the same'() {
    offer()
    const old = base64(new TextEncoder().encode('old'))
    const v = await visit({ ...WITH_FIRMWARE, card: { isKnown: true, files: { ...cardWith(['images/rescue.img', 'layouts/de.txt']), 'rdbg.exe': old, 'tools/mine.sh': old } } })
    await v.toWriting()
    await v.see('Confirm what to write')
    await v.click('Write the firmware and fill the card')
    // The browser still has the permission, so there is no second question.
    await v.see('1 file was written to the card, 2 did not need to change')
    assert.equal((await v.calls()).filter((call) => call.startsWith('write')).length, 1)
    assert.equal((await v.stored())['tools/mine.sh'], 3)
    await v.close()
  },

  async 'fills only the card and keeps the settings on the board'() {
    offer()
    const settings = JSON.stringify({ name: 'Mine', button: 0, display: null, led: null, sd: { type: 'spi', clk: 5, mosi: 6, miso: 7, cs: 4 } })
    const v = await visit({ ...WITH_FIRMWARE, settings, card: { files: cardWith(Object.keys(onCard)) } })
    await v.toWriting()
    await v.see('Mine')
    await v.choose('.tool input[value="card"]')
    await v.shoot('card-only')
    await v.click('Fill the card')
    await v.see('The board has restarted')
    await v.click('Continue')
    await v.see('All files on the card were already up to date')
    assert.deepEqual((await v.seen()).writes, [[0x190000, 4096]])
    assert.equal(decodeBoard(await v.flash(0x190000, 4096)).name, 'Mine')
    assert.deepEqual([...(await v.flash(0x190000 + 3072, 5))], [0, 0, 0, 0, 0xff])
    await v.close()
  },

  async 'leaves out the rescue system'() {
    offer()
    const v = await visit({ card: { isKnown: true } })
    await v.toWriting()
    await v.see('Confirm what to write')
    await v.tick('With the rescue system')
    await v.click('Write the firmware and fill the card')
    await v.see('The dongle is ready')
    assert.deepEqual(Object.keys(await v.stored()).sort(), ['layouts/de.txt', 'rdbg.exe'])
    await v.close()
  },

  async 'erases the card first when it is ticked'() {
    offer()
    const v = await visit({ card: { isKnown: true, files: cardWith(['rdbg.exe']) } })
    await v.toWriting()
    await v.see('Confirm what to write')
    await v.tick('Erase the card first')
    await v.click('Write the firmware and fill the card')
    await v.see('3 files were written to the card')
    assert.deepEqual((await v.calls()).slice(0, 2), ['info', 'format'])
    await v.close()
  },

  async 'asks before it erases a card that cannot be read'() {
    offer()
    const v = await visit({ card: { state: 'unreadable' } })
    await v.toCard()
    await v.click('Continue')
    await v.see('The card has to be erased')
    assert.deepEqual(await v.calls(), ['info'])
    await v.shoot('card-unreadable')
    await v.click('Erase the card and fill it')
    await v.see('The dongle is ready')
    assert.ok((await v.calls()).includes('format'))
    await v.close()
  },

  async 'looks again after a card was put in'() {
    offer()
    const v = await visit({ card: { state: 'none' } })
    await v.toCard()
    await v.click('Continue')
    await v.see('There is no card in the board')
    await v.shoot('card-missing')
    await v.page.evaluate(() => (window.fakeState.card.state = 'ready'))
    await v.click('Look again')
    await v.see('The dongle is ready')
    await v.close()
  },

  async 'says when the card is full, and can erase it'() {
    offer()
    const v = await visit({ card: { free: 100_000 } })
    await v.toCard()
    await v.click('Continue')
    await v.see('There is not enough space on the card.')
    await v.click('Erase the card and try again')
    await v.see('The dongle is ready')
    await v.close()
  },

  async 'goes on after an error of the card'() {
    offer()
    const v = await visit({ card: { failAt: 'images/rescue.img', isSlow: 5 } })
    await v.toCard()
    await v.click('Continue')
    await v.see('images/rescue.img could not be stored')
    await v.see('The card cannot be written.')
    await v.shoot('card-error')
    await v.click('Try again')
    // The other two were stored before.
    await v.see('1 file was written to the card, 2 did not need to change')
    await v.close()
  },

  async 'starts the card again after the board was unplugged'() {
    offer()
    const v = await visit({ card: { unplugAt: 'images/rescue.img' } })
    await v.toCard()
    await v.click('Continue')
    await v.see('The connection to the board was lost')
    await v.click('Start again')
    await v.see('Connect the board')
    await v.page.evaluate(() => {
      window.fakeState.card.unplugAt = null
      window.startFlashingMode()
    })
    await v.click('Connect')
    await v.see('Confirm what to write')
    assert.ok(await v.page.$eval('.tool input[value="card"]', (input) => input.checked))
    await v.click('Fill the card')
    await v.see('The board has restarted')
    await v.click('Continue')
    await v.see('1 file was written to the card, 2 did not need to change')
    await v.close()
  },

  async 'notices a wrong file, and keeps the old one'() {
    offer({ 'rdbg.exe': files['rdbg.exe'].slice().fill(7, 0, 9) })
    const old = base64(new TextEncoder().encode('old'))
    const v = await visit({ card: { files: { 'rdbg.exe': old } } })
    await v.toCard()
    await v.click('Continue')
    await v.see('The file did not arrive correctly.')
    assert.equal((await v.stored())['rdbg.exe'], 3)
    await v.close()
  },

  async 'explains files that have left the website'() {
    offer({ 'rdbg.exe': undefined })
    const v = await visit({})
    await v.toCard()
    await v.click('Continue')
    await v.see('A file is missing on the website')
    assert.ok(!(await v.calls()).includes('write rdbg.exe'))
    offer({ 'rdbg.exe': files['rdbg.exe'].subarray(0, 50_000) })
    await v.click('Try again')
    await v.see('The file on the website has another size.')
    offer()
    await v.click('Try again')
    await v.see('The dongle is ready')
    await v.close()
  },

  async 'can ask for the second port again'() {
    offer()
    const v = await visit({ card: { cancelOnce: true } })
    await v.toCard()
    await v.click('Continue')
    await v.see('No port was chosen.')
    await v.click('Continue')
    await v.see('The dongle is ready')
    await v.close()
  },

  async 'works when the board has to be plugged in again'() {
    offer()
    const v = await visit({ card: { isStuck: true } })
    await v.toCard()
    await v.click('Continue')
    await v.see('No port was chosen.')
    await v.page.evaluate(() => window.startFirmware())
    await v.click('Continue')
    await v.see('The dongle is ready')
    await v.close()
  },

  async 'leaves the card for later'() {
    offer()
    const v = await visit({})
    await v.toCard()
    await v.click('Fill the card later')
    await v.see('The firmware is written')
    await v.see('The SD card is not filled yet.')
    await v.close()
  },

  async 'does not offer the card without files for it'() {
    offer({ 'release.json': JSON.stringify({ version: '0.1.0', date: null, url: null, manifest }) })
    const v = await visit(WITH_FIRMWARE)
    await v.toWriting()
    await v.see('This release has no files for the card.')
    assert.ok(await v.page.$('.tool input[value="card"]:disabled'))
    await v.click('Write the firmware')
    await v.see('The firmware is written')
    await v.close()
  },

  async 'skips the card on a board without a slot'() {
    offer()
    const v = await visit({ card: { isKnown: true } })
    await v.page.click('.tool input[value="custom"]')
    await v.click('Continue')
    await v.page.select('#preset', 'bare')
    await v.click('Continue')
    await v.click('Connect')
    await v.see('Confirm what to write')
    assert.doesNotMatch(await v.text(), /Fill the SD card/)
    await v.click('Write the firmware')
    await v.see('The firmware is written')
    assert.doesNotMatch(await v.text(), /The SD card is not filled yet/)
    assert.deepEqual(await v.calls(), [])
    assert.ok((await v.flash(0x190000 + 3072, 4)).every((byte) => byte === 0xff))
    await v.close()
  },

  async 'says when the browser has no Web Serial'() {
    offer()
    const v = await visit({ hasNoSerial: true })
    await v.see('This browser cannot write to the board')
    await v.click('Continue')
    await v.click('Continue')
    assert.ok(await v.page.$('.tool .main:disabled'))
    await v.shoot('no-web-serial')
    await v.close()
  },

  async 'fits on a phone'() {
    offer()
    const v = await visit({ card: { isSlow: 40 } }, { width: 360, height: 780, scheme: 'dark' })
    const fits = () => v.page.evaluate(() => document.documentElement.scrollWidth <= innerWidth)
    assert.ok(await fits())
    await v.shoot('phone-choose')
    await v.page.click('.tool input[value="custom"]')
    await v.click('Continue')
    assert.ok(await fits())
    await v.shoot('phone-custom')
    await v.click('Continue')
    await v.click('Connect')
    await v.see('Confirm what to write')
    assert.ok(await fits())
    await v.shoot('phone-confirm')
    await v.click('Write the firmware and fill the card')
    await v.see('The board has restarted')
    assert.ok(await fits())
    await v.click('Continue')
    await v.see('Writing images/rescue.img')
    assert.ok(await fits())
    await v.shoot('phone-card')
    await v.see('The dongle is ready')
    await v.close()
  },
}

let failed = 0
for (const [name, run] of Object.entries(cases)) {
  try {
    await run()
    console.log(`ok    ${name}`)
  } catch (error) {
    failed++
    console.log(`FAIL  ${name}\n${error.stack}`)
  }
}
await browser.close()
server.close()
await rm(profile, { recursive: true, force: true })
console.log(`${Object.keys(cases).length - failed} of ${Object.keys(cases).length} passed`)
process.exitCode = failed ? 1 : 0
