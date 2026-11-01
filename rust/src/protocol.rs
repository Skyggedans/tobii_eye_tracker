//! Dependency-free client for the `tobiid` IPC socket.
//!
//! This mirrors the wire format defined by the `tobii` daemon
//! (`crates/tobii-ipc/src/lib.rs`): length-prefixed binary frames over a Unix
//! domain socket, one frame = `u32 LE length` + `1 byte tag` + body. We
//! re-implement just the client half here so this plugin doesn't have to
//! depend on the (heavy) `tobii` crates.

use std::io::{self, Read, Write};
use std::os::unix::net::UnixStream;
use std::path::PathBuf;
use std::time::Duration;

// Stream subscription bits (client -> daemon), sent as a `u32 LE` mask.
pub const STREAM_GAZE: u32 = 1 << 1;
pub const STREAM_PRESENCE: u32 = 1 << 2;
/// The Stream Engine's head pose (`HEAD_POSE`). It is past the mask's first
/// byte, which is all a legacy one-byte SUBSCRIBE carries.
pub const STREAM_HEAD_POSE: u32 = 1 << 9;

// Frame tags.
const TAG_SUBSCRIBE: u8 = 0x01; // client -> daemon: u32 LE streams
const TAG_SUBSCRIBED: u8 = 0x10; // daemon -> client: u8 ok(1)/refused(0)
const TAG_GAZE: u8 = 0x21; // i64 ts, u8 valid, 2xf32 xy(0..1)
const TAG_PRESENCE: u8 = 0x22; // i64 ts, u8 status
const TAG_HEAD_POSE: u8 = 0x29; // i64 ts, u8 flags, 3xf32 pos(mm), 3xf32 rot(rad)

/// Where the daemon listens. Per-user under the XDG runtime dir, else /tmp.
pub fn socket_path() -> PathBuf {
    match std::env::var("XDG_RUNTIME_DIR") {
        Ok(dir) if !dir.is_empty() => PathBuf::from(dir).join("tobiid.sock"),
        _ => PathBuf::from("/tmp/tobiid.sock"),
    }
}

/// Connect to a running daemon.
pub fn connect() -> io::Result<UnixStream> {
    UnixStream::connect(socket_path())
}

/// Connect, spawning `tobiid` (from `$TOBIID` or `PATH`) if no daemon is
/// listening yet, then retrying for a few seconds.
pub fn connect_or_spawn() -> io::Result<UnixStream> {
    if let Ok(s) = connect() {
        return Ok(s);
    }
    spawn_daemon();
    for _ in 0..60 {
        std::thread::sleep(Duration::from_millis(50));
        if let Ok(s) = connect() {
            return Ok(s);
        }
    }
    connect()
}

fn spawn_daemon() {
    use std::process::{Command, Stdio};
    // Honour an explicit override, then fall back to `tobiid` on PATH.
    let candidates = std::env::var("TOBIID")
        .ok()
        .into_iter()
        .chain(std::iter::once("tobiid".to_string()));
    for cmd in candidates {
        // Detach stdio so the daemon never holds the client's pipes open.
        if Command::new(&cmd)
            .stdin(Stdio::null())
            .stdout(Stdio::null())
            .stderr(Stdio::null())
            .spawn()
            .is_ok()
        {
            return;
        }
    }
}

/// A decoded sample as delivered by the daemon to a client.
#[derive(Debug, Clone, PartialEq)]
pub enum ServerMsg {
    Subscribed {
        ok: bool,
    },
    /// The Stream Engine's head pose: absolute, in the display frame, one per
    /// tracker image whether a face was found or not. A value that is not
    /// valid holds no measurement.
    HeadPose {
        ts_us: i64,
        position_valid: bool,
        /// The rotation's x, y and z.
        rotation_valid: [bool; 3],
        pos_mm: [f32; 3],
        rot_rad: [f32; 3],
    },
    Gaze {
        ts_us: i64,
        valid: bool,
        xy: [f32; 2],
    },
    Presence {
        ts_us: i64,
        status: u8,
    },
}

pub fn write_frame(w: &mut impl Write, body: &[u8]) -> io::Result<()> {
    w.write_all(&(body.len() as u32).to_le_bytes())?;
    w.write_all(body)?;
    w.flush()
}

/// Read one length-prefixed frame, or `None` on clean EOF.
pub fn read_frame(r: &mut impl Read) -> io::Result<Option<Vec<u8>>> {
    let mut len = [0u8; 4];
    match r.read_exact(&mut len) {
        Ok(()) => {}
        Err(e) if e.kind() == io::ErrorKind::UnexpectedEof => return Ok(None),
        Err(e) => return Err(e),
    }
    let n = u32::from_le_bytes(len) as usize;
    let mut body = vec![0u8; n];
    r.read_exact(&mut body)?;
    Ok(Some(body))
}

pub fn encode_subscribe(streams: u32) -> Vec<u8> {
    let mut body = vec![TAG_SUBSCRIBE];
    body.extend_from_slice(&streams.to_le_bytes());
    body
}

fn rd_i64(b: &[u8], o: usize) -> i64 {
    i64::from_le_bytes(b[o..o + 8].try_into().unwrap())
}
fn rd_f32(b: &[u8], o: usize) -> f32 {
    f32::from_le_bytes(b[o..o + 4].try_into().unwrap())
}

/// Decode a daemon -> client frame body.
pub fn decode_server(body: &[u8]) -> Option<ServerMsg> {
    match *body.first()? {
        TAG_SUBSCRIBED if body.len() >= 2 => Some(ServerMsg::Subscribed { ok: body[1] != 0 }),
        // flags: bit 0 the position, bits 1..3 the rotation's x, y, z.
        TAG_HEAD_POSE if body.len() >= 34 => Some(ServerMsg::HeadPose {
            ts_us: rd_i64(body, 1),
            position_valid: body[9] & 1 != 0,
            rotation_valid: [body[9] & 2 != 0, body[9] & 4 != 0, body[9] & 8 != 0],
            pos_mm: [rd_f32(body, 10), rd_f32(body, 14), rd_f32(body, 18)],
            rot_rad: [rd_f32(body, 22), rd_f32(body, 26), rd_f32(body, 30)],
        }),
        TAG_GAZE if body.len() >= 18 => Some(ServerMsg::Gaze {
            ts_us: rd_i64(body, 1),
            valid: body[9] != 0,
            xy: [rd_f32(body, 10), rd_f32(body, 14)],
        }),
        TAG_PRESENCE if body.len() >= 10 => Some(ServerMsg::Presence {
            ts_us: rd_i64(body, 1),
            status: body[9],
        }),
        _ => None,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// tobiid reads the mask as `u32 LE`, so the head pose's bit 9 lands in
    /// the second byte.
    #[test]
    fn subscribe_sends_a_u32_mask() {
        assert_eq!(
            encode_subscribe(STREAM_HEAD_POSE),
            [TAG_SUBSCRIBE, 0x00, 0x02, 0x00, 0x00]
        );
        assert_eq!(
            encode_subscribe(STREAM_GAZE | STREAM_PRESENCE),
            [TAG_SUBSCRIBE, 0x06, 0x00, 0x00, 0x00]
        );
    }

    /// A HEAD_POSE frame as tobiid writes it: valid but for the rotation's y.
    fn head_pose_frame() -> Vec<u8> {
        let mut body = vec![TAG_HEAD_POSE];
        body.extend_from_slice(&9_613_320_391i64.to_le_bytes());
        body.push(0b1011);
        for v in [-12.5f32, 48.25, 612.75, 0.125, -0.375, 0.0625] {
            body.extend_from_slice(&v.to_le_bytes());
        }
        body
    }

    #[test]
    fn head_pose_decodes_each_field_and_flag() {
        assert_eq!(
            decode_server(&head_pose_frame()),
            Some(ServerMsg::HeadPose {
                ts_us: 9_613_320_391,
                position_valid: true,
                rotation_valid: [true, false, true],
                pos_mm: [-12.5, 48.25, 612.75],
                rot_rad: [0.125, -0.375, 0.0625],
            })
        );
    }

    /// One byte short is dropped; a tail a later tobiid may add is ignored,
    /// and so are the flags' upper bits.
    #[test]
    fn a_short_head_pose_is_dropped_and_a_tail_ignored() {
        let body = head_pose_frame();
        assert_eq!(body.len(), 34);
        assert_eq!(decode_server(&body[..33]), None);

        let mut longer = body.clone();
        longer[9] |= 0xf0;
        longer.extend_from_slice(&[0xa5; 8]);
        assert_eq!(decode_server(&longer), decode_server(&body));
    }

    /// HEAD (0x20), the daemon's retired head pose, is a tag this client no
    /// longer knows.
    #[test]
    fn the_retired_head_frame_is_not_decoded() {
        assert_eq!(decode_server(&[0x20; 33]), None);
    }
}
