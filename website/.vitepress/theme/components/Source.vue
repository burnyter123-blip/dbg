<script setup>
import { repository } from '../../../site.config.mjs'

defineProps({ path: { type: String, required: true } })
</script>

<template>
  <a :href="repository.fileUrl(path)"><code>{{ path }}</code></a>
</template>
