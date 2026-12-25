const PAGE = 65536
const CHUNK = 4096
const PERIOD = 4

const BUSY = 1
const DONE = 2

export const ERRORS = ['ok', 'silent', 'refused', 'wrongChip', 'locked', 'mismatch', 'misused']
export const PHASES = ['resting', 'connecting', 'reading', 'erasing', 'writing', 'checking', 'restarting']

export class CoreError extends Error {
  constructor(code, detail) {
    super(`The flasher ended with “${code}” (${detail}).`)
    this.code = code
    this.detail = detail
  }
}

async function instantiate(source) {
  if (source === undefined) source = fetch(new URL('./flasher.wasm', import.meta.url))
  source = await source
  if (typeof Response !== 'undefined' && source instanceof Response) {
    if (!source.ok) throw new Error(`The flasher could not be loaded (HTTP ${source.status}).`)
    source = await source.arrayBuffer()
  }
  return (await WebAssembly.instantiate(source, {})).instance.exports
}

export async function loadCore(source) {
  const x = await instantiate(source)
  const align = (value) => (value + 7) & ~7
  const start = align(x.__heap_base.value)
  let top = start

  const bytes = () => new Uint8Array(x.memory.buffer)

  function take(length) {
    const at = top
    top = align(top + length)
    const missing = top - x.memory.buffer.byteLength
    if (missing > 0) x.memory.grow(Math.ceil(missing / PAGE))
    return at
  }

  function place(data) {
    const at = take(data.length)
    bytes().set(data, at)
    return at
  }

  function within(work) {
    const before = top
    try {
      return work()
    } finally {
      top = before
    }
  }

  const flasher = take(x.flasher_size())
  const outgoing = take(CHUNK)
  const incoming = take(CHUNK)
  const room = top
  let isOpen = false

  return {
    sha256: (data) =>
      within(() => {
        const at = place(data)
        const hash = take(32)
        x.flasher_sha256(at, data.length, hash)
        return bytes().slice(hash, hash + 32)
      }),

    fitBootloader: (image, flashBytes) =>
      within(() => {
        const at = place(image)
        return x.flasher_fit_bootloader(at, image.length, flashBytes) ? bytes().slice(at, at + image.length) : null
      }),

    findBoard: (table) =>
      within(() => {
        const at = place(table)
        const found = take(8)
        if (!x.flasher_find_board(at, table.length, found, found + 4)) return null
        const view = new DataView(x.memory.buffer)
        return { offset: view.getUint32(found, true), size: view.getUint32(found + 4, true) }
      }),

    open({ send, setBaud = async () => {}, now = () => performance.now() }) {
      if (isOpen) throw new Error('The flasher is already in use.')
      isOpen = true
      x.flasher_init(flasher)

      let job = null
      let broken = null
      let sending = Promise.resolve()
      let baud = 0
      let timer = null

      function end(error, value) {
        const { resolve, reject, result } = job
        job = null
        clearInterval(timer)
        top = room
        if (error) reject(error)
        else resolve(value ?? result?.())
      }

      function fail(error) {
        broken ??= error
        if (job) end(broken)
      }

      function later(work) {
        sending = sending.then(work).catch(fail)
      }

      function pump() {
        if (!job) return
        x.flasher_tick(flasher, Math.floor(now()) >>> 0)
        for (;;) {
          const count = x.flasher_send(flasher, outgoing, CHUNK)
          if (!count) break
          const data = bytes().slice(outgoing, outgoing + count)
          later(() => send(data))
        }
        const wanted = x.flasher_baud(flasher)
        if (wanted && wanted !== baud) {
          baud = wanted
          later(() => setBaud(wanted))
        }
        job.onProgress?.({
          phase: PHASES[x.flasher_phase(flasher)],
          done: x.flasher_done(flasher),
          total: x.flasher_total(flasher),
          part: x.flasher_part(flasher),
        })
        const state = x.flasher_state(flasher)
        if (state === BUSY) return
        if (state === DONE) end(null)
        else end(new CoreError(ERRORS[x.flasher_error(flasher)], x.flasher_detail(flasher)))
      }

      function run(begin, { onProgress, result } = {}) {
        if (broken) return Promise.reject(broken)
        if (job) return Promise.reject(new Error('The flasher is busy.'))
        return new Promise((resolve, reject) => {
          job = { resolve, reject, onProgress, result }
          try {
            begin()
          } catch (error) {
            job = null
            top = room
            return reject(error)
          }
          timer = setInterval(pump, PERIOD)
          pump()
        })
      }

      return {
        receive(data) {
          for (let at = 0; at < data.length; at += CHUNK) {
            const piece = data.subarray(at, at + CHUNK)
            bytes().set(piece, incoming)
            x.flasher_receive(flasher, incoming, piece.length)
            pump()
          }
        },

        fail,

        connect(wantedBaud = 0) {
          baud = 0
          return run(() => x.flasher_connect(flasher, wantedBaud), {
            result: () => ({ flashSize: x.flasher_flash_size(flasher), isUsb: Boolean(x.flasher_is_usb(flasher)) }),
          })
        },

        read(address, length) {
          let into
          return run(
            () => {
              into = take(length)
              x.flasher_read(flasher, address, into, length)
            },
            { result: () => bytes().slice(into, into + length) },
          )
        },

        write(parts, onProgress) {
          return run(
            () => {
              for (const { address, data } of parts) {
                if (!x.flasher_add(flasher, address, place(data), data.length)) throw new Error('These are too many parts for one go.')
              }
              x.flasher_write(flasher)
            },
            { onProgress },
          )
        },

        erase: (address, length, onProgress) => run(() => x.flasher_erase(flasher, address, length), { onProgress }),

        restart: () => run(() => x.flasher_restart(flasher)),

        async close() {
          fail(new Error('The flasher was closed.'))
          isOpen = false
          await sending
        },
      }
    },
  }
}
