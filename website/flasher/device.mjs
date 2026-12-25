import { decodeBoard, encodeBoard, isUnset, withCardRequest } from './board.mjs'
import { CoreError, loadCore } from './core.mjs'
import { FLASH_MINIMUM } from './release.mjs'

const ESPRESSIF = 0x303a
const RUNNING = [0x4007, 0x4008]
const LISTED = [0x1001, 0x0009, ...RUNNING].map((usbProductId) => ({ usbVendorId: ESPRESSIF, usbProductId }))
const FASTER = 460800
const SLOWER = 115200
const BUFFER = 64 * 1024
const TABLE = { offset: 0x8000, size: 0xc00 }
const CHIPS = { 0: 'ESP32', 2: 'ESP32-S2', 5: 'ESP32-C3', 12: 'ESP32-C2', 13: 'ESP32-C6', 16: 'ESP32-H2', 18: 'ESP32-P4', 20: 'ESP32-C61', 23: 'ESP32-C5' }

class FlashError extends Error {
  constructor(title, help, { cause, isPartial = false } = {}) {
    super(help, { cause })
    this.title = title
    this.isPartial = isPartial
  }
}

export const hasWebSerial = () => typeof navigator !== 'undefined' && 'serial' in navigator

export async function choosePort({ showAll = false } = {}) {
  let port
  try {
    port = await navigator.serial.requestPort(showAll ? {} : { filters: LISTED })
  } catch (error) {
    if (error.name === 'NotFoundError') return null
    throw error
  }
  const { usbVendorId, usbProductId } = port.getInfo()
  if (usbVendorId === ESPRESSIF && RUNNING.includes(usbProductId)) {
    throw new FlashError(
      'The dongle is not in flashing mode',
      'This is the port of the running firmware. Unplug the dongle, hold BOOT, plug it in again, then release BOOT.',
    )
  }
  return port
}

function describe(error, isWriting) {
  if (error instanceof FlashError) return error
  const text = `${error?.name} ${error?.message}`
  const options = { cause: error, isPartial: isWriting }
  if (error instanceof CoreError) {
    if (error.code === 'wrongChip') {
      const name = CHIPS[error.detail]
      return new FlashError('This is not an ESP32-S3', `${name ? `The connected chip is an ${name}. ` : ''}The firmware only runs on the ESP32-S3. Nothing was written.`)
    }
    if (error.code === 'locked') {
      return new FlashError('This chip is locked', 'Its maker has turned on secure download mode, so other firmware cannot be written.')
    }
    if (error.code === 'mismatch') {
      return new FlashError('The written data is not correct', 'What was read back differs from the file. Try another USB port or cable, then repeat.', options)
    }
    if (isWriting) {
      const said = error.code === 'refused' ? `The chip refused it (code ${error.detail}).` : 'The chip stopped answering.'
      return new FlashError('Writing failed', `Bring the board into flashing mode again and repeat. ${said}`, options)
    }
  }
  if (/failed to open|already open|InvalidStateError|locked/i.test(text)) {
    return new FlashError(
      'The port is in use',
      'Close other programs and tabs that use this serial port, then try again. On Linux your user also needs access to the port, usually through the group dialout or uucp.',
      options,
    )
  }
  if (/lost|disconnected|NetworkError|not open|writable|No serial data|stream stopped/i.test(text) && isWriting) {
    return new FlashError(
      'The connection was lost while writing',
      'The board does not start in this state, but it is not damaged. Bring it into flashing mode again and repeat.',
      options,
    )
  }
  if (isWriting) return new FlashError('Writing failed', `Bring the board into flashing mode again and repeat. The tool said: ${error?.message}`, options)
  return new FlashError(
    'The board does not answer',
    'Bring it into flashing mode: unplug it, hold BOOT, plug it in, then release BOOT. Then connect again.',
    options,
  )
}

const pause = (time) => new Promise((resolve) => setTimeout(resolve, time))

async function enterFlashingMode(port) {
  await port.setSignals({ dataTerminalReady: false, requestToSend: true })
  await pause(100)
  await port.setSignals({ dataTerminalReady: true, requestToSend: false })
  await pause(50)
  await port.setSignals({ dataTerminalReady: false, requestToSend: false })
}

let loading

export async function connect(port, { log = () => {}, onLost = () => {} } = {}) {
  loading ??= loadCore()
  loading.catch(() => (loading = undefined))
  let session = null
  let reader = null
  let reading = null
  let isLost = false
  let isClosing = false

  const lose = () => {
    if (isLost || isClosing) return
    isLost = true
    session?.fail(new Error('The device has been lost.'))
    onLost()
  }

  async function listen(baudRate) {
    await port.open({ baudRate, bufferSize: BUFFER })
    reader = port.readable.getReader()
    const mine = reader
    reading = (async () => {
      try {
        for (;;) {
          const { value, done } = await mine.read()
          if (done) break
          session.receive(value)
        }
      } catch {
        if (reader === mine) lose()
      } finally {
        mine.releaseLock()
      }
    })()
  }

  async function hush() {
    const mine = reader
    reader = null
    await mine?.cancel().catch(() => {})
    await reading
    await port.close().catch(() => {})
  }

  async function send(data) {
    const writer = port.writable.getWriter()
    try {
      await writer.write(data)
    } finally {
      writer.releaseLock()
    }
  }

  async function setBaud(baudRate) {
    await hush()
    await listen(baudRate)
  }

  async function close() {
    isClosing = true
    port.removeEventListener?.('disconnect', lose)
    await session?.close().catch(() => {})
    await hush()
  }

  port.addEventListener?.('disconnect', lose)

  try {
    const core = await loading
    session = core.open({ send, setBaud })
    await listen(SLOWER)
    const isBridge = port.getInfo().usbVendorId !== ESPRESSIF
    if (isBridge) await enterFlashingMode(port)
    const { flashSize, isUsb } = await session.connect(isBridge ? FASTER : 0)
    log(`ESP32-S3 with ${flashSize / 1024 / 1024} MB of flash, ${isUsb ? 'on its own USB port' : 'behind a serial adapter'}`)
    if (flashSize < FLASH_MINIMUM) {
      throw new FlashError('The flash memory is too small', 'The firmware needs an ESP32-S3 with at least 4 MB of flash. Nothing was written.')
    }
    const partition = core.findBoard(await session.read(TABLE.offset, TABLE.size))
    const settings = partition && (await session.read(partition.offset, partition.size))

    async function write(files, { eraseAll = false, onProgress = () => {} } = {}) {
      let last = ''
      try {
        if (eraseAll) {
          log('Erasing the whole flash')
          await session.erase(0, flashSize)
        }
        await session.write(files, ({ phase, done, total, part }) => {
          const file = files[Math.min(part, files.length - 1)]
          const step = `${phase} ${file.name}`
          if (phase !== 'resting' && step !== last) log(`${step} at 0x${file.address.toString(16)}, ${file.data.length} bytes`)
          last = step
          onProgress(total ? done / total : 0, file.name)
        })
        log('Everything is written and compared')
      } catch (error) {
        log(error?.message ?? String(error))
        throw describe(error, true)
      }
    }

    const present = settings && decodeBoard(settings)
    const hasDefaults = settings !== null && isUnset(settings)

    return {
      info: {
        chip: 'ESP32-S3',
        flashSize,
        hasSettings: partition !== null,
        hasDefaults,
        hasCard: hasDefaults || Boolean(present?.sd),
        board: present,
      },
      close,

      async writeFirmware({ manifest, parts, board, fillsCard, eraseAll, onProgress }) {
        const settings = encodeBoard(board)
        const files = parts.map((part) => {
          if (part.address !== 0) return part
          const data = core.fitBootloader(part.data, flashSize)
          if (!data) throw new Error('The bootloader of this release is damaged. Nothing was written.')
          return { ...part, data }
        })
        files.push({ name: 'board settings', address: manifest.board.offset, data: fillsCard ? withCardRequest(settings) : settings })
        await write(files, { eraseAll, onProgress })
      },

      async writeSettings({ board, onProgress }) {
        if (!partition) {
          throw new FlashError('This firmware has no board settings', 'Write the firmware first. After that the settings can be changed alone.')
        }
        await write([{ name: 'board settings', address: partition.offset, data: encodeBoard(board) }], { onProgress })
      },

      async requestCard({ onProgress }) {
        await write([{ name: 'the request to fill the card', address: partition.offset, data: withCardRequest(settings) }], { onProgress })
      },

      async restart() {
        try {
          await session.restart()
        } catch {}
        await close()
      },
    }
  } catch (error) {
    log(error?.message ?? String(error))
    await close()
    throw describe(error, false)
  }
}
