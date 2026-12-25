<script setup>
import { computed, nextTick, onBeforeUnmount, onMounted, ref, shallowRef } from 'vue'
import { chooseCardPort, describeTime, fillCard, knownCardPort, openCard } from '../../../flasher/card.mjs'

/** Sends the files of the release to the SD card in the board, which has just restarted for it. */
const props = defineProps({
  files: { type: Array, required: true },
  erase: Boolean,
})
const emit = defineEmits(['done', 'restart', 'skip'])

/** How long the board may take to come back when the browser already has the permission. */
const RETURN_TIME = 10_000
const PHASES = { compare: 'Comparing', write: 'Writing', check: 'Checking' }

/** 'port', 'working', 'missing', 'unreadable' or 'problem'. */
const state = ref('port')
const isWaiting = ref(true)
const wasAsked = ref(false)
const status = ref(null)
const info = shallowRef(null)
const problem = shallowRef(null)
const box = ref()
const activity = ref('')

let port = null
let card = null
let isGone = false
/** The tick is for the first try. Erasing again would throw away what is already there. */
const hasErased = ref(false)

const size = computed(() => (info.value?.size ? `${(info.value.size / 1e9).toFixed(info.value.size < 1e10 ? 1 : 0)} GB` : ''))
const share = computed(() => (status.value?.total ? status.value.done / status.value.total : 0))

async function show(next) {
  state.value = next
  await nextTick()
  box.value?.focus()
}

const warnBeforeLeaving = (event) => event.preventDefault()

onMounted(async () => {
  const end = Date.now() + RETURN_TIME
  while (!isGone && state.value === 'port' && Date.now() < end) {
    const known = await knownCardPort()
    if (known && state.value === 'port') {
      port = known
      return run()
    }
    await new Promise((resolve) => setTimeout(resolve, 500))
  }
  isWaiting.value = false
})
onBeforeUnmount(() => {
  isGone = true
  removeEventListener('beforeunload', warnBeforeLeaving)
  card?.close()
})

async function choose() {
  const chosen = await chooseCardPort()
  wasAsked.value = true
  if (!chosen) return
  port = chosen
  run()
}

/** Every try opens the port anew, which also ends what is left of the last one. */
async function run({ format = false } = {}) {
  status.value = null
  activity.value = 'Looking at the card'
  state.value = 'working'
  addEventListener('beforeunload', warnBeforeLeaving)
  try {
    card = await openCard(port)
    info.value = await card.info()
    if (info.value.card === 'none') return await show('missing')
    const mayErase = format || (props.erase && !hasErased.value)
    if (info.value.card === 'unreadable' && !mayErase) return await show('unreadable')
    if (mayErase) {
      activity.value = 'Erasing the card'
      await card.format()
      hasErased.value = true
    }
    const result = await fillCard(card, props.files, {
      base: import.meta.env.BASE_URL,
      onProgress(next) {
        status.value = next
        activity.value = `${PHASES[next.phase]} ${next.path}`
      },
    })
    await card.finish()
    emit('done', result)
  } catch (error) {
    problem.value = error
    await show('problem')
  } finally {
    removeEventListener('beforeunload', warnBeforeLeaving)
    const last = card
    card = null
    await last?.close()
  }
}
</script>

<template>
  <div v-if="state === 'port'">
    <p>The board has restarted, and the browser sees it as another device now. It only lets this page use a port that you have chosen, so it asks once more.</p>
    <ol class="guide">
      <li>Click “Continue” and choose “rdbg card setup”.</li>
      <li>If it is not in the list, unplug the board and plug it in again without holding the button. Then click “Continue” again.</li>
    </ol>
    <p v-if="wasAsked">No port was chosen. The board only waits for the files until it is unplugged. If its display shows the name of the dongle, <button type="button" class="link" @click="emit('restart', hasErased)">ask it again</button>.</p>
    <div class="end">
      <button type="button" class="main" @click="choose">Continue</button>
      <button type="button" class="plain" @click="emit('skip')">Fill the card later</button>
      <p v-if="isWaiting" class="hint">If you have allowed this before, it goes on by itself.</p>
    </div>
  </div>

  <div v-else-if="state === 'working'">
    <progress v-bind="status ? { value: share } : {}" max="1" aria-label="Progress" />
    <p><span role="status">{{ activity }}</span><span v-if="status?.phase === 'write'">, {{ Math.round(share * 100) }}%</span></p>
    <p class="hint">{{ status?.phase === 'write' ? describeTime(status.seconds) : '' }}</p>
    <p>Leave the board plugged in and this page open.</p>
  </div>

  <div v-else ref="box" class="box" tabindex="-1">
    <template v-if="state === 'missing'">
      <div class="notice" role="alert">
        <strong>There is no card in the board</strong>
        <p>If you can reach the slot while the board is plugged in, put a card in and look again. On the LILYGO T-Dongle-S3 the slot is inside the plug: unplug it, put the card in and start again.</p>
        <p v-if="info.board_problem">The board also refuses its settings, so it does not know the pins of the slot: {{ info.board_problem }}</p>
      </div>
      <div class="end">
        <button type="button" class="main" @click="run()">Look again</button>
        <button type="button" class="plain" @click="emit('restart', hasErased)">Start again after unplugging</button>
        <button type="button" class="plain" @click="emit('skip')">Fill the card later</button>
      </div>
    </template>

    <template v-else-if="state === 'unreadable'">
      <div class="notice" role="alert">
        <strong>The card has to be erased</strong>
        <p>The board cannot read this card{{ size && ` (${size})` }}. New cards with more than 32 GB often come with another file system. Erasing deletes everything on it and formats it with FAT32.</p>
      </div>
      <div class="end">
        <button type="button" class="main" @click="run({ format: true })">Erase the card and fill it</button>
        <button type="button" class="plain" @click="emit('skip')">Keep the card as it is</button>
      </div>
    </template>

    <template v-else>
      <div class="notice problem" role="alert">
        <strong>{{ problem.title ?? 'This did not work' }}</strong>
        <p>{{ problem.message }}</p>
      </div>
      <div class="end">
        <button v-if="problem.isLost" type="button" class="main" @click="emit('restart', hasErased)">Start again</button>
        <template v-else>
          <button type="button" class="main" @click="run()">Try again</button>
          <button type="button" class="plain" @click="run({ format: true })">Erase the card and try again</button>
          <button type="button" class="plain" @click="emit('restart', hasErased)">Start again after unplugging</button>
        </template>
      </div>
    </template>
  </div>
</template>

<style scoped>
.box:focus {
  outline: none;
}
.link {
  text-decoration: underline;
  text-decoration-color: var(--brand-yellow);
  text-decoration-thickness: 2px;
  text-underline-offset: 4px;
}
p {
  max-width: 44em;
  margin: 12px 0;
}
.end p {
  margin: 0;
}
.notice p {
  margin: 2px 0 0;
}
</style>
