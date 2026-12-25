#!/usr/bin/env node
/**
 * Puts the firmware and the files of the SD card that the flasher offers into public/firmware.
 *
 *   node scripts/fetch-firmware.mjs                         the latest release of the repository
 *   node scripts/fetch-firmware.mjs --from ../dist/firmware ../dist/sdcard
 *                                                          files that you have built yourself
 *
 * Browsers cannot load the files from the release: neither Forgejo nor GitHub allows it (CORS).
 * A private repository needs a token in FORGEJO_TOKEN or GITHUB_TOKEN. It is only sent to the
 * server in site.config.mjs and never written anywhere.
 */
import { existsSync } from 'node:fs'
import { mkdir, readFile, rename, rm, stat, writeFile } from 'node:fs/promises'
import { dirname, join, resolve } from 'node:path'
import { fileURLToPath } from 'node:url'
import { CARD_NAME, checkCard, checkManifest, checkPart, MANIFEST_NAME } from '../flasher/release.mjs'
import { repository } from '../site.config.mjs'

const website = dirname(dirname(fileURLToPath(import.meta.url)))

async function request(url, { accept, token }) {
  const isOurs = [repository.api, repository.url].some((known) => new URL(known).origin === new URL(url).origin)
  const headers = { Accept: accept, 'User-Agent': 'firmware-fetch' }
  if (token && isOurs) headers.Authorization = `token ${token}`
  // fetch() leaves the Authorization header out when it is redirected to another server.
  return fetch(url, { headers, signal: AbortSignal.timeout(120_000) })
}

/** Reads a release. Null if there is none, or none that can be seen without a token. */
export async function fromServer({ api, slug, kind }, token) {
  const response = await request(`${api}/repos/${slug}/releases/latest`, { accept: 'application/json', token })
  if (response.status === 404) return null
  if (!response.ok) throw new Error(`${new URL(api).host} answered with HTTP ${response.status}`)
  const release = await response.json()
  const read = async (name) => {
    const asset = release.assets?.find((candidate) => candidate.name === name)
    if (!asset) throw new Error(`the release ${release.tag_name} has no ${name}`)
    // Assets of a private GitHub repository only come through the API.
    const url = kind === 'github' ? asset.url : asset.browser_download_url
    const file = await request(url, { accept: 'application/octet-stream', token })
    if (!file.ok) throw new Error(`${name} could not be downloaded (HTTP ${file.status})`)
    return new Uint8Array(await file.arrayBuffer())
  }
  const has = async (name) => release.assets?.some((asset) => asset.name === name) ?? false
  return { read, has, date: release.published_at ?? null, url: release.html_url ?? null }
}

export async function fromDirectories(directories) {
  const find = (name) => directories.map((directory) => join(directory, name)).find((path) => existsSync(path))
  const has = async (name) => find(name) !== undefined
  const read = async (name) => {
    const path = find(name)
    if (!path) throw new Error(`there is no ${name} in ${directories.join(' or ')}`)
    return new Uint8Array(await readFile(path))
  }
  const { mtime } = await stat(find(MANIFEST_NAME) ?? join(directories[0], MANIFEST_NAME))
  return { read, has, date: mtime.toISOString(), url: null }
}

/** Checks all files first, then puts them into place together. */
export async function install(source, target) {
  const next = `${target}.new`
  await rm(next, { recursive: true, force: true })
  await mkdir(next, { recursive: true })
  let release = null
  if (source) {
    const readJson = async (name) => JSON.parse(new TextDecoder().decode(await source.read(name)))
    const manifest = checkManifest(await readJson(MANIFEST_NAME))
    const card = (await source.has(CARD_NAME)) ? checkCard(await readJson(CARD_NAME)) : null
    const all = [...manifest.parts, ...(card?.files ?? [])]
    const twice = all.find((part, index) => all.findIndex((other) => other.file === part.file) !== index)
    if (twice) throw new Error(`the release has two files called ${twice.file}`)
    for (const part of all) {
      const data = await source.read(part.file)
      await checkPart(part, data)
      await writeFile(join(next, part.file), data)
    }
    release = { version: manifest.version, date: source.date, url: source.url, manifest, card }
  }
  await writeFile(join(next, 'release.json'), JSON.stringify(release ?? { manifest: null }))
  await rm(target, { recursive: true, force: true })
  await rename(next, target)
  return release
}

async function main([option, ...directories]) {
  if (option !== undefined && (option !== '--from' || !directories.length)) throw new Error('usage: fetch-firmware.mjs [--from DIRECTORY...]')
  const source = option
    ? await fromDirectories(directories.map((directory) => resolve(directory)))
    : await fromServer(repository, process.env.FORGEJO_TOKEN || process.env.GITHUB_TOKEN)
  const release = await install(source, join(website, 'public/firmware'))
  console.log(
    release
      ? `Firmware ${release.version} is in public/firmware, ${release.card ? 'with' : 'without'} the files for the SD card`
      : `${repository.url} has no release that can be seen. The flasher will say that there is no firmware yet.`,
  )
}

if (process.argv[1] === fileURLToPath(import.meta.url)) {
  main(process.argv.slice(2)).catch((error) => {
    console.error(`fetch-firmware: ${error.message}`)
    process.exitCode = 1
  })
}
