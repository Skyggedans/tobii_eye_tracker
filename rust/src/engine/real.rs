//! The real backend: the Stream Engine C API behind the session's `Backend`.
//!
//! A `RealFactory` loads the library, creates an API and a device, and hands
//! the session a `RealBackend` that subscribes and unsubscribes streams as the
//! mask changes. Callbacks run only on the thread that calls
//! `tobii_device_process_callbacks`, which is the session thread, so the sink
//! needs no further synchronization here.

// `RealFactory::new` is the tests' constructor; the plugin builds through
// `from_process`, so the allowance stays for the seam.
#![allow(dead_code)]

use std::ffi::{c_char, c_void, CStr, CString};
use std::panic::{catch_unwind, AssertUnwindSafe};
use std::sync::Arc;

use super::ffi::{
    Api, Device, GazePoint, HeadPose, PresenceStatus, Status, TOBII_ERROR_CONNECTION_FAILED,
    TOBII_ERROR_NO_ERROR, TOBII_FIELD_OF_USE_INTERACTIVE,
};
use super::loader::{load, Engine, Os, SearchEnv, Symbols};
use super::session::{Backend, BackendError, BackendFactory, Sample, Stream, StreamMask};

/// Loads the Stream Engine and opens one device per session.
pub(crate) struct RealFactory {
    env: SearchEnv,
    os: Os,
}

impl RealFactory {
    pub(crate) fn from_process() -> Self {
        Self::new(SearchEnv::from_process(), Os::current())
    }

    pub(crate) fn new(env: SearchEnv, os: Os) -> Self {
        Self { env, os }
    }
}

impl BackendFactory for RealFactory {
    fn create(
        &self,
        sink: Arc<dyn Fn(Sample) + Send + Sync>,
    ) -> Result<Box<dyn Backend>, BackendError> {
        let engine = load(&self.env, self.os)?;
        Ok(Box::new(connect(engine, self.os, sink)?))
    }
}

/// The sink every callback reaches, handed to the library as `user_data`.
struct CallbackCtx {
    sink: Arc<dyn Fn(Sample) + Send + Sync>,
}

/// A device together with the API that owns it. The field order is the drop
/// order: the `Engine` — the mapped library — must outlive every call made in
/// `Drop`, so it is declared last.
struct RealBackend {
    api: *mut Api,
    device: *mut Device,
    ctx: Box<CallbackCtx>,
    mask: StreamMask,
    engine: Engine,
}

/// Creates the API, finds the first device and opens it.
fn connect(
    engine: Engine,
    os: Os,
    sink: Arc<dyn Fn(Sample) + Send + Sync>,
) -> Result<RealBackend, BackendError> {
    let symbols = engine.symbols();
    let mut api: *mut Api = std::ptr::null_mut();
    // SAFETY: `tobii_api_create` writes the new handle through the pointer;
    // the custom allocator and logger are optional, and null is the documented
    // way to use the library's own.
    let status = unsafe { (symbols.api_create)(&mut api, std::ptr::null(), std::ptr::null()) };
    if status != TOBII_ERROR_NO_ERROR || api.is_null() {
        return Err(BackendError::Engine(format!(
            "tobii_api_create failed: {}",
            status_text(symbols, status)
        )));
    }

    let mut url: Option<CString> = None;
    // SAFETY: `api` is live; the receiver runs synchronously inside the call
    // and only writes into `url`, which outlives it.
    let status = unsafe {
        (symbols.enumerate)(
            api,
            Some(on_url),
            &mut url as *mut Option<CString> as *mut c_void,
        )
    };
    if status != TOBII_ERROR_NO_ERROR {
        // SAFETY: `api` is live and is destroyed exactly once here.
        let _ = unsafe { (symbols.api_destroy)(api) };
        return Err(BackendError::Engine(format!(
            "tobii_enumerate_local_device_urls failed: {}; {}",
            status_text(symbols, status),
            hint(os)
        )));
    }
    let Some(url) = url else {
        // SAFETY: `api` is live and is destroyed exactly once here.
        let _ = unsafe { (symbols.api_destroy)(api) };
        return Err(BackendError::Engine(format!(
            "no Tobii device was found; {}",
            hint(os)
        )));
    };

    let mut device: *mut Device = std::ptr::null_mut();
    // SAFETY: `api` is live, `url` is NUL-terminated for the call, and the
    // field-of-use value is the 4.x enum's interactive member.
    let status = unsafe {
        (symbols.device_create)(
            api,
            url.as_ptr(),
            TOBII_FIELD_OF_USE_INTERACTIVE,
            &mut device,
        )
    };
    if status != TOBII_ERROR_NO_ERROR || device.is_null() {
        // SAFETY: `api` is live; no device was created.
        let _ = unsafe { (symbols.api_destroy)(api) };
        return Err(BackendError::Engine(format!(
            "tobii_device_create failed: {}; {}",
            status_text(symbols, status),
            hint(os)
        )));
    }

    Ok(RealBackend {
        api,
        device,
        ctx: Box::new(CallbackCtx { sink }),
        mask: StreamMask::NONE,
        engine,
    })
}

/// What to check when no tracker answers, per platform.
fn hint(os: Os) -> &'static str {
    match os {
        Os::Linux => "is tobiid running and is the tracker plugged in?",
        Os::Windows => "is Tobii Experience running and is the tracker plugged in?",
    }
}

/// A status with the library's own message, when it exposes one.
fn status_text(symbols: &Symbols, status: Status) -> String {
    let Some(message) = symbols.error_message else {
        return status.to_string();
    };
    // SAFETY: `tobii_error_message` returns a NUL-terminated string owned by
    // the library for the rest of the process, or a null pointer.
    let text = unsafe { message(status) };
    if text.is_null() {
        return status.to_string();
    }
    // SAFETY: the pointer was just checked, and the string outlives the use.
    let text = unsafe { CStr::from_ptr(text) };
    format!("{status} ({})", text.to_string_lossy())
}

unsafe extern "C" fn on_url(url: *const c_char, user_data: *mut c_void) {
    if url.is_null() || user_data.is_null() {
        return;
    }
    // SAFETY: `user_data` is the `&mut Option<CString>` that `connect` passes
    // to `tobii_enumerate_local_device_urls`, alive for the whole call.
    let slot = unsafe { &mut *(user_data as *mut Option<CString>) };
    if slot.is_none() {
        // SAFETY: the library passes a NUL-terminated URL valid for this call.
        *slot = Some(unsafe { CStr::from_ptr(url) }.to_owned());
    }
}

unsafe extern "C" fn on_gaze(point: *const GazePoint, user_data: *mut c_void) {
    if point.is_null() || user_data.is_null() {
        return;
    }
    // SAFETY: the library passes one valid gaze point for the duration of the
    // call; it is copied out immediately.
    let point = unsafe { *point };
    // SAFETY: `user_data` is the `CallbackCtx` box handed to
    // `tobii_gaze_point_subscribe`; it lives until the matching unsubscribe.
    let ctx = unsafe { &*(user_data as *const CallbackCtx) };
    // A panicking sink must not unwind into the C library.
    let _ = catch_unwind(AssertUnwindSafe(|| (ctx.sink)(Sample::Gaze(point))));
}

unsafe extern "C" fn on_head(pose: *const HeadPose, user_data: *mut c_void) {
    if pose.is_null() || user_data.is_null() {
        return;
    }
    // SAFETY: the library passes one valid head pose for the duration of the
    // call; it is copied out immediately.
    let pose = unsafe { *pose };
    // SAFETY: `user_data` is the `CallbackCtx` box handed to
    // `tobii_head_pose_subscribe`; it lives until the matching unsubscribe.
    let ctx = unsafe { &*(user_data as *const CallbackCtx) };
    // A panicking sink must not unwind into the C library.
    let _ = catch_unwind(AssertUnwindSafe(|| (ctx.sink)(Sample::Head(pose))));
}

unsafe extern "C" fn on_presence(
    status: PresenceStatus,
    timestamp_us: i64,
    user_data: *mut c_void,
) {
    if user_data.is_null() {
        return;
    }
    // SAFETY: `user_data` is the `CallbackCtx` box handed to
    // `tobii_user_presence_subscribe`; it lives until the matching unsubscribe.
    let ctx = unsafe { &*(user_data as *const CallbackCtx) };
    // A panicking sink must not unwind into the C library.
    let _ = catch_unwind(AssertUnwindSafe(|| {
        (ctx.sink)(Sample::Presence {
            status,
            timestamp_us,
        })
    }));
}

impl RealBackend {
    fn user_data(&self) -> *mut c_void {
        self.ctx.as_ref() as *const CallbackCtx as *mut c_void
    }

    /// Subscribes or unsubscribes one stream, then records it in the mask.
    fn apply(&mut self, stream: Stream, on: bool) -> Result<(), BackendError> {
        let symbols = self.engine.symbols();
        let device = self.device;
        let user_data = self.user_data();
        let (name, status) = match (stream, on) {
            (Stream::Presence, true) => (
                "tobii_user_presence_subscribe",
                // SAFETY: `device` is live; the callback matches the 4.x
                // declaration and `user_data` stays alive until unsubscribe.
                unsafe { (symbols.presence_subscribe)(device, Some(on_presence), user_data) },
            ),
            (Stream::Presence, false) => (
                "tobii_user_presence_unsubscribe",
                // SAFETY: `device` is live and the stream may be subscribed
                // or not; the library reports the latter as a status.
                unsafe { (symbols.presence_unsubscribe)(device) },
            ),
            (Stream::Gaze, true) => (
                "tobii_gaze_point_subscribe",
                // SAFETY: as for presence above.
                unsafe { (symbols.gaze_subscribe)(device, Some(on_gaze), user_data) },
            ),
            (Stream::Gaze, false) => (
                "tobii_gaze_point_unsubscribe",
                // SAFETY: as for presence above.
                unsafe { (symbols.gaze_unsubscribe)(device) },
            ),
            (Stream::Head, true) => (
                "tobii_head_pose_subscribe",
                // SAFETY: as for presence above.
                unsafe { (symbols.head_subscribe)(device, Some(on_head), user_data) },
            ),
            (Stream::Head, false) => (
                "tobii_head_pose_unsubscribe",
                // SAFETY: as for presence above.
                unsafe { (symbols.head_unsubscribe)(device) },
            ),
        };
        if status != TOBII_ERROR_NO_ERROR {
            return Err(BackendError::Engine(format!(
                "{name} failed: {}",
                status_text(symbols, status)
            )));
        }
        self.mask.set(stream, on);
        Ok(())
    }
}

impl Backend for RealBackend {
    fn set_mask(&mut self, mask: StreamMask) -> Result<(), BackendError> {
        let (subscribe, unsubscribe) = self.mask.diff(&mask);
        for stream in unsubscribe {
            self.apply(stream, false)?;
        }
        for stream in subscribe {
            self.apply(stream, true)?;
        }
        Ok(())
    }

    fn process(&mut self) -> Result<(), BackendError> {
        // SAFETY: the device is live for the lifetime of this backend, and the
        // call delivers callbacks on this thread.
        let status = unsafe { (self.engine.symbols().device_process_callbacks)(self.device) };
        match status {
            TOBII_ERROR_NO_ERROR => Ok(()),
            TOBII_ERROR_CONNECTION_FAILED => Err(BackendError::ConnectionLost),
            other => Err(BackendError::Engine(format!(
                "tobii_device_process_callbacks failed: {}",
                status_text(self.engine.symbols(), other)
            ))),
        }
    }
}

impl Drop for RealBackend {
    fn drop(&mut self) {
        let symbols = self.engine.symbols();
        let device = self.device;
        for stream in [Stream::Head, Stream::Gaze, Stream::Presence] {
            let subscribed = match stream {
                Stream::Head => self.mask.head,
                Stream::Gaze => self.mask.gaze,
                Stream::Presence => self.mask.presence,
            };
            if !subscribed {
                continue;
            }
            // SAFETY: the device is live until `device_destroy` below, and
            // unsubscribing a live subscription is always permitted.
            let _ = unsafe {
                match stream {
                    Stream::Head => (symbols.head_unsubscribe)(device),
                    Stream::Gaze => (symbols.gaze_unsubscribe)(device),
                    Stream::Presence => (symbols.presence_unsubscribe)(device),
                }
            };
        }
        // SAFETY: the device was created by `connect` and is destroyed exactly
        // once here; after this no callback can run.
        let _ = unsafe { (symbols.device_destroy)(device) };
        // SAFETY: the API was created in `connect` and is destroyed exactly
        // once here, after its device.
        let _ = unsafe { (symbols.api_destroy)(self.api) };
    }
}

#[cfg(test)]
mod tests {
    use std::path::PathBuf;
    use std::sync::mpsc::{self, Receiver};
    use std::sync::{Arc, Mutex, MutexGuard, PoisonError};
    use std::time::{Duration, Instant};

    use super::RealFactory;
    use crate::engine::ffi::TOBII_USER_PRESENCE_STATUS_PRESENT;
    use crate::engine::loader::{Os, SearchEnv};
    use crate::engine::session::{Event, Session, StatusKind, StreamMask};

    /// Serializes the tests: `FAKE_SE_MODE` is process-wide, and the fake reads
    /// it on every call.
    static ENV_LOCK: Mutex<()> = Mutex::new(());

    /// Holds the lock and the fake's mode for the length of one test.
    struct FakeEnv {
        _guard: MutexGuard<'static, ()>,
    }

    impl FakeEnv {
        fn set(mode: &str) -> FakeEnv {
            let guard = ENV_LOCK.lock().unwrap_or_else(PoisonError::into_inner);
            std::env::set_var("FAKE_SE_MODE", mode);
            FakeEnv { _guard: guard }
        }
    }

    impl Drop for FakeEnv {
        fn drop(&mut self) {
            std::env::remove_var("FAKE_SE_MODE");
        }
    }

    fn fake_engine_path() -> PathBuf {
        let path = PathBuf::from(env!("CARGO_MANIFEST_DIR"))
            .join("tests/fake-engine/libfake_stream_engine.so");
        assert!(
            path.exists(),
            "run rust/tests/fake-engine/build.sh first ({})",
            path.display()
        );
        path
    }

    fn start_fake(mask: StreamMask) -> (Session, Receiver<Event>) {
        let env = SearchEnv {
            exe_dir: PathBuf::new(),
            override_path: Some(fake_engine_path()),
            program_files: None,
            program_files_x86: None,
            local_app_data: None,
        };
        let factory = Arc::new(RealFactory::new(env, Os::Linux));
        let (tx, rx) = mpsc::channel();
        let tx = Mutex::new(tx);
        let sink = Arc::new(move |event: Event| {
            let _ = tx
                .lock()
                .unwrap_or_else(PoisonError::into_inner)
                .send(event);
        });
        let session = Session::start(factory, mask, sink).unwrap();
        (session, rx)
    }

    fn recv_until(rx: &Receiver<Event>, predicate: impl Fn(&Event) -> bool) -> Event {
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

    const ALL: StreamMask = StreamMask {
        head: true,
        gaze: true,
        presence: true,
    };

    #[test]
    #[ignore = "needs the fake engine"]
    fn the_adapter_reports_a_missing_device_and_names_tobiid() {
        let _guard = FakeEnv::set("fail-device");
        let (session, events) = start_fake(StreamMask {
            presence: true,
            gaze: false,
            head: false,
        });
        let event = recv_until(&events, |event| {
            matches!(event, Event::Status(StatusKind::Error(_)))
        });
        let Event::Status(StatusKind::Error(message)) = event else {
            unreachable!()
        };
        assert!(message.contains("tobii_device_create"), "{message}");
        assert!(message.contains("tobiid"), "{message}");
        drop(session);
    }

    #[test]
    #[ignore = "needs the fake engine"]
    fn samples_reach_the_session_from_the_fake_engine() {
        let _guard = FakeEnv::set("");
        let (session, events) = start_fake(ALL);
        let (mut gaze, mut head, mut presence) = (None, None, None);
        while gaze.is_none() || head.is_none() || presence.is_none() {
            match recv_until(&events, |_| true) {
                Event::Gaze(point) => gaze = Some(point),
                Event::Head(pose) => head = Some(pose),
                Event::Presence { status, .. } => presence = Some(status),
                Event::Status(_) => {}
            }
        }
        assert_eq!(gaze.unwrap().position_xy, [0.25, 0.75]);
        assert_eq!(head.unwrap().position_xyz, [1.0, 2.0, 3.0]);
        assert_eq!(head.unwrap().rotation_xyz, [0.1, 0.2, 0.3]);
        assert_eq!(presence, Some(TOBII_USER_PRESENCE_STATUS_PRESENT));
        session.stop();
    }

    #[test]
    #[ignore = "needs the fake engine"]
    fn a_mask_change_does_not_recreate_the_device_and_removed_streams_go_quiet() {
        let _guard = FakeEnv::set("");
        let (session, events) = start_fake(StreamMask {
            head: false,
            gaze: true,
            presence: true,
        });
        let Event::Presence { timestamp_us, .. } =
            recv_until(&events, |event| matches!(event, Event::Presence { .. }))
        else {
            unreachable!()
        };
        let generation = timestamp_us / 1_000_000;

        session
            .set_mask(StreamMask {
                head: true,
                gaze: false,
                presence: true,
            })
            .unwrap();
        recv_until(&events, |event| {
            matches!(event, Event::Status(StatusKind::Subscribed))
        });

        let Event::Head(pose) = recv_until(&events, |event| matches!(event, Event::Head(_))) else {
            unreachable!()
        };
        assert_eq!(
            pose.timestamp_us / 1_000_000,
            generation,
            "the device was recreated by the mask change"
        );

        let deadline = Instant::now() + Duration::from_millis(100);
        while let Some(left) = deadline.checked_duration_since(Instant::now()) {
            match events.recv_timeout(left) {
                Ok(Event::Gaze(point)) => {
                    panic!("a gaze sample arrived after its stream was removed: {point:?}")
                }
                Ok(_) => {}
                Err(_) => break,
            }
        }
        session.stop();
    }

    #[test]
    #[ignore = "needs the fake engine"]
    fn a_refused_gaze_subscription_reports_the_call() {
        let _guard = FakeEnv::set("fail-subscribe");
        let (session, events) = start_fake(StreamMask {
            head: false,
            gaze: true,
            presence: true,
        });
        let event = recv_until(&events, |event| {
            matches!(event, Event::Status(StatusKind::Error(_)))
        });
        let Event::Status(StatusKind::Error(message)) = event else {
            unreachable!()
        };
        assert!(message.contains("tobii_gaze_point_subscribe"), "{message}");
        drop(session);
    }

    #[test]
    #[ignore = "needs the fake engine"]
    fn a_lost_connection_reports_an_error_and_ends_the_session() {
        let _guard = FakeEnv::set("fail-process");
        let (session, events) = start_fake(ALL);
        recv_until(&events, |event| {
            matches!(
                event,
                Event::Gaze(_) | Event::Head(_) | Event::Presence { .. }
            )
        });
        recv_until(&events, |event| {
            matches!(event, Event::Status(StatusKind::Error(_)))
        });
        let deadline = Instant::now() + Duration::from_secs(2);
        while Instant::now() < deadline {
            if session.is_finished() {
                return;
            }
            std::thread::sleep(Duration::from_millis(10));
        }
        panic!("the session did not finish after the connection was lost");
    }
}
