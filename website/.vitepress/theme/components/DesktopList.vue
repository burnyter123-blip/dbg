<script setup>
import { data } from '../systems.data.mjs'
import SourceLinks from './SourceLinks.vue'

const list = new Intl.ListFormat('en')
</script>

<template>
  <ul class="desktops">
    <li v-for="desktop in data.desktops" :key="desktop.id">
      <strong>{{ desktop.name }}</strong>
      <div>
        <p><template v-if="desktop.keys"><kbd>{{ desktop.keys }}</kbd> {{ desktop.start }}</template><template v-else>{{ desktop.start }}</template></p>
        <p v-if="desktop.note" class="more">{{ desktop.note }}</p>
      </div>
      <p v-if="desktop.tested.length" class="tested">Tested with {{ list.format(desktop.tested) }}</p>
      <p v-else class="more">From documentation<template v-if="desktop.read.length">: <SourceLinks :urls="desktop.read" :of="desktop.name" /></template></p>
    </li>
  </ul>
</template>

<style scoped>
.desktops {
  margin: 16px 0;
  padding: 0;
  list-style: none;
}
li {
  display: grid;
  grid-template-columns: 9em 1fr 13em;
  gap: 2px 20px;
  margin: 0;
  padding: 10px 0;
  border-top: 1px solid var(--vp-c-divider);
}
p {
  margin: 0;
  overflow-wrap: anywhere;
}
kbd {
  white-space: nowrap;
}
.more {
  color: var(--vp-c-text-2);
  font-size: 15px;
}
.tested {
  color: var(--state-ok);
  font-size: 15px;
}
@media (max-width: 760px) {
  li {
    grid-template-columns: 1fr;
  }
}
</style>
