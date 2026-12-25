/** A made-up release with the right formats, for the tests. */
import { sha256 } from '../flasher/release.mjs'

export function bootloader() {
  const data = Uint8Array.from({ length: 5000 }, (_, i) => (i * 7) & 0xff)
  const end = (Math.floor((24 + 8 + data.length) / 16) + 1) * 16
  const image = new Uint8Array(end)
  const view = new DataView(image.buffer)
  image.set([0xe9, 1, 2, 0x2f])
  view.setUint32(4, 0x403c8918, true)
  view.setUint16(12, 9, true)
  image[23] = 1
  view.setUint32(24, 0x3fce2810, true)
  view.setUint32(28, data.length, true)
  image.set(data, 32)
  image[end - 1] = data.reduce((sum, byte) => sum ^ byte, 0xef)
  return image
}

export async function withHash(image) {
  const whole = new Uint8Array(image.length + 32)
  whole.set(image)
  whole.set(new Uint8Array(await crypto.subtle.digest('SHA-256', image)), image.length)
  return whole
}

export function table(entries) {
  const bytes = new Uint8Array(0xc00).fill(0xff)
  const view = new DataView(bytes.buffer)
  entries.forEach(([name, type, subtype, offset, size], index) => {
    const at = index * 32
    bytes.fill(0, at, at + 32)
    view.setUint16(at, 0x50aa, true)
    bytes.set([type, subtype], at + 2)
    view.setUint32(at + 4, offset, true)
    view.setUint32(at + 8, size, true)
    bytes.set(new TextEncoder().encode(name), at + 12)
  })
  return bytes
}

export const TABLE_WITH_BOARD = table([
  ['nvs', 1, 2, 0x9000, 0x6000],
  ['phy_init', 1, 1, 0xf000, 0x1000],
  ['factory', 0, 0, 0x10000, 0x177000],
  ['board', 1, 0x40, 0x190000, 0x1000],
])

/** Files by name, with their firmware.json. */
export async function release(version = '0.1.0') {
  // Hard to compress, so that writing takes several blocks.
  let seed = 1
  const app = Uint8Array.from({ length: 200_000 }, () => (seed = (seed * 48271) % 2147483647) & 0xff)
  const files = {
    'bootloader.bin': [0, await withHash(bootloader())],
    'partition-table.bin': [0x8000, TABLE_WITH_BOARD],
    'rdbg_dongle.bin': [0x10000, app],
  }
  const parts = []
  for (const [file, [offset, data]] of Object.entries(files)) parts.push({ file, offset, size: data.length, sha256: await sha256(data) })
  const manifest = { version, chip: 'esp32s3', parts, board: { offset: 0x190000, size: 4096 } }

  const onCard = {
    'images/rescue.img': app.toReversed(),
    'layouts/de.txt': new TextEncoder().encode('a 04\n'),
    'rdbg.exe': app.subarray(0, 90_000),
  }
  const card = { files: [] }
  const all = Object.fromEntries(Object.entries(files).map(([file, [, data]]) => [file, data]))
  for (const [path, data] of Object.entries(onCard)) {
    const file = path.split('/').pop()
    card.files.push({ path, file, size: data.length, sha256: await sha256(data) })
    all[file] = data
  }
  return { manifest, card, files: all, onCard }
}
