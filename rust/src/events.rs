//! The event payloads posted to Dart, and how Stream Engine samples become
//! them.
//!
//! The field names are the wire format: `TobiiEyeTracker._onCall` on the Dart side
//! reads them by name, so they are pinned by tests, not free to rename.

use serde::Serialize;

use crate::engine::ffi::{GazePoint, HeadPose, PresenceStatus, TOBII_VALIDITY_VALID};
use crate::engine::session::StatusKind;

/// The `gaze` payload: normalized screen coordinates, `(0,0)` top-left.
#[derive(Serialize)]
pub(crate) struct GazeEvent {
    pub(crate) ts: i64,
    pub(crate) valid: bool,
    pub(crate) x: f64,
    pub(crate) y: f64,
}

impl From<GazePoint> for GazeEvent {
    fn from(point: GazePoint) -> GazeEvent {
        GazeEvent {
            ts: point.timestamp_us,
            valid: point.validity == TOBII_VALIDITY_VALID,
            x: f64::from(point.position_xy[0]),
            y: f64::from(point.position_xy[1]),
        }
    }
}

/// The `head` payload: one validity per field, millimetres and radians.
#[derive(Serialize)]
pub(crate) struct HeadEvent {
    pub(crate) ts: i64,
    pub(crate) pv: bool,
    pub(crate) rxv: bool,
    pub(crate) ryv: bool,
    pub(crate) rzv: bool,
    pub(crate) px: f64,
    pub(crate) py: f64,
    pub(crate) pz: f64,
    pub(crate) rx: f64,
    pub(crate) ry: f64,
    pub(crate) rz: f64,
}

impl From<HeadPose> for HeadEvent {
    fn from(pose: HeadPose) -> HeadEvent {
        HeadEvent {
            ts: pose.timestamp_us,
            pv: pose.position_validity == TOBII_VALIDITY_VALID,
            rxv: pose.rotation_validity_xyz[0] == TOBII_VALIDITY_VALID,
            ryv: pose.rotation_validity_xyz[1] == TOBII_VALIDITY_VALID,
            rzv: pose.rotation_validity_xyz[2] == TOBII_VALIDITY_VALID,
            px: f64::from(pose.position_xyz[0]),
            py: f64::from(pose.position_xyz[1]),
            pz: f64::from(pose.position_xyz[2]),
            rx: f64::from(pose.rotation_xyz[0]),
            ry: f64::from(pose.rotation_xyz[1]),
            rz: f64::from(pose.rotation_xyz[2]),
        }
    }
}

/// The `presence` payload: the status stays numeric, as the stream reports it.
#[derive(Serialize)]
pub(crate) struct PresenceEvent {
    pub(crate) ts: i64,
    pub(crate) status: i64,
}

impl From<(PresenceStatus, i64)> for PresenceEvent {
    fn from((status, ts): (PresenceStatus, i64)) -> PresenceEvent {
        PresenceEvent {
            ts,
            status: i64::from(status),
        }
    }
}

/// The `status` payload.
#[derive(Serialize)]
pub(crate) struct StatusEvent {
    pub(crate) state: &'static str,
    pub(crate) message: String,
}

impl From<StatusKind> for StatusEvent {
    fn from(kind: StatusKind) -> StatusEvent {
        match kind {
            StatusKind::Subscribed => StatusEvent {
                state: "subscribed",
                message: String::new(),
            },
            StatusKind::Closed => StatusEvent {
                state: "closed",
                message: String::new(),
            },
            StatusKind::Error(message) => StatusEvent {
                state: "error",
                message,
            },
        }
    }
}

#[cfg(test)]
mod tests {
    use super::{GazeEvent, HeadEvent, PresenceEvent, StatusEvent};
    use crate::engine::ffi::{
        GazePoint, HeadPose, TOBII_USER_PRESENCE_STATUS_PRESENT, TOBII_VALIDITY_VALID,
    };
    use crate::engine::session::StatusKind;
    use flutter_engine::codec::value::to_value;
    use flutter_engine::codec::Value;

    #[test]
    fn a_head_pose_keeps_each_validity_under_its_key() {
        let pose = HeadPose {
            timestamp_us: 9_613_320_391,
            position_validity: TOBII_VALIDITY_VALID,
            position_xyz: [-12.5, 48.25, 612.75],
            rotation_validity_xyz: [TOBII_VALIDITY_VALID, 0, TOBII_VALIDITY_VALID],
            rotation_xyz: [0.125, -0.375, 0.0625],
        };
        let event = HeadEvent::from(pose);
        assert_eq!(event.ts, 9_613_320_391);
        assert!(event.pv && event.rxv && !event.ryv && event.rzv);
        assert_eq!((event.px, event.py, event.pz), (-12.5, 48.25, 612.75));
        assert_eq!((event.rx, event.ry, event.rz), (0.125, -0.375, 0.0625));
    }

    #[test]
    fn a_gaze_point_maps_validity_and_position() {
        let event = GazeEvent::from(GazePoint {
            timestamp_us: 42,
            validity: TOBII_VALIDITY_VALID,
            position_xy: [0.25, 0.75],
        });
        assert_eq!((event.ts, event.valid), (42, true));
        assert_eq!((event.x, event.y), (0.25, 0.75));
    }

    #[test]
    fn a_presence_status_keeps_its_number() {
        let event = PresenceEvent::from((TOBII_USER_PRESENCE_STATUS_PRESENT, 7));
        assert_eq!((event.ts, event.status), (7, 2));
    }

    #[test]
    fn the_three_status_kinds_map_to_the_dart_states() {
        assert_eq!(
            StatusEvent::from(StatusKind::Subscribed).state,
            "subscribed"
        );
        assert_eq!(StatusEvent::from(StatusKind::Closed).state, "closed");
        let error = StatusEvent::from(StatusKind::Error("boom".into()));
        assert_eq!((error.state, error.message.as_str()), ("error", "boom"));
    }

    /// A `head` event carries the keys `TobiiEyeTracker._onCall` reads
    /// (lib/tobii_eye_tracker.dart), each validity under its own key.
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
