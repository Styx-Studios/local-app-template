# UPSTREAM-SYNC — Local App (template)

What in this repository comes from elsewhere, at which revision, and what to do when the upstream changes.

## Where this template came from

The tree was born from **local-photo v0.1.2** (`main` at `5d28483`), with the domain removed: the
photo/RAW/HEIF crates, the CLI/MCP, the wasm app, the camera assets, the macOS/FreeBSD/web packaging and
the photo docs went away; the skeleton stayed (a minimal egui app, workspace, CI, Windows/Linux/Arch
packaging, xtask, i18n, fonts). The icon is a grey placeholder with "?".

The template **has no upstream of its own**: it evolves with the craft standard
(`docs/planos/padrao-craft.md` in dev-notes). The origins below are those of the forks it carries.

## Vendored forks (`libs/`)

| Tree | Origin | Revision | Sync |
|---|---|---|---|
| `libs/egui` | storytold/egui (fork of egui) | `079906a4e03f06680c1e971808416a25827c6685` | the code (everything the build reads) is a mirror of `vendor/egui` in **`Styx-Studios/local-libs`**: change it there (`scripts/vendor.ps1`); the `sync-upstream` skill brings upstream fixes through that source. The suite's patches are in `PATCHES.md` |
| `libs/winit` | storytold/winit (fork of winit) | `3fd7ae64762f82a73b78bd24f453f82c4291067d` | the same, with `vendor/winit` |
| `libs/craft-libs` | storytold/craft-libs | base `1e6f1278` | `sync-upstream`, **except** the crates below, whose source is `local-libs` |
| `libs/craft-libs/crates/update`, `desktop-theme`, `icons`, `palette`, `ai-ui`, `mcp`, `platform`, `i18n`, `window` (the last three ours since 2026-12-04) | **`Styx-Studios/local-libs`** | `HASHES.<crate>` of the source | **out of `sync-upstream`**: change them in the source and replicate with `scripts/sync.ps1 -Crate <crate> -Mode push`; the copies here are mirrors, never edited in place. Their own tests run in this template (`cargo xtask libs`), not in the apps |
| `libs/rustls-rustcrypto` | RustCrypto/rustls-rustcrypto `0.0.2-alpha` (crates.io) | — | the code is a mirror of `vendor/rustls-rustcrypto` in **`Styx-Studios/local-libs`**: change it there (`scripts/vendor.ps1 -Lib rustls-rustcrypto`). `craft-update` pins this fork; the suite's patches (no rustls-webpki 0.102, `rsa` 0.10) are in `PATCHES.md` |
| `assets/craft-fonts` | mirror of **`Styx-Studios/local-libs`** (historical origin: storytold/craft-fonts) | tree checked against the source by `check-mirror` (no revision of its own) | build input (`CRAFT_FONTS_DIR`); a change of the fonts goes to `local-libs` (the single source) and is replicated with `sync.ps1 -Asset craft-fonts` |

`scripts/check-mirror.sh` (CI and `cargo xtask ci`) fails on any copy edited here.

Repository rule: nothing is read from `C:\Dev\storytold` in build, test or release. Mentions of
`storytold/*` in code, docs and attributions are historical reference and licence obligation.

## Suite catalog

`craft_update::suite` (in the mirrored crate) is the single source of every app's `App`. While this
repository is the template, it declares its own `App` in `apps/localapp/src/suite_entry.rs`; a born app
adds its entry in `local-libs` and points at the catalog (README.md, step 6).
