<script setup>
import { computed, nextTick, ref } from 'vue'
import { checkBoard, emptyPart, fieldsOf, KIND_LABELS, NAME_MAX, NO_PIN, parseBoard, PARTS } from '../../../flasher/board.mjs'
import { presets } from '../boards.mjs'

/** Edits board settings. `board` is changed in place by its fields and replaced by presets and imports. */
const board = defineModel({ type: Object, required: true })
const emit = defineEmits(['submit', 'back'])

const form = ref()
const preset = ref('')
const pasted = ref('')
const importError = ref('')
const copied = ref(false)

const result = computed(() => checkBoard(board.value))
const count = (number, word) => `${number} ${word}${number === 1 ? '' : 's'}`

/** Pins, switches and the rest get rows of their own. The level of the backlight belongs to its pin. */
const kindOf = (field) => (field.type === 'flag' ? 'flag' : field.type === 'pin' || field.key === 'backlight_on' ? 'pin' : 'value')
function groupsOf(fields) {
  const groups = []
  for (const field of fields) {
    if (groups.at(-1)?.kind !== kindOf(field)) groups.push({ kind: kindOf(field), fields: [] })
    groups.at(-1).fields.push(field)
  }
  return groups
}

const sections = computed(() =>
  Object.entries(PARTS).map(([part, { label, kinds }]) => ({
    part,
    label,
    value: board.value[part],
    kinds: Object.keys(kinds).filter(Boolean),
    groups: groupsOf(fieldsOf(part, board.value[part])),
  })),
)

function messagesFor(path) {
  const pick = (list, kind) => list.filter((entry) => entry.path === path).map((entry) => ({ kind, text: entry.message }))
  return [...pick(result.value.errors, 'error'), ...pick(result.value.warnings, 'warning')]
}
const hasError = (path) => result.value.errors.some((entry) => entry.path === path)
const id = (path) => `field-${path.replace('.', '-')}`

function setNumber(target, field, text) {
  if (text === '') target[field.key] = field.optional ? NO_PIN : null
  else target[field.key] = Number(text)
}
const shownNumber = (value) => (value === NO_PIN || typeof value !== 'number' ? '' : value)
const optionValue = (field, key) => (field.key === 'backlight_on' ? Number(key) : key)

function togglePart({ part, kinds, value }) {
  board.value[part] = value ? null : emptyPart(part, kinds[0])
}

function applyPreset() {
  const entry = presets.find((candidate) => candidate.id === preset.value)
  board.value = entry ? structuredClone(entry.board) : { name: '', button: 0, display: null, led: null, sd: null }
}

/** Takes over whatever the form can show. Mistakes in single fields can be corrected there. */
function takeOver(text) {
  importError.value = ''
  try {
    const next = parseBoard(text)
    const editable = ['', 'name', 'button', ...Object.keys(PARTS).flatMap((part) => fieldsOf(part, next[part]).map((field) => `${part}.${field.key}`))]
    const problem = checkBoard(next).errors.find((error) => !editable.includes(error.path))
    if (problem) throw new Error(problem.message)
    board.value = next
    pasted.value = ''
  } catch (error) {
    importError.value = error.message
  }
}
async function readFile(event) {
  const [file] = event.target.files
  event.target.value = ''
  if (file) takeOver(await file.text())
}

const json = computed(() => JSON.stringify(board.value, null, 2))
function save() {
  const link = document.createElement('a')
  link.href = URL.createObjectURL(new Blob([json.value + '\n'], { type: 'application/json' }))
  link.download = `${board.value.name.toLowerCase().replace(/[^a-z0-9.]+/g, '-').replace(/^-|-$/g, '') || 'board'}.json`
  link.click()
  URL.revokeObjectURL(link.href)
}
async function copy() {
  await navigator.clipboard.writeText(json.value)
  copied.value = true
  setTimeout(() => (copied.value = false), 2000)
}

async function submit() {
  if (!result.value.errors.length) return emit('submit')
  await nextTick()
  form.value.querySelector('[aria-invalid="true"]')?.focus()
}
</script>

<template>
  <form ref="form" novalidate @submit.prevent="submit">
    <div class="row">
      <label for="preset">Start from</label>
      <select id="preset" v-model="preset" @change="applyPreset">
        <option value="" disabled>Choose settings to begin with</option>
        <option v-for="entry in presets" :key="entry.id" :value="entry.id">{{ entry.board.name }}{{ entry.example ? ' (DevKitC-1, not tested)' : '' }}</option>
        <option value="bare">Nothing connected</option>
      </select>
      <p class="hint">This replaces everything below.</p>
    </div>

    <details class="transfer">
      <summary>Import or export as JSON</summary>
      <div class="buttons">
        <button type="button" class="plain" @click="save">Save as a file</button>
        <button type="button" class="plain" @click="copy">{{ copied ? 'Copied' : 'Copy' }}</button>
        <label class="plain file">Open a file<input type="file" accept=".json,application/json" @change="readFile" /></label>
      </div>
      <label for="pasted">Or paste settings</label>
      <textarea id="pasted" v-model="pasted" rows="4" spellcheck="false" :aria-invalid="!!importError" aria-describedby="import-error" />
      <p id="import-error" class="message error" role="alert">{{ importError }}</p>
      <button type="button" class="plain" :disabled="!pasted.trim()" @click="takeOver(pasted)">Use these settings</button>
    </details>

    <fieldset>
      <legend>Board</legend>
      <div class="fields">
        <div class="field wide">
          <label :for="id('name')">Name</label>
          <input :id="id('name')" v-model="board.name" type="text" :maxlength="NAME_MAX" autocomplete="off" :aria-invalid="hasError('name')" :aria-describedby="id('name') + '-messages'" />
          <div :id="id('name') + '-messages'"><p v-for="message in messagesFor('name')" :key="message.text" class="message" :class="message.kind">{{ message.text }}</p></div>
        </div>
        <div class="field">
          <label :for="id('button')">Button</label>
          <input :id="id('button')" :value="shownNumber(board.button)" type="number" inputmode="numeric" min="0" max="48" :aria-invalid="hasError('button')" :aria-describedby="id('button') + '-messages'" @input="setNumber(board, { key: 'button' }, $event.target.value)" />
          <div :id="id('button') + '-messages'">
            <p class="hint">BOOT is GPIO 0.</p>
            <p v-for="message in messagesFor('button')" :key="message.text" class="message" :class="message.kind">{{ message.text }}</p>
          </div>
        </div>
      </div>
    </fieldset>

    <fieldset v-for="section in sections" :key="section.part">
      <legend>{{ section.label }}</legend>
      <label class="check"><input type="checkbox" :checked="!!section.value" @change="togglePart(section)" />This board has {{ section.part === 'led' ? 'an LED' : section.part === 'sd' ? 'an SD card slot' : 'a display' }}</label>
      <p v-for="message in messagesFor(section.part)" :key="message.text" class="message" :class="message.kind">{{ message.text }}</p>
      <template v-if="section.value">
        <div v-if="section.kinds.length" class="field kind">
          <label :for="id(section.part + '.type')">Type</label>
          <select :id="id(section.part + '.type')" :value="section.value.type" @change="board[section.part] = emptyPart(section.part, $event.target.value, section.value)">
            <option v-for="kind in section.kinds" :key="kind" :value="kind">{{ KIND_LABELS[kind] }}</option>
          </select>
        </div>
        <div v-for="group in section.groups" :key="group.kind" class="fields">
          <div v-for="field in group.fields" :key="field.key" class="field">
            <template v-if="field.type === 'flag'">
              <label class="check"><input :id="id(`${section.part}.${field.key}`)" v-model="section.value[field.key]" type="checkbox" />{{ field.label }}</label>
              <p v-if="field.hint" class="hint">{{ field.hint }}</p>
            </template>
            <template v-else>
              <label :for="id(`${section.part}.${field.key}`)">{{ field.label }}<span v-if="field.unit"> ({{ field.unit }})</span></label>
              <select v-if="field.type === 'choice'" :id="id(`${section.part}.${field.key}`)" v-model="section.value[field.key]" :aria-invalid="hasError(`${section.part}.${field.key}`)">
                <option v-for="(label, key) in field.options" :key="key" :value="optionValue(field, key)">{{ label }}</option>
              </select>
              <input
                v-else
                :id="id(`${section.part}.${field.key}`)"
                type="number"
                inputmode="numeric"
                :min="field.minimum ?? 0"
                :max="field.maximum ?? 48"
                :placeholder="field.optional ? 'Not connected' : field.type === 'pin' ? 'GPIO' : ''"
                :value="shownNumber(section.value[field.key])"
                :aria-invalid="hasError(`${section.part}.${field.key}`)"
                :aria-describedby="id(`${section.part}.${field.key}`) + '-messages'"
                @input="setNumber(section.value, field, $event.target.value)"
              />
            </template>
            <div :id="id(`${section.part}.${field.key}`) + '-messages'">
              <p v-for="message in messagesFor(`${section.part}.${field.key}`)" :key="message.text" class="message" :class="message.kind">{{ message.text }}</p>
            </div>
          </div>
        </div>
      </template>
    </fieldset>

    <p class="message error" v-for="message in messagesFor('')" :key="message.text">{{ message.text }}</p>
    <div class="end">
      <button type="button" class="plain" @click="emit('back')">Back</button>
      <button type="submit" class="main">Continue</button>
      <p class="count" role="status" :class="{ error: result.errors.length }">
        {{ result.errors.length ? `${count(result.errors.length, 'mistake')} to correct` : result.warnings.length ? count(result.warnings.length, 'warning') : 'The settings are valid' }}
      </p>
    </div>
  </form>
</template>

<style scoped>
.row {
  display: grid;
  gap: 4px;
  max-width: 420px;
}
.transfer {
  margin: 20px 0 4px;
}
.transfer summary {
  width: max-content;
  cursor: pointer;
}
.transfer .buttons {
  margin: 14px 0;
}
.transfer textarea {
  font-family: var(--vp-font-family-mono);
  font-size: 13px;
}
.transfer button {
  margin-top: 8px;
}
.transfer .buttons > * {
  margin: 0;
}
.file {
  position: relative;
}
.file input {
  position: absolute;
  inset: 0;
  opacity: 0;
  cursor: pointer;
}
.file:focus-within {
  outline: 2px solid var(--vp-c-text-1);
  outline-offset: 2px;
}
form > fieldset {
  padding: 24px 0;
  border-top: 1px solid var(--vp-c-divider);
}
form > fieldset:first-of-type {
  margin-top: 24px;
}
legend {
  float: left;
  padding: 0;
  width: 100%;
  margin-bottom: 12px;
  font-size: 19px;
  font-weight: 600;
}
legend + * {
  clear: both;
}
.fields {
  display: grid;
  grid-template-columns: repeat(auto-fill, minmax(190px, 1fr));
  gap: 18px 24px;
}
.check + .fields,
.kind + .fields,
.fields + .fields {
  margin-top: 18px;
}
.wide {
  grid-column: span 2;
}
.kind {
  max-width: 260px;
  margin-top: 14px;
}
.field > .check {
  min-height: 24px;
}
.count {
  margin-left: 4px;
  color: var(--vp-c-text-2);
}
.count.error {
  color: var(--state-error);
}
@media (max-width: 480px) {
  .fields {
    grid-template-columns: 1fr 1fr;
    gap: 16px;
  }
}
</style>
