<script setup>
/** The display of the dongle, with the rows of firmware/components/core/screen.c. */
defineProps({
  rows: {
    type: Array,
    default: () => [
      { text: 'WINDOWS US  0.1.0', tone: 'title' },
      { text: 'Agent: connected', tone: 'green' },
      { text: 'App: in session', tone: 'green' },
      { text: 'Drive: agent' },
      { text: '>> PRESSING KEYS <<', tone: 'alert' },
    ],
  },
})
</script>

<template>
  <div class="device-screen" role="img" :aria-label="`Display of the dongle: ${rows.map((row) => row.text).join(', ')}`">
    <div v-for="row in rows" :key="row.text" :class="row.tone">{{ row.text }}</div>
  </div>
</template>

<style scoped>
/* 160 x 80 pixels: 20 characters in each of 5 rows. */
.device-screen {
  width: 100%;
  max-width: 460px;
  aspect-ratio: 2;
  display: grid;
  grid-template-rows: repeat(5, 1fr);
  container-type: inline-size;
  overflow: hidden;
  border: 12px solid #000;
  border-radius: 14px;
  background: #000;
  color: #fff;
  font-family: var(--vp-font-family-mono);
  font-weight: 600;
  white-space: pre;
}
.device-screen div {
  display: flex;
  align-items: center;
  /* Geist Mono is 0.6 em wide. */
  font-size: 8.2cqw;
  line-height: 1;
}
.title {
  background: #fff;
  color: #000;
}
.green {
  color: #00ff00;
}
.alert {
  background: #f00;
}
</style>
