import { CardCoreError, loadCore } from './core.mjs'

const ESPRESSIF = 0x303a
const DONGLE = [0x4007, 0x4008]
const CARD_PORTS = DONGLE.map((usbProductId) => ({ usbVendorId: ESPRESSIF, usbProductId }))

export const isRescue = ({ path }) => path === 'images/rescue.iso' || /^tools\/rescue(32)?-[a-z]+\.pack$/.test(path)

const BUFFER = 64 * 1024
const SILENCE = 30_000
const UNLOCK_POLL = 1000

class CardError extends Error {
  constructor(title, message, { isLost = false, isSilent = false } = {}) {
    super(message)
    this.title = title
    this.isLost = isLost
    this.isSilent = isSilent
  }
}

const lost = () =>
  new CardError(
    'The connection to the board was lost',
    'Files that were already complete stay on the card. Plug the dongle in again, without holding its button, and fill the card once more.',
    { isLost: true },
  )
const silent = () => new CardError('The board does not answer', 'Try again. If that does not help, unplug the board and start again.', { isSilent: true })

const isCardPort = (port) => {
  const { usbVendorId, usbProductId } = port.getInfo()
  return usbVendorId === ESPRESSIF && DONGLE.includes(usbProductId)
}

export async function knownCardPort() {
  return (await navigator.serial.getPorts()).find(isCardPort) ?? null
}

export async function chooseCardPort() {
  try {
    return await navigator.serial.requestPort({ filters: CARD_PORTS })
  } catch (error) {
    if (error.name === 'NotFoundError') return null
    throw error
  }
}

let loading

export async function openCard(port, { core } = {}) {
  try {
    await port.open({ baudRate: 115200, bufferSize: BUFFER })
    await port.setSignals({ dataTerminalReady: true })
  } catch (error) {
    throw new CardError(
      'The port cannot be opened',
      'Close other programs and tabs that use it, then try again. On Linux your user also needs access to the port, usually through the group dialout or uucp.',
    )
  }
  const reader = port.readable.getReader()
  const writer = port.writable.getWriter()
  let isClosed = false
  let session

  async function send(bytes) {
    let timer
    const tooLong = new Promise((_, reject) => (timer = setTimeout(() => reject(silent()), SILENCE)))
    try {
      await Promise.race([writer.write(bytes), tooLong])
    } catch (error) {
      throw error instanceof CardError ? error : lost()
    } finally {
      clearTimeout(timer)
    }
  }

  try {
    if (!core) loading ??= loadCore()
    session = (core ?? (await loading)).openCard({ send })
  } catch (error) {
    reader.releaseLock()
    writer.releaseLock()
    await port.close().catch(() => {})
    throw error
  }

  const onDisconnect = () => session.fail(lost())
  port.addEventListener('disconnect', onDisconnect)

  const reading = (async () => {
    try {
      for (;;) {
        const { value, done } = await reader.read()
        if (done) break
        session.receive(value)
      }
      if (!isClosed) session.fail(lost())
    } catch {
      if (!isClosed) session.fail(lost())
    }
  })()

  const unreadable = () => new CardError('The board sent something unreadable', 'Try again.')

  function describe(error, refused) {
    if (error instanceof CardError) return error
    if (!(error instanceof CardCoreError)) return new CardError('The card could not be filled', error?.message ?? 'Try again.')
    if (error.code === 'silent') return silent()
    if (error.code === 'refused') return refused(error)
    if (error.code === 'garbled') return unreadable()
    return new CardError('The card could not be filled', error.message)
  }

  const refusedCall = (error) => new CardError('The card could not be filled', error.problem)

  const call = (work) => work().catch((error) => Promise.reject(describe(error, refusedCall)))

  const info = () => call(() => session.info())

  async function unlock({ onLocked, every = UNLOCK_POLL } = {}) {
    let present = await info()
    if (!present.locked) return present
    await session.list('').catch((error) => {
      if (!(error instanceof CardCoreError) || error.code !== 'refused') throw describe(error, refusedCall)
    })
    for (;;) {
      present = await info()
      if (!present.locked) return present
      onLocked?.(present)
      await new Promise((resolve) => setTimeout(resolve, every))
      if (isClosed) throw lost()
    }
  }

  return {
    info,
    unlock,
    format: () => call(() => session.format()),
    hash: (path, size, onProgress) => call(() => session.hash(path, size, onProgress)),
    finish: () => call(() => session.finish()),
    list: (path = '') => call(() => session.list(path)),
    remove: (path) => call(() => session.remove(path)),

    async write({ path, size, sha256 }, content, onProgress) {
      const failed = (text) => new CardError(`${path} could not be stored`, text)
      const other = () => failed('The file on the website has another size. Reload this page.')
      const refused = (error) => (error.hasBegun || size === 0 ? failed(error.problem) : refusedCall(error))
      const writing = session.write({ path, size, sha256 }, (bytes) => onProgress(Math.min(bytes, size)))
      let over = null
      writing.done.then(
        () => (over = { error: null }),
        (error) => (over = { error }),
      )
      let sent = 0
      try {
        for await (const chunk of content) {
          if (over) break
          if (sent + chunk.length > size) throw other()
          await writing.give(chunk)
          sent += chunk.length
        }
        if (!over && sent !== size) throw other()
        await writing.done
      } catch (error) {
        if (!over) session.fail(error instanceof CardError ? error : lost())
        throw describe(over?.error ?? error, refused)
      }
    },

    async close() {
      isClosed = true
      port.removeEventListener('disconnect', onDisconnect)
      session.close()
      try {
        await port.setSignals({ dataTerminalReady: false })
      } catch {}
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

export async function fillCard(card, files, { base, onProgress, fetchFile = fetch, now = () => performance.now() }) {
  const sum = (list) => list.reduce((bytes, file) => bytes + file.size, 0)

  const different = []
  let compared = 0
  for (const file of files) {
    const report = (bytes) => onProgress({ phase: 'compare', path: file.path, done: compared + Math.min(bytes, file.size), total: sum(files), seconds: null })
    report(0)
    const present = await card.hash(file.path, file.size, report)
    if (present.size !== file.size || present.sha256 !== file.sha256) different.push(file)
    compared += file.size
  }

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
