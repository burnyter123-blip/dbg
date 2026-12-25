<script setup>
import { withBase } from 'vitepress'
import { boards, TESTED, UNTESTED } from '../boards.mjs'
import DeviceScreen from './DeviceScreen.vue'
import Screenshot from './Screenshot.vue'

const FEATURES = [
  ['Screen', 'Watch the screen of the PC and click on it.'],
  ['Terminal', 'Keep a shell open, or run single commands and see how they ended.'],
  ['Files', 'View, edit, upload and download files.'],
  ['Keyboard and mouse', 'The dongle is a USB keyboard and mouse, so this also works in the BIOS and at the login screen.'],
  ['Actions', 'Run common repairs with a few questions, or write your own in YAML.'],
  ['Assistant', 'Describe the problem and let Claude, ChatGPT or your own model look for the cause. You see every command it runs.'],
  ['Rescue system', 'Start a PC whose system is broken from the dongle, and check its disks, memory and network.'],
]
</script>

<template>
  <div class="home">
    <header class="hero">
      <div class="inner">
        <div class="words">
          <h1>Fix the PC<br />from your phone</h1>
          <p>Plug in the dongle and get the screen, terminal, files, keyboard and mouse of the PC.</p>
          <div class="buttons">
            <a class="button primary" :href="withBase('/flash')">Flash your device</a>
            <a class="button" :href="withBase('/guide/getting-started')">Getting started</a>
          </div>
        </div>
        <div class="phones">
          <Screenshot name="phone-terminal" alt="The app on a phone: a PowerShell session that starts the print spooler again" is-phone is-eager />
          <Screenshot name="phone-home" alt="The app on a phone: the connected PC with screen, terminal, files, keyboard and mouse" is-phone is-eager />
        </div>
      </div>
    </header>

    <section class="inner way" aria-labelledby="way">
      <h2 id="way">No network needed on the PC</h2>
      <ol>
        <li><strong>The PC</strong><span>runs a small program from the drive of the dongle. Nothing is installed.</span></li>
        <li><strong>The dongle</strong><span>sits in a USB port. It is a keyboard, a mouse, a drive and a serial port.</span></li>
        <li><strong>Your phone</strong><span>or Linux computer connects to the dongle over Bluetooth.</span></li>
      </ol>
    </section>

    <section class="inner features" aria-labelledby="features">
      <h2 id="features">What you can do</h2>
      <dl>
        <div v-for="[name, text] in FEATURES" :key="name">
          <dt>{{ name }}</dt>
          <dd>{{ text }}</dd>
        </div>
      </dl>
      <Screenshot name="desktop" alt="The app on Linux: a terminal on the PC, and the assistant next to it, which has found that the print spooler was stopped" />
    </section>

    <section class="open" aria-labelledby="open">
      <div class="inner">
        <DeviceScreen />
        <div>
          <h2 id="open">The person at the PC sees it</h2>
          <p>
            The dongle shows when keys are pressed and when the mouse moves. On the PC, a window lists what is being done,
            and closing it ends the session. Windows still asks the person at the PC before a program gets administrator rights.
          </p>
          <p>It is made for support on computers that you own or are allowed to maintain.</p>
          <a :href="withBase('/guide/security')">How the connection is protected</a>
        </div>
      </div>
    </section>

    <section class="inner hardware" aria-labelledby="hardware">
      <h2 id="hardware">Choose a board</h2>
      <p>The firmware runs on boards with an ESP32-S3. You write it from this website, and choose your board while doing so.</p>
      <ul>
        <li v-for="entry in boards" :key="entry.id">
          <a :href="withBase(`/hardware/#${entry.id}`)">
            <span class="picture"><img :src="withBase(`/boards/${entry.picture.file}`)" alt="" loading="lazy" /></span>
            <strong>{{ entry.board.name }}</strong>
          </a>
          <span>{{ entry.facts.Display }} pixels. {{ entry.tested ? TESTED : UNTESTED }}.</span>
        </li>
      </ul>
      <p>Another board? <a :href="withBase('/hardware/build-your-own')">Set its pins yourself</a>.</p>
    </section>
  </div>
</template>

<style scoped>
.inner {
  max-width: 1200px;
  margin-inline: auto;
  padding-inline: 24px;
}
h1,
h2 {
  font-weight: 600;
  letter-spacing: -0.03em;
  text-wrap: balance;
}
h1 {
  font-size: clamp(42px, 5.6vw, 78px);
  line-height: 1.02;
  letter-spacing: -0.045em;
}
h2 {
  font-size: clamp(28px, 3.4vw, 40px);
  line-height: 1.15;
}
section {
  padding-top: 96px;
}
a:not(.button) {
  color: var(--vp-c-text-1);
  text-decoration: underline;
  text-decoration-color: var(--brand-yellow);
  text-decoration-thickness: 2px;
  text-underline-offset: 4px;
}

.hero {
  overflow: hidden;
  background: var(--brand-yellow);
  color: var(--brand-ink);
}
.dark .hero {
  background: var(--brand-ink-raised);
  color: var(--brand-paper);
}
.hero .inner {
  display: grid;
  grid-template-columns: 1fr 516px;
  align-items: center;
  gap: 40px;
  height: 620px;
}
.hero p {
  max-width: 26em;
  margin: 24px 0 32px;
  font-size: 21px;
  line-height: 1.45;
}
.phones {
  display: flex;
  gap: 20px;
  align-self: start;
  align-items: flex-start;
}
.phones > * {
  flex: 0 0 248px;
  margin-top: 72px;
}
.phones > :first-child {
  order: 2;
  margin-top: 192px;
}

.buttons {
  display: flex;
  flex-wrap: wrap;
  gap: 12px;
}
.button {
  padding: 13px 22px;
  border-radius: 8px;
  box-shadow: inset 0 0 0 1.5px currentColor;
  font-weight: 600;
  transition: background-color 0.15s, color 0.15s;
}
.button.primary {
  background: var(--brand-ink);
  color: var(--brand-paper);
  box-shadow: none;
}
.button.primary:hover {
  background: #3a3a37;
}
.button:not(.primary):hover {
  background: rgb(23 23 22 / 10%);
}
.dark .button.primary {
  background: var(--brand-yellow);
  color: var(--brand-ink);
}
.dark .button.primary:hover {
  background: #ffd667;
}
.dark .button:not(.primary):hover {
  background: rgb(250 250 249 / 10%);
}
.hero .button:focus-visible {
  outline-color: currentColor;
}
.dark .hero .button.primary:focus-visible {
  outline-color: var(--brand-paper);
}
.hero .button.primary:focus-visible {
  outline-color: var(--brand-ink);
}

.way ol {
  display: grid;
  grid-template-columns: repeat(3, 1fr);
  margin-top: 36px;
}
.way li {
  position: relative;
  padding: 28px 32px 0 0;
}
.way li::before {
  content: '';
  position: absolute;
  z-index: 1;
  top: -6px;
  left: 0;
  width: 13px;
  height: 13px;
  border-radius: 50%;
  background: var(--vp-c-text-1);
}
.way li:not(:last-child)::after {
  content: '';
  position: absolute;
  top: -1px;
  left: 0;
  width: 100%;
  border-top: 3px solid var(--brand-yellow);
}
.way li:nth-child(2)::after {
  border-top-style: dashed;
}
.way strong,
.way span {
  display: block;
}
.way strong {
  font-size: 19px;
  font-weight: 600;
}
.way span,
dd,
.hardware li > span {
  color: var(--vp-c-text-2);
}

.features {
  display: grid;
  grid-template-columns: minmax(0, 5fr) minmax(0, 7fr);
  gap: 32px 64px;
}
.features h2 {
  grid-column: 1 / -1;
}
.features dl > div {
  padding: 13px 0;
  border-top: 1px solid var(--vp-c-divider);
}
.features dd {
  margin: 0;
}
.features dt {
  font-weight: 600;
}
.features .screenshot {
  position: sticky;
  top: 96px;
  align-self: start;
}

.open {
  margin-top: 96px;
  padding: 80px 0;
  background: var(--vp-c-bg-alt);
}
.open .inner {
  display: grid;
  grid-template-columns: 460px 1fr;
  align-items: center;
  gap: 72px;
}
.open p {
  max-width: 36em;
  margin: 16px 0;
}

.hardware {
  padding-bottom: 112px;
}
.hardware > p {
  margin-top: 12px;
}
.hardware ul {
  display: grid;
  grid-template-columns: repeat(3, 1fr);
  gap: 32px;
  margin: 32px 0;
}
.hardware li a,
.hardware li a strong {
  display: block;
}
.hardware li a {
  text-decoration: none;
}
.hardware li a:hover strong {
  text-decoration: underline;
  text-decoration-color: var(--brand-yellow);
  text-decoration-thickness: 2px;
}
.hardware strong {
  margin-top: 14px;
  font-weight: 600;
}
.picture {
  display: grid;
  place-items: center;
  height: 260px;
  border-radius: 8px;
  background: #fff;
  box-shadow: inset 0 0 0 1px var(--vp-c-divider);
}
.picture img {
  max-width: 80%;
  max-height: 212px;
}

@media (max-width: 960px) {
  section {
    padding-top: 72px;
  }
  .hero .inner {
    grid-template-columns: minmax(0, 1fr);
    height: auto;
    padding-top: 56px;
  }
  .phones {
    height: 320px;
    overflow: hidden;
  }
  .phones > *,
  .phones > :first-child {
    flex: 0 1 260px;
    margin-top: 0;
  }
  .phones > :first-child {
    margin-top: 48px;
  }
  .button {
    padding-inline: 18px;
  }
  .features,
  .open .inner {
    grid-template-columns: minmax(0, 1fr);
    gap: 32px;
  }
  .features .screenshot {
    position: static;
  }
  .open {
    margin-top: 72px;
    padding: 56px 0;
  }
}
@media (max-width: 680px) {
  .way ol,
  .hardware ul {
    grid-template-columns: 1fr;
  }
  .way ol {
    margin-top: 24px;
  }
  .way li {
    padding: 0 0 28px 32px;
  }
  .way li::before {
    top: 6px;
  }
  .way li:not(:last-child)::after {
    top: 12px;
    left: 5px;
    width: 0;
    height: 100%;
    border-top: 0;
    border-left: 3px solid var(--brand-yellow);
  }
  .way li:nth-child(2)::after {
    border-left-style: dashed;
  }
  .hardware ul {
    gap: 28px;
  }
  .picture {
    height: 200px;
  }
  .picture img {
    max-height: 168px;
  }
}
</style>
