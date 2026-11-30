# tobii_eye_tracker

A [flutter-rs](https://github.com/flutter-rs/flutter-rs) plugin that bridges the
**Tobii Eye Tracker** to Dart through the Tobii **Stream Engine** C API. The
library is loaded at run time — `libtobii.so` on Linux (from an installed
[tobii-linux](https://github.com/Skyggedans/tobii-linux)),
`tobii_stream_engine.dll` on Windows (from the user's Tobii software) — and the
plugin subscribes to the head-pose / gaze / presence streams, surfacing every
sample to Dart as broadcast `Stream`s.

```
 Tobii tracker ──> Stream Engine library (loaded at run time)
                          │  gaze / head pose / presence callbacks
                          ▼
                   tobii_eye_tracker (Rust plugin)
                          │ MethodChannel "tobii_eye_tracker"
                          ▼
                   TobiiEyeTracker (Dart)  ──> Stream<GazeSample> …
```

![The hub running: the head pose as MediaPipe's canonical face, the gaze point, and the head and gaze readouts](screenshots/tobii-hub.png)

## Layout

| Path        | What it is                                                                 |
|-------------|---------------------------------------------------------------------------|
| `lib/`      | Dart API (`TobiiEyeTracker`, `GazeSample`, `HeadSample`, …).                      |
| `rust/`     | The flutter-rs embedder plugin crate (`tobii_eye_tracker_plugin`, `TobiiPlugin`). |
| `example/`  | A flutter-rs app: the live head pose and gaze point on one rectangle.      |

The "native" side of this plugin is **Rust running inside the embedder**, not a
standard pubspec-managed platform plugin. You register it once at startup:

```rust
use tobii_eye_tracker_plugin::TobiiPlugin;

let window = desktop.create_window_with_icu(/* … */)?;
window.add_plugin(TobiiPlugin::default());
window.run(None, None)?;
```

## Dart API

```dart
import 'package:tobii_eye_tracker/tobii_eye_tracker.dart';

final tobii = TobiiEyeTracker.instance;

// any mix of gaze, presence and head pose.
await tobii.subscribe(gaze: true, presence: true);

tobii.gaze.listen((g) {
  if (g.valid) print('gaze: ${g.x}, ${g.y}'); // normalized 0..1, top-left origin
});
tobii.status.listen((s) => print(s));          // subscribed / refused / closed / error

// later:
await tobii.unsubscribe();
```

Streams: `gaze` (`GazeSample`), `head` (`HeadSample`: the Stream Engine's head
pose, absolute, in the display frame, mm + radians, with validity), `presence`
(`PresenceSample`), `status` (`TobiiStatus`).

## Requirements

- A Flutter SDK on `PATH`, Flutter 3.50 or newer (the flutter-rs backend's
  multi-window API needs it; built and tested against 3.51.0-1.0.pre).
- `libflutter_engine.so` on Linux, `flutter_engine.dll` on Windows, matching
  your SDK's engine hash: `bin/internal/engine.version`, or
  `bin/cache/engine.stamp` on SDKs that no longer ship the former.
- Rust, and libclang for the bindgen run of `flutter-engine-sys`. The plugin
  builds on Rust 1.88; the example's host needs 1.95 (`flutter-glfw`), plus
  pkg-config with the X11 and Wayland development packages, and cmake when
  there is no system GLFW 3.4 to link.
- Nothing else checked out next to this repository: the flutter-rs crates come
  from the fork [Skyggedans/flutter-rs](https://github.com/Skyggedans/flutter-rs),
  pinned by revision in both `Cargo.toml`s. The plugin needs the fork's
  `FlutterEngine::post_message`, which upstream flutter-rs does not have.
- **Linux:** the [tobii-linux](https://github.com/Skyggedans/tobii-linux)
  packages, which install `libtobii.so` (the Stream Engine 4.25-shaped clone)
  and `tobiid`, and a tracker. The library is itself a `tobiid` client: it uses
  the daemon at `$XDG_RUNTIME_DIR/tobiid.sock` (else `/tmp/tobiid.sock`) when
  one is listening, and otherwise starts `tobiid` itself. The packages also
  install it as a socket-activated user service, so a daemon is usually
  already running.
- **Windows:** the Tobii software with Stream Engine 4.x — Tobii Experience or
  Tobii Game Hub — running, and a supported tracker. The plugin loads the DLL
  from that installation; nothing Tobii-made is bundled here.
- The version gate accepts **4.x only**; any other library is refused, and the
  status message names its version.

`TOBII_STREAM_ENGINE_LIB` overrides the search on both platforms with exactly
one path: if it is set and unusable, the plugin reports that path and does not
fall back to the default locations.

## Running the example

```bash
cd example
./run.sh
```

`run.sh` takes `libflutter_engine.so` from `$FLUTTER_ENGINE_LIB_DIR` if it is
set, else from `example/.engine/`, else from a `flutter-app-template/.engine`
next to this repository, and prints how to download it when none has it. It
then compiles the Dart bundle, builds the Rust host with the engine on the link
path, and launches it.
The app subscribes as it starts. The head, drawn as MediaPipe's canonical face
(points or a wireframe), turns as yours does, and a dot follows your gaze on the
same rectangle. **HEAD** and **GAZE** switch each layer and its subscription,
**RECENTRE** takes the head's current pose as straight ahead, and the lines
under the rectangle say what each stream and the daemon are doing.

On a Wayland session the backend logs one GLFW "window position" error as the
window is created: Wayland does not let a client read its own position. The
window still opens and renders; `FLUTTER_GLFW_PLATFORM=x11` runs on XWayland
instead and does not log it.

## Building and testing

Whatever links, the plugin's tests and the host, needs `libflutter_engine.so`
on the link path; `cargo check`, `cargo clippy` and the Dart tests do not.
Fetch it once into `example/.engine/`, for the engine your Flutter SDK names:

```bash
FR="$(dirname "$(dirname "$(readlink -f "$(which flutter)")")")"
EV=$(cat "$FR/bin/internal/engine.version" 2>/dev/null || cat "$FR/bin/cache/engine.stamp")
mkdir -p example/.engine
curl -fSL -o example/.engine/emb.zip \
  "https://storage.googleapis.com/flutter_infra_release/flutter/$EV/linux-x64/linux-x64-embedder.zip"
unzip -o example/.engine/emb.zip libflutter_engine.so LICENSE.embedder-archive.md -d example/.engine
```

Then, from the repository's root (the fork's build script wants an absolute
path):

```bash
export FLUTTER_ENGINE_LIB_DIR="$PWD/example/.engine" LD_LIBRARY_PATH="$PWD/example/.engine"
(cd rust && cargo test && cargo clippy --all-targets)
flutter test && (cd example && flutter test)
bash packaging/appimage/test-staging.sh
```

## Stream Engine backend

The library is never linked; it is opened at run time with `libloading`, so the
crate builds on a machine with no Tobii software and a missing library is a
status message, not a startup failure. The search order:

1. `TOBII_STREAM_ENGINE_LIB`, a full path — the only path tried when it is set.
2. **Linux:** `libtobii.so` through the dynamic loader (honours
   `LD_LIBRARY_PATH`, `ld.so.cache`, `/usr/lib`), then `<exe_dir>/libtobii.so`,
   then `<exe_dir>/../lib/libtobii.so`.
3. **Windows:** `tobii_stream_engine.dll` next to the executable, then the
   normal `LoadLibrary` search, then `%ProgramFiles%\Tobii\Tobii EyeX\`,
   `%ProgramFiles(x86)%\Tobii\Tobii EyeX\` and the newest
   `%LocalAppData%\TobiiGameHub\app-*\`, descending one level into those
   directories.
4. Otherwise the status names every path tried.

Once a library is found, the 4.x symbol table is resolved before anything is
created. A missing symbol, a non-4.x version or a failed device open ends the
session with an error status; the app stays open and keeps showing it.

## Packaging

Both packages are built by the `release` workflow on `v*` tags and uploaded as
workflow artifacts (`linux-appimage`, `windows-nsis`); nothing is published to a
GitHub release.

Linux **AppImage** — the hub only; it needs installed `tobii-linux` packages:

```bash
export FLUTTER_ENGINE_LIB_DIR=/path/to/engine   # holding libflutter_engine.so and its licence
export FLUTTER_ICU_DATA=/path/to/icudtl.dat
bash packaging/appimage/build.sh
# → dist/Tobii-Hub-<version>-x86_64.AppImage
```

`APPIMAGETOOL` names the `appimagetool` binary; `PATCHELF`, when present, sets
the interpreter RPATH. The AppImage runs without installation:
`chmod +x dist/Tobii-Hub-*.AppImage && ./dist/Tobii-Hub-*.AppImage`. Systems
without FUSE (containers, some minimal distributions) run it with
`--appimage-extract-and-run`.

Windows **NSIS** installer, from a shell with the MSVC environment:

```powershell
pwsh -File packaging/windows/build.ps1 -EngineDir C:\path\to\engine
# → dist\Tobii-Hub-<version>-setup.exe
```

The script builds the release exe, the Dart bundle and the Flutter engine, and
stages the runtime DLLs the exe imports and the engine's licence text.
`-OutDir` and `-IcuData` override the output directory and the ICU data path.

The application icon reproduces the Tobii eye mark, a trademark of Tobii AB; it
is not covered by the MIT licence (see [NOTICE](NOTICE)). The mark is used to
identify interoperability with Tobii devices, not to suggest affiliation with
or endorsement by Tobii AB.

There is no macOS build: Tobii publishes no macOS Stream Engine, so a DMG would
install an application with no tracker backend.

## Note on flutter-rs

flutter-rs's `EventChannel` is currently disabled, so events are pushed to Dart
as `MethodChannel` "invoke method" calls and re-exposed as Dart `Stream`s. The
session thread hops each emit onto the platform thread via
`FlutterEngine::run_on_platform_thread` + `FlutterEngine::post_message` (a small
public helper added to `flutter-engine` for out-of-tree plugins).

## License

MIT ([LICENSE](LICENSE)), except for what the example bundles from others:
MediaPipe's canonical face model (`example/lib/canonical_face.dart` and
`canonical_face_mesh.dart`) and the Roboto font (`example/assets/fonts/`), both
Apache-2.0. Their licence texts and the notice are in
[example/third_party/](example/third_party/). The Tobii eye mark in the
application icon is a trademark of Tobii AB and is not covered by the MIT
licence; see [NOTICE](NOTICE).
