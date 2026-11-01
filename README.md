# tobii_hub

A [flutter-rs](https://github.com/flutter-rs/flutter-rs) plugin that bridges the
**Tobii Eye Tracker** to Dart. It connects to the `tobiid` daemon's Unix socket,
subscribes to the head-pose / gaze / presence streams and surfaces every sample
to Dart as broadcast `Stream`s.

```
 Tobii device ──> tobiid (daemon) ──unix socket──> tobii_hub (Rust plugin)
                                                        │ MethodChannel "tobii_hub"
                                                        ▼
                                                   TobiiHub (Dart)  ──> Stream<GazeSample> …
```

## Layout

| Path        | What it is                                                                 |
|-------------|---------------------------------------------------------------------------|
| `lib/`      | Dart API (`TobiiHub`, `GazeSample`, `HeadSample`, …).                      |
| `rust/`     | The flutter-rs embedder plugin crate (`tobii_hub_plugin`, `TobiiPlugin`). |
| `example/`  | A flutter-rs app: the live head pose and gaze point on one rectangle.      |

The "native" side of this plugin is **Rust running inside the embedder**, not a
standard pubspec-managed platform plugin. You register it once at startup:

```rust
use tobii_hub_plugin::TobiiPlugin;

let window = desktop.create_window_with_icu(/* … */)?;
window.add_plugin(TobiiPlugin::default());
window.run(None, None)?;
```

## Dart API

```dart
import 'package:tobii_hub/tobii_hub.dart';

final tobii = TobiiHub.instance;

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

- A Flutter SDK on `PATH` (built & tested against Flutter 3.44).
- `libflutter_engine.so` matching your SDK's `bin/internal/engine.version`.
- Rust, and libclang for the bindgen run of `flutter-engine-sys`. The plugin
  builds on Rust 1.88; the example's host needs 1.95 (`flutter-glfw`), plus
  pkg-config with the X11 and Wayland development packages, and cmake when
  there is no system GLFW 3.4 to link.
- Nothing else checked out next to this repository: the flutter-rs crates come
  from the fork [Skyggedans/flutter-rs](https://github.com/Skyggedans/flutter-rs),
  pinned by revision in both `Cargo.toml`s. The plugin needs the fork's
  `FlutterEngine::post_message`, which upstream flutter-rs does not have.
- The `tobiid` daemon from
  [tobii-linux](https://github.com/Skyggedans/tobii-linux), v0.1.0 or later
  (the first with `HEAD_POSE`). Its packages install it as a socket-activated
  user service; without that, the plugin starts a `tobiid` it finds next to the
  running executable or on `PATH` when nothing listens on the socket.

The socket lives at `$XDG_RUNTIME_DIR/tobiid.sock` (else `/tmp/tobiid.sock`).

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

## Building and testing

Whatever links, the plugin's tests and the host, needs `libflutter_engine.so`
on the link path; `cargo check`, `cargo clippy` and the Dart tests do not.
Fetch it once into `example/.engine/`, for the engine your Flutter SDK names:

```bash
EV=$(cat "$(dirname "$(dirname "$(readlink -f "$(which flutter)")")")/bin/internal/engine.version")
mkdir -p example/.engine
curl -fSL -o example/.engine/emb.zip \
  "https://storage.googleapis.com/flutter_infra_release/flutter/$EV/linux-x64/linux-x64-embedder.zip"
unzip -o example/.engine/emb.zip libflutter_engine.so -d example/.engine
```

Then, from the repository's root (the fork's build script wants an absolute
path):

```bash
export FLUTTER_ENGINE_LIB_DIR="$PWD/example/.engine" LD_LIBRARY_PATH="$PWD/example/.engine"
(cd rust && cargo test && cargo clippy --all-targets)
flutter test && (cd example && flutter test)
```

## Wire protocol

The plugin speaks tobiid's protocol through `tobii-ipc`, the crate tobiid itself
reads and writes it with, taken from
[tobii-linux](https://github.com/Skyggedans/tobii-linux) by git at the tag
`rust/Cargo.toml` names: length-prefixed binary frames over a Unix socket —
`u32 LE length` + `1 byte tag` + body. It subscribes with a `u32 LE` stream
bitmask (gaze=2, presence=4, head pose=512) and receives `GAZE` (0x21),
`PRESENCE` (0x22) and `HEAD_POSE` (0x29) frames.

tobii-linux tests the part of `tobii-ipc` this plugin uses
(`crates/tobii-ipc/tests/out_of_tree_consumers.rs`, after v0.4.1): a change
there that renames, retypes or removes an item the plugin takes, adds a field to
one it destructures, or decodes the sample frames that test sends differently,
fails in tobii-linux in the same change; after that, moving the tag here is what
brings it in. A change of behaviour that keeps them is not caught there:
`connect_or_spawn` starting tobiid, other values in the frames, or what tobiid
sends for a stream.

## Note on flutter-rs

flutter-rs's `EventChannel` is currently disabled, so events are pushed to Dart
as `MethodChannel` "invoke method" calls and re-exposed as Dart `Stream`s. The
background socket thread hops each emit onto the platform thread via
`FlutterEngine::run_on_platform_thread` + `FlutterEngine::post_message` (a small
public helper added to `flutter-engine` for out-of-tree plugins).

## License

MIT ([LICENSE](LICENSE)), except for what the example bundles from others:
MediaPipe's canonical face model (`example/lib/canonical_face.dart` and
`canonical_face_mesh.dart`) and the Roboto font (`example/assets/fonts/`), both
Apache-2.0. Their licence texts and the notice are in
[example/third_party/](example/third_party/).
