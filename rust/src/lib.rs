//! `tobii_hub` — a flutter-rs embedder plugin that bridges the `tobiid` Tobii
//! Eye Tracker daemon to Dart.
//!
//! It connects to the daemon's Unix socket, subscribes to the requested streams
//! (head pose / gaze / presence) and forwards every decoded sample to Dart as a
//! `MethodChannel` call on the `tobii_hub` channel. On the Dart side those calls
//! are surfaced as broadcast `Stream`s (see the `tobii_hub` Dart package).
//!
//! Channel: `tobii_hub` (standard codec).
//!
//! Dart -> Rust methods:
//!   - `subscribe` `{head: bool, gaze: bool, presence: bool}` — start streaming.
//!   - `unsubscribe` — stop streaming and disconnect.
//!
//! Rust -> Dart methods (events):
//!   - `gaze`     `{ts: int, valid: bool, x: double, y: double}` (x,y in 0..1)
//!   - `head`     `{ts: int, pv,rxv,ryv,rzv: bool, px,py,pz: double (mm),
//!     rx,ry,rz: double (rad)}` (`pv` the position's validity, `rxv`..`rzv`
//!     each angle's)
//!   - `presence` `{ts: int, status: int}`
//!   - `status`   `{state: String, message: String}`
//!
//! The wire format is `tobii-ipc`'s, the crate tobiid itself reads and writes
//! it with, taken from tobii-linux by git.

use std::net::Shutdown;
use std::os::unix::net::UnixStream;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex};
use std::thread::JoinHandle;

use flutter_engine::channel::{MethodCall, MethodCallHandler, MethodChannel};
use flutter_engine::codec::value::to_value;
use flutter_engine::codec::{MethodCall as CodecMethodCall, MethodCodec, STANDARD_CODEC};
use flutter_engine::plugins::Plugin;
use flutter_engine::FlutterEngine;
use serde::{Deserialize, Serialize};

use tobii_ipc::{
    connect_or_spawn, decode_server, encode_subscribe, read_frame, write_frame, HeadPose,
    ServerMsg, STREAM_GAZE, STREAM_HEAD_POSE, STREAM_PRESENCE,
};

mod engine;

pub const PLUGIN_NAME: &str = "tobii_hub";
pub const CHANNEL_NAME: &str = "tobii_hub";

// ---- Event payloads sent to Dart -------------------------------------------

#[derive(Serialize)]
struct GazeEvent {
    ts: i64,
    valid: bool,
    x: f64,
    y: f64,
}

#[derive(Serialize)]
struct HeadEvent {
    ts: i64,
    pv: bool,
    rxv: bool,
    ryv: bool,
    rzv: bool,
    px: f64,
    py: f64,
    pz: f64,
    rx: f64,
    ry: f64,
    rz: f64,
}

#[derive(Serialize)]
struct PresenceEvent {
    ts: i64,
    status: i64,
}

#[derive(Serialize)]
struct StatusEvent {
    state: &'static str,
    message: String,
}

// ---- Inbound method arguments ----------------------------------------------

#[derive(Deserialize, Default)]
struct SubscribeArgs {
    #[serde(default)]
    head: bool,
    #[serde(default)]
    gaze: bool,
    #[serde(default)]
    presence: bool,
}

// ---- Plugin ----------------------------------------------------------------

pub struct TobiiPlugin {
    inner: Arc<Inner>,
}

impl Default for TobiiPlugin {
    fn default() -> Self {
        Self {
            inner: Arc::new(Inner {
                engine: Mutex::new(None),
                worker: Mutex::new(None),
            }),
        }
    }
}

impl Plugin for TobiiPlugin {
    fn plugin_name() -> &'static str {
        PLUGIN_NAME
    }

    fn init(&mut self, engine: &FlutterEngine) {
        *self.inner.engine.lock().unwrap() = Some(engine.clone());
        engine.register_channel(MethodChannel::new(
            CHANNEL_NAME,
            Handler {
                inner: self.inner.clone(),
            },
            &STANDARD_CODEC,
        ));
    }
}

struct Handler {
    inner: Arc<Inner>,
}

impl MethodCallHandler for Handler {
    fn on_method_call(&mut self, call: MethodCall) {
        match call.method() {
            "subscribe" => {
                // Dart can hand us anything. Arguments that do not
                // deserialize (null, a scalar, a head, gaze or presence that
                // is not a bool) are the caller's error, not ours, so they go
                // back as one. serde reads a list positionally and skips
                // unknown keys, so those still subscribe.
                let args: SubscribeArgs = match call.args() {
                    Ok(args) => args,
                    Err(error) => {
                        call.error("invalid_args", error.to_string(), ());
                        return;
                    }
                };

                let mut streams = 0u32;
                if args.head {
                    streams |= STREAM_HEAD_POSE;
                }
                if args.gaze {
                    streams |= STREAM_GAZE;
                }
                if args.presence {
                    streams |= STREAM_PRESENCE;
                }
                if streams == 0 {
                    call.error("invalid_args", "no streams requested", ());
                    return;
                }
                self.inner.start(streams);
                call.success_empty();
            }
            "unsubscribe" => {
                self.inner.stop();
                call.success_empty();
            }
            _ => call.not_implemented(),
        }
    }
}

struct Inner {
    engine: Mutex<Option<FlutterEngine>>,
    worker: Mutex<Option<Worker>>,
}

impl Inner {
    fn start(&self, streams: u32) {
        // Drop any existing worker first (blocks until its thread has joined).
        self.stop();

        let Some(engine) = self.engine.lock().unwrap().clone() else {
            return;
        };

        let stop = Arc::new(AtomicBool::new(false));
        let shutdown: Arc<Mutex<Option<UnixStream>>> = Arc::new(Mutex::new(None));

        let handle = {
            let stop = stop.clone();
            let shutdown = shutdown.clone();
            std::thread::Builder::new()
                .name("tobii-hub-worker".into())
                .spawn(move || worker_loop(streams, engine, stop, shutdown))
                .expect("failed to spawn tobii-hub worker thread")
        };

        *self.worker.lock().unwrap() = Some(Worker {
            stop,
            shutdown,
            handle: Some(handle),
        });
    }

    fn stop(&self) {
        if let Some(worker) = self.worker.lock().unwrap().take() {
            drop(worker); // Worker::drop signals + unblocks + joins the thread.
        }
    }
}

/// A running socket-reader thread plus the means to stop it.
struct Worker {
    stop: Arc<AtomicBool>,
    /// Filled in by the worker thread once connected, so a stop can `shutdown()`
    /// the socket and unblock the thread's blocking `read`.
    shutdown: Arc<Mutex<Option<UnixStream>>>,
    handle: Option<JoinHandle<()>>,
}

impl Drop for Worker {
    fn drop(&mut self) {
        self.stop.store(true, Ordering::Relaxed);
        if let Some(stream) = self.shutdown.lock().unwrap().take() {
            let _ = stream.shutdown(Shutdown::Both);
        }
        if let Some(handle) = self.handle.take() {
            let _ = handle.join();
        }
    }
}

fn worker_loop(
    streams: u32,
    engine: FlutterEngine,
    stop: Arc<AtomicBool>,
    shutdown: Arc<Mutex<Option<UnixStream>>>,
) {
    if stop.load(Ordering::Relaxed) {
        return;
    }
    let mut stream = match connect_or_spawn() {
        Ok(s) => s,
        Err(e) => {
            emit_status(&engine, "error", format!("connect failed: {e}"));
            return;
        }
    };
    // Hand a clone to the Worker so a stop can unblock our blocking read.
    if let Ok(clone) = stream.try_clone() {
        *shutdown.lock().unwrap() = Some(clone);
    }
    if stop.load(Ordering::Relaxed) {
        return;
    }
    if let Err(e) = write_frame(&mut stream, &encode_subscribe(streams)) {
        emit_status(&engine, "error", format!("subscribe failed: {e}"));
        return;
    }

    loop {
        if stop.load(Ordering::Relaxed) {
            break;
        }
        match read_frame(&mut stream) {
            Ok(None) => {
                if !stop.load(Ordering::Relaxed) {
                    emit_status(&engine, "closed", "daemon closed the connection".into());
                }
                break;
            }
            Ok(Some(body)) => {
                if stop.load(Ordering::Relaxed) {
                    break;
                }
                dispatch(&engine, &body);
            }
            Err(e) => {
                if !stop.load(Ordering::Relaxed) {
                    emit_status(&engine, "error", format!("read error: {e}"));
                }
                break;
            }
        }
    }
}

fn dispatch(engine: &FlutterEngine, body: &[u8]) {
    match decode_server(body) {
        Some(ServerMsg::Subscribed { ok }) => {
            if ok {
                emit_status(engine, "subscribed", String::new());
            } else {
                emit_status(
                    engine,
                    "refused",
                    "tobiid refused the subscription; only a tobiid older than this plugin \
                     refuses one (restart it after installing a newer one)"
                        .into(),
                );
            }
        }
        // Dart has no use for the pupil diameters yet.
        Some(ServerMsg::Gaze {
            ts_us,
            valid,
            xy,
            pupil_mm: _,
        }) => emit(
            engine,
            "gaze",
            GazeEvent {
                ts: ts_us,
                valid,
                x: f64::from(xy[0]),
                y: f64::from(xy[1]),
            },
        ),
        // Every field by name, so a field tobii-ipc adds fails to compile
        // here instead of going unseen.
        Some(ServerMsg::HeadPose(HeadPose {
            ts_us,
            position_valid,
            position_mm,
            rotation_valid,
            rotation_rad,
        })) => emit(
            engine,
            "head",
            HeadEvent {
                ts: ts_us,
                pv: position_valid,
                rxv: rotation_valid[0],
                ryv: rotation_valid[1],
                rzv: rotation_valid[2],
                px: f64::from(position_mm[0]),
                py: f64::from(position_mm[1]),
                pz: f64::from(position_mm[2]),
                rx: f64::from(rotation_rad[0]),
                ry: f64::from(rotation_rad[1]),
                rz: f64::from(rotation_rad[2]),
            },
        ),
        Some(ServerMsg::Presence { ts_us, status }) => emit(
            engine,
            "presence",
            PresenceEvent {
                ts: ts_us,
                status: i64::from(status),
            },
        ),
        // tobiid sends a client the streams it subscribed to, plus replies to
        // requests, which this plugin never makes. ServerMsg is
        // #[non_exhaustive], so the arm also takes whatever a later tobii-ipc
        // adds; a frame it cannot decode is None.
        Some(_) | None => {}
    }
}

fn emit_status(engine: &FlutterEngine, state: &'static str, message: String) {
    emit(engine, "status", StatusEvent { state, message });
}

/// Encode a `MethodChannel` "invoke method" call and post it to Dart. Safe to
/// call from any thread: the actual send is hopped onto the platform thread.
fn emit<T: Serialize>(engine: &FlutterEngine, method: &'static str, args: T) {
    let call = CodecMethodCall {
        method: method.to_string(),
        args: to_value(args).expect("failed to encode tobii event"),
    };
    let buf = STANDARD_CODEC.encode_method_call(&call);
    engine.run_on_platform_thread(move |eng| {
        eng.post_message(CHANNEL_NAME, &buf);
    });
}

#[cfg(test)]
mod tests {
    use super::*;
    use flutter_engine::codec::Value;

    /// A `head` event carries the keys `TobiiHub._onCall` reads
    /// (lib/tobii_hub.dart), each validity under its own key.
    #[test]
    fn a_head_event_carries_the_keys_dart_reads() {
        let event = HeadEvent {
            ts: 9_613_320_391,
            pv: true,
            rxv: true,
            ryv: false,
            rzv: true,
            px: -12.5,
            py: 48.25,
            pz: 612.75,
            rx: 0.125,
            ry: -0.375,
            rz: 0.0625,
        };
        let Ok(Value::Map(map)) = to_value(event) else {
            panic!("a head event should encode to a map");
        };
        let mut keys: Vec<&str> = map.keys().map(String::as_str).collect();
        keys.sort_unstable();

        assert_eq!(
            keys,
            ["pv", "px", "py", "pz", "rx", "rxv", "ry", "ryv", "rz", "rzv", "ts"]
        );
        for (key, valid) in [("pv", true), ("rxv", true), ("ryv", false), ("rzv", true)] {
            assert_eq!(map.get(key), Some(&Value::Boolean(valid)), "{key}");
        }
        assert_eq!(map.get("pz"), Some(&Value::F64(612.75)));
        assert_eq!(map.get("ry"), Some(&Value::F64(-0.375)));
    }
}
