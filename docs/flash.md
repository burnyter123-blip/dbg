---
layout: page
title: Flash your device
description: Write the firmware onto your board from the browser.
sidebar: false
---

<div class="flash-page">

# Flash your device

<p>This writes the firmware onto an ESP32-S3 board, straight from the browser. You need no other program. Then it fills the microSD card in the board. When you update a dongle, it keeps its paired devices.</p>

<ClientOnly>
  <FlashTool />
</ClientOnly>

<noscript>The flasher needs JavaScript.</noscript>

</div>

<style>
.flash-page {
  max-width: 1080px;
  margin: 0 auto;
  padding: 56px 24px 64px;
}
.flash-page h1 {
  font-size: clamp(34px, 5vw, 52px);
  font-weight: 600;
  letter-spacing: -0.04em;
  line-height: 1.1;
}
.flash-page h1 .header-anchor {
  display: none;
}
.flash-page h1 + p {
  max-width: 40em;
  margin: 12px 0 32px;
  color: var(--vp-c-text-2);
  font-size: 18px;
}
</style>
