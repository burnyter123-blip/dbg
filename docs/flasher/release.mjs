/** The firmware that this site offers: scripts/fetch-firmware.mjs puts it next to the pages. */

export const CHIP = 'esp32s3'

/** What firmware/package.sh writes into every release. */
export const MANIFEST_NAME = 'firmware.json'

/** What sdcard/package.sh writes into it. A release may lack it, then the card is not offered. */
export const CARD_NAME = 'card.json'

/** Where paired devices are kept. Only erasing everything may touch it. */
export const SAVED = { start: 0x9000, end: 0xf000 }

/** Every supported board has at least this much. */
export const FLASH_MINIMUM = 4 * 1024 * 1024

const isSize = (value) => Number.isInteger(value) && value > 0
const isOffset = (value) => Number.isInteger(value) && value >= 0 && value % 0x1000 === 0

/** Throws if a firmware.json is incomplete or would write to a place where it must not. */
export function checkManifest(manifest) {
  const broken = (why) => new Error(`This release cannot be used: ${why}`)
  if (!manifest || typeof manifest.version !== 'string' || !manifest.version) throw broken('it has no version.')
  if (manifest.chip !== CHIP) throw broken(`it is made for ${manifest.chip}, not for the ESP32-S3.`)
  if (!Array.isArray(manifest.parts) || !manifest.parts.length) throw broken('it has no files.')
  if (!manifest.board || !isOffset(manifest.board.offset) || manifest.board.size !== 0x1000)
    throw broken('it has no place for the board settings.')
  const ranges = [{ name: 'the board settings', start: manifest.board.offset, end: manifest.board.offset + manifest.board.size }]
  for (const { file, offset, size, sha256 } of manifest.parts) {
    if (typeof file !== 'string' || !/^[\w.-]+$/.test(file) || !isOffset(offset) || !isSize(size) || !/^[0-9a-f]{64}$/.test(sha256))
      throw broken(`the entry for ${file} is incomplete.`)
    const range = { name: file, start: offset, end: offset + size }
    if (range.start < SAVED.end && range.end > SAVED.start) throw broken(`${file} would overwrite the paired devices.`)
    const other = ranges.find((taken) => range.start < taken.end && range.end > taken.start)
    if (other) throw broken(`${file} and ${other.name} overlap.`)
    ranges.push(range)
  }
  if (ranges.some((range) => range.end > FLASH_MINIMUM)) throw broken('it needs more than 4 MB of flash.')
  return manifest
}

const PATH_MAX = 64

/** Throws if a card.json is incomplete or has paths that the device refuses. */
export function checkCard(card) {
  const broken = (why) => new Error(`The files for the SD card cannot be used: ${why}`)
  if (!Array.isArray(card?.files) || !card.files.length) throw broken('there are none.')
  const seen = new Set()
  for (const { path, file, size, sha256 } of card.files) {
    const parts = typeof path === 'string' ? path.split('/') : []
    if (!parts.length || path.length > PATH_MAX || parts.some((part) => !/^[\w.-]+$/.test(part) || part === '.' || part === '..'))
      throw broken(`the path ${path} is not allowed.`)
    if (typeof file !== 'string' || !/^[\w.-]+$/.test(file) || !isSize(size) || !/^[0-9a-f]{64}$/.test(sha256)) throw broken(`the entry for ${path} is incomplete.`)
    // FAT32 does not tell capital letters apart.
    for (const name of [`path ${path.toLowerCase()}`, `file ${file}`]) {
      if (seen.has(name)) throw broken(`it has two entries for ${name}.`)
      seen.add(name)
    }
  }
  return card
}

export async function sha256(bytes) {
  const hash = await crypto.subtle.digest('SHA-256', bytes)
  return Array.from(new Uint8Array(hash), (byte) => byte.toString(16).padStart(2, '0')).join('')
}

/** Throws unless the bytes are exactly the file that the release describes. */
export async function checkPart({ file, size, sha256: expected }, bytes) {
  if (bytes.length !== size) throw new Error(`${file} has ${bytes.length} bytes instead of ${size}. Nothing was written.`)
  if ((await sha256(bytes)) !== expected) throw new Error(`${file} does not match its checksum. Nothing was written.`)
}

/**
 * The release that comes with the site, or null if there is none.
 * @returns {Promise<{version: string, date: string|null, url: string|null, manifest: object, card: object|null} | null>}
 */
export async function loadRelease(base, fetchFile = fetch) {
  const response = await fetchFile(`${base}firmware/release.json`, { cache: 'no-cache' })
  if (response.status === 404) return null
  if (!response.ok) throw new Error(`The firmware information could not be loaded (HTTP ${response.status}).`)
  const release = await response.json().catch(() => null)
  if (!release?.manifest) return null
  checkManifest(release.manifest)
  if (release.card) checkCard(release.card)
  return release
}

/** Downloads all files and checks every one of them. */
export async function downloadParts(base, manifest, fetchFile = fetch) {
  return Promise.all(
    manifest.parts.map(async (part) => {
      const response = await fetchFile(`${base}firmware/${part.file}?${part.sha256.slice(0, 12)}`)
      if (!response.ok) throw new Error(`${part.file} could not be downloaded (HTTP ${response.status}). Nothing was written.`)
      const data = new Uint8Array(await response.arrayBuffer())
      await checkPart(part, data)
      return { name: part.file, address: part.offset, data }
    }),
  )
}
