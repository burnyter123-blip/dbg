// 'forgejo' or 'github'
const kind = 'forgejo'
const server = 'https://git.gnm.dev'
const slug = 'Mathias/dbg-device'

export const repository = {
  kind,
  slug,
  url: `${server}/${slug}`,
  releasesUrl: `${server}/${slug}/releases`,
  api: kind === 'github' ? 'https://api.github.com' : `${server}/api/v1`,
  fileUrl: (path) =>
    kind === 'github' ? `${server}/${slug}/blob/main/${path}` : `${server}/${slug}/src/branch/main/${path}`,
}
