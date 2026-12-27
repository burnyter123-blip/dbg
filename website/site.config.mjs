const slug = 'burnyter123-blip/dbg'
const url = `https://github.com/${slug}`

export const repository = {
  slug,
  url,
  releasesUrl: `${url}/releases`,
  api: 'https://api.github.com',
  fileUrl: (path) => `${url}/blob/main/${path}`,
}
