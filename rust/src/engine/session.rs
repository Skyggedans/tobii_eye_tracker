//! One Stream Engine session on its own thread, driven by mask changes.
//!
//! The thread owns the backend: it creates it, subscribes the initial mask,
//! then alternates between pumping samples (`Backend::process`) and draining
//! mask commands. The backend is dropped — which is its shutdown — whenever
//! the session ends, whether by `Stop`, a lost device or a refused call.

// The real backend and the plugin are this module's consumers; a few handles
// (`stop`, `Event` variants) are only reached from tests and error paths.
#![allow(dead_code)]

use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::mpsc::{self, RecvTimeoutError};
use std::sync::Arc;
use std::thread::{self, JoinHandle};
use std::time::Duration;

use super::ffi::{GazePoint, HeadPose, PresenceStatus};
use super::loader::LoadError;

/// Which streams a session should be subscribed to.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub(crate) struct StreamMask {
    pub head: bool,
    pub gaze: bool,
    pub presence: bool,
}

impl StreamMask {
    /// Subscribe to nothing.
    pub(crate) const NONE: StreamMask = StreamMask {
        head: false,
        gaze: false,
        presence: false,
    };

    pub(crate) fn is_empty(&self) -> bool {
        !self.head && !self.gaze && !self.presence
    }

    pub(crate) fn set(&mut self, stream: Stream, on: bool) {
        match stream {
            Stream::Presence => self.presence = on,
            Stream::Gaze => self.gaze = on,
            Stream::Head => self.head = on,
        }
    }

    fn enabled(&self, stream: Stream) -> bool {
        match stream {
            Stream::Presence => self.presence,
            Stream::Gaze => self.gaze,
            Stream::Head => self.head,
        }
    }

    /// What changes between the two masks: streams to subscribe (presence,
    /// gaze, head) and streams to unsubscribe (head, gaze, presence — the
    /// reverse, so the device is never left without its floor stream).
    pub(crate) fn diff(&self, next: &StreamMask) -> (Vec<Stream>, Vec<Stream>) {
        let subscribe = [Stream::Presence, Stream::Gaze, Stream::Head]
            .into_iter()
            .filter(|stream| !self.enabled(*stream) && next.enabled(*stream))
            .collect();
        let unsubscribe = [Stream::Head, Stream::Gaze, Stream::Presence]
            .into_iter()
            .filter(|stream| self.enabled(*stream) && !next.enabled(*stream))
            .collect();
        (subscribe, unsubscribe)
    }
}

/// One subscribable stream.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub(crate) enum Stream {
    Presence,
    Gaze,
    Head,
}

/// One measurement handed up by a backend.
#[derive(Debug, Clone, Copy, PartialEq)]
pub(crate) enum Sample {
    Gaze(GazePoint),
    Head(HeadPose),
    Presence {
        status: PresenceStatus,
        timestamp_us: i64,
    },
}

/// Connection state reported to the caller.
#[derive(Debug, Clone, PartialEq)]
pub(crate) enum StatusKind {
    Subscribed,
    Closed,
    Error(String),
}

/// What the caller sees: a measurement or a connection state.
#[derive(Debug, Clone, PartialEq)]
pub(crate) enum Event {
    Gaze(GazePoint),
    Head(HeadPose),
    Presence {
        status: PresenceStatus,
        timestamp_us: i64,
    },
    Status(StatusKind),
}

impl From<Sample> for Event {
    fn from(sample: Sample) -> Event {
        match sample {
            Sample::Gaze(point) => Event::Gaze(point),
            Sample::Head(pose) => Event::Head(pose),
            Sample::Presence {
                status,
                timestamp_us,
            } => Event::Presence {
                status,
                timestamp_us,
            },
        }
    }
}

/// Why a backend could not be created or stopped working.
#[derive(Debug, thiserror::Error)]
pub(crate) enum BackendError {
    #[error(transparent)]
    Load(#[from] LoadError),
    #[error("the device connection was lost")]
    ConnectionLost,
    #[error("{0}")]
    Engine(String),
    #[error("{0}")]
    Message(String),
}

/// A live connection to one tracker, owned by the session thread.
pub(crate) trait Backend {
    fn set_mask(&mut self, mask: StreamMask) -> Result<(), BackendError>;
    fn process(&mut self) -> Result<(), BackendError>;
}

/// Creates backends; shared across sessions, so it must be thread safe.
pub(crate) trait BackendFactory: Send + Sync {
    fn create(
        &self,
        sink: Arc<dyn Fn(Sample) + Send + Sync>,
    ) -> Result<Box<dyn Backend>, BackendError>;
}

/// The caller's handle on the session thread.
pub(crate) struct Session {
    commands: mpsc::Sender<Command>,
    finished: Arc<AtomicBool>,
    handle: Option<JoinHandle<()>>,
}

/// The session has already ended; nothing more can be asked of it.
#[derive(Debug, thiserror::Error)]
#[error("the session has ended")]
pub(crate) struct SessionClosed;

enum Command {
    SetMask(StreamMask),
    Stop,
}

impl Session {
    pub(crate) fn start(
        factory: Arc<dyn BackendFactory>,
        initial: StreamMask,
        sink: Arc<dyn Fn(Event) + Send + Sync>,
    ) -> std::io::Result<Session> {
        let (commands, incoming) = mpsc::channel();
        let finished = Arc::new(AtomicBool::new(false));
        let worker_finished = Arc::clone(&finished);
        let handle = thread::Builder::new()
            .name("tobii-hub-session".into())
            .spawn(move || {
                run(factory, initial, sink, incoming);
                worker_finished.store(true, Ordering::SeqCst);
            })?;
        Ok(Session {
            commands,
            finished,
            handle: Some(handle),
        })
    }

    pub(crate) fn set_mask(&self, mask: StreamMask) -> Result<(), SessionClosed> {
        if self.is_finished() {
            return Err(SessionClosed);
        }
        self.commands
            .send(Command::SetMask(mask))
            .map_err(|_| SessionClosed)
    }

    pub(crate) fn is_finished(&self) -> bool {
        self.finished.load(Ordering::SeqCst)
            || self
                .handle
                .as_ref()
                .is_none_or(|handle| handle.is_finished())
    }

    /// Ends the session: the backend is dropped and the thread joined.
    pub(crate) fn stop(self) {
        drop(self);
    }
}

impl Drop for Session {
    fn drop(&mut self) {
        let _ = self.commands.send(Command::Stop);
        if let Some(handle) = self.handle.take() {
            let _ = handle.join();
        }
    }
}

fn emit(sink: &Arc<dyn Fn(Event) + Send + Sync>, status: StatusKind) {
    sink(Event::Status(status));
}

fn run(
    factory: Arc<dyn BackendFactory>,
    initial: StreamMask,
    sink: Arc<dyn Fn(Event) + Send + Sync>,
    commands: mpsc::Receiver<Command>,
) {
    let sample_sink = {
        let sink = Arc::clone(&sink);
        Arc::new(move |sample: Sample| sink(Event::from(sample)))
    };
    let mut backend = match factory.create(sample_sink) {
        Ok(backend) => backend,
        Err(error) => {
            emit(&sink, StatusKind::Error(error.to_string()));
            return;
        }
    };
    if let Err(error) = backend.set_mask(initial) {
        drop(backend);
        emit(&sink, StatusKind::Error(error.to_string()));
        return;
    }
    emit(&sink, StatusKind::Subscribed);
    loop {
        if let Err(error) = backend.process() {
            drop(backend);
            emit(&sink, StatusKind::Error(error.to_string()));
            return;
        }
        match commands.recv_timeout(Duration::from_millis(5)) {
            Ok(Command::SetMask(next)) => {
                if let Err(error) = backend.set_mask(next) {
                    drop(backend);
                    emit(&sink, StatusKind::Error(error.to_string()));
                    return;
                }
                emit(&sink, StatusKind::Subscribed);
            }
            Ok(Command::Stop) | Err(RecvTimeoutError::Disconnected) => {
                drop(backend);
                emit(&sink, StatusKind::Closed);
                return;
            }
            Err(RecvTimeoutError::Timeout) => {}
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::engine::ffi::{
        GazePoint, HeadPose, TOBII_USER_PRESENCE_STATUS_PRESENT, TOBII_VALIDITY_VALID,
    };
    use std::sync::atomic::{AtomicUsize, Ordering};
    use std::sync::mpsc;
    use std::sync::{Mutex, MutexGuard, PoisonError};
    use std::time::{Duration, Instant};

    #[test]
    fn subscribing_from_none_adds_presence_gaze_and_head_in_that_order() {
        let all = StreamMask {
            presence: true,
            gaze: true,
            head: true,
        };
        assert_eq!(
            StreamMask::NONE.diff(&all),
            (vec![Stream::Presence, Stream::Gaze, Stream::Head], vec![])
        );
    }

    #[test]
    fn dropping_streams_unsubscribes_head_gaze_presence_in_that_order() {
        let all = StreamMask {
            presence: true,
            gaze: true,
            head: true,
        };
        assert_eq!(
            all.diff(&StreamMask::NONE),
            (vec![], vec![Stream::Head, Stream::Gaze, Stream::Presence])
        );
    }

    #[test]
    fn a_presence_floor_adding_head_subscribes_only_head() {
        let floor = StreamMask {
            presence: true,
            gaze: false,
            head: false,
        };
        let next = StreamMask {
            presence: true,
            gaze: false,
            head: true,
        };
        assert_eq!(floor.diff(&next), (vec![Stream::Head], vec![]));
    }

    fn lock<T>(mutex: &Mutex<T>) -> MutexGuard<'_, T> {
        mutex.lock().unwrap_or_else(PoisonError::into_inner)
    }

    struct MockFactory {
        state: Arc<MockState>,
    }

    struct MockState {
        creates: AtomicUsize,
        masks: Mutex<Vec<StreamMask>>,
        fail_set_mask_on_call: Mutex<Option<usize>>,
        fail_process_on_call: Mutex<Option<usize>>,
        set_mask_calls: AtomicUsize,
        process_calls: AtomicUsize,
    }

    impl MockState {
        fn new() -> Arc<MockState> {
            Arc::new(MockState {
                creates: AtomicUsize::new(0),
                masks: Mutex::new(Vec::new()),
                fail_set_mask_on_call: Mutex::new(None),
                fail_process_on_call: Mutex::new(None),
                set_mask_calls: AtomicUsize::new(0),
                process_calls: AtomicUsize::new(0),
            })
        }

        fn masks(&self) -> Vec<StreamMask> {
            lock(&self.masks).clone()
        }
    }

    impl BackendFactory for MockFactory {
        fn create(
            &self,
            sink: Arc<dyn Fn(Sample) + Send + Sync>,
        ) -> Result<Box<dyn Backend>, BackendError> {
            self.state.creates.fetch_add(1, Ordering::SeqCst);
            Ok(Box::new(MockBackend {
                state: Arc::clone(&self.state),
                sink,
            }))
        }
    }

    struct MockBackend {
        state: Arc<MockState>,
        sink: Arc<dyn Fn(Sample) + Send + Sync>,
    }

    impl Backend for MockBackend {
        fn set_mask(&mut self, mask: StreamMask) -> Result<(), BackendError> {
            let call = self.state.set_mask_calls.fetch_add(1, Ordering::SeqCst) + 1;
            lock(&self.state.masks).push(mask);
            if *lock(&self.state.fail_set_mask_on_call) == Some(call) {
                return Err(BackendError::Message("subscribe refused".into()));
            }
            Ok(())
        }

        fn process(&mut self) -> Result<(), BackendError> {
            let call = self.state.process_calls.fetch_add(1, Ordering::SeqCst) + 1;
            if *lock(&self.state.fail_process_on_call) == Some(call) {
                return Err(BackendError::ConnectionLost);
            }
            if call == 1 {
                (self.sink)(Sample::Presence {
                    status: TOBII_USER_PRESENCE_STATUS_PRESENT,
                    timestamp_us: 10,
                });
                (self.sink)(Sample::Gaze(GazePoint {
                    timestamp_us: 11,
                    validity: TOBII_VALIDITY_VALID,
                    position_xy: [0.5, 0.25],
                }));
                (self.sink)(Sample::Head(HeadPose {
                    timestamp_us: 12,
                    position_validity: TOBII_VALIDITY_VALID,
                    position_xyz: [1.0, 2.0, 3.0],
                    rotation_validity_xyz: [TOBII_VALIDITY_VALID; 3],
                    rotation_xyz: [0.1, 0.2, 0.3],
                }));
            }
            Ok(())
        }
    }

    struct FailingFactory;

    impl BackendFactory for FailingFactory {
        fn create(
            &self,
            _sink: Arc<dyn Fn(Sample) + Send + Sync>,
        ) -> Result<Box<dyn Backend>, BackendError> {
            Err(BackendError::Message("no engine".into()))
        }
    }

    fn channel_sink() -> (Arc<dyn Fn(Event) + Send + Sync>, mpsc::Receiver<Event>) {
        let (tx, rx) = mpsc::channel();
        let tx = Mutex::new(tx);
        let sink = Arc::new(move |event: Event| {
            let _ = lock(&tx).send(event);
        });
        (sink, rx)
    }

    fn recv_until(rx: &mpsc::Receiver<Event>, predicate: impl Fn(&Event) -> bool) -> Event {
        let deadline = Instant::now() + Duration::from_secs(2);
        let mut seen = Vec::new();
        while let Some(left) = deadline.checked_duration_since(Instant::now()) {
            match rx.recv_timeout(left) {
                Ok(event) => {
                    if predicate(&event) {
                        return event;
                    }
                    seen.push(event);
                }
                Err(_) => break,
            }
        }
        panic!("timed out waiting for an event; saw {seen:?}");
    }

    fn wait_finished(session: &Session) {
        let deadline = Instant::now() + Duration::from_secs(2);
        while Instant::now() < deadline {
            if session.is_finished() {
                return;
            }
            std::thread::sleep(Duration::from_millis(10));
        }
        panic!("the session did not finish");
    }

    const PRESENCE_AND_HEAD: StreamMask = StreamMask {
        head: true,
        gaze: false,
        presence: true,
    };
    const PRESENCE: StreamMask = StreamMask {
        head: false,
        gaze: false,
        presence: true,
    };
    const ALL: StreamMask = StreamMask {
        head: true,
        gaze: true,
        presence: true,
    };

    fn subscribed(event: &Event) -> bool {
        matches!(event, Event::Status(StatusKind::Subscribed))
    }

    #[test]
    fn the_initial_mask_is_subscribed_and_a_subscribed_status_is_emitted() {
        let state = MockState::new();
        let factory = Arc::new(MockFactory {
            state: Arc::clone(&state),
        });
        let (sink, rx) = channel_sink();
        let session = Session::start(factory, PRESENCE_AND_HEAD, sink).unwrap();
        recv_until(&rx, subscribed);
        assert_eq!(state.creates.load(Ordering::SeqCst), 1);
        assert_eq!(state.masks(), vec![PRESENCE_AND_HEAD]);
        session.stop();
    }

    #[test]
    fn a_mask_change_keeps_the_backend_and_only_sends_the_new_mask() {
        let state = MockState::new();
        let factory = Arc::new(MockFactory {
            state: Arc::clone(&state),
        });
        let (sink, rx) = channel_sink();
        let session = Session::start(factory, PRESENCE, sink).unwrap();
        recv_until(&rx, subscribed);
        session.set_mask(PRESENCE_AND_HEAD).unwrap();
        recv_until(&rx, subscribed);
        assert_eq!(state.creates.load(Ordering::SeqCst), 1);
        assert_eq!(state.masks(), vec![PRESENCE, PRESENCE_AND_HEAD]);
        session.stop();
    }

    #[test]
    fn stop_emits_closed_and_drops_the_backend() {
        let state = MockState::new();
        let factory = Arc::new(MockFactory {
            state: Arc::clone(&state),
        });
        let (sink, rx) = channel_sink();
        let session = Session::start(factory, PRESENCE, sink).unwrap();
        recv_until(&rx, subscribed);
        session.stop();
        recv_until(&rx, |event| {
            matches!(event, Event::Status(StatusKind::Closed))
        });
    }

    #[test]
    fn a_process_error_emits_an_error_status_and_ends_the_session() {
        let state = MockState::new();
        *lock(&state.fail_process_on_call) = Some(1);
        let factory = Arc::new(MockFactory {
            state: Arc::clone(&state),
        });
        let (sink, rx) = channel_sink();
        let session = Session::start(factory, ALL, sink).unwrap();
        recv_until(
            &rx,
            |event| matches!(event, Event::Status(StatusKind::Error(text)) if text.contains("connection was lost")),
        );
        wait_finished(&session);
        assert!(session.set_mask(ALL).is_err());
    }

    #[test]
    fn a_set_mask_error_emits_an_error_status_and_ends_the_session() {
        let state = MockState::new();
        *lock(&state.fail_set_mask_on_call) = Some(2);
        let factory = Arc::new(MockFactory {
            state: Arc::clone(&state),
        });
        let (sink, rx) = channel_sink();
        let session = Session::start(factory, PRESENCE, sink).unwrap();
        recv_until(&rx, subscribed);
        session.set_mask(PRESENCE_AND_HEAD).unwrap();
        recv_until(
            &rx,
            |event| matches!(event, Event::Status(StatusKind::Error(text)) if text == "subscribe refused"),
        );
        wait_finished(&session);
    }

    #[test]
    fn a_create_error_emits_an_error_status_and_ends_the_session() {
        let (sink, rx) = channel_sink();
        let session = Session::start(Arc::new(FailingFactory), ALL, sink).unwrap();
        recv_until(
            &rx,
            |event| matches!(event, Event::Status(StatusKind::Error(text)) if text == "no engine"),
        );
        wait_finished(&session);
    }

    #[test]
    fn samples_reach_the_sink_as_gaze_head_and_presence_events() {
        let state = MockState::new();
        let factory = Arc::new(MockFactory {
            state: Arc::clone(&state),
        });
        let (sink, rx) = channel_sink();
        let session = Session::start(factory, ALL, sink).unwrap();
        let (mut gaze, mut head, mut presence) = (None, None, None);
        while gaze.is_none() || head.is_none() || presence.is_none() {
            match recv_until(&rx, |_| true) {
                Event::Gaze(point) => gaze = Some(point),
                Event::Head(pose) => head = Some(pose),
                Event::Presence { status, .. } => presence = Some(status),
                Event::Status(_) => {}
            }
        }
        assert_eq!(gaze.unwrap().position_xy, [0.5, 0.25]);
        assert_eq!(head.unwrap().position_xyz, [1.0, 2.0, 3.0]);
        assert_eq!(presence, Some(TOBII_USER_PRESENCE_STATUS_PRESENT));
        session.stop();
    }
}
