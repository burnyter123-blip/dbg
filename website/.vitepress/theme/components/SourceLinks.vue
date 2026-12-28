<script setup>
defineProps({ urls: { type: Array, required: true }, of: { type: String, required: true } })
const hostOf = (url) => new URL(url).hostname.replace('www.', '')
</script>

<template>
  <p class="more">
    From documentation<template v-for="(url, index) in urls" :key="url">{{ index ? ', ' : ': ' }}<a :href="url" target="_blank" rel="noreferrer" :aria-label="`${hostOf(url)}, about ${of}`">{{ hostOf(url) }}</a></template>
  </p>
</template>
