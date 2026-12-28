<script setup>
import { data } from '../systems.data.mjs'
import SourceLinks from './SourceLinks.vue'

const list = new Intl.ListFormat('en')
</script>

<template>
  <ul>
    <li v-for="desktop in data.desktops" :key="desktop.id">
      <strong>{{ desktop.name }}</strong>
      <div>
        <p><kbd v-if="desktop.keys">{{ desktop.keys }}</kbd> {{ desktop.start }}</p>
        <p v-if="desktop.note" class="more">{{ desktop.note }}</p>
      </div>
      <p v-if="desktop.tested.length" class="tested">Tested with {{ list.format(desktop.tested) }}</p>
      <SourceLinks v-else :urls="desktop.read" :of="desktop.name" />
    </li>
  </ul>
</template>

<style scoped src="./rows.css"></style>
<style scoped>
ul {
  margin: 16px 0;
}
@media (min-width: 761px) {
  li {
    grid-template-columns: 9em 1fr 13em;
  }
}
kbd {
  white-space: nowrap;
}
</style>
