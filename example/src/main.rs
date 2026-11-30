use flutter_glfw::window::{WindowArgs, WindowMode};
use flutter_glfw::AppArgs;
use std::path::{Path, PathBuf};
use tobii_eye_tracker_plugin::TobiiPlugin;

mod paths;

use paths::{resolve_assets, resolve_icu, Platform};

fn main() {
    env_logger::init();

    let exe_dir = std::env::current_exe()
        .ok()
        .and_then(|exe| exe.parent().map(Path::to_path_buf))
        .unwrap_or_else(|| PathBuf::from("."));

    // Directory produced by `flutter build bundle` (contains kernel_blob.bin,
    // the asset manifest, fonts, ...).
    let assets_dir = match resolve_assets(
        &exe_dir,
        std::env::var_os("FLUTTER_ASSET_DIR").map(PathBuf::from),
        Platform::current(),
    ) {
        Ok(path) => path,
        Err(error) => fail(&error),
    };

    // Official engine builds ship `icudtl.dat` separately instead of linking it
    // into libflutter_engine, so the embedder has to be told where it lives.
    let icu_data = match resolve_icu(
        &exe_dir,
        std::env::var_os("FLUTTER_ICU_DATA").map(PathBuf::from),
        Platform::current(),
    ) {
        Ok(path) => path,
        Err(error) => fail(&error),
    };

    let mut args = Vec::new();
    if let Ok(snapshot) = std::env::var("FLUTTER_AOT_SNAPSHOT") {
        if std::path::Path::new(&snapshot).exists() {
            args.push(format!("--aot-shared-library-name={}", snapshot));
        }
    }

    let mut desktop = flutter_glfw::init().expect("failed to initialize glfw");

    let app = desktop
        .create_app(AppArgs {
            assets_path: assets_dir,
            icu_data_path: Some(icu_data),
            engine_args: args,
            context_api: None,
        })
        .expect("failed to create app");

    // Register the tobii_eye_tracker embedder plugin before the window exists:
    // it wires up the `tobii_eye_tracker` MethodChannel that the Dart
    // `TobiiEyeTracker` API talks to.
    app.add_plugin(TobiiPlugin::default());

    let window_args = WindowArgs {
        width: 1280,
        height: 720,
        title: "Tobii Hub",
        mode: WindowMode::Windowed,
    };
    let _window = app
        .create_window(&window_args)
        .expect("failed to create window");

    app.run(None, None).expect("engine run failed");
}

fn fail(error: &impl std::fmt::Display) -> ! {
    eprintln!("tobii-hub: {error}");
    std::process::exit(1);
}
