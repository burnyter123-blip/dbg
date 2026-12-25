
const IMAGE_MAGIC = 0xe9
const HEADER_LENGTH = 24
const HASH_LENGTH = 32
const MEGABYTE = 1024 * 1024
const SIZE_CODES = [
  [16 * MEGABYTE, 0x40],
  [8 * MEGABYTE, 0x30],
  [4 * MEGABYTE, 0x20],
]

function hashOffset(image) {
  const view = new DataView(image.buffer, image.byteOffset, image.byteLength)
  let offset = HEADER_LENGTH
  for (let segment = 0; segment < image[1]; segment++) {
    if (offset + 8 > image.length) return -1
    offset += 8 + view.getUint32(offset + 4, true)
  }
  // One byte of checksum closes the last block of 16.
  offset = (Math.floor(offset / 16) + 1) * 16
  return offset + HASH_LENGTH <= image.length ? offset : -1
}

// esptool-js 0.8.0 can set the flash size too but leaves an outdated SHA-256, so it is told to keep the image.
export async function withFlashSize(bootloader, flashBytes) {
  const [, code] = SIZE_CODES.find(([size]) => flashBytes >= size) ?? []
  if (code === undefined) throw new Error('The flash memory is smaller than 4 MB.')
  if (bootloader[0] !== IMAGE_MAGIC) throw new Error('The bootloader of this release is damaged. Nothing was written.')
  const image = bootloader.slice()
  image[3] = code | (image[3] & 0x0f)
  if (image[23] === 1) {
    const offset = hashOffset(image)
    if (offset < 0) throw new Error('The bootloader of this release is damaged. Nothing was written.')
    image.set(new Uint8Array(await crypto.subtle.digest('SHA-256', image.slice(0, offset))), offset)
  }
  return image
}

export const TABLE = { offset: 0x8000, size: 0xc00 }

export function readTable(table) {
  const view = new DataView(table.buffer, table.byteOffset, table.byteLength)
  const entries = []
  for (let at = 0; at + 32 <= table.length && view.getUint16(at, true) === 0x50aa; at += 32) {
    entries.push({
      type: table[at + 2],
      subtype: table[at + 3],
      offset: view.getUint32(at + 4, true),
      size: view.getUint32(at + 8, true),
      name: new TextDecoder().decode(table.subarray(at + 12, at + 28)).replace(/\0.*$/s, ''),
    })
  }
  return entries
}

export const boardPartition = (entries) => entries.find((entry) => entry.type === 1 && entry.subtype === 0x40 && entry.name === 'board') ?? null
