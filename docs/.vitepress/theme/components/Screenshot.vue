<script setup>
import { withBase } from 'vitepress'

defineProps({
  /** As in public/images, without -light.webp and -dark.webp. */
  name: { type: String, required: true },
  alt: { type: String, required: true },
  isPhone: Boolean,
  isEager: Boolean,
})
</script>

<template>
  <span class="screenshot" :class="{ phone: isPhone }">
    <img
      v-for="mode in ['light', 'dark']"
      :key="mode"
      :class="`only-${mode}`"
      :src="withBase(`/images/${name}-${mode}.webp`)"
      :alt="alt"
      :width="isPhone ? 720 : 1920"
      :height="isPhone ? 1548 : 1200"
      :loading="isEager ? 'eager' : 'lazy'"
    />
  </span>
</template>

<style scoped>
.screenshot {
  display: block;
  overflow: hidden;
  border: 1px solid var(--vp-c-divider);
  border-radius: 10px;
}
.screenshot img {
  width: 100%;
  height: auto;
}
.phone {
  max-width: 300px;
  border: 6px solid #171716;
  border-radius: 34px;
  background: #171716;
}
.phone img {
  border-radius: 28px;
}
.dark .phone {
  border-color: #3a3a37;
}
</style>
