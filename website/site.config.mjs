/**
 * Where the project lives. Moving it to another server is a change of this file only.
 *
 * kind: 'forgejo' or 'github', which decides how the API is asked for the latest release.
 */
const kind = 'forgejo'
const server = 'https://git.gnm.dev'
const slug = 'Mathias/dbg-device'

export const repository = {
  kind,
  slug,
  url: `${server}/${slug}`,
  releasesUrl: `${server}/${slug}/releases`,
  api: kind === 'github' ? 'https://api.github.com' : `${server}/api/v1`,
  /** The page of a file, for links from the documentation. */
  fileUrl: (path) =>
    kind === 'github' ? `${server}/${slug}/blob/main/${path}` : `${server}/${slug}/src/branch/main/${path}`,
}
