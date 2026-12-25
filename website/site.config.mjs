const kind = 'github'
const server = 'https://github.com'
const slug = 'burnyter123-blip/dbg'

export const repository = {
  kind,
  slug,
  url: `${server}/${slug}`,
  releasesUrl: `${server}/${slug}/releases`,
  api: kind === 'github' ? 'https://api.github.com' : `${server}/api/v1`,
  fileUrl: (path) =>
    kind === 'github' ? `${server}/${slug}/blob/main/${path}` : `${server}/${slug}/src/branch/main/${path}`,
}
