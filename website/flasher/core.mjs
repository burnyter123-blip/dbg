const PAGE = 65536
const CHUNK = 4096
const PERIOD = 4

const BUSY = 1
const DONE = 2

const ERRORS = ['ok', 'silent', 'refused', 'wrongChip', 'locked', 'mismatch', 'misused']
const PHASES = ['resting', 'connecting', 'reading', 'erasing', 'writing', 'checking', 'restarting']

const CARD_ERRORS = ['ok', 'silent', 'refused', 'garbled', 'misused']
const CARD_KINDS = ['none', 'unreadable', 'ready']
const CARD_CHUNK = 16 * 1024
const TEXT_ROOM = 512

export class CardCoreError extends Error {
  constructor(code, problem, hasBegun = false) {
    super(problem || `The work on the card ended with “${code}”.`)
    this.code = code
    this.problem = problem
    this.hasBegun = hasBegun
  }
}

export class CoreError extends Error {
  constructor(code, detail) {
    super(`The flasher ended with “${code}” (${detail}).`)
    this.code = code
    this.detail = detail
  }
}

async function download() {
  const response = await fetch(new URL('./flasher.wasm', import.meta.url))
  if (!response.ok) throw new Error(`The flasher could not be loaded (HTTP ${response.status}).`)
  return response.arrayBuffer()
}

function createJobs(pump, busy) {
  let job = null
  let broken = null
  let timer = null

  function end(error) {
    const { resolve, reject, result } = job
    job = null
    clearInterval(timer)
    if (error) reject(error)
    else resolve(result?.())
  }

  return {
    current: () => job,
    end,

    fail(error) {
      broken ??= error
      if (job) end(broken)
    },

    run(begin, options) {
      if (broken) return Promise.reject(broken)
      if (job) return Promise.reject(new Error(busy))
      return new Promise((resolve, reject) => {
        job = { ...options, resolve, reject }
        try {
          begin()
        } catch (error) {
          job = null
          return reject(error)
        }
        timer = setInterval(pump, PERIOD)
        pump()
      })
    },
  }
}

export async function loadCore(source = download()) {
  const x = (await WebAssembly.instantiate(await source, {})).instance.exports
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
  const card = take(x.card_size())
  const cardData = take(CARD_CHUNK)
  const cardText = take(TEXT_ROOM)
  const room = top
  let isOpen = false
  let isCardOpen = false

  function text(at) {
    const memory = bytes()
    let end = at
    while (memory[end] !== 0) end++
    return new TextDecoder().decode(memory.subarray(at, end))
  }

  function words(...texts) {
    const places = []
    let at = cardText
    for (const each of texts) {
      const encoded = new TextEncoder().encode(each)
      if (encoded.includes(0) || at + encoded.length + 1 > cardText + TEXT_ROOM) throw new CardCoreError('misused', 'The name is too long.')
      bytes().set(encoded, at)
      bytes()[at + encoded.length] = 0
      places.push(at)
      at += encoded.length + 1
    }
    return places
  }

  const receiver = (receive, pump) => (data) => {
    for (let at = 0; at < data.length; at += CHUNK) {
      const piece = data.subarray(at, at + CHUNK)
      bytes().set(piece, incoming)
      receive(incoming, piece.length)
      pump()
    }
  }

  function openCard({ send }) {
    if (isCardOpen) throw new Error('The card is already in use.')
    isCardOpen = true
    x.card_init(card)

    const { current, end, fail, run } = createJobs(pump, 'The card is busy.')
    let isSending = false

    function pump() {
      const job = current()
      if (!job) return
      x.card_tick(card, Math.floor(performance.now()) >>> 0)
      const feed = job.feed
      while (feed?.piece && x.card_room(card) > 0) {
        job.hasBegun = true
        const part = feed.piece.subarray(0, Math.min(x.card_room(card), CARD_CHUNK))
        bytes().set(part, cardData)
        const taken = x.card_give(card, cardData, part.length)
        feed.piece = feed.piece.subarray(taken)
        if (!feed.piece.length) {
          feed.piece = null
          feed.wake()
        }
      }
      if (!isSending) {
        const count = x.card_send(card, cardData, CARD_CHUNK)
        if (count) {
          isSending = true
          const data = bytes().slice(cardData, cardData + count)
          Promise.resolve()
            .then(() => send(data))
            .then(() => {
              isSending = false
              pump()
            }, fail)
        }
      }
      job.onProgress?.(x.card_progress(card))
      const state = x.card_state(card)
      if (state === BUSY) return
      if (state === DONE) end(null)
      else end(new CardCoreError(CARD_ERRORS[x.card_error(card)], text(x.card_problem(card)), Boolean(job.hasBegun)))
    }

    return {
      receive: receiver((at, length) => x.card_receive(card, at, length), pump),
      fail,

      info: () =>
        run(() => x.card_info(card), {
          result: () => ({
            card: CARD_KINDS[x.card_kind(card)],
            size: Number(x.card_bytes(card)),
            locked: Boolean(x.card_is_locked(card)),
            boardProblem: text(x.card_board_problem(card)),
          }),
        }),

      askForButton: () => run(() => x.card_list(card, words('')[0], 0)),

      hash: (path, size, onProgress) =>
        run(() => x.card_hash(card, words(path)[0], size), {
          onProgress,
          result: () => {
            if (!x.card_found(card)) return { size: null }
            return { size: x.card_file_size(card) >>> 0, sha256: text(x.card_file_hash(card)) || null }
          },
        }),

      write({ path, size, sha256 }, onProgress) {
        const feed = { piece: null, wake() {} }
        let isOver = false
        const done = run(
          () => {
            const [name, hash] = words(path, sha256)
            x.card_write(card, name, size, hash)
          },
          { onProgress, feed },
        ).finally(() => {
          isOver = true
          feed.wake()
        })
        done.catch(() => {})
        return {
          done,
          async give(data) {
            if (isOver || !data.length) return
            feed.piece = data
            await new Promise((resolve) => {
              feed.wake = resolve
              pump()
            })
          },
        }
      },

      format: () => run(() => x.card_format(card)),
      finish: () => run(() => x.card_finish(card)),

      close() {
        fail(new Error('The card was closed.'))
        isCardOpen = false
      },
    }
  }

  return {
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

    openCard,

    open({ send, setBaud = async () => {}, now = () => performance.now() }) {
      if (isOpen) throw new Error('The flasher is already in use.')
      isOpen = true
      x.flasher_init(flasher)

      const { current, end, fail, run: runJob } = createJobs(pump, 'The flasher is busy.')
      let sending = Promise.resolve()
      let baud = 0

      function run(begin, options) {
        return runJob(() => {
          top = room
          begin()
        }, options)
      }

      function later(work) {
        sending = sending.then(work).catch(fail)
      }

      function pump() {
        const job = current()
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

      return {
        receive: receiver((at, length) => x.flasher_receive(flasher, at, length), pump),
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

let loading

export function sharedCore() {
  loading ??= loadCore().catch((error) => {
    loading = undefined
    throw error
  })
  return loading
}
