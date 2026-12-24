<script setup>
import { withBase } from 'vitepress'
import { listPins } from '../../../flasher/board.mjs'
import { boards, TESTED, UNTESTED } from '../boards.mjs'

const fileName = (url) => decodeURIComponent(new URL(url).pathname.split('/').filter(Boolean).pop())
const KINDS = { shop: "manufacturer's shop", product: 'product page', search: 'search, not a certain product' }
</script>

<template>
  <section v-for="entry in boards" :key="entry.id" class="board" :aria-labelledby="entry.id">
    <h3 :id="entry.id" tabindex="-1">
      {{ entry.board.name }}
      <a class="header-anchor" :href="`#${entry.id}`" :aria-label="`Link to ${entry.board.name}`">&#8203;</a>
    </h3>
    <div class="overview">
      <div class="picture"><img :src="withBase(`/boards/${entry.picture.file}`)" :alt="entry.picture.alt" loading="lazy" /></div>
      <div>
        <p class="state" :class="{ tested: entry.tested }">{{ entry.tested ? TESTED : UNTESTED }}</p>
        <p>{{ entry.summary }}</p>
        <dl>
          <template v-for="(value, key) in entry.facts" :key="key">
            <dt>{{ key }}</dt>
            <dd>{{ value }}</dd>
          </template>
        </dl>
      </div>
    </div>
    <ul>
      <li v-for="note in entry.notes" :key="note">{{ note }}</li>
      <li>Flashing mode: {{ entry.flashing }}</li>
    </ul>
    <p>
      Buy it:
      <span v-for="(link, index) in entry.links" :key="link.url"><a :href="link.url" target="_blank" rel="noreferrer">{{ link.label }}</a> ({{ KINDS[link.kind] }}){{ index < entry.links.length - 1 ? ', ' : '' }}</span>
    </p>
    <details>
      <summary>Pins and sources</summary>
      <table>
        <thead><tr><th>Part</th><th>Signal</th><th>GPIO</th></tr></thead>
        <tbody>
          <tr v-for="row in listPins(entry.board)" :key="row.path">
            <td>{{ row.part }}</td><td>{{ row.label }}</td><td>{{ row.pin < 0 ? 'Not connected' : row.pin }}</td>
          </tr>
        </tbody>
      </table>
      <ul>
        <li v-for="source in entry.sources" :key="source.url + source.for">
          {{ source.for }}: <a :href="source.url" target="_blank" rel="noreferrer">{{ fileName(source.url) }}</a>
        </li>
        <li>Picture: <a :href="entry.picture.source" target="_blank" rel="noreferrer">{{ entry.vendor }}</a>, {{ entry.picture.licence }}</li>
      </ul>
    </details>
  </section>
</template>

<style scoped>
.overview {
  display: grid;
  grid-template-columns: 220px 1fr;
  gap: 24px;
  margin-top: 16px;
}
.overview > div > p:first-child {
  margin-top: 0;
}
.picture {
  display: grid;
  place-items: center;
  height: 220px;
  padding: 16px;
  border-radius: 8px;
  background: #fff;
  box-shadow: inset 0 0 0 1px var(--vp-c-divider);
}
.picture img {
  max-width: 100%;
  max-height: 188px;
}
dl {
  display: grid;
  grid-template-columns: max-content 1fr;
  gap: 2px 16px;
  margin: 0;
  font-size: 15px;
}
dt {
  color: var(--vp-c-text-2);
}
dd {
  margin: 0;
}
@media (max-width: 560px) {
  .overview {
    grid-template-columns: 1fr;
  }
}
</style>
