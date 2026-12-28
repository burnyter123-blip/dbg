<script setup>
import { isRescue } from '../../../flasher/card.mjs'

const props = defineProps({ files: { type: Array, required: true } })
const wantsRescue = defineModel('rescue', { type: Boolean })
const erase = defineModel('erase', { type: Boolean })

const megabytes = (files) => Math.ceil(files.reduce((sum, file) => sum + file.size, 0) / 1e6)
const withRescue = megabytes(props.files)
const withoutRescue = megabytes(props.files.filter((file) => !isRescue(file)))
</script>

<template>
  <label class="check">
    <input v-model="wantsRescue" type="checkbox" />
    <span><strong>With the rescue system</strong><br />{{ withRescue }} MB in all, without it {{ withoutRescue }} MB.</span>
  </label>
  <label class="check">
    <input v-model="erase" type="checkbox" />
    <span><strong>Erase the card first</strong><br />Deletes everything on it.</span>
  </label>
</template>
