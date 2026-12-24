<script setup>
import { repository } from '../../../site.config.mjs'

/** A link to a file of the repository, or to the repository itself. */
defineProps({ path: { type: String, default: '' } })
</script>

<template>
  <a :href="path ? repository.fileUrl(path) : repository.url"><slot><code>{{ path }}</code></slot></a>
</template>
