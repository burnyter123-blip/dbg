<script setup>
import { withBase } from 'vitepress'
import { computed, nextTick, onBeforeUnmount, onMounted, ref, shallowRef } from 'vue'
import { checkBoard, listPins } from '../../../flasher/board.mjs'
import { choosePort, connect, hasWebSerial } from '../../../flasher/device.mjs'
import { RESCUE } from '../../../flasher/card.mjs'
import { downloadParts, loadRelease } from '../../../flasher/release.mjs'
import { repository } from '../../../site.config.mjs'
import { boards, TESTED, UNTESTED } from '../boards.mjs'
import BoardForm from './BoardForm.vue'
import CardSetup from './CardSetup.vue'

const STEPS = ['Board', 'Pins', 'Connect', 'Write', 'Card', 'Done']
const CUSTOM = 'custom'

const step = ref(0)
const heading = ref()
const problemBox = ref()

const isSupported = hasWebSerial()
const release = shallowRef(null)
const releaseState = ref('loading')

const chosen = ref(boards[0].id)
const entry = computed(() => boards.find((candidate) => candidate.id === chosen.value))
const board = ref(structuredClone(boards[0].board))
const isEditing = ref(false)
const pins = computed(() => listPins(board.value))

const device = shallowRef(null)
const isBusy = ref(false)
const problem = shallowRef(null)
const log = ref([])

const target = ref('firmware')
const eraseAll = ref(false)
const wantsCard = ref(true)
const wantsRescue = ref(true)
const eraseCard = ref(false)
const isWriting = ref(false)
const progress = ref(0)
const activity = ref('')
const written = ref('')
const cardResult = ref(null)
const hasForgottenDevices = ref(false)

const megabytes = (files) => Math.ceil(files.reduce((sum, file) => sum + file.size, 0) / 1e6)
const allCardFiles = computed(() => release.value?.card?.files ?? [])
const cardFiles = computed(() => allCardFiles.value.filter((file) => wantsRescue.value || file.path !== RESCUE))
/** Whether this board gets its card filled when the firmware is written. */
const canFillCard = computed(() => allCardFiles.value.length > 0 && Boolean(board.value.sd))
const fillsCard = computed(() => target.value === 'card' || (target.value === 'firmware' && canFillCard.value && wantsCard.value))
const cardOnlyProblem = computed(() => {
  if (!allCardFiles.value.length) return 'This release has no files for the card.'
  if (!device.value?.info.hasSettings) return 'Not possible: the board has no firmware that can fill it.'
  return device.value.info.hasCard ? '' : 'Not possible: the settings on the board have no SD card.'
})

const date = computed(() => (release.value?.date ? new Date(release.value.date).toLocaleDateString('en-GB', { dateStyle: 'long' }) : ''))
const flashingHelp = computed(() => entry.value?.flashing ?? 'Hold BOOT while you plug the board in. If it is already plugged in and has a RESET button, hold BOOT, press RESET, then release BOOT.')

onMounted(async () => {
  try {
    release.value = await loadRelease(import.meta.env.BASE_URL)
    releaseState.value = release.value ? 'ready' : 'none'
  } catch (error) {
    releaseState.value = 'failed'
    problem.value = { title: 'The firmware cannot be loaded', message: error.message }
  }
})
const warnBeforeLeaving = (event) => event.preventDefault()
onBeforeUnmount(() => {
  removeEventListener('beforeunload', warnBeforeLeaving)
  device.value?.close()
})

async function go(next) {
  problem.value = null
  step.value = next
  await nextTick()
  heading.value?.focus()
  heading.value?.scrollIntoView({ block: 'nearest' })
}

async function fail(error) {
  problem.value = error.title ? error : { title: 'This did not work', message: error.message }
  await nextTick()
  problemBox.value?.focus()
}

function choose() {
  isEditing.value = chosen.value === CUSTOM
  // Custom settings stay when somebody goes back and forth.
  if (!isEditing.value) board.value = structuredClone(entry.value.board)
  go(1)
}
function editPins() {
  chosen.value = CUSTOM
  isEditing.value = true
}

async function disconnect() {
  const old = device.value
  device.value = null
  await old?.close()
}

async function openPort(showAll) {
  problem.value = null
  isBusy.value = true
  log.value = []
  try {
    await disconnect()
    const port = await choosePort({ showAll })
    if (!port) return
    device.value = await connect(port, {
      log: (line) => log.value.push(line),
      onLost() {
        if (isWriting.value || step.value !== 3 || !device.value) return
        device.value = null
        go(2).then(() => fail({ title: 'The board was unplugged', message: 'Nothing was written. Bring it into flashing mode and connect again.' }))
      },
    })
    if (target.value !== 'card' || cardOnlyProblem.value) target.value = release.value ? 'firmware' : 'settings'
    eraseAll.value = false
    go(3)
  } catch (error) {
    fail(error)
  } finally {
    isBusy.value = false
  }
}

async function write() {
  problem.value = null
  isWriting.value = true
  progress.value = 0
  addEventListener('beforeunload', warnBeforeLeaving)
  const onProgress = (share, name) => {
    progress.value = share
    activity.value = `Writing ${name}`
  }
  try {
    // A copy, so that nothing can change while it is written.
    const settings = JSON.parse(JSON.stringify(board.value))
    if (target.value === 'firmware') {
      const { manifest } = release.value
      activity.value = 'Checking the files'
      const parts = await downloadParts(import.meta.env.BASE_URL, manifest)
      activity.value = eraseAll.value ? 'Erasing everything' : 'Writing'
      await device.value.writeFirmware({ manifest, parts, board: settings, fillsCard: fillsCard.value, eraseAll: eraseAll.value, onProgress })
    } else if (target.value === 'card') {
      await device.value.requestCard({ onProgress })
    } else {
      await device.value.writeSettings({ board: settings, onProgress })
    }
    written.value = target.value
    activity.value = 'Restarting'
    await device.value.restart()
    device.value = null
    cardResult.value = null
    if (target.value === 'firmware') hasForgottenDevices.value = eraseAll.value
    go(fillsCard.value ? 4 : 5)
  } catch (error) {
    // After a download that failed the board is still connected and untouched.
    if (error.title) await disconnect()
    fail(error)
  } finally {
    isWriting.value = false
    removeEventListener('beforeunload', warnBeforeLeaving)
  }
}

const writeLabel = computed(() => {
  if (target.value === 'settings') return 'Write the settings'
  if (target.value === 'card') return 'Fill the card'
  return eraseAll.value ? 'Erase and write' : fillsCard.value ? 'Write the firmware and fill the card' : 'Write the firmware'
})

const doneTitle = computed(() => {
  if (cardResult.value) return 'The dongle is ready'
  return { firmware: 'The firmware is written', settings: 'The settings are written', card: 'The card is not filled' }[written.value]
})

function finishCard(result) {
  cardResult.value = result
  go(5)
}
/** The board only takes files once after it was asked to, so it has to be asked again. */
function restartCard(isErased) {
  target.value = 'card'
  if (isErased) eraseCard.value = false
  go(2)
}
function startAgain() {
  target.value = 'firmware'
  hasForgottenDevices.value = false
  go(0)
}

const currentSettings = computed(() => {
  const { board: present, hasSettings, hasDefaults } = device.value?.info ?? {}
  if (present) return present.name || 'Without a name'
  if (hasDefaults) return 'None, so the firmware uses those of the LILYGO T-Dongle-S3'
  return hasSettings ? 'Not readable' : 'None, the board has other firmware'
})

const canWrite = computed(
  () => device.value && !isWriting.value && !checkBoard(board.value).errors.length && { firmware: Boolean(release.value), settings: device.value.info.hasSettings, card: !cardOnlyProblem.value }[target.value],
)
</script>

<template>
  <div class="tool">
    <div v-if="!isSupported" class="notice" role="note">
      <strong>This browser cannot write to the board</strong>
      <p>Writing needs Web Serial. Open this page over HTTPS in Chrome, Edge or another browser based on Chromium, on a computer and not on a phone. You can still look at the boards and prepare your own settings here.</p>
    </div>
    <div v-if="releaseState === 'none'" class="notice" role="note">
      <strong>There is no firmware release yet</strong>
      <p>Until there is one, you can <a :href="withBase('/development/building#firmware')">build the firmware yourself</a>. Changing only the board settings of a dongle works.</p>
    </div>

    <ol class="steps" aria-label="Steps">
      <li v-for="(name, index) in STEPS" :key="name" :class="{ past: index < step }" :aria-current="index === step ? 'step' : undefined">{{ name }}</li>
    </ol>

    <div v-if="problem" ref="problemBox" class="notice problem" role="alert" tabindex="-1">
      <strong>{{ problem.title }}</strong>
      <p>{{ problem.message }}</p>
    </div>

    <section v-if="step === 0">
      <h2 ref="heading" tabindex="-1">Which board do you have?</h2>
      <form @submit.prevent="choose">
        <fieldset class="choices">
          <legend class="hidden">Board</legend>
          <label v-for="candidate in boards" :key="candidate.id" class="choice">
            <input v-model="chosen" type="radio" name="board" :value="candidate.id" />
            <span class="picture"><img :src="withBase(`/boards/${candidate.picture.file}`)" alt="" /></span>
            <span class="text">
              <strong>{{ candidate.board.name }}</strong>
              <span>{{ candidate.facts.Display }} pixels</span>
              <span class="state" :class="{ tested: candidate.tested }">{{ candidate.tested ? TESTED : UNTESTED }}</span>
            </span>
          </label>
          <label class="choice other">
            <input v-model="chosen" type="radio" name="board" :value="CUSTOM" />
            <span class="text">
              <strong>Another board with an ESP32-S3</strong>
              <span>You enter the pins of the display, LED and SD card.</span>
            </span>
          </label>
        </fieldset>
        <div class="end">
          <button type="submit" class="main">Continue</button>
          <a :href="withBase('/hardware/')">Compare the boards</a>
        </div>
      </form>
    </section>

    <section v-else-if="step === 1">
      <h2 ref="heading" tabindex="-1">{{ isEditing ? 'Set up your board' : 'Check the pins' }}</h2>
      <template v-if="isEditing">
        <p>Look up the pins in the documentation or the schematic of your board. <a :href="withBase('/hardware/custom')">What the settings mean</a></p>
        <BoardForm v-model="board" @submit="go(2)" @back="go(0)" />
      </template>
      <template v-else>
        <p v-if="entry.tested">These are the settings for the {{ entry.board.name }}. Boards that you have not rewired need no change.</p>
        <p v-else>These settings come from the documents of {{ entry.vendor }}. We have not tried them on this board. If the display stays dark or looks wrong, come back and change them.</p>
        <table class="pins">
          <thead><tr><th scope="col">Part</th><th scope="col">Signal</th><th scope="col">GPIO</th></tr></thead>
          <tbody>
            <tr v-for="(row, index) in pins" :key="row.path" :class="{ first: row.part !== pins[index - 1]?.part }">
              <td>{{ row.part === pins[index - 1]?.part ? '' : row.part }}</td>
              <td>{{ row.label }}</td>
              <td>{{ row.pin < 0 ? 'Not connected' : row.pin }}</td>
            </tr>
          </tbody>
        </table>
        <div class="end">
          <button type="button" class="plain" @click="go(0)">Back</button>
          <button type="button" class="main" @click="go(2)">Continue</button>
          <button type="button" class="plain" @click="editPins">Change settings</button>
        </div>
      </template>
    </section>

    <section v-else-if="step === 2">
      <h2 ref="heading" tabindex="-1">Connect the board</h2>
      <ol class="guide">
        <li v-if="canFillCard">Put a microSD card into the board while it is unplugged. The last step fills it. Files that are already on it stay.</li>
        <li>Bring it into flashing mode. {{ flashingHelp }}</li>
        <li>Click “Connect” and choose the port. It is usually called “USB JTAG/serial debug unit”.</li>
      </ol>
      <p>Connecting only reads from the board. You confirm before anything is written.</p>
      <div class="end">
        <button type="button" class="plain" :disabled="isBusy" @click="go(1)">Back</button>
        <button type="button" class="main" :disabled="!isSupported || isBusy || releaseState === 'loading'" @click="openPort(false)">{{ isBusy ? 'Connecting…' : 'Connect' }}</button>
        <button type="button" class="plain" :disabled="!isSupported || isBusy" @click="openPort(true)">Show all ports</button>
      </div>
    </section>

    <section v-else-if="step === 3">
      <h2 ref="heading" tabindex="-1">{{ isWriting ? 'Do not unplug the board' : device ? 'Confirm what to write' : 'Start again from flashing mode' }}</h2>
      <template v-if="isWriting">
        <progress :value="progress" max="1" aria-label="Progress" />
        <p role="status">{{ activity }}<span v-if="progress" aria-hidden="true">, {{ Math.round(progress * 100) }}%</span></p>
      </template>
      <form v-else-if="device" @submit.prevent="write">
        <dl class="summary">
          <dt>Connected</dt>
          <dd>{{ device.info.chip }}, {{ device.info.flashSize / 1024 / 1024 }} MB of flash</dd>
          <dt>Settings on it now</dt>
          <dd>{{ currentSettings }}</dd>
          <template v-if="target !== 'card'">
            <dt>New settings</dt>
            <dd>{{ board.name || 'Without a name' }}</dd>
          </template>
        </dl>
        <fieldset class="targets">
          <legend class="hidden">What to write</legend>
          <label class="check">
            <input v-model="target" type="radio" name="target" value="firmware" :disabled="!release" />
            <span><strong>Firmware and board settings</strong><br />
              <template v-if="release">Version {{ release.version }}<template v-if="date">, {{ date }}</template>. Replaces what is on the board. </template>
              <template v-else>There is no release that could be written. </template>
              <a v-if="release?.url" :href="release.url" target="_blank" rel="noreferrer">Release notes</a>
            </span>
          </label>
          <label class="check">
            <input v-model="target" type="radio" name="target" value="settings" :disabled="!device.info.hasSettings" />
            <span><strong>Only the board settings</strong><br />{{ device.info.hasSettings ? 'Keeps the firmware as it is.' : 'Not possible: the board has no firmware that reads them.' }}</span>
          </label>
          <label class="check">
            <input v-model="target" type="radio" name="target" value="card" :disabled="!!cardOnlyProblem" />
            <span><strong>Only the SD card</strong><br />{{ cardOnlyProblem || 'Updates its files and keeps the firmware and the settings on the board.' }}</span>
          </label>
        </fieldset>
        <fieldset v-if="target === 'card' || (target === 'firmware' && board.sd)" class="targets">
          <legend class="hidden">SD card</legend>
          <label v-if="target === 'firmware'" class="check">
            <input v-model="wantsCard" type="checkbox" :disabled="!canFillCard" />
            <span><strong>Fill the SD card</strong><br />{{ canFillCard ? `The card must be in the board now. It gets the agent and the keyboard layouts. Files that are already the same are skipped.` : 'This release has no files for the card.' }}</span>
          </label>
          <template v-if="fillsCard">
            <label class="check">
              <input v-model="wantsRescue" type="checkbox" />
              <span><strong>With the rescue system</strong><br />Starts a PC whose own system is broken. {{ megabytes(allCardFiles) }} MB in all, without it {{ megabytes(allCardFiles.filter((file) => file.path !== RESCUE)) }} MB.</span>
            </label>
            <label class="check">
              <input v-model="eraseCard" type="checkbox" />
              <span><strong>Erase the card first</strong><br />Deletes everything on it. Otherwise your own files stay.</span>
            </label>
          </template>
        </fieldset>
        <label v-if="target === 'firmware'" class="check erase">
          <input v-model="eraseAll" type="checkbox" />
          <span><strong>Erase the board first</strong><br />Also forgets the paired phones and computers. Otherwise they stay.</span>
        </label>
        <div class="end">
          <button type="button" class="plain" @click="disconnect().then(() => go(2))">Back</button>
          <button type="submit" class="main" :disabled="!canWrite">{{ writeLabel }}</button>
        </div>
      </form>
      <div v-else class="end">
        <button type="button" class="main" @click="go(2)">Connect again</button>
      </div>
    </section>

    <section v-else-if="step === 4">
      <h2 ref="heading" tabindex="-1">Fill the SD card</h2>
      <CardSetup :files="cardFiles" :erase="eraseCard" @done="finishCard" @restart="restartCard" @skip="go(5)" />
    </section>

    <section v-else>
      <h2 ref="heading" tabindex="-1">{{ doneTitle }}</h2>
      <p v-if="cardResult">
        {{ cardResult.written ? `${cardResult.written} ${cardResult.written === 1 ? 'file was' : 'files were'} written to the card` : 'All files on the card were already up to date' }}{{ cardResult.written && cardResult.unchanged ? `, ${cardResult.unchanged} did not need to change` : '' }}. The board restarts by itself.
      </p>
      <p v-else-if="fillsCard">Unplug the board and plug it in again, this time without holding the button.</p>
      <p v-else>The board has confirmed the checksum of everything that was written. If its display stays dark, unplug it and plug it in again, this time without holding the button.</p>
      <div v-if="hasForgottenDevices" class="notice">
        <strong>Pair your phones and computers again</strong>
        <p>The dongle has forgotten them, but they still remember the dongle. In the app of each one, open the menu of the dongle in the list, choose “Unpair” and pair again.</p>
      </div>
      <ol class="guide">
        <li v-if="!cardResult && board.sd && written === 'firmware'">The SD card is not filled yet. Do that here with “Only the SD card”, whenever you like.</li>
        <li><a :href="withBase('/guide/getting-started#get-the-app')">Get the app</a> for your phone or Linux computer.</li>
        <li>Plug the dongle into the PC and <a :href="withBase('/guide/getting-started#pair')">pair</a>. The display shows “BLE:” and the name of the dongle.</li>
      </ol>
      <p>If the display stays dark or its colours are wrong, <a :href="withBase('/hardware/custom#when-the-display-is-wrong')">correct the settings</a> and write only those.</p>
      <div class="end">
        <button type="button" class="plain" @click="startAgain">Flash another board</button>
      </div>
    </section>

    <details v-if="log.length" class="log">
      <summary>Technical log</summary>
      <pre>{{ log.join('\n') }}</pre>
    </details>
    <p v-if="release" class="version">
      Firmware {{ release.version }}<template v-if="date">, {{ date }}</template>.
      <a :href="repository.releasesUrl">All releases</a>
    </p>
  </div>
</template>

<style>
.tool {
  padding-bottom: 24px;
}
.tool h2 {
  margin: 0 0 12px;
  font-size: 28px;
  font-weight: 600;
  letter-spacing: -0.025em;
  line-height: 1.2;
}
.tool h2:focus,
.tool .problem:focus {
  outline: none;
}
.tool section > p {
  max-width: 44em;
  margin: 12px 0;
}
.tool a {
  text-decoration: underline;
  text-decoration-color: var(--brand-yellow);
  text-decoration-thickness: 2px;
  text-underline-offset: 4px;
}
.tool strong {
  font-weight: 600;
}
.tool .hidden {
  position: absolute;
  width: 1px;
  height: 1px;
  overflow: hidden;
  clip-path: inset(50%);
}

.tool .steps {
  display: grid;
  grid-template-columns: repeat(6, 1fr);
  gap: 6px;
  margin: 8px 0 40px;
  font-size: 15px;
}
.tool .steps li {
  padding-top: 10px;
  border-top: 4px solid var(--vp-c-divider);
  color: var(--vp-c-text-2);
}
.tool .steps .past {
  border-color: var(--vp-c-text-1);
}
.tool .steps [aria-current] {
  border-color: var(--brand-yellow);
  color: var(--vp-c-text-1);
  font-weight: 600;
}

.tool .notice {
  margin-bottom: 24px;
  padding: 14px 18px;
  border-radius: 8px;
  background: var(--state-warning-soft);
}
.tool .notice p {
  max-width: 52em;
  margin-top: 2px;
}
.tool .notice.problem {
  background: var(--state-error-soft);
}
.tool .problem strong {
  color: var(--state-error);
}

.tool fieldset {
  min-width: 0;
  margin: 0;
  border: 0;
}
.tool .choices {
  display: grid;
  grid-template-columns: repeat(3, 1fr);
  gap: 16px;
  margin: 24px 0;
  padding: 0;
}
.tool .choice {
  position: relative;
  display: flex;
  flex-direction: column;
  overflow: hidden;
  border-radius: 8px;
  background: var(--vp-c-bg-elv);
  box-shadow: inset 0 0 0 1px var(--vp-c-border);
  cursor: pointer;
}
.tool .choice:hover {
  box-shadow: inset 0 0 0 1px var(--vp-c-text-1);
}
.tool .choice:has(:checked) {
  box-shadow: inset 0 0 0 3px var(--vp-c-brand-1);
}
.tool .choice:has(:focus-visible) {
  outline: 2px solid var(--vp-c-text-1);
  outline-offset: 3px;
}
.tool .choice input {
  position: absolute;
  top: 16px;
  right: 16px;
  outline: none;
}
.tool .choice .picture {
  display: grid;
  place-items: center;
  height: 200px;
  margin: 3px 3px 0;
  border-radius: 6px 6px 0 0;
  background: #fff;
}
.tool .choice img {
  max-width: 76%;
  max-height: 168px;
}
.tool .choice .text {
  display: grid;
  gap: 2px;
  padding: 14px 18px 18px;
}
.tool .choice .text > span {
  color: var(--vp-c-text-2);
  font-size: 15px;
  font-weight: 400;
}
.tool .choice .state.tested {
  color: var(--state-ok);
}
/* Pictures are white in both themes, so the mark on them is as well. */
.tool .choice:not(.other) input {
  accent-color: #171716;
  color-scheme: light;
}
.tool .other {
  grid-column: 1 / -1;
}

.tool input[type='radio'],
.tool input[type='checkbox'] {
  flex: none;
  width: 18px;
  height: 18px;
  margin: 0;
  accent-color: var(--vp-c-brand-1);
}
.tool input:not([type='radio'], [type='checkbox'], [type='file']),
.tool select,
.tool textarea {
  width: 100%;
  min-height: 42px;
  padding: 8px 11px;
  border: 1px solid var(--vp-c-border);
  border-radius: 6px;
  background: var(--vp-c-bg-elv);
  color: var(--vp-c-text-1);
  font: inherit;
}
.tool select {
  appearance: auto;
}
.tool [aria-invalid='true'] {
  border-color: var(--state-error);
  box-shadow: 0 0 0 1px var(--state-error);
}
.tool ::placeholder {
  color: var(--vp-c-text-3);
  opacity: 1;
}
.tool label {
  font-weight: 500;
}
.tool .check {
  display: flex;
  align-items: flex-start;
  gap: 10px;
  cursor: pointer;
}
.tool .check input {
  margin-top: 3px;
}
.tool .check:has(:disabled) {
  color: var(--vp-c-text-2);
  cursor: default;
}
.tool .check span {
  font-weight: 400;
}
.tool .hint,
.tool .message {
  margin-top: 4px;
  color: var(--vp-c-text-2);
  font-size: 14px;
  line-height: 1.45;
}
.tool .message.error {
  color: var(--state-error);
}
.tool .message.warning {
  color: var(--state-warning);
}

.tool .end,
.tool .buttons {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  gap: 12px;
}
.tool .end {
  margin-top: 28px;
}
.tool .main,
.tool .plain {
  min-height: 44px;
  padding: 0 20px;
  border-radius: 8px;
  font-size: 16px;
  font-weight: 600;
  line-height: 44px;
  cursor: pointer;
  transition: background-color 0.15s;
}
.tool .main {
  background: var(--brand-yellow);
  color: var(--brand-ink);
}
.tool .main:hover {
  background: #ffd667;
}
.tool .plain {
  background: var(--vp-c-bg-soft);
}
.tool .plain:hover {
  background: var(--vp-c-divider);
}
.tool button:disabled {
  background: var(--vp-c-bg-soft);
  color: var(--vp-c-text-3);
  cursor: not-allowed;
}

.tool .pins {
  width: 100%;
  max-width: 480px;
  margin-top: 20px;
  border-collapse: collapse;
  font-variant-numeric: tabular-nums;
}
.tool th {
  padding: 0 0 6px;
  color: var(--vp-c-text-2);
  font-size: 14px;
  font-weight: 500;
  text-align: left;
}
.tool td {
  padding: 4px 8px 4px 0;
}
.tool .first td {
  padding-top: 9px;
  border-top: 1px solid var(--vp-c-divider);
}
.tool td:first-child {
  font-weight: 600;
}
.tool th:last-child,
.tool td:last-child {
  padding-right: 0;
  text-align: right;
}
.tool .guide {
  max-width: 44em;
  padding-left: 1.3em;
  list-style: decimal;
}
.tool .guide li {
  margin-bottom: 8px;
}

.tool .summary {
  display: grid;
  grid-template-columns: max-content 1fr;
  gap: 6px 24px;
  margin: 16px 0 28px;
}
.tool .summary dt {
  color: var(--vp-c-text-2);
}
.tool .summary dd {
  margin: 0;
}
.tool .targets {
  display: grid;
  gap: 16px;
  padding: 24px 0;
  border-top: 1px solid var(--vp-c-divider);
}
.tool .erase {
  padding: 20px 0 0;
  border-top: 1px solid var(--vp-c-divider);
}
.tool progress {
  display: block;
  width: 100%;
  height: 12px;
  margin: 24px 0 12px;
  overflow: hidden;
  appearance: none;
  border: 0;
  border-radius: 3px;
  background: var(--vp-c-divider);
}
.tool progress::-webkit-progress-bar {
  background: transparent;
}
.tool progress::-webkit-progress-value {
  background: var(--brand-yellow);
}
.tool .log {
  margin-top: 32px;
}
.tool .log summary {
  width: max-content;
  cursor: pointer;
}
.tool .log pre {
  max-height: 260px;
  margin-top: 8px;
  padding: 12px 14px;
  overflow: auto;
  border-radius: 6px;
  background: var(--vp-c-bg-alt);
  font-size: 13px;
  line-height: 1.5;
}
.tool .version {
  margin-top: 40px;
  color: var(--vp-c-text-2);
  font-size: 14px;
}

@media (max-width: 760px) {
  .tool .choices {
    grid-template-columns: 1fr;
  }
  .tool .choice:not(.other) {
    flex-direction: row;
  }
  .tool .choice .picture {
    flex: 0 0 112px;
    height: auto;
    min-height: 128px;
    margin: 3px 0 3px 3px;
    border-radius: 6px 0 0 6px;
  }
  .tool .choice img {
    max-height: 104px;
  }
  .tool .choice .text {
    align-content: center;
    padding: 14px 44px 14px 16px;
  }
  .tool .choice:not(.other) input {
    accent-color: var(--vp-c-brand-1);
    color-scheme: inherit;
  }
  .tool .summary {
    grid-template-columns: 1fr;
    gap: 0;
  }
  .tool .summary dd {
    margin-bottom: 10px;
  }
}
@media (max-width: 420px) {
  .tool .steps {
    font-size: 13px;
  }
}
</style>
