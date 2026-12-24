/**
 * Fills the SD card in the board. After it was asked to (encodeBoard, withCardRequest), the firmware
 * starts once as a serial port that takes files: messages are a length of two bytes and JSON, and
 * the content of a file follows its "write" as it is.
 */

export const CARD_PORT = { usbVendorId: 0x303a, usbProductId: 0x4012 }

/** Large, and only needed to start a PC that does not start by itself. */
export const RESCUE = 'images/rescue.img'

const BUFFER = 64 * 1024
const PIECE = 16 * 1024
/** The device says something at least every second while it works. */
const SILENCE = 30_000
const FORMAT_TIME = 120_000

/** What went wrong with the card. isLost: only a new start of the board helps. */
export class CardError extends Error {
  constructor(title, message, { isLost = false } = {}) {
    super(message)
    this.title = title
    this.isLost = isLost
  }
}

const lost = () =>
  new CardError(
    'The connection to the board was lost',
    'Files that were already complete stay on the card. Bring the board into flashing mode again and choose “Only the SD card”.',
    { isLost: true },
  )
const silent = () => new CardError('The board does not answer', 'Try again. If that does not help, unplug the board and start again.')

const isCardPort = (port) => {
  const { usbVendorId, usbProductId } = port.getInfo()
  return usbVendorId === CARD_PORT.usbVendorId && usbProductId === CARD_PORT.usbProductId
}

/** The port, if the browser still has the permission from an earlier time. */
export async function knownCardPort() {
  return (await navigator.serial.getPorts()).find(isCardPort) ?? null
}

/** Asks for the port. Needs a click. Null if the question was closed without an answer. */
export async function chooseCardPort() {
  try {
    return await navigator.serial.requestPort({ filters: [CARD_PORT] })
  } catch (error) {
    if (error.name === 'NotFoundError') return null
    throw error
  }
}

/** One conversation with the device. Closing and opening again always leads to a clean start. */
export async function openCard(port) {
  try {
    await port.open({ baudRate: 115200, bufferSize: BUFFER })
    // The device takes this as the beginning.
    await port.setSignals({ dataTerminalReady: true })
  } catch (error) {
    throw new CardError(
      'The port cannot be opened',
      'Close other programs and tabs that use it, then try again. On Linux your user also needs access to the port, usually through the group dialout or uucp.',
    )
  }
  const reader = port.readable.getReader()
  const writer = port.writable.getWriter()
  const messages = []
  let wake = () => {}
  let failure = null
  let isClosed = false
  let lastId = 0

  const fail = (error) => {
    failure ??= error
    wake()
  }
  const onDisconnect = () => fail(lost())
  port.addEventListener('disconnect', onDisconnect)

  const reading = (async () => {
    let buffer = new Uint8Array(0)
    try {
      for (;;) {
        const { value, done } = await reader.read()
        if (done) break
        const joined = new Uint8Array(buffer.length + value.length)
        joined.set(buffer)
        joined.set(value, buffer.length)
        buffer = joined
        while (buffer.length >= 2) {
          const end = 2 + (buffer[0] << 8) + buffer[1]
          if (buffer.length < end) break
          messages.push(JSON.parse(new TextDecoder().decode(buffer.subarray(2, end))))
          buffer = buffer.slice(end)
          wake()
        }
      }
      if (!isClosed) fail(lost())
    } catch (error) {
      if (!isClosed) fail(error instanceof SyntaxError ? new CardError('The board sent something unreadable', 'Try again.') : lost())
    }
  })()

  async function next(time = SILENCE) {
    const end = Date.now() + time
    while (!messages.length) {
      if (failure) throw failure
      const left = end - Date.now()
      if (left <= 0) throw silent()
      await new Promise((resolve) => {
        const timer = setTimeout(resolve, left)
        wake = () => {
          clearTimeout(timer)
          resolve()
        }
      })
    }
    return messages.shift()
  }

  /** A write ends when the device takes the data, so it is as fast as the card. */
  async function send(bytes) {
    let timer
    const tooLong = new Promise((_, reject) => (timer = setTimeout(() => reject(silent()), SILENCE)))
    try {
      await Promise.race([writer.write(bytes), tooLong])
    } catch (error) {
      throw failure ?? (error instanceof CardError ? error : lost())
    } finally {
      clearTimeout(timer)
    }
  }

  async function call(method, params = {}, { time, onProgress } = {}) {
    const id = ++lastId
    const text = new TextEncoder().encode(JSON.stringify({ id, method, params }))
    const message = new Uint8Array(2 + text.length)
    message.set([text.length >> 8, text.length & 0xff])
    message.set(text, 2)
    await send(message)
    for (;;) {
      const answer = await next(time)
      if (answer.event === 'progress') onProgress?.(answer.bytes)
      if (answer.id === undefined) continue
      if (answer.error !== undefined) throw new CardError('The card could not be filled', answer.error)
      return answer.result
    }
  }

  return {
    info: () => call('info'),
    format: () => call('format', {}, { time: FORMAT_TIME }),
    hash: (path, onProgress) => call('hash', { path }, { onProgress }),
    finish: () => call('finish'),

    /**
     * Stores a file. Its content comes in pieces from `content`, so that it is never in memory as a
     * whole. The device compares the checksum before it replaces an older file.
     */
    async write({ path, size, sha256 }, content, onProgress) {
      await call('write', { path, size, sha256 })
      const failed = (text) => new CardError(`${path} could not be stored`, text)
      const handle = (message) => {
        if (message.event === 'progress') onProgress(Math.min(message.bytes, size))
        if (message.event === 'failed') throw failed(message.error)
        if (message.event === 'written') isWritten = true
      }
      // May already come while the last piece is on its way.
      let isWritten = false
      let sent = 0
      for await (const chunk of content) {
        if (sent + chunk.length > size) throw failed('The file on the website has another size. Reload this page.')
        for (let at = 0; at < chunk.length; at += PIECE) {
          await send(chunk.subarray(at, at + PIECE))
          while (messages.length) handle(messages.shift())
        }
        sent += chunk.length
      }
      if (sent !== size) throw failed('The file on the website has another size. Reload this page.')
      while (!isWritten) handle(await next())
    },

    async close() {
      isClosed = true
      port.removeEventListener('disconnect', onDisconnect)
      try {
        // Whatever the device still does with this conversation ends here.
        await port.setSignals({ dataTerminalReady: false })
      } catch {
        // The board is gone.
      }
      await Promise.allSettled([reader.cancel(), writer.abort()])
      await reading
      reader.releaseLock()
      writer.releaseLock()
      await port.close().catch(() => {})
    },
  }
}

async function* download(base, { file, size, sha256 }, fetchFile) {
  const changed = () => new CardError('A file is missing on the website', `${file} could not be loaded. The website may have changed: reload this page and try again.`)
  const response = await fetchFile(`${base}firmware/${file}?${sha256.slice(0, 12)}`).catch(() => null)
  if (!response?.ok) throw changed()
  // Before the device waits for a file that will never come.
  yield null
  const reader = response.body.getReader()
  try {
    for (;;) {
      const { value, done } = await reader.read()
      if (done) return
      yield value
    }
  } catch {
    throw new CardError('The download was interrupted', `${file} did not arrive completely. Check your internet connection and try again.`)
  } finally {
    reader.cancel().catch(() => {})
  }
}

/** How long the rest takes at the speed measured so far. Null while it is too early to tell. */
export function remainingSeconds(startedAt, now, done, total) {
  const seconds = (now - startedAt) / 1000
  if (seconds < 3 || done <= 0) return null
  return ((total - done) * seconds) / done
}

export function describeTime(seconds) {
  if (seconds === null) return ''
  if (seconds < 60) return 'less than a minute left'
  const minutes = Math.ceil(seconds / 60)
  return `about ${minutes} minutes left`
}

/**
 * Compares the files with those on the card and sends the ones that differ.
 * onProgress gets {phase: 'compare'|'write'|'check', path, done, total, seconds}.
 * @returns {Promise<{written: number, unchanged: number}>}
 */
export async function fillCard(card, files, { base, onProgress, fetchFile = fetch, now = () => performance.now() }) {
  const sum = (list) => list.reduce((bytes, file) => bytes + file.size, 0)

  const different = []
  let compared = 0
  for (const file of files) {
    const report = (bytes) => onProgress({ phase: 'compare', path: file.path, done: compared + Math.min(bytes, file.size), total: sum(files), seconds: null })
    report(0)
    const present = await card.hash(file.path, report)
    if (present.size !== file.size || present.sha256 !== file.sha256) different.push(file)
    compared += file.size
  }

  // Small ones first: the agent is then there even if somebody has no patience for the large one.
  different.sort((a, b) => a.size - b.size)
  const total = sum(different)
  const startedAt = now()
  let done = 0
  for (const file of different) {
    const report = (bytes) =>
      onProgress({
        phase: bytes < file.size ? 'write' : 'check',
        path: file.path,
        done: done + bytes,
        total,
        seconds: remainingSeconds(startedAt, now(), done + bytes, total),
      })
    report(0)
    const content = download(base, file, fetchFile)
    try {
      await content.next()
      await card.write(file, content, report)
    } finally {
      await content.return()
    }
    done += file.size
  }
  return { written: different.length, unchanged: files.length - different.length }
}
