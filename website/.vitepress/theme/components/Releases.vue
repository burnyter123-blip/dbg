<script setup>
import { repository } from '../../../site.config.mjs'
</script>

<template>
  <a :href="repository.releasesUrl"><slot /></a>
</template>
