import { defineConfig } from 'vitepress'
import { repository } from '../site.config.mjs'

/** Set DOCS_BASE when the site is not at the root of its domain, such as /dbg-device/. */
const base = process.env.DOCS_BASE || '/'

export default defineConfig({
  base,
  lang: 'en-US',
  title: 'rdbg',
  description: 'Plug in the dongle and get the screen, terminal, files, keyboard and mouse of the PC on your phone. For IT support on computers you may maintain.',
  cleanUrls: true,
  srcExclude: ['README.md'],
  head: [
    ['link', { rel: 'icon', type: 'image/svg+xml', href: `${base}images/icon.svg` }],
    ['link', { rel: 'preload', as: 'font', type: 'font/woff2', href: `${base}fonts/Geist.woff2`, crossorigin: '' }],
    ['meta', { name: 'theme-color', content: '#FFC42E' }],
    ['meta', { property: 'og:title', content: 'rdbg: fix the PC from your phone' }],
    ['meta', { property: 'og:type', content: 'website' }],
  ],
  markdown: { theme: { light: 'github-light', dark: 'github-dark' } },
  themeConfig: {
    logo: { light: '/images/mark-ink.svg', dark: '/images/mark-paper.svg', alt: '' },
    search: { provider: 'local' },
    outline: { level: [2, 3], label: 'On this page' },
    docFooter: { prev: 'Previous', next: 'Next' },
    nav: [
      { text: 'Documentation', link: '/guide/getting-started', activeMatch: '^/(guide|development)/' },
      { text: 'Hardware', link: '/hardware/', activeMatch: '^/hardware/' },
      { text: 'Flash your device', link: '/flash' },
      { text: 'Source code', link: repository.url },
    ],
    sidebar: [
      {
        text: 'Start',
        items: [
          { text: 'What it is', link: '/guide/' },
          { text: 'Getting started', link: '/guide/getting-started' },
          { text: 'Flash your device', link: '/flash' },
        ],
      },
      {
        text: 'Hardware',
        items: [
          { text: 'Boards', link: '/hardware/' },
          { text: 'Build your own', link: '/hardware/build-your-own' },
          { text: 'Board settings', link: '/hardware/custom' },
        ],
      },
      {
        text: 'Use',
        items: [
          { text: 'The app', link: '/guide/app' },
          { text: 'Supported systems', link: '/guide/systems' },
          { text: 'Linux without a desktop', link: '/guide/bare-linux' },
          { text: 'Actions', link: '/guide/actions' },
          { text: 'Assistant and MCP', link: '/guide/assistant' },
          { text: 'Rescue system', link: '/guide/rescue' },
          { text: 'Security', link: '/guide/security' },
          { text: 'Troubleshooting', link: '/guide/troubleshooting' },
        ],
      },
      {
        text: 'Development',
        items: [
          { text: 'Build from source', link: '/development/building' },
          { text: 'Architecture', link: '/development/architecture' },
        ],
      },
    ],
  },
})
