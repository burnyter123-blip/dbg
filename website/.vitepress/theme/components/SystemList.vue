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
  <p v-if="!found.size">Nothing found. In the app, choose “Other Linux” and the desktop, or “Bare Linux” if it has none.</p>
  <section v-for="family in data.families" v-show="isShown(family)" :key="family.id">
    <h3 :id="family.id" tabindex="-1">
      {{ family.name }}
      <a class="header-anchor" :href="`#${family.id}`" :aria-label="`Link to ${family.name}`">&#8203;</a>
    </h3>
    <ul>
      <li v-for="system in family.systems" v-show="found.has(system.id)" :key="system.id">
        <strong>{{ system.name }}</strong>
        <div>
          <p v-if="system.desktops.length">{{ list.format(system.desktops) }}</p>
          <p v-if="system.note" class="more">{{ system.note }}</p>
          <p v-for="test in system.tested" :key="test" class="tested">Tested: {{ test }}</p>
          <SourceLinks v-if="!system.tested.length" :urls="system.read" :of="system.name" />
        </div>
      </li>
    </ul>
  </section>
</template>

<style scoped src="./rows.css"></style>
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
ul {
  margin: 12px 0;
}
@media (min-width: 761px) {
  li {
    grid-template-columns: 13em 1fr;
  }
}
</style>
