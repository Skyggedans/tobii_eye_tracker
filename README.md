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
| `example/`  | A flutter-rs app that draws a rectangle and the live gaze point on it.     |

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

// gaze + presence, or head — head and gaze are mutually exclusive on the device.
await tobii.subscribe(gaze: true, presence: true);

tobii.gaze.listen((g) {
  if (g.valid) print('gaze: ${g.x}, ${g.y}'); // normalized 0..1, top-left origin
});
tobii.status.listen((s) => print(s));          // subscribed / busy / closed / error

// later:
await tobii.unsubscribe();
```

Streams: `gaze` (`GazeSample`), `head` (`HeadSample`: the Stream Engine's head
pose, absolute, in the display frame, mm + radians, with validity), `presence`
(`PresenceSample`), `status` (`TobiiStatus`).

> The daemon serves **head** and **gaze/presence** in mutually exclusive modes.
> If you subscribe to a mode that conflicts with one already running, `status`
> emits a `busy` event.

## Requirements

- A Flutter SDK on `PATH` (built & tested against Flutter 3.44).
- `libflutter_engine.so` matching your SDK's `bin/internal/engine.version`.
- The `tobiid` daemon. Build it from the `tobii` project
  (`cargo build --release --bin tobiid`) and either keep it running, install it
  on `PATH`, or point `$TOBIID` at the binary — the plugin auto-spawns it if no
  daemon is listening on the socket.

The socket lives at `$XDG_RUNTIME_DIR/tobiid.sock` (else `/tmp/tobiid.sock`).

## Running the example

```bash
cd example
./run.sh
```

`run.sh` finds `libflutter_engine.so` (local `example/.engine/`, else the sibling
`flutter-app-template/.engine`, else `~/flutter-engine-build`), compiles the Dart
bundle, builds the Rust host with the engine on the link path, and launches it.
Click **Start**, then look around — a teal dot tracks your gaze on the rectangle.

## Wire protocol

Re-implemented (client half only) in [`rust/src/protocol.rs`](rust/src/protocol.rs),
matching the `tobii` daemon's `crates/tobii-ipc/src/lib.rs`: length-prefixed
binary frames over a Unix socket — `u32 LE length` + `1 byte tag` + body.
Subscribe with a `u32 LE` stream bitmask (gaze=2, presence=4, head pose=512);
receive `GAZE` (0x21), `PRESENCE` (0x22) and `HEAD_POSE` (0x29) frames.

## Note on flutter-rs

flutter-rs's `EventChannel` is currently disabled, so events are pushed to Dart
as `MethodChannel` "invoke method" calls and re-exposed as Dart `Stream`s. The
background socket thread hops each emit onto the platform thread via
`FlutterEngine::run_on_platform_thread` + `FlutterEngine::post_message` (a small
public helper added to `flutter-engine` for out-of-tree plugins).
