<script setup>
import { computed } from 'vue'
import { presets } from '../boards.mjs'

/** The settings of a file in website/boards, as a block of code. */
const props = defineProps({ id: { type: String, required: true } })
const json = computed(() => JSON.stringify(presets.find((entry) => entry.id === props.id).board, null, 2))
</script>

<template>
  <div class="language-json"><button title="Copy" class="copy" /><span class="lang">json</span><pre><code>{{ json }}</code></pre></div>
</template>
