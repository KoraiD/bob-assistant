//! Unix-socket bridge between the core and the Swift helper (requirements NB-1, NB-2, NB-5, NB-6).
//!
//! The core listens; the helper connects. After the `hello` / `hello_ack` handshake every helper
//! event is passed to a callback. Commands are written with [`Bridge::send`]. Only std threads are
//! used here; the engines added later run on their own runtime.
//!
//! Security: the socket lives in a per-user directory (mode 0700) and the socket file is 0600.
//! Typed text arrives over this socket and is never logged.

use crate::protocol::{
    check_version, encode_line, parse_event, CoreCommand, Frame, LineDecoder, MicStatus,
    NativeEvent, PROTOCOL_VERSION,
};
use serde::Serialize;
use std::io::{self, Read, Write};
use std::os::unix::fs::PermissionsExt;
use std::os::unix::net::{UnixListener, UnixStream};
use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex};

/// Time a new connection has to complete the version handshake.
pub const HANDSHAKE_TIMEOUT: std::time::Duration = std::time::Duration::from_secs(5);

/// Whether the process on the other end of `stream` runs as this user (`getpeereid`).
pub fn same_user(stream: &UnixStream) -> bool {
    use std::os::fd::AsRawFd;
    extern "C" {
        fn getpeereid(fd: i32, uid: *mut u32, gid: *mut u32) -> i32;
        fn geteuid() -> u32;
    }
    let (mut uid, mut gid) = (u32::MAX, u32::MAX);
    // SAFETY: valid fd for the lifetime of `stream`; out-pointers to locals.
    let ok = unsafe { getpeereid(stream.as_raw_fd(), &mut uid, &mut gid) } == 0;
    ok && uid == unsafe { geteuid() }
}

/// The process ID on the other end of `stream` (`LOCAL_PEERPID`).
pub fn peer_pid(stream: &UnixStream) -> Option<u32> {
    use std::os::fd::AsRawFd;
    let mut pid: libc::pid_t = 0;
    let mut len = std::mem::size_of::<libc::pid_t>() as libc::socklen_t;
    // SAFETY: valid fd for the lifetime of `stream`; out-pointers to locals of the right size.
    let ok = unsafe {
        libc::getsockopt(
            stream.as_raw_fd(),
            libc::SOL_LOCAL,
            libc::LOCAL_PEERPID,
            (&mut pid as *mut libc::pid_t).cast(),
            &mut len,
        )
    } == 0;
    (ok && pid > 0).then_some(pid as u32)
}

/// The helper process the supervisor started (0: none running), shared with the bridge.
pub type HelperPid = Arc<std::sync::atomic::AtomicU32>;

/// Code review SEC-04: only the helper BOB started may connect. Any other process of the user, even a copy
/// of the real helper, could otherwise drive BOB's brains (including a cloud key it cannot read) or lock the
/// helper out.
pub fn peer_allowed(peer: Option<u32>, expected: u32) -> bool {
    expected != 0 && peer == Some(expected)
}

/// How long a connection may wait for the supervisor to record the helper it just started.
const EXPECT_WAIT: std::time::Duration = std::time::Duration::from_millis(500);

/// What the UI and tray need to know about the helper.
#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize)]
pub struct BridgeStatus {
    /// A helper has completed the handshake and is currently connected.
    pub connected: bool,
    /// Last reported Accessibility trust (None until the helper reports it).
    pub accessibility: Option<bool>,
    /// Last reported microphone status (None until the helper reports it).
    pub microphone: Option<MicStatus>,
    /// Last reported Screen Recording permission (only needed for screen context, PC-4).
    pub screen_recording: Option<bool>,
}

/// The helper socket in the profile's private runtime folder (`paths`): `$TMPDIR/bob-<uid>/native.sock`,
/// or `$BOB_HOME/run/native.sock`.
pub fn socket_path() -> PathBuf {
    crate::paths::runtime_dir().join("native.sock")
}

/// Single-instance guard: an exclusive lock on `bob.lock` in the private (0700) runtime directory. Returns
/// `None` when another BOB holds it. The lock lives as long as the returned file and is released by the OS
/// if BOB crashes, so a stale lock can never block a restart. Without it, a second instance would
/// replace the first one's helper socket and start a second model server.
pub fn acquire_instance_lock(dir: &Path) -> io::Result<Option<std::fs::File>> {
    crate::fsutil::private_dir(dir)?;
    let file = std::fs::OpenOptions::new()
        .create(true)
        .truncate(false)
        .write(true)
        .open(dir.join("bob.lock"))?;
    match file.try_lock() {
        Ok(()) => Ok(Some(file)),
        Err(std::fs::TryLockError::WouldBlock) => Ok(None),
        Err(std::fs::TryLockError::Error(e)) => Err(e),
    }
}

/// Bind the listening socket: create the parent directory with mode 0700, remove a stale socket,
/// then restrict the socket file to 0600 (NB-1).
pub fn bind_socket(path: &Path) -> io::Result<UnixListener> {
    if let Some(dir) = path.parent() {
        crate::fsutil::private_dir(dir)?;
    }
    if path.exists() {
        std::fs::remove_file(path)?;
    }
    let listener = UnixListener::bind(path)?;
    std::fs::set_permissions(path, std::fs::Permissions::from_mode(0o600))?;
    Ok(listener)
}

/// Shared handle: current client stream plus the latest status.
#[derive(Clone, Default)]
pub struct Bridge {
    writer: Arc<Mutex<Option<UnixStream>>>,
    status: Arc<Mutex<BridgeStatus>>,
    /// When set (the app), only this process may connect (code review SEC-04).
    expected: Arc<Mutex<Option<HelperPid>>>,
}

impl Bridge {
    pub fn new() -> Self {
        Self::default()
    }

    /// Accept only the helper whose PID the supervisor records in `pid` (code review SEC-04).
    pub fn expect_helper(&self, pid: HelperPid) {
        *self
            .expected
            .lock()
            .unwrap_or_else(std::sync::PoisonError::into_inner) = Some(pid);
    }

    /// Whether `stream` comes from the expected helper. Waits briefly, because the helper can connect
    /// before the supervisor has recorded the PID it just spawned.
    fn is_expected_helper(&self, stream: &UnixStream) -> bool {
        let expected = self
            .expected
            .lock()
            .unwrap_or_else(std::sync::PoisonError::into_inner)
            .clone();
        let Some(expected) = expected else {
            return true; // tests and tools without a supervisor
        };
        let peer = peer_pid(stream);
        let started = std::time::Instant::now();
        loop {
            let want = expected.load(std::sync::atomic::Ordering::SeqCst);
            if peer_allowed(peer, want) {
                return true;
            }
            if started.elapsed() >= EXPECT_WAIT {
                return false;
            }
            std::thread::sleep(std::time::Duration::from_millis(10));
        }
    }

    /// Snapshot of the helper status.
    pub fn status(&self) -> BridgeStatus {
        self.status
            .lock()
            .unwrap_or_else(std::sync::PoisonError::into_inner)
            .clone()
    }

    /// Send a command to the connected helper. `Err(NotConnected)` when none is connected.
    pub fn send(&self, cmd: &CoreCommand) -> io::Result<()> {
        let mut guard = self
            .writer
            .lock()
            .unwrap_or_else(std::sync::PoisonError::into_inner);
        match guard.as_mut() {
            Some(stream) => stream.write_all(encode_line(cmd).as_bytes()),
            None => Err(io::Error::from(io::ErrorKind::NotConnected)),
        }
    }

    /// Accept helper connections one at a time, forever. Blocks the calling thread. Connections from
    /// another user are refused (the socket is already 0600 in a 0700 folder; this is a second check).
    pub fn run<F: FnMut(&NativeEvent, &BridgeStatus)>(
        &self,
        listener: UnixListener,
        mut on_event: F,
    ) {
        for incoming in listener.incoming() {
            match incoming {
                Ok(stream) => {
                    if !same_user(&stream) {
                        log::warn!("rejected a helper connection from another user");
                        crate::audit::record("security.peer_rejected", serde_json::json!({}));
                        continue;
                    }
                    if !self.is_expected_helper(&stream) {
                        log::warn!("rejected a helper connection from a process BOB did not start");
                        crate::audit::record(
                            "security.peer_rejected",
                            serde_json::json!({"socket": "helper", "reason": "not the helper BOB started"}),
                        );
                        continue;
                    }
                    if let Err(e) = self.serve_connection(stream, &mut on_event) {
                        log::warn!("native helper connection ended: {e}");
                    }
                }
                Err(e) => log::warn!("accept failed: {e}"),
            }
        }
    }

    /// Serve one helper connection until it closes. Performs the version handshake first (NB-2).
    pub fn serve_connection<F: FnMut(&NativeEvent, &BridgeStatus)>(
        &self,
        stream: UnixStream,
        on_event: &mut F,
    ) -> io::Result<()> {
        let mut reader = stream.try_clone()?;
        // A peer that never says hello must not hold the bridge: the handshake has a deadline.
        // macOS returns EINVAL when the peer already hung up; the read below then sees the close.
        let _ = reader.set_read_timeout(Some(HANDSHAKE_TIMEOUT));
        let mut writer = stream;
        let mut decoder = LineDecoder::new();
        let mut buf = [0u8; 8192];
        let mut handshaken = false;

        let result = loop {
            let n = match reader.read(&mut buf) {
                Ok(0) => break Ok(()),
                Ok(n) => n,
                Err(e) if e.kind() == io::ErrorKind::Interrupted => continue,
                Err(e) => break Err(e),
            };
            for frame in decoder.push(&buf[..n]) {
                let Frame::Line(line) = frame else {
                    log::warn!("dropped malformed frame from helper");
                    continue;
                };
                let event = match parse_event(&line) {
                    Ok(ev) => ev,
                    // NB-3: log the error class only, never the line (it may hold typed text).
                    Err(_) => {
                        log::warn!("dropped undecodable message from helper");
                        continue;
                    }
                };
                if !handshaken {
                    match &event {
                        NativeEvent::Hello { version, .. } => {
                            if let Err(reason) = check_version(*version) {
                                let _ = writer.write_all(
                                    encode_line(&CoreCommand::Reject { reason }).as_bytes(),
                                );
                                return Ok(());
                            }
                            writer.write_all(
                                encode_line(&CoreCommand::HelloAck {
                                    version: PROTOCOL_VERSION,
                                })
                                .as_bytes(),
                            )?;
                            *self
                                .writer
                                .lock()
                                .unwrap_or_else(std::sync::PoisonError::into_inner) =
                                Some(writer.try_clone()?);
                            self.status
                                .lock()
                                .unwrap_or_else(std::sync::PoisonError::into_inner)
                                .connected = true;
                            handshaken = true;
                            let _ = reader.set_read_timeout(None);
                        }
                        // Anything before `hello` is a protocol violation: ignore it.
                        _ => continue,
                    }
                } else if let NativeEvent::Permissions {
                    accessibility,
                    microphone,
                    screen_recording,
                } = &event
                {
                    let mut st = self
                        .status
                        .lock()
                        .unwrap_or_else(std::sync::PoisonError::into_inner);
                    st.accessibility = Some(*accessibility);
                    st.microphone = Some(*microphone);
                    st.screen_recording = Some(*screen_recording);
                }
                if matches!(event, NativeEvent::Unknown) {
                    continue;
                }
                let snapshot = self.status();
                on_event(&event, &snapshot);
            }
        };

        // Connection closed: clear the writer and mark disconnected.
        *self
            .writer
            .lock()
            .unwrap_or_else(std::sync::PoisonError::into_inner) = None;
        let mut st = self
            .status
            .lock()
            .unwrap_or_else(std::sync::PoisonError::into_inner);
        st.connected = false;
        drop(st);
        result
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::protocol::{parse_command, Rect};
    use std::io::{BufRead, BufReader};
    use std::sync::mpsc;
    use std::thread;
    use std::time::Duration;

    type Harness = (
        UnixStream,
        Bridge,
        mpsc::Receiver<(NativeEvent, BridgeStatus)>,
        thread::JoinHandle<io::Result<()>>,
    );

    /// Spawn `serve_connection` on one end of a socket pair. Returns the client end, the bridge and
    /// a receiver of (event, status-at-that-time).
    fn start() -> Harness {
        let (server_end, client_end) = UnixStream::pair().unwrap();
        client_end
            .set_read_timeout(Some(Duration::from_secs(5)))
            .unwrap();
        let bridge = Bridge::new();
        let (tx, rx) = mpsc::channel();
        let b = bridge.clone();
        let handle = thread::spawn(move || {
            b.serve_connection(server_end, &mut |ev, st| {
                let _ = tx.send((ev.clone(), st.clone()));
            })
        });
        (client_end, bridge, rx, handle)
    }

    fn read_command(reader: &mut BufReader<UnixStream>) -> CoreCommand {
        let mut line = String::new();
        reader.read_line(&mut line).unwrap();
        parse_command(line.trim_end()).unwrap()
    }

    #[test]
    fn handshake_succeeds_and_events_flow() {
        let (mut client, bridge, rx, handle) = start();
        let mut reader = BufReader::new(client.try_clone().unwrap());

        client
            .write_all(
                encode_line(&NativeEvent::Hello {
                    version: PROTOCOL_VERSION,
                    pid: 7,
                })
                .as_bytes(),
            )
            .unwrap();
        assert_eq!(
            read_command(&mut reader),
            CoreCommand::HelloAck {
                version: PROTOCOL_VERSION
            }
        );

        client
            .write_all(
                encode_line(&NativeEvent::Permissions {
                    accessibility: true,
                    microphone: MicStatus::Denied,
                    screen_recording: false,
                })
                .as_bytes(),
            )
            .unwrap();
        // First callback is the Hello, second the Permissions with updated status.
        let (first, _) = rx.recv_timeout(Duration::from_secs(5)).unwrap();
        assert!(matches!(first, NativeEvent::Hello { .. }));
        let (second, status) = rx.recv_timeout(Duration::from_secs(5)).unwrap();
        assert!(matches!(second, NativeEvent::Permissions { .. }));
        assert_eq!(
            status,
            BridgeStatus {
                connected: true,
                accessibility: Some(true),
                microphone: Some(MicStatus::Denied),
                screen_recording: Some(false),
            }
        );
        assert_eq!(bridge.status(), status);

        // Core -> helper commands reach the client.
        bridge
            .send(&CoreCommand::ShowChip {
                text: " hi".into(),
                anchor: Rect {
                    x: 1.0,
                    y: 2.0,
                    width: 3.0,
                    height: 4.0,
                },
            })
            .unwrap();
        assert!(matches!(
            read_command(&mut reader),
            CoreCommand::ShowChip { .. }
        ));

        // Closing the client marks the bridge disconnected (NB-5 support).
        drop(reader);
        drop(client);
        handle.join().unwrap().unwrap();
        assert!(!bridge.status().connected);
        assert!(bridge.send(&CoreCommand::HideChip).is_err());
    }

    #[test]
    fn version_mismatch_is_rejected_and_never_connects() {
        let (mut client, bridge, rx, handle) = start();
        let mut reader = BufReader::new(client.try_clone().unwrap());
        client
            .write_all(
                encode_line(&NativeEvent::Hello {
                    version: PROTOCOL_VERSION + 1,
                    pid: 1,
                })
                .as_bytes(),
            )
            .unwrap();
        match read_command(&mut reader) {
            CoreCommand::Reject { reason } => assert!(reason.contains("mismatch")),
            other => panic!("expected reject, got {other:?}"),
        }
        handle.join().unwrap().unwrap();
        assert!(!bridge.status().connected);
        assert!(
            rx.try_recv().is_err(),
            "no event may be delivered after a rejected hello"
        );
    }

    #[test]
    fn events_before_hello_are_ignored() {
        let (mut client, bridge, rx, handle) = start();
        client
            .write_all(
                encode_line(&NativeEvent::Error {
                    message: "early".into(),
                })
                .as_bytes(),
            )
            .unwrap();
        client
            .write_all(
                encode_line(&NativeEvent::Permissions {
                    accessibility: true,
                    microphone: MicStatus::Granted,
                    screen_recording: true,
                })
                .as_bytes(),
            )
            .unwrap();
        drop(client);
        handle.join().unwrap().unwrap();
        assert!(rx.try_recv().is_err());
        assert_eq!(bridge.status(), BridgeStatus::default());
    }

    /// A peer that connects and hangs up at once must end the session cleanly (macOS: setting a socket
    /// timeout after the peer closed fails with EINVAL; the full test run caught it under load).
    #[test]
    fn a_peer_that_hangs_up_immediately_ends_cleanly() {
        for _ in 0..50 {
            let (client, _bridge, _rx, handle) = start();
            drop(client);
            handle.join().unwrap().unwrap();
        }
    }

    #[test]
    fn garbage_and_unknown_messages_do_not_break_the_session() {
        let (mut client, _bridge, rx, handle) = start();
        let mut reader = BufReader::new(client.try_clone().unwrap());
        client
            .write_all(
                encode_line(&NativeEvent::Hello {
                    version: PROTOCOL_VERSION,
                    pid: 1,
                })
                .as_bytes(),
            )
            .unwrap();
        let _ = read_command(&mut reader);
        client
            .write_all(b"this is not json\n{\"type\":\"future\"}\n")
            .unwrap();
        client
            .write_all(
                encode_line(&NativeEvent::Error {
                    message: "still alive".into(),
                })
                .as_bytes(),
            )
            .unwrap();
        let (hello, _) = rx.recv_timeout(Duration::from_secs(5)).unwrap();
        assert!(matches!(hello, NativeEvent::Hello { .. }));
        let (err, _) = rx.recv_timeout(Duration::from_secs(5)).unwrap();
        assert!(matches!(err, NativeEvent::Error { .. }));
        drop(reader);
        drop(client);
        handle.join().unwrap().unwrap();
    }

    proptest::proptest! {
        #![proptest_config(proptest::prelude::ProptestConfig { cases: 48, ..Default::default() })]

        /// Random bytes from a peer, with or without a valid hello first: nothing is delivered before the
        /// handshake, the session ends cleanly when the peer hangs up, and the bridge never panics.
        #[test]
        fn random_bytes_never_break_the_bridge(
            hello in proptest::bool::ANY,
            chunks in proptest::collection::vec(proptest::collection::vec(proptest::num::u8::ANY, 0..400), 0..12),
        ) {
            let (mut client, _bridge, rx, handle) = start();
            if hello {
                client
                    .write_all(encode_line(&NativeEvent::Hello { version: PROTOCOL_VERSION, pid: 1 }).as_bytes())
                    .unwrap();
            }
            for c in &chunks {
                // The peer may be gone already (a rejected or failed session); that is fine.
                if client.write_all(c).is_err() {
                    break;
                }
            }
            drop(client);
            let joined = handle.join();
            proptest::prop_assert!(joined.is_ok(), "the bridge thread panicked");
            let delivered: Vec<NativeEvent> = rx.try_iter().map(|(ev, _)| ev).collect();
            if !hello {
                proptest::prop_assert!(delivered.is_empty(), "events before the handshake: {}", delivered.len());
            } else if let Some(first) = delivered.first() {
                let is_hello = matches!(first, NativeEvent::Hello { .. });
                proptest::prop_assert!(is_hello, "the first event is the hello");
            }
        }
    }

    #[test]
    fn socket_is_private_to_the_user() {
        let dir = std::env::temp_dir().join(format!("bob-test-{}", std::process::id()));
        let path = dir.join("native.sock");
        let _listener = bind_socket(&path).unwrap();
        let dir_mode = std::fs::metadata(&dir).unwrap().permissions().mode() & 0o777;
        let sock_mode = std::fs::metadata(&path).unwrap().permissions().mode() & 0o777;
        assert_eq!(dir_mode, 0o700);
        assert_eq!(sock_mode, 0o600);
        // A stale socket file is replaced, not an error.
        drop(_listener);
        let _again = bind_socket(&path).unwrap();
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn default_path_is_inside_a_per_user_directory() {
        let p = socket_path();
        assert!(p.ends_with("native.sock"));
        assert!(p
            .parent()
            .unwrap()
            .file_name()
            .unwrap()
            .to_string_lossy()
            .starts_with("bob-"));
    }

    #[test]
    fn only_one_instance_can_hold_the_lock_and_it_is_released_on_drop() {
        let dir = std::env::temp_dir().join(format!("bob-lock-{}", rand::random::<u32>()));
        let first = acquire_instance_lock(&dir).unwrap();
        assert!(first.is_some());
        assert!(
            acquire_instance_lock(&dir).unwrap().is_none(),
            "a second instance must not start"
        );
        drop(first);
        assert!(
            acquire_instance_lock(&dir).unwrap().is_some(),
            "the lock is released with the file"
        );
        let _ = std::fs::remove_dir_all(&dir);
    }

    /// Code review SEC-04: only the helper BOB started may connect.
    #[test]
    fn only_the_helper_bob_started_may_connect() {
        assert!(peer_allowed(Some(42), 42));
        assert!(!peer_allowed(Some(43), 42), "another process of the user");
        assert!(!peer_allowed(Some(42), 0), "no helper running");
        assert!(!peer_allowed(None, 42), "the peer could not be identified");
        let (a, _b) = UnixStream::pair().unwrap();
        assert_eq!(peer_pid(&a), Some(std::process::id()));
        let bridge = Bridge::new();
        let pid = HelperPid::default();
        bridge.expect_helper(pid.clone());
        pid.store(std::process::id() + 1, std::sync::atomic::Ordering::SeqCst);
        let started = std::time::Instant::now();
        assert!(!bridge.is_expected_helper(&a));
        assert!(
            started.elapsed() >= EXPECT_WAIT,
            "it waited for the supervisor first"
        );
        pid.store(std::process::id(), std::sync::atomic::Ordering::SeqCst);
        assert!(bridge.is_expected_helper(&a));
        // Without a supervisor (tests, tools) the check is off.
        assert!(Bridge::new().is_expected_helper(&a));
    }
}
