# local-app-template

The runnable template of the Local suite's desktop apps: pure Rust + the forked egui, CI on Ubuntu,
Windows and Arch, complete packaging, auto-update (`craft-update`), i18n, xtask, fonts — **with no app
domain**. Every new app of the suite is born here instead of being copied from another app (that is how
`craft-update` drifted between the apps).

It is not a template "per kind of app". Capability kits (Word's editor-kit, the player's media-kit,
Obsidian's vault-kit) are born from a finished real app, in `local-libs`, when there is a second
consumer — see `docs/planos/plano-bibliotecas.md` (F10).

## What comes ready

| Piece | Where |
|---|---|
| egui window with the right frame per desktop (probe + `craft-window`), menu bar, window menu when the app draws the frame | `apps/localapp/src/app.rs` |
| **About** window with the update check (`craft-update`), the update prompt at start and self-update by MSI/AppImage/pacman | `apps/localapp/src/app.rs`, `src/suite_entry.rs` |
| i18n by TSV catalog (`craft-i18n`), 3 sample translations (pt-br, es, ja), language picker | `i18n/locales/`, `apps/localapp/src/i18n.rs`, `build.rs` |
| Asynchronous native file picker (rfd 0.17 + pollster, without blocking the frame) | `apps/localapp/src/pickers.rs` |
| Embedded craft-fonts (CJK/Arabic/Hebrew/Devanagari) | `assets/craft-fonts/`, `apps/localapp/src/fonts.rs`, `build.rs` |
| CI: `check` jobs on Ubuntu and Windows (fmt, clippy `-D warnings`, build `--locked`, tests, gates), `arch` (`makepkg --printsrcinfo`), `deny` (cargo-deny), `mirror` (the local-libs mirrors) and `git-sources` (guard: no `git+` source) | `.github/workflows/ci.yml` |
| Release by a `v*` tag: WiX v5 MSI (Start menu **and** desktop shortcut), portable zip, AppImage/deb/rpm/tar, an Arch package with a stamped `pkgver` and `SHA256SUMS.txt` of every asset; a guard first (tag = version, commit on `main`, CI green), and a publish that never replaces a published file | `.github/workflows/release.yml`, `packaging/` |
| xtask: `ci`, `fmt`, `assets`, `layers`, `libs`, `version`, `ico` | `xtask/` |
| Vendored forks (egui 079906a, winit 3fd7ae6, craft-libs, rustls-rustcrypto) | `libs/` |
| The suite's shell pieces, vendored but not wired yet: `craft-icons`, `craft-palette`, `craft-ai-ui`, `craft-mcp`, `craft-tray` (tray icon and start with the system), and `craft-a11y` (the keyboard-reach check for UI tests) | `libs/craft-libs/crates/`, `Cargo.toml` (how to wire them) |
| Repository rules (deps/lock, commits, release, disk) | `AGENTS.md` |

The template is also where the `local-libs` crates are tested: `cargo xtask libs` (part of
`cargo xtask ci`) runs their own tests, those of the TLS fork, those of the egui fork's text fields and
keyboard and, on Windows, those of the winit fork and of eframe. `scripts/nascer-app.ps1` removes that step from a born app.

<!-- >>> template only -->
The template also tests the shell of the release workflow's guard and publish steps against a fake `gh`:
`scripts/release-workflow-test.sh`, run by the `release-workflow` CI job. A born app does not carry either
(`scripts/nascer-app.ps1` removes them, and this paragraph).
<!-- <<< template only -->

## How to give birth to an app (checklist)

`scripts/nascer-app.ps1` does 1–3 and 5 in a freshly cloned repository; the steps marked 🔑 are
decisions only you make.

1. **Create the repository** from this one: `gh repo create Styx-Studios/<repo> --public --source . --push`
   (or use the "Use this template" button). Clone it in `C:\Dev\Styx-Studios\<app>`.
2. **Rename**: `powershell -File scripts/nascer-app.ps1 -Id <id> -Name "<Name>"`, where `<id>` is the
   machine name (`localkeys`, lowercase, no space) and `<Name>` the display name (`Local Keys`). The script
   renames crates/package/binary/ids/env vars/folders, **generates new MSI GUIDs** and rewrites the
   identification points; it lists every file it touched.
   🔑 It does **not** choose the icon, tagline, packaging category or translations.
3. 🔑 **Icon**: replace the grey "?" placeholder — draw the SVG, point `packaging/icons.sh` at it, run it
   (`resvg`) and do the visual QA. See `assets/app-icon/README.md`.
4. 🔑 **GUIDs**: the script generates an UpgradeCode and the Component GUIDs. Never reuse the template's
   or another app's: the UpgradeCode identifies the product across versions (two apps with the same one
   overwrite each other) and a Component GUID is matched with what it installs.
5. **Packaging identity**: `apps/localapp/src/suite_entry.rs` (`APP`: id, name, tagline, repo),
   `packaging/linux/<id>.desktop` + `<id>.metainfo.xml.in`, `packaging/arch/PKGBUILD`,
   `packaging/windows/<id>.wxs` (name, manufacturer, registry keys), URLs in `package.ps1`, `nfpm.yaml`,
   `Cargo.toml` (`repository`). Note: see `App::bundle_id` in the `craft-update` crate (mirror in
   `libs/craft-libs/crates/update`): it returns `com.<id>.app` for the ids the crate knows and
   `ai.storyteller.<id>` for the others — irrelevant in practice because the apps install by MSI/pacman
   (the menu registration of "ran outside the package" is the only path that uses `bundle_id()`); decide
   whether the born app keeps `com.<id>.app` in the `.desktop`/MSI (the suite's default) or joins the
   crate's match.
6. **Entry in the suite catalog** (the step the template cannot do for you):
   1. In the `Styx-Studios/local-libs` repository (`C:\Dev\Styx-Studios-Crates\local-libs`), add the app's
      entry to `crates/update/src/suite.rs` (`pub const <APP>: App = .`) **and** to the `SUITE` list
      (adjust its size), with the real id, name, tagline and repo. Run the crate's tests here
      (`sync.ps1 -Crate update -Mode push -Dirs <this template>`, then `cargo xtask libs`).
   2. `powershell -File scripts/sync.ps1 -Crate update -Mode push -Dirs <app worktrees>` (one worktree per app,
      comma-separated) — copies the crate to each app's `libs/craft-libs` and compares by hash. Commit the source
      (with `HASHES.update`) and then each app branch.
   3. Here: replace the `App` declared in `apps/localapp/src/suite_entry.rs` with
      `craft_update::suite::<APP>` and delete the template notice from the file.
7. **Dependencies**: register every new dependency in the `Styx-Studios/local-deps` inventory
   (`DEPENDENCIES.md`, rule in that repository's `WORKFLOW.md`) and commit the `Cargo.lock`.
8. **First release**: through `release.sh` (`AGENTS.md`), which sets the version, tags and publishes.

## Layout

```
apps/localapp/     app: main.rs (arguments, icon, window), app.rs (menus/About/update), i18n.rs,
                   pickers.rs, fonts.rs, suite_entry.rs, build.rs (icon, i18n, fonts)
assets/            app-icon/ (placeholder), craft-fonts/ (vendored), ATTRIBUTION.md
i18n/locales/      translation catalogs (context ⇥ English source ⇥ translation)
libs/              vendored forks: craft-libs, egui, winit, rustls-rustcrypto
packaging/         env.sh, fonts.sh, icons.sh, linux/, arch/, windows/
scripts/           nascer-app.ps1 (renames the template), check-mirror.sh (the local-libs mirrors)
xtask/             ci, fmt, assets, layers, libs, version, ico
```

Where to write the app: `apps/localapp/src/app.rs` (`LocalApp::page`) is the page; the rest is the frame
the suite shares. Inner layers: create `crates/<id>-<name>` and register it in `xtask/src/layers.rs`
(`TABLE`) — the `cargo xtask layers` gate checks the registration and the directions.

## Build and checks

```
cargo build --locked                  # debug (CRAFT_FONTS_DIR=assets/craft-fonts for the CJK fonts)
cargo test --locked                   # tests
cargo xtask ci                        # the local gate: what the CI runs
cargo xtask fmt                       # fmt --check of the members only (libs/ stays as it came)
cargo xtask assets                    # every asset has a line in assets/ATTRIBUTION.md
cargo xtask layers                    # crate layers
cargo xtask libs                      # the local-libs crates' own tests (template only)
packaging/windows/package.ps1         # MSI + portable (Windows; needs WiX v5)
packaging/linux/package.sh            # AppImage/deb/rpm/tar (Linux; needs nfpm/appimagetool)
```

Do not leave `target/` behind: `cargo clean` after local use — heavy builds belong to the CI.

## What the template does NOT bring (on purpose)

- **Kits/capabilities** (editor, media, vault): born in `local-libs` when there is a real app and a
  second consumer.
- **The suite shell in the UI** (gear, theme button and palette in the top bar, settings, AI panel): the
  crates are vendored here (`craft-icons`, `craft-palette`, `craft-ai-ui`, `craft-mcp`), the UI is not
  wired yet; the model is the Local Mind.
- **Inherited craft-libs crates the template dropped**: copy the one you need, with its line in
  `libs/craft-libs/Cargo.toml`, from an app that carries it — `craft-ui` from the Local Writer,
  `craft-docpath` from the Local PDF, `craft-atomic` from the Local Agenda; the
  `egui_system_font_provider` patch (root `Cargo.toml`) from the Local Image.
- **macOS/FreeBSD/web packaging**: outside the suite's current release standard; an app that needs it
  copies it from an app that has it.
- **A control server**: domain, not skeleton.
- **Persisted preferences (window, language)**: the app decides the format and where to write; here the
  language is the system's at every start.
- **File log, single instance, tray, global shortcuts**: each app adds them when it needs them (and
  registers the dependency in `local-deps`).

## Maintaining the template

The template evolves with the craft standard (`docs/planos/padrao-craft.md` in dev-notes): when an app
learns a lesson that holds for all (CI, packaging, updater), the change comes here first, and the apps
take it at their next touch. The crates and the vendored code whose source is `local-libs` are the
exception: they change there, and the copies here are mirrors that are **never** edited in this
repository.

## License

MIT OR Apache-2.0, like the rest of the suite (`LICENSE-MIT`, `LICENSE-APACHE`, `NOTICE` with the
third-party licenses).
