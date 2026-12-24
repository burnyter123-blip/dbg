import assert from 'node:assert/strict'
import { createServer } from 'node:http'
import { mkdir, mkdtemp, readFile, rename, rm, writeFile } from 'node:fs/promises'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { test } from 'node:test'
import { describeTime, remainingSeconds } from '../flasher/card.mjs'
import { boardPartition, readTable, withFlashSize } from '../flasher/image.mjs'
import { checkCard, checkManifest, downloadParts, loadRelease } from '../flasher/release.mjs'
import { fromDirectories, fromServer, install } from '../scripts/fetch-firmware.mjs'
import { bootloader, release, table, TABLE_WITH_BOARD, withHash } from './firmware.mjs'

const MB = 1024 * 1024
const answer = (body, status = 200) => async () => new Response(body, { status })

test('accepts a complete release', async () => {
  const { manifest } = await release()
  assert.equal(checkManifest(manifest), manifest)
})

test('refuses releases that are incomplete or write to the wrong place', async () => {
  const { manifest } = await release()
  const refused = (change, message) => {
    const copy = structuredClone(manifest)
    change(copy)
    assert.throws(() => checkManifest(copy), message)
  }
  refused((m) => delete m.version, /no version/)
  refused((m) => (m.chip = 'esp32c3'), /esp32c3/)
  refused((m) => (m.parts = []), /no files/)
  refused((m) => delete m.board, /board settings/)
  refused((m) => (m.parts[0].sha256 = 'x'), /incomplete/)
  refused((m) => (m.parts[0].file = '../secret'), /incomplete/)
  refused((m) => (m.parts[1].offset = 0x9000), /paired devices/)
  refused((m) => (m.parts[1].size = 0x2000), /paired devices/)
  refused((m) => (m.parts[0].size = 0x8001), /overlap/)
  refused((m) => (m.board.offset = 0x20000), /overlap/)
  refused((m) => (m.board.offset = 4 * MB), /4 MB/)
})

test('accepts the files of a card, and refuses paths that the device does not take', async () => {
  const { card } = await release()
  assert.equal(checkCard(card), card)
  const refused = (change, message) => {
    const copy = structuredClone(card)
    change(copy.files)
    assert.throws(() => checkCard(copy), message)
  }
  for (const path of ['', '/rdbg.exe', '../rdbg.exe', 'a//b', 'a/./b', 'a b', 'ä', 'a'.repeat(65), undefined]) refused((files) => (files[0].path = path), /not allowed/)
  refused((files) => (files[0].path = 'RDBG.EXE'), /two entries/)
  refused((files) => (files[0].file = files[1].file), /two entries/)
  refused((files) => (files[0].size = 0), /incomplete/)
  refused((files) => (files.length = 0), /none/)
})

test('tells the remaining time from the measured speed', () => {
  assert.equal(remainingSeconds(0, 1000, 5, 100), null)
  assert.equal(remainingSeconds(0, 10_000, 0, 100), null)
  assert.equal(remainingSeconds(0, 10_000, 25, 100), 30)
  assert.equal(describeTime(null), '')
  assert.equal(describeTime(30), 'less than a minute left')
  assert.equal(describeTime(61), 'about 2 minutes left')
})

test('a site without a release is not an error', async () => {
  assert.equal(await loadRelease('/', answer('', 404)), null)
  assert.equal(await loadRelease('/', answer('{"manifest":null}')), null)
  // Some servers answer unknown addresses with a page.
  assert.equal(await loadRelease('/', answer('<!doctype html>')), null)
  await assert.rejects(loadRelease('/', answer('', 500)), /HTTP 500/)
})

test('downloads only what matches size and checksum', async () => {
  const { manifest, files } = await release()
  const serve = (change = (bytes) => bytes) => async (url) => {
    const name = url.split('/').pop().split('?')[0]
    return new Response(name === 'rdbg_dongle.bin' ? change(files[name].slice()) : files[name])
  }
  const parts = await downloadParts('/', manifest, serve())
  assert.deepEqual(parts.map((part) => part.address), [0, 0x8000, 0x10000])
  await assert.rejects(downloadParts('/', manifest, serve((bytes) => bytes.fill(1, 9, 10))), /checksum/)
  await assert.rejects(downloadParts('/', manifest, serve((bytes) => bytes.subarray(1))), /bytes instead of/)
  await assert.rejects(downloadParts('/', manifest, answer('', 404)), /HTTP 404/)
})

test('writes the flash size into the bootloader and renews its hash', async () => {
  const original = await withHash(bootloader())
  for (const [size, code] of [[4, 0x2f], [8, 0x3f], [16, 0x4f], [32, 0x4f]]) {
    const image = await withFlashSize(original, size * MB)
    const expected = bootloader()
    expected[3] = code
    assert.deepEqual(image, await withHash(expected))
  }
  assert.equal(original[3], 0x2f)
  await assert.rejects(withFlashSize(original, 2 * MB), /smaller/)
  await assert.rejects(withFlashSize(new Uint8Array(100), 4 * MB), /damaged/)
  await assert.rejects(withFlashSize(original.subarray(0, 200), 4 * MB), /damaged/)
})

test('finds the board settings in a partition table', () => {
  assert.equal(boardPartition(readTable(TABLE_WITH_BOARD)).offset, 0x190000)
  assert.equal(boardPartition(readTable(table([['nvs', 1, 2, 0x9000, 0x6000]]))), null)
  assert.deepEqual(readTable(new Uint8Array(0xc00).fill(0xff)), [])
})

test('installs from a directory, and leaves the old files when something is wrong', async (t) => {
  const directory = await mkdtemp(join(tmpdir(), 'firmware-'))
  t.after(() => rm(directory, { recursive: true }))
  const { manifest, card, files } = await release('1.2.3')
  for (const [name, data] of Object.entries(files)) await writeFile(join(directory, name), data)
  await writeFile(join(directory, 'firmware.json'), JSON.stringify(manifest))
  const target = join(directory, 'site')
  assert.equal((await install(await fromDirectories([directory]), target)).card, null)

  // The files of the card may be somewhere else.
  const cardDirectory = join(directory, 'card')
  await mkdir(cardDirectory)
  for (const { file } of card.files) await rename(join(directory, file), join(cardDirectory, file))
  await writeFile(join(cardDirectory, 'card.json'), JSON.stringify(card))
  assert.deepEqual((await install(await fromDirectories([directory, cardDirectory]), target)).card, card)
  assert.equal((await install(await fromDirectories([directory]), target)).version, '1.2.3')
  assert.deepEqual(new Uint8Array(await readFile(join(target, 'rdbg_dongle.bin'))), files['rdbg_dongle.bin'])

  await writeFile(join(directory, 'rdbg_dongle.bin'), files['rdbg_dongle.bin'].fill(0))
  await assert.rejects(install(await fromDirectories([directory]), target), /checksum/)
  assert.equal(JSON.parse(await readFile(join(target, 'release.json'))).version, '1.2.3')
})

for (const kind of ['forgejo', 'github']) {
  test(`reads the latest release from ${kind}, with a token only where it belongs`, async (t) => {
    const { manifest, files } = await release('2.0.0')
    const all = { ...files, 'firmware.json': new TextEncoder().encode(JSON.stringify(manifest)) }
    const seen = []
    const server = createServer((request, response) => {
      seen.push(request.headers.authorization)
      const name = request.url.split('/').pop()
      if (request.url === '/api/repos/a/none/releases/latest') return response.writeHead(404).end()
      if (request.url === '/api/repos/a/broken/releases/latest') return response.writeHead(502).end()
      if (request.url === '/api/repos/a/b/releases/latest') {
        const origin = `http://127.0.0.1:${server.address().port}`
        const assets = Object.keys(all).map((file) => ({ name: file, url: `${origin}/${kind}/${file}`, browser_download_url: `${origin}/${kind}/${file}` }))
        return response.end(JSON.stringify({ tag_name: 'v2.0.0', published_at: '2026-01-02T03:04:05Z', html_url: 'https://example.org/r', assets }))
      }
      response.end(all[name])
    })
    await new Promise((done) => server.listen(0, '127.0.0.1', done))
    t.after(() => server.close())
    const api = `http://127.0.0.1:${server.address().port}/api`
    const target = await mkdtemp(join(tmpdir(), 'firmware-'))
    t.after(() => rm(target, { recursive: true }))

    const found = await install(await fromServer({ api, slug: 'a/b', kind }, 'secret'), target)
    assert.equal(found.version, '2.0.0')
    assert.equal(found.date, '2026-01-02T03:04:05Z')
    // This server is not the one in site.config.mjs.
    assert.ok(seen.every((header) => header === undefined))
    assert.equal(await fromServer({ api, slug: 'a/none', kind }), null)
    await assert.rejects(fromServer({ api, slug: 'a/broken', kind }), /HTTP 502/)
    assert.equal(await install(null, target), null)
    assert.equal(await loadRelease('/', async () => new Response(await readFile(join(target, 'release.json')))), null)
  })
}
