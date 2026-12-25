import { decodeBoard, encodeBoard, isUnset, withCardRequest } from './board.mjs'
import { boardPartition, readTable, TABLE, withFlashSize } from './image.mjs'
import { FLASH_MINIMUM } from './release.mjs'

const ESPRESSIF = 0x303a
/** The dongle while its firmware runs. */
const RUNNING = [0x4007, 0x4008]
/**
 * The chip in flashing mode, as its built-in USB serial port or the USB port of its ROM. A running
 * dongle is listed too: an empty list would not tell anybody what to do.
 */
const LISTED = [0x1001, 0x0009, ...RUNNING].map((usbProductId) => ({ usbVendorId: ESPRESSIF, usbProductId }))
const FASTER = 460800

/** A problem with a title, what to do about it, and whether the flash may be half written. */
export class FlashError extends Error {
  constructor(title, help, { cause, isPartial = false } = {}) {
    super(help, { cause })
    this.title = title
    this.isPartial = isPartial
  }
}

export const hasWebSerial = () => typeof navigator !== 'undefined' && 'serial' in navigator

/** Asks which port to use. Null if the question was closed without an answer. */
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
  if (/MD5/i.test(text)) {
    return new FlashError('The written data is not correct', 'What was read back differs from the file. Try another USB port or cable, then repeat.', options)
  }
  if (isWriting) return new FlashError('Writing failed', `Bring the board into flashing mode again and repeat. The tool said: ${error?.message}`, options)
  return new FlashError(
    'The board does not answer',
    'Bring it into flashing mode: unplug it, hold BOOT, plug it in, then release BOOT. Then connect again.',
    options,
  )
}

/** Of the RTC watchdog of the ESP32-S3, as in targets/esp32s3.py of esptool. */
const WATCHDOG = { config0: 0x60008098, config1: 0x6000809c, protect: 0x600080b0, key: 0x50d83aa1 }
const FORCE_DOWNLOAD = 0x6000812c

/**
 * Starts the firmware. The usual reset over USB leaves the chip in flashing mode when the button was
 * held while plugging in, because it does not look at the button again. A watchdog does.
 */
async function restartByWatchdog(loader) {
  await loader.writeReg(FORCE_DOWNLOAD, 0, 1)
  await loader.writeReg(WATCHDOG.protect, WATCHDOG.key)
  await loader.writeReg(WATCHDOG.config1, 2000)
  await loader.writeReg(WATCHDOG.config0, ((1 << 31) | (5 << 28) | (1 << 8) | 2) >>> 0)
  await loader.writeReg(WATCHDOG.protect, 0)
  await new Promise((resolve) => setTimeout(resolve, 500))
}

const megabytes = (text) => (/^\d+MB$/.test(text ?? '') ? parseInt(text) * 1024 * 1024 : 0)

/**
 * Connects to a board and looks at it. Nothing is written to its flash.
 * @param {SerialPort} port
 * @param {{log?: (line: string) => void, onLost?: () => void}} options
 */
export async function connect(port, { log = () => {}, onLost = () => {} } = {}) {
  const { ESPLoader, Transport } = await import('esptool-js')
  const transport = new Transport(port, false)
  // The transport writes its notes to the console of the browser.
  transport.trace = () => {}
  let isLost = false
  let rejectLost
  const lost = new Promise((_, reject) => (rejectLost = reject))
  lost.catch(() => {})
  const lose = () => {
    if (isLost) return
    isLost = true
    rejectLost(new Error('The device has been lost.'))
    onLost()
  }
  transport.setDeviceLostCallback(lose)
  port.addEventListener?.('disconnect', lose)

  /** Without this, a command to an unplugged board waits for its whole timeout. */
  const orLost = (work) => Promise.race([work, lost])

  const terminal = { clean() {}, write: (text) => text.trim() && log(text.trim()), writeLine: (text) => text.trim() && log(text.trim()) }
  const loader = new ESPLoader({ transport, baudrate: FASTER, terminal })

  async function close() {
    port.removeEventListener?.('disconnect', lose)
    try {
      await transport.disconnect()
    } catch {
      // The board is already gone.
    }
  }

  try {
    const description = await orLost(loader.main())
    if (loader.chip.CHIP_NAME !== 'ESP32-S3') {
      throw new FlashError('This is not an ESP32-S3', `The connected chip is an ${loader.chip.CHIP_NAME}. The firmware only runs on the ESP32-S3. Nothing was written.`)
    }
    if (loader.secureDownloadMode) {
      throw new FlashError('This chip is locked', 'Its maker has turned on secure download mode, so other firmware cannot be written.')
    }
    const flashSize = megabytes(await orLost(loader.detectFlashSize()))
    if (flashSize < FLASH_MINIMUM) {
      throw new FlashError('The flash memory is too small', 'The firmware needs an ESP32-S3 with at least 4 MB of flash. Nothing was written.')
    }
    const partition = boardPartition(readTable(await orLost(loader.readFlash(TABLE.offset, TABLE.size))))
    const settings = partition && (await orLost(loader.readFlash(partition.offset, partition.size)))

    async function write(files, { eraseAll = false, onProgress = () => {} } = {}) {
      // esptool-js would skip the erasing without saying so.
      if (eraseAll && !loader.IS_STUB) throw new FlashError('This board cannot be erased here', 'Untick "Erase everything first" and try again.')
      const total = files.reduce((sum, file) => sum + file.data.length, 0)
      try {
        await orLost(
          loader.writeFlash({
            fileArray: files.map(({ address, data }) => ({ address, data })),
            flashMode: 'keep',
            flashFreq: 'keep',
            flashSize: 'keep',
            eraseAll,
            compress: true,
            reportProgress(index, written, size) {
              const before = files.slice(0, index).reduce((sum, file) => sum + file.data.length, 0)
              onProgress((before + files[index].data.length * (size ? written / size : 0)) / total, files[index].name)
            },
          }),
        )
      } catch (error) {
        throw describe(error, true)
      }
    }

    const present = settings && decodeBoard(settings)
    const hasDefaults = settings !== null && isUnset(settings)

    return {
      info: {
        chip: description,
        flashSize,
        /** Whether the firmware on it knows board settings. */
        hasSettings: partition !== null,
        hasDefaults,
        /** Whether its present settings have an SD card. The built-in ones do. */
        hasCard: hasDefaults || Boolean(present?.sd),
        /** Its present settings, or null if there are none that can be read. */
        board: present,
      },
      close,

      /**
       * Writes the firmware and the board settings. Paired devices stay unless everything is erased.
       * With fillsCard, the board starts to take the files for its SD card.
       */
      async writeFirmware({ manifest, parts, board, fillsCard, eraseAll, onProgress }) {
        const settings = encodeBoard(board)
        const files = await Promise.all(
          parts.map(async (part) => (part.address === 0 ? { ...part, data: await withFlashSize(part.data, flashSize) } : part)),
        )
        files.push({ name: 'board settings', address: manifest.board.offset, data: fillsCard ? withCardRequest(settings) : settings })
        await write(files, { eraseAll, onProgress })
      },

      /** Writes only the board settings, where the firmware on the device looks for them. */
      async writeSettings({ board, onProgress }) {
        if (!partition) {
          throw new FlashError('This firmware has no board settings', 'Write the firmware first. After that the settings can be changed alone.')
        }
        await write([{ name: 'board settings', address: partition.offset, data: encodeBoard(board) }], { onProgress })
      },

      /** Asks the firmware on the device to take files for its card. Its settings stay as they are. */
      async requestCard({ onProgress }) {
        await write([{ name: 'the request to fill the card', address: partition.offset, data: withCardRequest(settings) }], { onProgress })
      },

      /** Starts the firmware. Where that fails, plugging the board in again does the same. */
      async restart() {
        try {
          await orLost(restartByWatchdog(loader))
        } catch {
          // The page says what to do if the board does not start.
        }
        await close()
      },
    }
  } catch (error) {
    await close()
    throw describe(error, false)
  }
}
