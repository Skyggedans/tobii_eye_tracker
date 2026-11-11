//! `tobii_eye_tracker` — a flutter-rs embedder plugin that bridges the Tobii Stream
//! Engine to Dart.
//!
//! It loads the Stream Engine (the library Tobii's own software uses),
//! subscribes to the requested streams (head pose / gaze / presence) on a
//! session thread and forwards every sample to Dart as a `MethodChannel` call
//! on the `tobii_eye_tracker` channel. On the Dart side those calls are surfaced as
//! broadcast `Stream`s (see the `tobii_eye_tracker` Dart package).
//!
//! Channel: `tobii_eye_tracker` (standard codec).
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

use std::sync::{Arc, Mutex, PoisonError};

use flutter_engine::channel::{MethodCall, MethodCallHandler, MethodChannel};
use flutter_engine::codec::value::to_value;
use flutter_engine::codec::{MethodCall as CodecMethodCall, MethodCodec, Value, STANDARD_CODEC};
use flutter_engine::plugins::Plugin;
use flutter_engine::FlutterEngine;
use serde::{Deserialize, Serialize};

use crate::engine::session::{Event, Session, StatusKind, StreamMask};
use crate::engine::RealFactory;
use events::{GazeEvent, HeadEvent, PresenceEvent, StatusEvent};

mod engine;
mod events;

pub const PLUGIN_NAME: &str = "tobii_eye_tracker_plugin";
pub const CHANNEL_NAME: &str = "tobii_eye_tracker";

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
                session: Mutex::new(None),
            }),
        }
    }
}

impl Plugin for TobiiPlugin {
    fn plugin_name() -> &'static str {
        PLUGIN_NAME
    }

    fn init(&mut self, engine: &FlutterEngine) {
        *self
            .inner
            .engine
            .lock()
            .unwrap_or_else(PoisonError::into_inner) = Some(engine.clone());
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
                let mask = match mask_from_args(&args) {
                    Ok(mask) => mask,
                    Err(message) => {
                        call.error("invalid_args", message, ());
                        return;
                    }
                };
                self.inner.start(mask);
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

fn mask_from_args(args: &SubscribeArgs) -> Result<StreamMask, String> {
    let mask = StreamMask {
        head: args.head,
        gaze: args.gaze,
        presence: args.presence,
    };
    if mask.is_empty() {
        Err("no streams requested".into())
    } else {
        Ok(mask)
    }
}

struct Inner {
    engine: Mutex<Option<FlutterEngine>>,
    session: Mutex<Option<Session>>,
}

impl Inner {
    /// Starts streaming: a live session only has its mask changed, a dead or
    /// absent one is replaced by a fresh session on the Stream Engine.
    fn start(&self, mask: StreamMask) {
        let Some(engine) = self
            .engine
            .lock()
            .unwrap_or_else(PoisonError::into_inner)
            .clone()
        else {
            return;
        };
        let sink = make_sink(engine.clone());
        if let Err(error) = self.start_session(mask, move |mask| {
            Session::start(Arc::new(RealFactory::from_process()), mask, sink)
        }) {
            emit_status(
                &engine,
                StatusKind::Error(format!(
                    "could not start the Stream Engine session: {error}"
                )),
            );
        }
    }

    /// Reuses a session that is still alive and replaces one that ended.
    /// `spawn` is a parameter so tests can drive this without a tracker.
    fn start_session(
        &self,
        mask: StreamMask,
        spawn: impl FnOnce(StreamMask) -> std::io::Result<Session>,
    ) -> std::io::Result<()> {
        let mut session = self.session.lock().unwrap_or_else(PoisonError::into_inner);
        if let Some(existing) = session.as_ref() {
            if existing.set_mask(mask).is_ok() {
                return Ok(());
            }
        }
        if let Some(old) = session.take() {
            drop(old);
        }
        *session = Some(spawn(mask)?);
        Ok(())
    }

    fn stop(&self) {
        let _ = self
            .session
            .lock()
            .unwrap_or_else(PoisonError::into_inner)
            .take();
    }
}

/// Builds the sink every sample and status reaches on its way to Dart.
fn make_sink(engine: FlutterEngine) -> Arc<dyn Fn(Event) + Send + Sync> {
    Arc::new(move |event: Event| {
        let (method, args) = channel_event(event);
        emit_value(&engine, method, args);
    })
}

/// The method name and payload a session event becomes.
fn channel_event(event: Event) -> (&'static str, Value) {
    match event {
        Event::Gaze(point) => (
            "gaze",
            to_value(GazeEvent::from(point)).expect("a gaze event encodes to a value"),
        ),
        Event::Head(pose) => (
            "head",
            to_value(HeadEvent::from(pose)).expect("a head event encodes to a value"),
        ),
        Event::Presence {
            status,
            timestamp_us,
        } => (
            "presence",
            to_value(PresenceEvent::from((status, timestamp_us)))
                .expect("a presence event encodes to a value"),
        ),
        Event::Status(kind) => (
            "status",
            to_value(StatusEvent::from(kind)).expect("a status event encodes to a value"),
        ),
    }
}

fn emit_status(engine: &FlutterEngine, kind: StatusKind) {
    emit(engine, "status", StatusEvent::from(kind));
}

/// Encode a `MethodChannel` "invoke method" call and post it to Dart. Safe to
/// call from any thread: the actual send is hopped onto the platform thread.
fn emit<T: Serialize>(engine: &FlutterEngine, method: &'static str, args: T) {
    emit_value(
        engine,
        method,
        to_value(args).expect("failed to encode tobii event"),
    );
}

/// The same post, for a payload that is already a codec value.
fn emit_value(engine: &FlutterEngine, method: &'static str, args: Value) {
    let call = CodecMethodCall {
        method: method.to_string(),
        args,
    };
    let buf = STANDARD_CODEC.encode_method_call(&call);
    engine.run_on_platform_thread(move |eng| {
        eng.post_message(CHANNEL_NAME, &buf);
    });
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::engine::session::{Backend, BackendError, BackendFactory, Sample};
    use std::sync::PoisonError;

    struct IdleFactory;

    impl BackendFactory for IdleFactory {
        fn create(
            &self,
            _sink: Arc<dyn Fn(Sample) + Send + Sync>,
        ) -> Result<Box<dyn Backend>, BackendError> {
            Ok(Box::new(Idle))
        }
    }

    struct Idle;

    impl Backend for Idle {
        fn set_mask(&mut self, _mask: StreamMask) -> Result<(), BackendError> {
            Ok(())
        }

        fn process(&mut self) -> Result<(), BackendError> {
            Ok(())
        }
    }

    struct DeadFactory;

    impl BackendFactory for DeadFactory {
        fn create(
            &self,
            _sink: Arc<dyn Fn(Sample) + Send + Sync>,
        ) -> Result<Box<dyn Backend>, BackendError> {
            Err(BackendError::Message("no engine".into()))
        }
    }

    fn idle_session(mask: StreamMask) -> std::io::Result<Session> {
        Session::start(Arc::new(IdleFactory), mask, Arc::new(|_| {}))
    }

    fn inner_without_engine() -> Inner {
        Inner {
            engine: Mutex::new(None),
            session: Mutex::new(None),
        }
    }

    #[test]
    fn an_empty_subscribe_is_rejected() {
        assert_eq!(
            mask_from_args(&SubscribeArgs::default()).unwrap_err(),
            "no streams requested"
        );
    }

    #[test]
    fn a_live_session_is_reused_without_spawning() {
        let inner = inner_without_engine();
        let mask = StreamMask {
            presence: true,
            gaze: false,
            head: false,
        };
        inner
            .start_session(mask, idle_session)
            .expect("first spawn");
        let mut spawns = 0;
        inner
            .start_session(mask, |mask| {
                spawns += 1;
                idle_session(mask)
            })
            .expect("reuse");
        assert_eq!(spawns, 0);
    }

    #[test]
    fn a_dead_session_is_replaced_on_the_next_start_session() {
        let inner = inner_without_engine();
        let mask = StreamMask {
            presence: true,
            gaze: false,
            head: false,
        };
        let dead =
            Session::start(Arc::new(DeadFactory), mask, Arc::new(|_| {})).expect("thread starts");
        while !dead.is_finished() {
            std::thread::yield_now();
        }
        *inner.session.lock().unwrap_or_else(PoisonError::into_inner) = Some(dead);
        let mut spawns = 0;
        inner
            .start_session(mask, |mask| {
                spawns += 1;
                idle_session(mask)
            })
            .expect("replacement");
        assert_eq!(spawns, 1);
        let stored = inner.session.lock().unwrap_or_else(PoisonError::into_inner);
        assert!(stored.as_ref().is_some_and(|s| !s.is_finished()));
    }
}
