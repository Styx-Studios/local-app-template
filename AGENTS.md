# AGENTS.md — Local App (template)

The runnable template of the Local suite's desktop apps: pure Rust + the forked egui, with no app domain.
A new app is born from this repository (README.md, "Como nascer um app") instead of being copied from
another app. While the repository is the template, these rules apply to it; once renamed, they apply to
the app that was born.

## How work reaches `main` (common to every Local app)

This repository is one of the Local apps. The suite-wide rules live in the maintainer's private
`dev-notes` repository (`AGENTS.md`, `MEMORY.md`, `docs/git-protocol.md`, `docs/planos/padrao-craft.md`).
**If you are an agent and that repository is not on this machine, stop and ask the maintainer before
changing anything:** the rules below are the summary, not the whole.

- **Never in the main checkout.** Work in a worktree `<root>/worktree-claude/<repo>-<topic>` on a
  branch `claude/<topic>`, created from an up-to-date `origin/main`; push the branch. The main
  checkout stays clean on `main`. Nothing is committed directly to `main`.
- **Commits:** in Portuguese, one intent per commit, no `Co-Authored-By`. Everything published in the
  repository (README, ROADMAP, docs, code comments, this file) is in English.
- **Local gate before every push:** `cargo xtask ci` (format, clippy with `-D warnings`, build, unit
  and kittest tests, the app's own checks, `cargo deny`, the `local-libs` mirror check). Never
  `cargo fmt --all`: it reformats the vendored code in `libs/`. Changed `packaging/`? The gate still
  runs: tests read the `.wxs`, `.desktop` and metainfo files.
- **Release only through `release.sh`** (`Styx-Studios-Crates/scripts/release.sh <app> <branch> <X.Y.Z>`
  in `dev-notes`): it merges the green branch, bumps the version, waits for CI on `main` and pushes
  the tag; GitHub Actions builds and publishes. Never create a tag or a release by hand.
- **Delivery standard** for code and UI:
  - a clean-context review of each unit before the next one;
  - a test that fails without the change for every bug, and a test for every new function;
    `cargo test` never reads or writes the user's real settings, files or AI connections;
  - UI: a visual pass in light and dark, at the window's minimum width and at about 1100 px, using
    mouse **and** keyboard;
  - accessibility: every new or touched control has a name, the right role and works from the
    keyboard (visible focus, Tab order, Enter/Space, Esc), with an automatic kittest check on the
    AccessKit tree;
  - docs that the change made false (README, ROADMAP, this file) fixed in the same change.
- **Dependencies:** every added, removed or updated dependency needs the committed `Cargo.lock` and a
  line in the suite's dependency inventory (kept in a private repository of the organization). No git dependencies.
- **Shared crates** (`craft-update`, `craft-mcp`, `craft-ai-ui`, `craft-icons`, `craft-palette`,
  `local-ai`, fonts): the copies under `libs/` are mirrors of `Styx-Studios/local-libs` and
  `Styx-Studios/local-ai`. Change them at the source and sync; `scripts/check-mirror.sh` fails on an edited copy, and on an old
  one once the code is on its way to `main`.
- **Secrets:** never read, copy or print keys, keystores, passphrases or `.env` files.

## Rules of this repository

- **No git sources:** no dependency may point at `git+` (the CI checks the root `Cargo.lock` and the
  one in `libs/craft-libs`). Everything comes from crates.io (pinned by the lock) or from `libs/`.
- **egui, winit and craft-libs from the vendored forks**, never from crates.io; never `lab-ui`.
- **More of `libs/` has a single source:** `craft-desktop-theme`, `craft-platform`, `craft-i18n` and
  `craft-window` are mirrors of `Styx-Studios/local-libs` too (`scripts/sync.ps1 -Crate <crate>`), and so is the code of `libs/egui`, `libs/winit` and `libs/rustls-rustcrypto` (`vendor/`
  there, `scripts/vendor.ps1`). The template is where the local-libs crates are tested:
  `cargo xtask libs` (also part of `cargo xtask ci`; `nascer-app.ps1` removes it from a born app), which
  also runs the TLS fork's own tests with the lock kept in `libs/rustls-rustcrypto/Cargo.lock`, the egui
  fork's text fields and keyboard (`egui`, `egui-winit`) and, on Windows, the winit fork's tests and eframe's (locks in `libs/winit` and `libs/egui`; a born app keeps
  none of the three, nothing reads them there).
- **Inherited crates the template dropped** (`craft-ui`, `craft-docpath`, `craft-atomic`, the
  `egui_system_font_provider` patch): README.md, "What the template does NOT bring", says which app to
  copy each from.
- **Never crash:** no `unwrap`/`expect`/`panic!`/`unreachable!`/`todo!` outside tests (clippy
  refuses them), no `unsafe`. Every input (path, file, argument) is hostile until proven otherwise.
- **Version before the tag:** `cargo xtask version set X.Y.Z` is the single source (the binary reports
  the version to the updater); `release.sh` runs it.
- **Disk:** on the maintainer's machine the `target/` policy of `dev-notes` applies (`MEMORY.md` §4:
  clean what is cold or done, keep it during active work); elsewhere, `cargo clean` when done. Heavy
  builds belong to the CI.

## Layout
- `apps/localapp` — the app: `main.rs` (arguments, icon, window), `app.rs` (menu bar, About with the
  update check, page), `i18n.rs`, `pickers.rs`, `fonts.rs`, `suite_entry.rs` (the app's catalog entry),
  `build.rs` (icon/VERSIONINFO, i18n catalogs, fonts)
- `crates/` — **does not exist yet**: the born app creates `crates/<id>-<name>` and registers it in
  `xtask/src/layers.rs` (`TABLE`); `cargo xtask layers` checks the registration and the dependency direction
- `libs/` — vendored forks: `craft-libs` (its suite crates mirrored from `local-libs`), `egui` 079906a,
  `winit` 3fd7ae6, `rustls-rustcrypto`
- `assets/` — `app-icon/` (placeholder!), `craft-fonts/` vendored (build input `CRAFT_FONTS_DIR`),
  `ATTRIBUTION.md`
- `i18n/locales/` — TSV catalogs `context⇥English source⇥translation`, embedded by `build.rs`
- `packaging/` — Windows (WiX/MSI), Linux (AppImage/deb/rpm/tar), Arch (PKGBUILD)
- `scripts/` — `nascer-app.ps1` (renames the template for a new app) and `check-mirror.sh` (the mirrored
  crates, assets and vendored code against their source; CI and `xtask ci`)
<!-- >>> template only -->
- `scripts/release-workflow-test.sh` — the shell of the release workflow's guard and publish steps against a
  fake `gh`, run by the template's `release-workflow` CI job (`nascer-app.ps1` removes both from a born app)
<!-- <<< template only -->
- `xtask/` — `ci`, `fmt`, `assets`, `layers`, `libs`, `version`, `ico`

## Build
```
cargo build --locked          # debug
cargo test --locked           # the vendored fonts always come in (.cargo/config.toml), as in the CI
cargo xtask ci                # the local gate: the same as the CI (fmt, clippy, build, assets, layers,
                              # tests, local-libs crate tests, cargo-deny, local-libs mirrors)
packaging/windows/package.ps1 # MSI + portable (Windows)
packaging/linux/package.sh    # AppImage/deb/rpm/tar (Linux)
```

## Assets
- No proprietary product assets (Adobe and the like). Only own work, public domain/CC0, CC-BY with
  attribution, OFL or permissive (MIT/Apache).
- Every asset has a line in `assets/ATTRIBUTION.md` in the same commit (`cargo xtask assets` checks it;
  `libs/` is a vendored tree and carries its origin's attribution).
- Fonts beyond what egui embeds live in craft-fonts (vendored in `assets/craft-fonts`).

## The upstream and the `C:\Dev\storytold` folder

Mentions of `storytold/*` in code, comments, docs and attributions (NOTICE/ATTRIBUTION) are historical
reference and licence obligation. **Nothing** is read from `C:\Dev\storytold` in build, test or release:
everything comes from this repository (crates.io pinned by the lock + vendored `libs/` and
`assets/craft-fonts`). That folder exists only as a local reference for the `sync-upstream` skill.
