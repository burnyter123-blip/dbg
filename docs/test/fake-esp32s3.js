/**
 * Runs in the page before everything else and replaces Web Serial by a simulated ESP32-S3 that
 * speaks the protocol of its ROM and of the flasher stub. So the real esptool-js is tested.
 *
 * window.fakeBoard is set by flow.mjs: {productId, chipId, sizeCode, firmware: 'board'|'old'|null,
 * settings, unplugAtBlock, isBusy, card}. fakeMd5 is offered by it as well.
 *
 * After a restart with the request in the board partition it is the firmware that fills the SD card.
 * card: {state, files: {path: text}, free, unplugAt, failAt, isForgotten, isKnown, isStuck}
 */
;(() => {
  const setup = window.fakeBoard
  if (setup.hasNoSerial) {
    delete Navigator.prototype.serial
    return
  }
  const SECTOR = 0x1000
  const flash = new Uint8Array(4 * 1024 * 1024).fill(0xff)
  flash.fill(0xab, 0x9000, 0xf000)
  const place = (offset, base64) => flash.set(Uint8Array.from(atob(base64), (c) => c.charCodeAt(0)), offset)
  if (setup.table) place(0x8000, setup.table)
  if (setup.settings) flash.set(new TextEncoder().encode(setup.settings), 0x190000)
  const seen = { eraseAll: 0, resets: 0, writes: [], calls: [], finished: 0 }
  window.fakeState = { flash, seen }

  const u32 = (bytes, at) => new DataView(bytes.buffer, bytes.byteOffset).getUint32(at, true)
  const join = (parts) => {
    const whole = new Uint8Array(parts.reduce((sum, part) => sum + part.length, 0))
    let at = 0
    for (const part of parts) {
      whole.set(part, at)
      at += part.length
    }
    return whole
  }
  const inflate = async (data) => new Uint8Array(await new Response(new Blob([data]).stream().pipeThrough(new DecompressionStream('deflate'))).arrayBuffer())
  const md5 = async (data) => {
    let text = ''
    for (let at = 0; at < data.length; at += 8192) text += String.fromCharCode(...data.subarray(at, at + 8192))
    return Uint8Array.from(await window.fakeMd5(btoa(text)))
  }

  class FakePort extends EventTarget {
    isStub = false
    blocks = 0
    registers = new Map()

    getInfo() {
      return { usbVendorId: 0x303a, usbProductId: setup.productId ?? 0x1001 }
    }

    async open() {
      if (setup.isBusy) throw new DOMException('Failed to open serial port.', 'NetworkError')
      this.frame = null
      this.readable = new ReadableStream({ start: (controller) => (this.output = controller) })
      this.writable = new WritableStream({ write: (chunk) => this.receive(chunk) })
    }

    async close() {
      this.readable = this.writable = null
    }

    async setSignals() {
      seen.resets++
    }
    async getSignals() {
      return { dataCarrierDetect: false, clearToSend: false, ringIndicator: false, dataSetReady: false }
    }

    restart() {
      ports.delete(this)
      this.isGone = true
      this.output.error(new DOMException('The device has been lost.', 'NetworkError'))
      this.dispatchEvent(new Event('disconnect'))
      if (!setup.card?.isStuck) window.startFirmware()
    }

    unplug() {
      const error = new DOMException('The device has been lost.', 'NetworkError')
      this.isGone = true
      this.output.error(error)
      this.dispatchEvent(new Event('disconnect'))
      throw error
    }

    send(bytes) {
      const out = [0xc0]
      for (const byte of bytes) {
        if (byte === 0xc0) out.push(0xdb, 0xdc)
        else if (byte === 0xdb) out.push(0xdb, 0xdd)
        else out.push(byte)
      }
      out.push(0xc0)
      this.output.enqueue(Uint8Array.from(out))
    }

    reply(op, value = 0, data = [], status = [0, 0]) {
      const packet = new Uint8Array(8 + data.length + 2)
      packet[0] = 1
      packet[1] = op
      const view = new DataView(packet.buffer)
      view.setUint16(2, data.length + 2, true)
      view.setUint32(4, value, true)
      packet.set(data, 8)
      packet.set(status, 8 + data.length)
      this.send(packet)
    }

    async receive(chunk) {
      if (this.isGone) throw new DOMException('The device has been lost.', 'NetworkError')
      for (const byte of chunk) {
        if (byte === 0xc0) {
          const frame = this.frame
          this.frame = []
          if (frame?.length) {
            this.frame = null
            await this.handle(Uint8Array.from(frame))
          }
        } else if (this.frame) {
          const last = this.frame.length - 1
          if (this.frame[last] === 0xdb && (byte === 0xdc || byte === 0xdd) && !this.isEscaped) this.frame[last] = byte === 0xdc ? 0xc0 : 0xdb
          else this.frame.push(byte)
          this.isEscaped = byte === 0xdd && this.frame.at(-1) === 0xdb
        }
      }
    }

    async handle(frame) {
      // While the flash is read, the confirmations have no header.
      if (this.reading) return this.readOn(frame)
      const op = frame[1]
      const data = frame.subarray(8)
      switch (op) {
        case 0x08: // sync
          for (let i = 0; i < 8; i++) this.reply(op, this.isStub ? 0 : 0x20120707)
          return
        case 0x14: { // security info
          const info = new Uint8Array(20)
          new DataView(info.buffer).setUint32(12, setup.chipId ?? 9, true)
          return this.reply(op, 0, info)
        }
        case 0x0a: // read a register
          return this.reply(op, u32(data, 0) === 0x60002058 ? ((setup.sizeCode ?? 0x18) << 16) | 0x4020 : (this.registers.get(u32(data, 0)) ?? 0))
        case 0x09: // write a register
          if (u32(data, 0) !== 0x60002000) this.registers.set(u32(data, 0), u32(data, 4))
          this.reply(op)
          // The watchdog, unlocked and switched on.
          if (u32(data, 0) === 0x60008098 && u32(data, 4) >>> 31 && this.registers.get(0x600080b0) === 0x50d83aa1) this.restart()
          return
        case 0x06: // start what is in the memory
          this.reply(op)
          this.isStub = true
          return this.send(new TextEncoder().encode('OHAI'))
        case 0x10: { // begin compressed data
          this.write = { size: u32(data, 0), count: u32(data, 4), offset: u32(data, 12), parts: [] }
          return this.reply(op)
        }
        case 0x11: { // compressed data
          if (this.blocks++ === setup.unplugAtBlock) this.unplug()
          this.write.parts.push(data.slice(16))
          if (this.write.parts.length === this.write.count) {
            const { offset, size, parts } = this.write
            const content = await inflate(join(parts))
            if (content.length < size) throw new Error('short data')
            flash.fill(0xff, offset, Math.ceil((offset + content.length) / SECTOR) * SECTOR)
            flash.set(content, offset)
            seen.writes.push([offset, content.length])
          }
          if (setup.isSlow) await new Promise((done) => setTimeout(done, 60))
          return this.reply(op)
        }
        case 0x13: { // MD5
          const digest = await md5(flash.subarray(u32(data, 0), u32(data, 0) + u32(data, 4)))
          if (setup.hasBadFlash) digest[0] ^= 1
          return this.reply(op, 0, digest)
        }
        case 0xd0: // erase everything
          seen.eraseAll++
          flash.fill(0xff)
          return this.reply(op)
        case 0xd2: // read the flash
          this.reply(op)
          this.reading = { start: u32(data, 0), size: u32(data, 4), block: u32(data, 8), sent: 0 }
          return this.sendBlock()
        default: // everything else needs no more than an answer
          return this.reply(op)
      }
    }

    sendBlock() {
      const { start, size, block, sent } = this.reading
      const end = Math.min(sent + block, size)
      this.send(flash.subarray(start + sent, start + end))
      this.reading.sent = end
    }

    async readOn(frame) {
      const { start, size } = this.reading
      if (u32(frame, 0) < size) return this.sendBlock()
      this.reading = null
      this.send(await md5(flash.subarray(start, start + size)))
    }
  }

  /** The firmware in card setup, written from the contract and not from the firmware's code. */
  class CardPort extends EventTarget {
    getInfo() {
      return { usbVendorId: 0x303a, usbProductId: 0x4012 }
    }

    async open() {
      if (this.isGone) throw new DOMException('Failed to open serial port.', 'NetworkError')
      this.input = new Uint8Array(0)
      this.file = null
      this.readable = new ReadableStream({ start: (controller) => (this.output = controller) })
      this.writable = new WritableStream({ write: (chunk) => this.receive(chunk) })
    }

    async close() {
      if (this.readable?.locked || this.writable?.locked) throw new Error('a stream is still locked')
      this.readable = this.writable = null
    }

    async setSignals({ dataTerminalReady }) {
      this.isOpen = dataTerminalReady
      // What is left of a connection that was given up.
      if (this.isOpen) this.send({ event: 'progress', bytes: 1 })
    }

    leave() {
      ports.delete(this)
      this.isGone = true
      this.output.error(new DOMException('The device has been lost.', 'NetworkError'))
      this.dispatchEvent(new Event('disconnect'))
    }

    send(message) {
      const text = new TextEncoder().encode(JSON.stringify(message))
      const bytes = join([Uint8Array.of(text.length >> 8, text.length & 0xff), text])
      // In two parts, as USB may do it.
      this.output.enqueue(bytes.slice(0, 5))
      this.output.enqueue(bytes.slice(5))
    }

    async receive(chunk) {
      if (!this.isOpen) return
      this.input = join([this.input, chunk])
      for (;;) {
        if (this.file) {
          if (!(await this.store())) return
          continue
        }
        const length = (this.input[0] << 8) | this.input[1]
        if (this.input.length < 2 || this.input.length < 2 + length) return
        const request = JSON.parse(new TextDecoder().decode(this.input.subarray(2, 2 + length)))
        this.input = this.input.slice(2 + length)
        await this.answer(request)
      }
    }

    async answer({ id, method, params }) {
      seen.calls.push(method === 'hash' || method === 'write' ? `${method} ${params.path}` : method)
      const done = (result = {}) => this.send({ id, result })
      const data = stored.get(params.path)
      switch (method) {
        case 'info':
          return done({ firmware: '0.1.0', board: 'Test', card: card.state, size: 16e9, free: card.free ?? 15e9 })
        case 'format':
          stored.clear()
          card.state = 'ready'
          card.free = 15e9
          return done()
        case 'hash':
          this.send({ event: 'progress', bytes: 1 })
          return done(data ? { size: data.length, sha256: await sha256(data) } : { size: null })
        case 'write':
          if (params.size > (card.free ?? 15e9)) return this.send({ id, error: 'There is not enough space on the card.' })
          this.file = { ...params, parts: [], length: 0 }
          return done()
        case 'finish':
          done()
          seen.finished++
          setTimeout(() => this.leave(), 50)
      }
    }

    /** True when the file is complete. */
    async store() {
      const { path, size, sha256: expected, parts } = this.file
      const part = this.input.slice(0, size - this.file.length)
      if (!part.length) return false
      this.input = this.input.slice(part.length)
      parts.push(part)
      this.file.length += part.length
      if (card.isSlow) await new Promise((resolve) => setTimeout(resolve, card.isSlow))
      if (path === card.unplugAt) {
        this.leave()
        throw new DOMException('The device has been lost.', 'NetworkError')
      }
      if (path === card.failAt && !this.file.hasFailed) {
        this.file.hasFailed = true
        card.failAt = null
        this.send({ event: 'failed', error: 'The card cannot be written.' })
      }
      if (!this.file.hasFailed) this.send({ event: 'progress', bytes: this.file.length })
      if (this.file.length < size) return false
      if (!this.file.hasFailed) {
        const data = join(parts)
        if ((await sha256(data)) === expected) {
          stored.set(path, data)
          this.send({ event: 'written', path })
        } else this.send({ event: 'failed', error: 'The file did not arrive correctly.' })
      }
      this.file = null
      return true
    }
  }

  const sha256 = async (data) => Array.from(new Uint8Array(await crypto.subtle.digest('SHA-256', data)), (byte) => byte.toString(16).padStart(2, '0')).join('')
  const card = { state: 'ready', ...setup.card }
  const stored = new Map(Object.entries(card.files ?? {}).map(([path, base64]) => [path, Uint8Array.from(atob(base64), (c) => c.charCodeAt(0))]))
  Object.assign(window.fakeState, { card, stored })

  /** Starts as the board does when it gets power without the button. */
  window.startFirmware = () => {
    const request = flash.subarray(0x190000 + 3072, 0x190000 + 3076)
    if (new TextDecoder().decode(request) !== 'CARD') return
    request.fill(0)
    ports.add(new CardPort())
  }

  const ports = new Set([new FakePort()])
  /** Unplugged and plugged in again with the button held. */
  window.startFlashingMode = () => {
    ports.clear()
    ports.add(new FakePort())
  }
  const serial = {
    addEventListener() {},
    removeEventListener() {},
    async getPorts() {
      return card.isKnown ? [...ports].filter((port) => port instanceof CardPort) : []
    },
    async requestPort({ filters } = {}) {
      const isListed = (port) => !filters || filters.some((filter) => filter.usbProductId === port.getInfo().usbProductId)
      const port = [...ports].find(isListed)
      const isCancelled = setup.isCancelled || (port instanceof CardPort && card.cancelOnce)
      if (port instanceof CardPort) card.cancelOnce = false
      if (!port || isCancelled) throw new DOMException('No port selected by the user.', 'NotFoundError')
      return port
    },
  }
  Object.defineProperty(Navigator.prototype, 'serial', { configurable: true, get: () => serial })
})()
