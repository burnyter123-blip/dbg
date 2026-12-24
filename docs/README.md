# Website

The documentation and the web flasher, made with VitePress.

```sh
pnpm install
pnpm firmware        # copy the latest release into public/firmware (about 140 MB)
pnpm dev             # http://localhost:5173
pnpm test            # board settings, release files, formats
pnpm build
pnpm test:flow       # the flasher in headless Chrome with a simulated board, after a build
```

`pnpm firmware --from ../firmware/dist ../sdcard/dist` offers what you have built with
`../firmware/package.sh` and `../sdcard/package.sh`. For a private repository, put a token into `FORGEJO_TOKEN`
or `GITHUB_TOKEN`. Without a release the site still builds, and the flasher says so.

- `site.config.mjs`: the server and the name of the repository. Change only this
  file to move from Forgejo to GitHub.
- `boards/*.json`: the boards of the website. The tests of the firmware read them too.
- `../rdbg/crates/rdbg-app-core/catalog.json`: the systems on the page “Supported systems”,
  shared with the app. The site does not build without it.
- `flasher/`: checks, formats and the access to the board, without any interface.
- `.vitepress/theme/`: the look, the home page and the interface of the flasher.
- `DOCS_BASE=/dbg-device/ pnpm build` builds for a path below a domain. The flasher
  needs HTTPS or `localhost`.
- `CHROME` names the browser for `pnpm test:flow`, `/usr/bin/google-chrome` without it.
  `pnpm test:flow --screenshots` puts pictures into `test/screenshots`.

The pictures of the boards come from their manufacturers. Each file in `boards/`
names the source and the licence. The font Geist is under the SIL Open Font License,
see `public/fonts/Geist-LICENSE.txt`.
