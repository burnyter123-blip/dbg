<script setup>
import { computed, ref } from 'vue'
import { data } from '../systems.data.mjs'
import { matches } from '../systems.mjs'
import SourceLinks from './SourceLinks.vue'

const search = ref('')
const list = new Intl.ListFormat('en', { type: 'disjunction' })

const all = data.families.flatMap((family) => family.systems)
const found = computed(() => new Set(all.filter((system) => matches(system, search.value.trim())).map((system) => system.id)))
const isShown = (family) => family.systems.some((system) => found.value.has(system.id))
</script>

<template>
  <div class="search">
    <label for="system-search">Search for a system or desktop</label>
    <input id="system-search" v-model="search" type="search" autocomplete="off" spellcheck="false" />
    <p role="status">{{ search.trim() ? `${found.size} of ${all.length} systems` : `${all.length} systems` }}</p>
  </div>
  <p v-if="!found.size">Nothing found. In the app, choose “Other Linux” and the desktop of the PC. If it has none, choose “Bare Linux”.</p>
  <section v-for="family in data.families" v-show="isShown(family)" :key="family.id">
    <h3 :id="family.id" tabindex="-1">
      {{ family.name }}
      <a class="header-anchor" :href="`#${family.id}`" :aria-label="`Link to ${family.name}`">&#8203;</a>
    </h3>
    <ul class="systems">
      <li v-for="system in family.systems" v-show="found.has(system.id)" :key="system.id">
        <strong>{{ system.name }}</strong>
        <div>
          <p v-if="system.desktops.length">{{ list.format(system.desktops) }}</p>
          <p v-if="system.note" class="more">{{ system.note }}</p>
          <p v-for="test in system.tested" :key="test" class="tested">Tested: {{ test }}</p>
          <p v-if="!system.tested.length" class="more">From documentation<template v-if="system.read.length">: <SourceLinks :urls="system.read" :of="system.name" /></template></p>
        </div>
      </li>
    </ul>
  </section>
</template>

<style scoped>
.search {
  display: grid;
  gap: 6px;
  margin: 24px 0;
}
.search label {
  font-weight: 600;
}
.search input {
  width: 100%;
  max-width: 28em;
  min-height: 44px;
  padding: 0 14px;
  border: 1px solid var(--vp-c-text-3);
  border-radius: 8px;
  background: var(--vp-c-bg);
  font-size: 16px;
}
.search p {
  margin: 0;
  color: var(--vp-c-text-2);
  font-size: 15px;
}
.systems {
  margin: 12px 0;
  padding: 0;
  list-style: none;
}
li {
  display: grid;
  grid-template-columns: 13em 1fr;
  gap: 2px 20px;
  margin: 0;
  padding: 10px 0;
  border-top: 1px solid var(--vp-c-divider);
}
li p {
  margin: 0;
  overflow-wrap: anywhere;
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
