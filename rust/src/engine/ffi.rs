//! Rust mirrors of the Tobii Stream Engine C ABI.
//!
//! The layouts and values below follow `flutter_engine.h` / the 4.x headers of
//! the Tobii Stream Engine, the same definitions the 4.25 audit in the
//! `tobii-linux` repository confirmed against the DLL. They are `#[repr(C)]`
//! so a pointer handed over by the library can be read directly.

// The full ABI surface is mirrored here, including values that only tests or
// a platform-specific path reach; the module keeps its dead-code allowance.
#![allow(dead_code)]

use std::ffi::{c_char, c_void};
use std::fmt;
use std::mem::size_of;

/// Status code returned by every Stream Engine function.
pub(crate) type Status = i32;
/// The call succeeded.
pub(crate) const TOBII_ERROR_NO_ERROR: Status = 0;
/// No tracker answered; typically nothing is running or plugged in.
pub(crate) const TOBII_ERROR_CONNECTION_FAILED: Status = 5;
/// A callback arrived for a stream that was never subscribed.
pub(crate) const TOBII_ERROR_NOT_SUBSCRIBED: Status = 12;

/// Validity flag carried by a gaze point: the point is usable when set.
pub(crate) type Validity = u32;
/// The measurement is valid.
pub(crate) const TOBII_VALIDITY_VALID: Validity = 1;

/// User presence, as reported by the presence stream.
pub(crate) type PresenceStatus = u32;
/// A user is in front of the tracker.
pub(crate) const TOBII_USER_PRESENCE_STATUS_PRESENT: PresenceStatus = 2;

/// Field-of-use selector passed when a device is created.
pub(crate) const TOBII_FIELD_OF_USE_INTERACTIVE: i32 = 1;

/// Opaque `tobii_api_t`.
pub(crate) type Api = c_void;
/// Opaque `tobii_device_t`.
pub(crate) type Device = c_void;

/// `tobii_device_url_receiver_t`: a device's URL, as a string.
pub(crate) type DeviceUrlFn = unsafe extern "C" fn(*const c_char, *mut c_void);
/// `tobii_gaze_point_callback_t`.
pub(crate) type GazeFn = unsafe extern "C" fn(*const GazePoint, *mut c_void);
/// `tobii_head_pose_callback_t`.
pub(crate) type HeadFn = unsafe extern "C" fn(*const HeadPose, *mut c_void);
/// `tobii_user_presence_callback_t`.
pub(crate) type PresenceFn = unsafe extern "C" fn(PresenceStatus, i64, *mut c_void);

/// Library version, four parts as dotted in `to_string`.
#[derive(Debug, Clone, Copy, PartialEq, Default)]
#[repr(C)]
pub(crate) struct Version {
    pub major: i32,
    pub minor: i32,
    pub revision: i32,
    pub build: i32,
}

impl fmt::Display for Version {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        write!(
            f,
            "{}.{}.{}.{}",
            self.major, self.minor, self.revision, self.build
        )
    }
}

/// `tobii_gaze_point_t`.
#[derive(Debug, Clone, Copy, PartialEq)]
#[repr(C)]
pub(crate) struct GazePoint {
    pub timestamp_us: i64,
    pub validity: Validity,
    /// Normalized screen coordinates, `(0,0)` top-left, `(1,1)` bottom-right.
    pub position_xy: [f32; 2],
}

/// `tobii_head_pose_t`.
#[derive(Debug, Clone, Copy, PartialEq)]
#[repr(C)]
pub(crate) struct HeadPose {
    pub timestamp_us: i64,
    pub position_validity: Validity,
    /// Millimetres, in the tracker's coordinate system.
    pub position_xyz: [f32; 3],
    /// One validity flag per rotation axis.
    pub rotation_validity_xyz: [Validity; 3],
    /// Radians, in the tracker's coordinate system.
    pub rotation_xyz: [f32; 3],
}

const _: () = assert!(size_of::<GazePoint>() == 24);
const _: () = assert!(size_of::<HeadPose>() == 48);
const _: () = assert!(size_of::<Version>() == 16);

#[cfg(test)]
mod tests {
    use super::*;
    use std::mem::{offset_of, size_of};

    #[test]
    fn gaze_point_matches_the_stream_engine_layout() {
        assert_eq!(size_of::<GazePoint>(), 24);
        assert_eq!(offset_of!(GazePoint, timestamp_us), 0);
        assert_eq!(offset_of!(GazePoint, validity), 8);
        assert_eq!(offset_of!(GazePoint, position_xy), 12);
    }

    #[test]
    fn head_pose_matches_the_stream_engine_layout() {
        assert_eq!(size_of::<HeadPose>(), 48);
        assert_eq!(offset_of!(HeadPose, timestamp_us), 0);
        assert_eq!(offset_of!(HeadPose, position_validity), 8);
        assert_eq!(offset_of!(HeadPose, position_xyz), 12);
        assert_eq!(offset_of!(HeadPose, rotation_validity_xyz), 24);
        assert_eq!(offset_of!(HeadPose, rotation_xyz), 36);
    }

    #[test]
    fn version_is_four_i32s() {
        assert_eq!(size_of::<Version>(), 16);
    }

    #[test]
    fn the_status_and_validity_values_match_the_dll() {
        assert_eq!(TOBII_ERROR_NO_ERROR, 0);
        assert_eq!(TOBII_ERROR_CONNECTION_FAILED, 5);
        assert_eq!(TOBII_ERROR_NOT_SUBSCRIBED, 12);
        assert_eq!(TOBII_FIELD_OF_USE_INTERACTIVE, 1);
        assert_eq!(TOBII_VALIDITY_VALID, 1);
        assert_eq!(TOBII_USER_PRESENCE_STATUS_PRESENT, 2);
    }

    #[test]
    fn a_version_prints_as_four_dotted_numbers() {
        let version = Version {
            major: 4,
            minor: 25,
            revision: 0,
            build: 3,
        };
        assert_eq!(version.to_string(), "4.25.0.3");
    }
}
