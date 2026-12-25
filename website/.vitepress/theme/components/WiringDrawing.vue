<script setup>
import { presets } from '../boards.mjs'

const { display, sd } = presets.find((entry) => entry.id === 'diy-devkitc-1').board

/** The left row of the ESP32-S3-DevKitC-1 with the USB sockets at the bottom, top to bottom. */
const HEADER = ['3V3', '3V3', 'RST', 4, 5, 6, 7, 15, 16, 17, 18, 8, 3, 46, 9, 10, 11, 12, 13, 14, '5V', 'G']
const STEP = 20
const TOP = 34
const pinY = (index) => TOP + index * STEP

const modules = [
  {
    title: 'microSD module (SPI)',
    top: 34,
    signals: [
      ['3V3', '3V3'], ['CS', sd.cs], ['CLK', sd.clk], ['MOSI', sd.mosi], ['MISO', sd.miso], ['GND', 'G'],
    ],
  },
  {
    title: 'ST7789 display',
    top: 264,
    signals: [
      ['VCC', '3V3'], ['DC', display.dc], ['CS', display.cs], ['MOSI', display.mosi], ['CLK', display.clk],
      ['BL', display.backlight], ['RST', display.reset], ['GND', 'G'],
    ],
  },
]

const POWER = { '3V3': 'power', G: 'ground' }
let lane = 0
const wires = modules.flatMap((module, block) =>
  module.signals.map(([name, target], row) => {
    const index = target === '3V3' ? block : HEADER.indexOf(target)
    // Each wire turns at its own place, so that no two lie on top of each other.
    const x = 300 + (lane++ * 11)
    return { name, target, x, from: module.top + 30 + row * STEP, to: pinY(index), kind: POWER[target] ?? 'signal' }
  }),
)
const used = new Set(wires.map((wire) => wire.to))
</script>

<template>
  <figure>
    <svg viewBox="0 0 640 500" role="img" aria-labelledby="wiring-title">
      <title id="wiring-title">Wires from the microSD module and the display to the left pin row of the ESP32-S3-DevKitC-1. The table above lists the same connections.</title>
      <g v-for="module in modules" :key="module.title">
        <rect class="part" x="20" :y="module.top" width="190" :height="module.signals.length * STEP + 24" rx="4" />
        <text class="name" x="34" :y="module.top + 20">{{ module.title }}</text>
        <text v-for="([name], row) in module.signals" :key="name" x="196" :y="module.top + 35 + row * STEP" text-anchor="end" class="pin">{{ name }}</text>
      </g>
      <rect class="part" x="500" y="14" width="120" height="462" rx="4" />
      <text v-for="(label, index) in HEADER" :key="index" x="516" :y="pinY(index) + 4" class="pin" :class="{ unused: !used.has(pinY(index)) }">{{ label }}</text>
      <text class="name" x="600" y="240" text-anchor="middle" transform="rotate(90 600 240)">ESP32-S3-DevKitC-1, left row</text>
      <g v-for="wire in wires" :key="wire.x" :class="wire.kind" class="wire">
        <path :d="`M210 ${wire.from} H${wire.x} V${wire.to} H500`" />
        <circle cx="210" :cy="wire.from" r="3.5" />
        <circle cx="500" :cy="wire.to" r="3.5" />
      </g>
    </svg>
    <figcaption>The board seen from above, with its USB sockets pointing down. Red is 3.3 V, black is ground.</figcaption>
  </figure>
</template>

<style scoped>
figure {
  margin: 24px 0;
}
svg {
  width: 100%;
  height: auto;
  border-radius: 8px;
  background: #fff;
  box-shadow: inset 0 0 0 1px var(--vp-c-divider);
}
.part {
  fill: #f1f0ed;
  stroke: #171716;
  stroke-width: 1.5;
}
text {
  fill: #171716;
  font-size: 13px;
}
.name {
  font-weight: 600;
}
.pin {
  font-family: var(--vp-font-family-mono);
}
.unused {
  fill: #767671;
}
.wire path {
  fill: none;
  stroke: #8a6100;
  stroke-width: 2;
}
.wire circle {
  fill: #8a6100;
}
.power path {
  stroke: #c02f1d;
}
.power circle {
  fill: #c02f1d;
}
.ground path {
  stroke: #171716;
}
.ground circle {
  fill: #171716;
}
figcaption {
  margin-top: 8px;
  color: var(--vp-c-text-2);
  font-size: 14px;
}
</style>
