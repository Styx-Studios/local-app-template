//! `cargo xtask libs`: the tests of the suite's own crates (source of truth in the local-libs,
//! mirrored into `libs/craft-libs/crates/`).
//!
//! The local-libs is not a build workspace: its crates compile inside each app. This template is
//! where their own tests run, so a change in the source is tested before it is pushed to the apps
//! (`sync.ps1 -Dirs <this worktree>`, then this). They run in the `libs/craft-libs` workspace (with
//! its own lock and the same [patch] to the vendored egui/winit forks): cargo refuses to test a crate
//! with dev-dependencies that is not a member of the workspace it is run from.

/// The crates whose source is the local-libs. A crate that joins the local-libs joins this list.
pub const CRATES: &[&str] = &["craft-update", "craft-desktop-theme", "craft-icons", "craft-palette", "craft-ai-ui", "craft-mcp"];

/// Crates inherited from the upstream craft-libs that became ours (one source in the local-libs):
/// their tests run with every feature, the way the apps together use them.
pub const CRATES_ALL_FEATURES: &[&str] = &["craft-platform", "craft-i18n", "craft-window"];

pub fn run() -> Result<(), String> {
    test(CRATES, false)?;
    test(CRATES_ALL_FEATURES, true)
}

fn test(crates: &[&str], all_features: bool) -> Result<(), String> {
    let mut c = super::cargo();
    c.args(["test", "--locked", "--manifest-path", "libs/craft-libs/Cargo.toml"]);
    if all_features {
        c.arg("--all-features");
    }
    // The app's target dir, not a second one under libs/: most of the build is shared.
    if std::env::var_os("CARGO_TARGET_DIR").is_none() {
        c.arg("--target-dir").arg(super::root().join("target"));
    }
    for name in crates {
        c.args(["-p", name]);
    }
    super::run(c, &format!("cargo test --locked --manifest-path libs/craft-libs/Cargo.toml {}", crates.join(" ")))
}
