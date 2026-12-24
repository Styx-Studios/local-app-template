//! Local App - the Local suite's desktop template (Rust + egui, no account, no telemetry, no
//! third-party servers).
//!
//! Usage: `localapp [--version] [--help]`. A born app adds its own arguments here.
//!
//! On Windows, release builds are GUI-subsystem programs: launching the app opens no console
//! window. Their `--help` / `--version` output then has no console to go to; use a debug build or
//! a terminal that captures the child's output.
#![cfg_attr(all(target_os = "windows", not(debug_assertions)), windows_subsystem = "windows")]
#![forbid(unsafe_code)]
#![deny(clippy::unwrap_used, clippy::expect_used, clippy::panic, clippy::unimplemented, clippy::todo, clippy::unreachable)]

mod app;
mod fonts;
mod i18n;
mod pickers;
mod suite_entry;

use std::{path::PathBuf, process::ExitCode};

use app::LocalApp;
use craft_platform::graphics::{FailureText, Launch, answer_opengl_probe};
use suite_entry::APP;

/// Reverse-DNS app id: the Wayland app id, the `.desktop` file and the hicolor icon name. It must
/// match `packaging/linux/com.localapp.app.desktop` and the MSI's icon/registry names.
const APP_ID: &str = "com.localapp.app";

/// The window, taskbar and Dock icon, committed by `packaging/icons.sh`. The 256 px hicolor entry
/// is the runtime icon; the ICO built from the same SVG is the executable's (see `build.rs`).
fn app_icon() -> egui::IconData {
    let png: &[u8] = include_bytes!("../../../assets/app-icon/hicolor/256x256/apps/com.localapp.app.png");
    eframe::icon_data::from_png_bytes(png).unwrap_or_default()
}

const HELP: &str = "\
localapp - desktop template of the Local suite

USAGE: localapp [OPTIONS]

OPTIONS:
  -h, --help       print this help and exit
      --version    print the version and exit

The interface language follows the system's; the About window (Help menu) lets you pick another
one and checks for updates. Updates install from the GitHub releases of Styx-Studios/local-app-template.
";

fn main() -> ExitCode {
    // First of all, before anything that has an effect. Windows: `Launch` may start a copy of this
    // program just to see whether the OpenGL driver loads; in that copy this ends the process.
    let opengl = answer_opengl_probe();
    // Windows: the update helper is a copy of this program started with `--finish-update`. Nothing
    // else runs in that mode, and nothing at all happens off Windows.
    if let Some(result) = craft_update::self_update::finish(&APP, &std::env::args_os().skip(1).collect::<Vec<_>>()) {
        std::process::exit(i32::from(result.is_err()));
    }
    // Nothing but these flags is accepted: a born app grows its own arguments here (a library
    // directory, files to import, .) and rejects what it does not know.
    let mut unknown = Vec::new();
    for arg in std::env::args().skip(1) {
        match arg.as_str() {
            "--version" => {
                println!("{} {}", APP.id, env!("CARGO_PKG_VERSION"));
                return ExitCode::SUCCESS;
            }
            "-h" | "--help" => {
                print!("{HELP}");
                return ExitCode::SUCCESS;
            }
            other => unknown.push(other.to_string()),
        }
    }
    if !unknown.is_empty() {
        for option in &unknown {
            eprintln!("{}: unknown option `{option}`", APP.id);
        }
        eprintln!("\n{HELP}");
        std::process::exit(2);
    }

    // Who draws the window frame: this is the suite's one decision (the desktop on Windows, macOS
    // and X11; on Wayland, the compositor when it offers server-side decorations, the app on GNOME's
    // Mutter). `LOCALAPP_TITLEBAR=app|system` overrides it.
    let choice = craft_window::Choice::probe(craft_window::Prefix::new("LOCALAPP"));
    let viewport = craft_window::decorate(
        egui::ViewportBuilder::default().with_title(APP.name).with_min_inner_size([720.0, 440.0]).with_icon(app_icon()).with_app_id(APP_ID),
        choice.frame(),
    );
    let frame = choice.into_frame();
    let options = eframe::NativeOptions { viewport, ..Default::default() };
    // The app sets its language when it is created; the message of a window that never opens needs
    // it before that.
    i18n::set_language(i18n::AUTO);
    // On Windows: never Vulkan, OpenGL only where DirectX 12 has no usable GPU and its driver
    // loads in a copy of the app, a second start when the first finds no graphics, and a message when
    // nothing opens (see `craft_platform::graphics`). A born app with a control channel adds
    // `.automated(control.is_some())`: no message box with nobody to close it.
    Launch::new(APP.name)
        .probe_opengl(opengl)
        .record_in(graphics_record())
        .failure_text(failure_text())
        .run_to_exit_code(options, Box::new(move |cc| Ok(Box::new(LocalApp::new(cc, frame)))))
}

/// What the person reads when no graphics could open the window, in the current language.
fn failure_text() -> FailureText {
    FailureText::default().translated(|source| i18n::tr(source).to_owned())
}

/// The record of the last start's graphics, in the app's settings folder: the app has no log.
fn graphics_record() -> Option<PathBuf> {
    let settings = if cfg!(windows) {
        std::env::var_os("APPDATA").map(PathBuf::from)
    } else if cfg!(target_os = "macos") {
        std::env::home_dir().map(|home| home.join("Library").join("Application Support"))
    } else {
        std::env::var_os("XDG_CONFIG_HOME").map(PathBuf::from).or_else(|| std::env::home_dir().map(|home| home.join(".config")))
    };
    // A relative folder would leave the file wherever the app was started from.
    settings.filter(|folder| folder.is_absolute()).map(|folder| folder.join(APP.id).join("graphics.log"))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_app_id_is_reverse_dns_and_matches_the_desktop_file_name() {
        assert_eq!(APP_ID, "com.localapp.app");
        assert_eq!(APP_ID, format!("com.{}.app", APP.id));
    }

    /// The copy of the app that tries the OpenGL driver runs `main` down to this line, so nothing may
    /// come before it: not a lock, a file or a look at the arguments.
    #[test]
    fn main_begins_with_the_answer_to_the_opengl_probe() {
        let (_, body) = include_str!("main.rs").split_once("fn main() -> ExitCode {").expect("the start of main");
        let first = body.lines().map(str::trim).find(|line| !line.is_empty() && !line.starts_with("//"));
        assert_eq!(first, Some("let opengl = answer_opengl_probe();"));
    }

    #[test]
    fn help_documents_the_flags_the_parser_accepts() {
        for flag in ["-h", "--help", "--version"] {
            assert!(HELP.contains(flag), "{flag} is parsed but not documented");
        }
    }

    #[test]
    fn the_message_of_a_window_that_never_opens_is_translated() {
        for (code, _) in i18n::languages() {
            i18n::set_language(code);
            let _ = FailureText::default().translated(|source| {
                assert!(code == "en" || i18n::tr(source) != source, "{code}: no translation of {source:?}");
                String::new()
            });
        }
        i18n::set_language("pt-br");
        assert_eq!(failure_text().title, "O {app} não abriu");
        i18n::set_language(i18n::AUTO);
    }

    #[test]
    fn the_graphics_record_is_in_the_apps_own_folder() {
        if let Some(path) = graphics_record() {
            assert!(path.is_absolute() && path.ends_with(std::path::Path::new(APP.id).join("graphics.log")), "{path:?}");
        }
    }
}
