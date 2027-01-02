# Documentation site

The site is built with [Astro](https://astro.build) and
[Starlight](https://starlight.astro.build) from the Markdown under `docs/`.
`docs/` stays the source of truth; nothing in this directory is content.

```sh
cd docs/site
npm ci
npm run dev     # http://localhost:4321, rebuilds on change (rerun `npm run sync` after editing docs/)
npm run build   # static site in dist/; fails on broken internal links
```

`scripts/sync.mjs` copies `docs/**/*.md` into `src/content/docs/` (generated,
ignored by Git) and adapts it:

- `README.md` becomes the section index; `OPEN_CORE.md` becomes `/open-core/`.
- The leading `# Title` is dropped, since Starlight renders the front-matter
  title.
- Relative links to other docs pages become site routes; links to the rest of
  the repository become GitHub links.
- `status: stub` and `status: draft` pages get a banner.
- Figure data in `docs/figures/data/` is copied to `public/figures/`.

The Concepts sidebar is read from `docs/concepts/README.md`: each `##` heading
is a group and each list link an entry, so reorder pages there.

Front matter must be valid YAML: quote a `title` or `description` that
contains `: `.

## Hosting

The site is live at <https://materia-docs.joao-9f7.workers.dev>.

The site is served by Cloudflare Workers (static assets) and deployed by
Workers Builds from the GitHub repository on every push to `main`:

| Setting | Value |
|---|---|
| Path (root directory) | `docs/site` |
| Build command | `npm run build` |
| Deploy command | `npx wrangler deploy` |
| Build watch paths | include `docs/*` |

`wrangler.jsonc` names the Worker and points it at `dist/`; the Node version
comes from `.node-version`.

## Figures

A Markdown page embeds an interactive figure as

```html
<figure class="materia-figure" data-figure="NAME">
<figcaption>What the reader should see.</figcaption>
</figure>
```

followed by a Markdown line linking the data, for GitHub readers.
`src/scripts/figures.ts` renders it from `/figures/NAME.json`. The data is
computed by `docs/figures` with the real kits, never by hand:

```sh
# from the repository root: check the committed data is current
./haxeon/scripts/haxeon workspace test --workspace materia.workspace.toml --only docs-figures
# recompute it after a kit change, then review the diff
DOCS_FIGURES_WRITE=1 ./haxeon/scripts/haxeon workspace test --workspace materia.workspace.toml --only docs-figures --no-test-cache
```

## API reference

`/reference/` is generated from the kits' source. `docs/api/generate.py` walks the editor's package
graph, describes each package with `haxeon doc` (typed, as `haxeon check` types it; Haxeon's API model,
`haxeon/docs/design/API_MODEL.md`) and writes each kit's public API as one JSON file to `docs/api/data/`.
`scripts/reference.mjs` renders those files into a page per package, and links `Type` and
`Type.member` code spans on concept and tutorial pages to their entries when the name is unique.

The data is committed, so the site builds without Haxeon. Regenerate it after changing a kit's public
API; CI runs `docs/api/generate.py --check` and fails when it is stale:

```sh
docs/api/generate.py
```

In a checkout with other uncommitted work, generate from a clean checkout of `HEAD` so the data
matches what CI sees. It borrows this checkout's Haxeon and the vendored native sources that
package resolution checks:

```sh
w=$(mktemp -d)/src && git worktree add --detach "$w" HEAD
borrowed="haxeon core/collision/native/vendor/coal core/collision/native/vendor/v-hacd core/kinematics/native/vendor/proxsuite robotics/motion/native/vendor/eaik"
for s in $borrowed; do rmdir "$w/$s" && ln -s "$PWD/$s" "$w/$s"; done
MATERIA_API_SOURCE="$w" docs/api/generate.py; for s in $borrowed; do rm "$w/$s"; done; git worktree remove --force "$w"
```

## Live widgets

`<figure class="materia-figure materia-widget" data-widget="NAME">` runs real kit code in the reader's
browser through the docs runtime, `docs/runtime` (CncKit and ToolpathKit compiled to Wasm GC by
`docs/runtime/build.sh`). The figure's Markdown stays the fallback until the runtime loads, which
happens only when the widget scrolls near the viewport. The runtime is committed with a hash of its
inputs; CI fails when they change and runs `docs/runtime/check.mjs` against it.

## Screenshots and logo

The main page's images in `public/screens/` come from the editor itself: `docs/screens/capture.py`
opens each example in the browser build (`?example=ID`, headless Chrome), frames it, and writes the
whole editor for the hero, a social preview, and a thumbnail cropped to the machine. Publish the
examples into a web build first, then capture:

```sh
app/web/build-examples.sh DIR gantry-picker,robot-arm,sheet-router,cnc-router,printer,robot-welder,press-brake,mobile-base
# serve app/build/web/site with DIR as its examples/ (symlinks are enough), then:
docs/screens/capture.py --site SITE --editor gantry-picker gantry-picker robot-arm sheet-router cnc-router printer robot-welder press-brake mobile-base
```

The logo is `src/assets/materia-mark.svg` (also `public/favicon.svg`): an M drawn as one toolpath,
with the tool at its end. The site's accent colour is the logo's blue (`src/styles/brand.css`).

## Manual screenshots, clips, and R2 media hosting

Editor manual screenshots (`/screens/manual-*.webp`) and looping workflow clips (`/clips/*.{mp4,webm,webp}`)
are declared in [`docs/shots.json`](../shots.json) and exported from headless `UsabilitySuite` captures:

```sh
# From the repository root: verify manifest, capture steps/crops, output files, and docs/manual/*.md refs
python3 app/tools/visual-gallery.py export-docs --check \
  --manifest docs/shots.json \
  --capture-dir app/build/usability-visual \
  --dark-dir app/build/usability-visual-dark

# Quick check without captures (also run by `npm run media:check` and CI)
npm --prefix docs/site run media:check

# Export into a clean staging directory with a deterministic SHA-256 manifest for incremental upload
python3 app/tools/visual-gallery.py export-docs \
  --manifest docs/shots.json \
  --capture-dir app/build/usability-visual \
  --dark-dir app/build/usability-visual-dark \
  --output-root /tmp/materia-media \
  --only-kind clip \
  --write-manifest /tmp/materia-media/media-manifest.json
```

`export-docs` supports `--output-root <dir>` (default: repository root), `--only-kind {all,shot,clip}`,
`--check`, and `--write-manifest <path>` (records `path`, `sha256`, `bytes`, `kind`, and `theme` sorted by path).

### Optional external media base URL (Cloudflare R2 / CDN)

By default, pages serve root-relative `/screens/...` and `/clips/...` from `docs/site/public/`.
At build time, `scripts/media.mjs` (invoked by `scripts/sync.mjs` and `astro.config.mjs`) supports:

- `DOCS_CLIPS_BASE_URL` — rewrites `/clips/...` URLs only (takes precedence over `DOCS_MEDIA_BASE_URL`).
- `DOCS_MEDIA_BASE_URL` — rewrites both `/screens/...` and `/clips/...` URLs (and `og:image`).

The shared Cloudflare R2 bucket **`materia-media`** is provisioned with public `r2.dev` access and CORS
(`GET`/`HEAD` + `Range` headers for video seeking) at:

- Public base URL: `https://pub-a1b162ca143f4b17ad15bd3f17cc10c8.r2.dev`
- Docs clips prefix: `clips/` (`DOCS_CLIPS_BASE_URL=https://pub-a1b162ca143f4b17ad15bd3f17cc10c8.r2.dev`)
- Live walkthrough gallery mirror: `https://pub-a1b162ca143f4b17ad15bd3f17cc10c8.r2.dev/gallery/usability-visual/index.html`

Publish incrementally via Wrangler (SHA-256 manifest diffing skips unchanged objects):

```sh
# Sync docs clips + live walkthrough gallery mirror (covers + all Light/Dark videos & overlays)
python3 app/tools/visual-gallery.py publish-r2 --target all

# Sync only docs clips (or `npm --prefix docs/site run media:publish`)
python3 app/tools/visual-gallery.py publish-r2 --target docs-clips

# Mirror the full gallery including all WebP step screenshots
python3 app/tools/visual-gallery.py publish-r2 --target gallery --gallery-steps all
```

To serve docs clips directly from R2 on Cloudflare Workers Builds:

1. Set `DOCS_CLIPS_BASE_URL=https://pub-a1b162ca143f4b17ad15bd3f17cc10c8.r2.dev` in the `materia-docs` Workers Builds environment variables (or switch to a custom domain later with `wrangler r2 bucket domain add materia-media`).
2. Confirm a production build loads every clip cleanly (`DOCS_CLIPS_BASE_URL=https://pub-a1b162ca143f4b17ad15bd3f17cc10c8.r2.dev npm --prefix docs/site run build`).
3. Once verified in production, optionally remove `docs/site/public/clips/*.{mp4,webm}` from git and update the `docs.yml` check to `--only-kind shot`.

## Component catalogue

`/components/` is generated from MachineKit's component registry. The `docs-components` workspace
program (`docs/components/`) builds every recipe at its defaults and writes
`docs/components/data/components.json` (parameters, catalogue rows and their provenance,
connectors, mass, BOM line) and a GLB per part into `public/components/`, with its feature edges
as lines (CadKit's `MeshFeatureEdges`, the editor's rule), turned to the component's presentation
view (MachineKit's `ComponentView`). Threaded faces carry the editor's cosmetic thread texture
(CadKit's `ThreadSurface` and `ThreadTexture`), with one normal and shade texture per thread form in
`public/components/threads/`. It also writes the lighting from the
editor's Studio look (`haxeon.editor.ViewportLook`): one environment map per catalogue camera angle
in `public/components/environment/`, the exposure and tone mapping, and the look's roughness floor
on the exported materials, so a part reads as it does in the editor
(see [`app/plans/VIEWPORT_LOOK.md`](../../app/plans/VIEWPORT_LOOK.md)). `docs/screens/components.py`
renders the thumbnails from those GLBs with the same `<model-viewer>` settings the pages use
(`src/model-view.json`), so each thumbnail is its viewer's first frame. Regenerate after changing a
component or the look, then rerender:

```sh
DOCS_COMPONENTS_WRITE=1 ./haxeon/scripts/haxeon workspace test --workspace materia.workspace.toml --only docs-components --no-test-cache
docs/screens/components.py
```

Without `DOCS_COMPONENTS_WRITE` the workspace test fails when the committed data or models are stale.
