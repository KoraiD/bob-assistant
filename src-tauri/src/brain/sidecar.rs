//! Lifecycle of the built-in `llama-server` sidecar (requirement BR-8).
//!
//! Security (`privacy-security` steering): bound to `127.0.0.1` only, a random per-launch API key passed
//! through `--api-key-file` (a key on the command line would be visible to every user via `ps`), and the
//! bundled web UI disabled. Flags were checked against the pinned build (`llama-server --help`, b12633).

use crate::supervisor::Backoff;
use std::os::unix::fs::PermissionsExt;
use std::path::{Path, PathBuf};
use std::process::Stdio;
use std::sync::Arc;
use std::time::{Duration, Instant};
use tokio::process::{Child, Command};
use tokio::sync::{watch, Mutex};

/// Pinned llama.cpp build. Keep in sync with `scripts/versions.env`.
pub const LLAMA_BUILD: &str = "b12633";

#[derive(Debug, Clone, PartialEq)]
pub struct SidecarConfig {
    pub binary: PathBuf,
    pub model: PathBuf,
    /// Context size in tokens. Ghost prompts are short; 4096 keeps RAM low on 16 GB Macs.
    pub ctx_size: u32,
    /// One slot: Ghost Text pins slot 0 so its prompt cache survives between keystrokes.
    pub parallel: u32,
    /// Directory for the key file (per-user, 0700).
    pub runtime_dir: PathBuf,
}

impl SidecarConfig {
    pub fn new(binary: PathBuf, model: PathBuf, runtime_dir: PathBuf) -> Self {
        Self {
            binary,
            model,
            ctx_size: 4096,
            parallel: 1,
            runtime_dir,
        }
    }
}

/// Where the sidecar is reachable once healthy.
#[derive(Clone, PartialEq, Eq)]
pub struct Endpoint {
    /// Always `http://localhost`: requests go over [`Endpoint::socket`], never a TCP port.
    pub base_url: String,
    pub api_key: String,
    /// The Unix socket llama-server listens on, in the per-user 0700 runtime folder (code review SEC-15:
    /// a TCP port found by binding and releasing it could be taken by another process in between).
    pub socket: PathBuf,
}

impl std::fmt::Debug for Endpoint {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("Endpoint")
            .field("base_url", &self.base_url)
            .field("socket", &self.socket)
            .field("api_key", &"<redacted>")
            .finish()
    }
}

#[derive(Debug, Clone, PartialEq, Eq, serde::Serialize)]
#[serde(tag = "state", rename_all = "snake_case")]
pub enum SidecarState {
    Stopped,
    Starting,
    Ready { base_url: String },
    Failed { message: String },
}

#[derive(Debug, Clone, PartialEq, Eq, thiserror::Error)]
pub enum SidecarError {
    #[error("llama-server not found (run `make sidecars` or set BOB_LLAMA_SERVER)")]
    BinaryNotFound,
    #[error("model file not found: {0}")]
    ModelNotFound(String),
    #[error("could not start llama-server: {0}")]
    Spawn(String),
    #[error("llama-server did not become healthy within {0:?}")]
    HealthTimeout(Duration),
    #[error("llama-server exited during startup")]
    ExitedEarly,
    #[error("{0}")]
    Io(String),
}

/// Locate `llama-server`: inside the app bundle; development builds also accept `$BOB_LLAMA_SERVER` and
/// `src-tauri/binaries/llama/llama-server` from `make sidecars` (code review SEC-12).
pub fn locate_binary() -> Option<PathBuf> {
    if let Some(p) = crate::paths::dev_env("BOB_LLAMA_SERVER").map(PathBuf::from) {
        return p.is_file().then_some(p);
    }
    let exe = std::env::current_exe().ok()?;
    let mut candidates = vec![];
    if let Some(dir) = exe.parent() {
        candidates.push(dir.join("../Resources/llama/llama-server"));
        candidates.push(dir.join("llama/llama-server"));
    }
    // Dev builds only: a release build must not carry the build machine's source path.
    #[cfg(debug_assertions)]
    candidates.push(PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("binaries/llama/llama-server"));
    candidates.into_iter().find(|p| p.is_file())
}

/// 32 random bytes as hex.
pub fn generate_api_key() -> String {
    hex::encode(rand::random::<[u8; 32]>())
}

/// Write the key to `<dir>/llama.key` with mode 0600 inside a 0700 directory.
pub fn write_key_file(dir: &Path, key: &str) -> std::io::Result<PathBuf> {
    crate::fsutil::private_dir(dir)?;
    let path = dir.join("llama.key");
    let tmp = dir.join("llama.key.tmp");
    std::fs::write(&tmp, format!("{key}\n"))?;
    std::fs::set_permissions(&tmp, std::fs::Permissions::from_mode(0o600))?;
    std::fs::rename(&tmp, &path)?;
    Ok(path)
}

/// Command-line arguments for llama-server. Pure, so the security properties are unit-testable.
pub fn build_args(cfg: &SidecarConfig, socket: &Path, key_file: &Path) -> Vec<String> {
    vec![
        "--model".into(),
        cfg.model.display().to_string(),
        // A `.sock` path makes llama-server listen on that Unix socket instead of a TCP port.
        "--host".into(),
        socket.display().to_string(),
        "--api-key-file".into(),
        key_file.display().to_string(),
        "--no-webui".into(),
        "--ctx-size".into(),
        cfg.ctx_size.to_string(),
        "--parallel".into(),
        cfg.parallel.to_string(),
        "--n-gpu-layers".into(),
        "99".into(),
        "--flash-attn".into(),
        "auto".into(),
        // Thinking models (Qwen3.5, Gemma 4) would spend their first seconds on a hidden reasoning pass, which
        // is too slow for Selection Actions and can use up a short answer budget before any text appears.
        "--reasoning".into(),
        "off".into(),
    ]
}

/// Name of the PID file recording the running sidecar, so a crashed BOB session cannot leave an
/// orphaned llama-server (holding a model in memory) behind.
pub const PID_FILE: &str = "llama.pid";

/// Kill a llama-server left over from a previous session. Only kills a process whose executable name is
/// `llama-server`, so a recycled PID belonging to another program is never touched.
pub fn kill_stale(runtime_dir: &Path) -> bool {
    let pid_path = runtime_dir.join(PID_FILE);
    let Ok(text) = std::fs::read_to_string(&pid_path) else {
        return false;
    };
    let _ = std::fs::remove_file(&pid_path);
    let Ok(pid) = text.trim().parse::<u32>() else {
        return false;
    };
    // Absolute paths: never a program found through PATH (code review SEC-12).
    let comm = std::process::Command::new("/bin/ps")
        .args(["-p", &pid.to_string(), "-o", "comm="])
        .output();
    let is_llama = comm
        .ok()
        .map(|o| {
            String::from_utf8_lossy(&o.stdout)
                .trim()
                .ends_with("llama-server")
        })
        .unwrap_or(false);
    if is_llama {
        let _ = std::process::Command::new("/bin/kill")
            .arg(pid.to_string())
            .status();
    }
    is_llama
}

/// Ask the OS for a free loopback port.
/// The socket llama-server listens on.
pub const SOCKET_FILE: &str = "llama.sock";
/// Longest Unix socket path macOS accepts (`sun_path` is 104 bytes with the terminating zero).
const MAX_SOCKET_PATH: usize = 103;

/// An HTTP client for the server on `socket`: no proxy, no TCP, never a redirect (code review SEC-03).
pub fn client_for(socket: &Path) -> reqwest::Client {
    reqwest::Client::builder()
        .unix_socket(socket.to_path_buf())
        .redirect(reqwest::redirect::Policy::none())
        .build()
        .unwrap_or_default()
}

/// Poll `/health` until it answers 200 (503 means "loading model"). `/health` needs no API key.
pub async fn wait_healthy(
    http: &reqwest::Client,
    base: &str,
    timeout: Duration,
) -> Result<(), SidecarError> {
    let deadline = Instant::now() + timeout;
    loop {
        if let Ok(r) = http
            .get(format!("{base}/health"))
            .timeout(Duration::from_secs(2))
            .send()
            .await
        {
            if r.status().as_u16() == 200 {
                return Ok(());
            }
        }
        if Instant::now() >= deadline {
            return Err(SidecarError::HealthTimeout(timeout));
        }
        tokio::time::sleep(Duration::from_millis(100)).await;
    }
}

/// Evaluate a prompt into the cache without generating (`n_predict: 0`), so the first real Ghost
/// request after launch does not pay for loading weights into the GPU.
pub async fn warm_up(http: &reqwest::Client, ep: &Endpoint) {
    let _ = http
        .post(format!("{}/completion", ep.base_url))
        .bearer_auth(&ep.api_key)
        .json(&serde_json::json!({"prompt": "Hello", "n_predict": 0, "cache_prompt": true, "id_slot": 0}))
        .timeout(Duration::from_secs(60))
        .send()
        .await;
}

/// A supervised sidecar. Starts on [`Sidecar::start`], restarts on crash, stops on [`Sidecar::stop`]
/// or drop. The current state is observable for the UI.
pub struct Sidecar {
    state_rx: watch::Receiver<SidecarState>,
    endpoint: Arc<Mutex<Option<Endpoint>>>,
    stop_tx: Option<tokio::sync::oneshot::Sender<()>>,
    task: Option<tokio::task::JoinHandle<()>>,
}

impl Sidecar {
    /// Validate paths, then launch the supervision task. Returns once the first start attempt has been
    /// issued; use [`Sidecar::ready`] to wait for health.
    pub fn start(
        cfg: SidecarConfig,
        health_timeout: Duration,
        backoff: Backoff,
    ) -> Result<Self, SidecarError> {
        if !cfg.binary.is_file() {
            return Err(SidecarError::BinaryNotFound);
        }
        if !cfg.model.is_file() {
            return Err(SidecarError::ModelNotFound(cfg.model.display().to_string()));
        }
        if kill_stale(&cfg.runtime_dir) {
            log::warn!("stopped a llama-server left over from a previous session");
        }
        let (state_tx, state_rx) = watch::channel(SidecarState::Starting);
        let endpoint = Arc::new(Mutex::new(None));
        let (stop_tx, stop_rx) = tokio::sync::oneshot::channel();
        let ep = endpoint.clone();
        let task = tokio::spawn(supervise(
            cfg,
            health_timeout,
            backoff,
            state_tx,
            ep,
            stop_rx,
        ));
        Ok(Self {
            state_rx,
            endpoint,
            stop_tx: Some(stop_tx),
            task: Some(task),
        })
    }

    pub fn state(&self) -> SidecarState {
        self.state_rx.borrow().clone()
    }

    pub async fn endpoint(&self) -> Option<Endpoint> {
        self.endpoint.lock().await.clone()
    }

    /// Wait until the sidecar is ready (or fails), up to `timeout`.
    pub async fn ready(&self, timeout: Duration) -> Result<Endpoint, SidecarError> {
        let mut rx = self.state_rx.clone();
        let wait = async {
            loop {
                match rx.borrow_and_update().clone() {
                    SidecarState::Ready { .. } => return Ok(()),
                    SidecarState::Failed { message } => return Err(SidecarError::Spawn(message)),
                    SidecarState::Stopped => return Err(SidecarError::ExitedEarly),
                    SidecarState::Starting => {}
                }
                if rx.changed().await.is_err() {
                    return Err(SidecarError::ExitedEarly);
                }
            }
        };
        tokio::time::timeout(timeout, wait)
            .await
            .map_err(|_| SidecarError::HealthTimeout(timeout))??;
        self.endpoint().await.ok_or(SidecarError::ExitedEarly)
    }

    pub async fn stop(&mut self) {
        if let Some(tx) = self.stop_tx.take() {
            let _ = tx.send(());
        }
        if let Some(t) = self.task.take() {
            let _ = t.await;
        }
    }
}

impl Drop for Sidecar {
    fn drop(&mut self) {
        // The child is spawned with kill_on_drop, so aborting the task also kills llama-server.
        if let Some(tx) = self.stop_tx.take() {
            let _ = tx.send(());
        }
    }
}

/// The last lines llama-server wrote to stderr, for the log when it fails (code review LOG-04). At its
/// default verbosity it reports loading and request statistics, not prompts; the logger redacts every line.
pub type StderrTail = std::sync::Arc<std::sync::Mutex<std::collections::VecDeque<String>>>;
const TAIL_LINES: usize = 20;
const TAIL_LINE_CHARS: usize = 300;

/// Keep at most [`TAIL_LINES`] lines of at most [`TAIL_LINE_CHARS`] characters.
fn push_tail(tail: &StderrTail, line: &str) {
    let mut t = tail
        .lock()
        .unwrap_or_else(std::sync::PoisonError::into_inner);
    t.push_back(line.chars().take(TAIL_LINE_CHARS).collect());
    while t.len() > TAIL_LINES {
        t.pop_front();
    }
}

fn log_tail(tail: &StderrTail, why: &str) {
    let t = tail
        .lock()
        .unwrap_or_else(std::sync::PoisonError::into_inner);
    if t.is_empty() {
        return log::warn!("llama-server {why}; it wrote nothing to stderr");
    }
    log::warn!("llama-server {why}; its last {} lines:", t.len());
    for line in t.iter() {
        log::warn!("llama-server: {line}");
    }
}

async fn launch(cfg: &SidecarConfig) -> Result<(Child, Endpoint, StderrTail), SidecarError> {
    let key = generate_api_key();
    let key_file =
        write_key_file(&cfg.runtime_dir, &key).map_err(|e| SidecarError::Io(e.to_string()))?;
    let socket = cfg.runtime_dir.join(SOCKET_FILE);
    if socket.as_os_str().len() > MAX_SOCKET_PATH {
        return Err(SidecarError::Io(format!(
            "the runtime folder path is too long for a socket ({} bytes)",
            socket.as_os_str().len()
        )));
    }
    // A socket left by a crashed session would make the new server fail to bind.
    let _ = std::fs::remove_file(&socket);
    let child = Command::new(&cfg.binary)
        .args(build_args(cfg, &socket, &key_file))
        // The prebuilt binary finds its dylibs through @rpath relative to itself; nothing else is inherited.
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::piped())
        .kill_on_drop(true)
        .spawn()
        .map_err(|e| SidecarError::Spawn(e.to_string()))?;
    let mut child = child;
    let tail = StderrTail::default();
    // Drained the whole time: a full pipe would block llama-server.
    if let Some(stderr) = child.stderr.take() {
        let tail = tail.clone();
        tokio::spawn(async move {
            use tokio::io::AsyncBufReadExt;
            let mut lines = tokio::io::BufReader::new(stderr).lines();
            while let Ok(Some(line)) = lines.next_line().await {
                push_tail(&tail, &line);
            }
        });
    }
    if let Some(pid) = child.id() {
        let _ = std::fs::write(cfg.runtime_dir.join(PID_FILE), pid.to_string());
    }
    Ok((
        child,
        Endpoint {
            base_url: "http://localhost".into(),
            api_key: key,
            socket,
        },
        tail,
    ))
}

async fn supervise(
    cfg: SidecarConfig,
    health_timeout: Duration,
    backoff: Backoff,
    state: watch::Sender<SidecarState>,
    endpoint: Arc<Mutex<Option<Endpoint>>>,
    mut stop: tokio::sync::oneshot::Receiver<()>,
) {
    let http = client_for(&cfg.runtime_dir.join(SOCKET_FILE));
    let mut attempt = 0u32;
    loop {
        let _ = state.send(SidecarState::Starting);
        let (mut child, ep, tail) = match launch(&cfg).await {
            Ok(x) => x,
            Err(e) => {
                let _ = state.send(SidecarState::Failed {
                    message: e.to_string(),
                });
                return;
            }
        };
        let started = Instant::now();
        let healthy = tokio::select! {
            r = wait_healthy(&http, &ep.base_url, health_timeout) => r,
            _ = child.wait() => Err(SidecarError::ExitedEarly),
            _ = &mut stop => {
                let _ = child.kill().await;
                let _ = std::fs::remove_file(cfg.runtime_dir.join(PID_FILE));
                let _ = std::fs::remove_file(cfg.runtime_dir.join(SOCKET_FILE));
                let _ = state.send(SidecarState::Stopped);
                return;
            }
        };
        match healthy {
            Ok(()) => {
                warm_up(&http, &ep).await;
                *endpoint.lock().await = Some(ep.clone());
                let _ = state.send(SidecarState::Ready {
                    base_url: ep.base_url.clone(),
                });
                tokio::select! {
                    _ = child.wait() => {
                        log_tail(&tail, "exited; restarting");
                    }
                    _ = &mut stop => {
                        let _ = child.kill().await;
                        let _ = std::fs::remove_file(cfg.runtime_dir.join(PID_FILE));
                        let _ = std::fs::remove_file(cfg.runtime_dir.join(SOCKET_FILE));
                        *endpoint.lock().await = None;
                        let _ = state.send(SidecarState::Stopped);
                        return;
                    }
                }
                *endpoint.lock().await = None;
                if started.elapsed() > Duration::from_secs(30) {
                    attempt = 0;
                }
            }
            Err(e) => {
                let _ = child.kill().await;
                log_tail(&tail, &format!("did not start ({e})"));
                if attempt >= 5 {
                    let _ = state.send(SidecarState::Failed {
                        message: e.to_string(),
                    });
                    return;
                }
            }
        }
        let delay = backoff.delay(attempt);
        attempt = attempt.saturating_add(1);
        tokio::select! {
            _ = tokio::time::sleep(delay) => {}
            _ = &mut stop => { let _ = state.send(SidecarState::Stopped); return; }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::brain::testserver::{Response, TestServer};
    use std::sync::atomic::{AtomicUsize, Ordering};

    fn cfg(binary: PathBuf, model: PathBuf, rt: PathBuf) -> SidecarConfig {
        SidecarConfig::new(binary, model, rt)
    }

    #[test]
    /// Code review SEC-15: llama-server listens on a Unix socket in the runtime folder, never on TCP.
    fn args_use_a_private_socket_a_key_file_and_disable_the_web_ui() {
        let c = cfg(
            "/bin/llama-server".into(),
            "/m/model.gguf".into(),
            "/tmp/rt".into(),
        );
        let args = build_args(
            &c,
            Path::new("/tmp/rt/llama.sock"),
            Path::new("/tmp/rt/llama.key"),
        );
        let joined = args.join(" ");
        assert!(joined.contains("--host /tmp/rt/llama.sock"));
        assert!(!joined.contains("--port") && !joined.contains("127.0.0.1"));
        assert!(joined.contains("--api-key-file /tmp/rt/llama.key"));
        assert!(args.contains(&"--no-webui".to_string()));
        assert!(
            joined.contains("--reasoning off"),
            "no hidden thinking pass"
        );
        assert!(
            !args.iter().any(|a| a == "--api-key"),
            "the key must never be on the command line"
        );
        for forbidden in [
            "0.0.0.0",
            "--tools",
            "--agent",
            "--ui-mcp-proxy",
            "--mcp-servers-config",
        ] {
            assert!(
                !joined.contains(forbidden),
                "{forbidden} must not be enabled"
            );
        }
    }

    #[test]
    fn api_keys_are_random_and_long() {
        let a = generate_api_key();
        let b = generate_api_key();
        assert_eq!(a.len(), 64);
        assert_ne!(a, b);
    }

    #[test]
    fn key_file_is_private() {
        let dir = std::env::temp_dir().join(format!("bob-key-{}", std::process::id()));
        let p = write_key_file(&dir, "abc").unwrap();
        assert_eq!(std::fs::read_to_string(&p).unwrap(), "abc\n");
        assert_eq!(
            std::fs::metadata(&p).unwrap().permissions().mode() & 0o777,
            0o600
        );
        assert_eq!(
            std::fs::metadata(&dir).unwrap().permissions().mode() & 0o777,
            0o700
        );
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[tokio::test]
    async fn health_wait_tolerates_loading_then_succeeds() {
        let hits = Arc::new(AtomicUsize::new(0));
        let h = hits.clone();
        let server = TestServer::start(move |_| {
            if h.fetch_add(1, Ordering::SeqCst) < 3 {
                Response::json(
                    503,
                    serde_json::json!({"error":{"message":"Loading model"}}),
                )
            } else {
                Response::json(200, serde_json::json!({"status":"ok"}))
            }
        })
        .await;
        wait_healthy(
            &reqwest::Client::new(),
            &server.base,
            Duration::from_secs(5),
        )
        .await
        .unwrap();
        assert!(hits.load(Ordering::SeqCst) >= 4);
    }

    #[tokio::test]
    async fn health_wait_times_out() {
        let server = TestServer::start(|_| Response::new(503)).await;
        assert!(matches!(
            wait_healthy(
                &reqwest::Client::new(),
                &server.base,
                Duration::from_millis(300)
            )
            .await,
            Err(SidecarError::HealthTimeout(_))
        ));
    }

    #[test]
    fn start_validates_paths_before_spawning() {
        let rt = std::env::temp_dir();
        let missing = cfg(
            "/nonexistent/llama-server".into(),
            "/nonexistent/m.gguf".into(),
            rt.clone(),
        );
        assert_eq!(
            Sidecar::start(missing, Duration::from_secs(1), Backoff::default()).err(),
            Some(SidecarError::BinaryNotFound)
        );
        let no_model = cfg("/bin/sh".into(), "/nonexistent/m.gguf".into(), rt);
        assert!(matches!(
            Sidecar::start(no_model, Duration::from_secs(1), Backoff::default()).err(),
            Some(SidecarError::ModelNotFound(_))
        ));
    }

    /// A fake llama-server (python3 one-liner) that serves /health and records every launch, so restart
    /// and stop behavior are tested without a real model.
    ///
    /// `crash_after_ready`: exit 0.5 s after the first successful `/health`. Tying the crash to readiness
    /// (not to launch time) keeps the test valid on slow CI runners, where Python start-up alone can exceed
    /// a fixed timer (seen on GitHub Actions: every attempt died before becoming healthy).
    /// How long the fake server may take to become healthy; the tests check behaviour, not speed.
    const FAKE_START: Duration = Duration::from_secs(60);

    fn fake_server(dir: &Path, crash_after_ready: bool) -> PathBuf {
        let launches = dir.join("launches");
        let script = dir.join("fake-llama-server");
        let die = if crash_after_ready {
            "CRASH = True"
        } else {
            "CRASH = False"
        };
        std::fs::write(
            &script,
            format!(
                r#"#!/usr/bin/env python3
import sys, os, threading, http.server, socketserver
args = sys.argv
sock = args[args.index("--host") + 1]
assert sock.endswith(".sock") and "--port" not in args
key = open(args[args.index("--api-key-file") + 1]).read().strip()
open("{launches}", "a").write("x\n")
{die}
class H(http.server.BaseHTTPRequestHandler):
    def log_message(self, *a): pass
    def do_GET(self):
        global CRASH
        self.send_response(200 if self.path == "/health" else 404); self.end_headers(); self.wfile.write(b'{{"status":"ok"}}')
        if CRASH and self.path == "/health":
            CRASH = False
            threading.Timer(0.5, lambda: os._exit(1)).start()
    def do_POST(self):
        ok = self.headers.get("Authorization") == "Bearer " + key
        self.send_response(200 if ok else 401); self.end_headers(); self.wfile.write(b"{{}}")
class S(socketserver.ThreadingMixIn, socketserver.UnixStreamServer):
    daemon_threads = True
H.address_string = lambda self: "unix"
if os.path.exists(sock): os.unlink(sock)
S(sock, H).serve_forever()
"#,
                launches = launches.display()
            ),
        )
        .unwrap();
        std::fs::set_permissions(&script, std::fs::Permissions::from_mode(0o755)).unwrap();
        script
    }

    fn launches(dir: &Path) -> usize {
        std::fs::read_to_string(dir.join("launches"))
            .map(|s| s.lines().count())
            .unwrap_or(0)
    }

    fn python_available() -> bool {
        std::process::Command::new("python3")
            .arg("--version")
            .output()
            .map(|o| o.status.success())
            .unwrap_or(false)
    }

    /// Code review LOG-04: the stderr tail is bounded in lines and characters.
    #[test]
    fn the_stderr_tail_keeps_the_last_short_lines() {
        let tail = StderrTail::default();
        for i in 0..50 {
            push_tail(&tail, &format!("line {i} {}", "x".repeat(1000)));
        }
        let t = tail.lock().unwrap();
        assert_eq!(t.len(), TAIL_LINES);
        assert!(t.front().unwrap().starts_with("line 30 "));
        assert!(t.iter().all(|l| l.chars().count() <= TAIL_LINE_CHARS));
    }

    #[tokio::test]
    async fn starts_reports_ready_and_stops_the_process() {
        if !python_available() {
            eprintln!("SKIPPED: python3 not available");
            return;
        }
        let dir = std::env::temp_dir().join(format!("bob-side-ok-{}", std::process::id()));
        std::fs::create_dir_all(&dir).unwrap();
        let model = dir.join("m.gguf");
        std::fs::write(&model, b"x").unwrap();
        let bin = fake_server(&dir, false);
        let mut s = Sidecar::start(
            cfg(bin, model, dir.join("rt")),
            // Generous: a cold CI runner once needed over 15 s to start Python (code review TEST-08).
            FAKE_START,
            Backoff::default(),
        )
        .unwrap();
        let ep = s.ready(FAKE_START * 2).await.unwrap();
        // Code review SEC-15: a Unix socket in the private runtime folder, no TCP port.
        assert_eq!(ep.base_url, "http://localhost");
        assert_eq!(ep.socket, dir.join("rt").join(SOCKET_FILE));
        assert!(matches!(s.state(), SidecarState::Ready { .. }));
        // The key in the endpoint is the one the server accepts.
        let http = client_for(&ep.socket);
        let ok = http
            .post(format!("{}/completion", ep.base_url))
            .bearer_auth(&ep.api_key)
            .send()
            .await
            .unwrap();
        assert_eq!(ok.status().as_u16(), 200);
        let bad = http
            .post(format!("{}/completion", ep.base_url))
            .bearer_auth("wrong")
            .send()
            .await
            .unwrap();
        assert_eq!(bad.status().as_u16(), 401);
        assert!(
            dir.join("rt").join(PID_FILE).exists(),
            "running sidecar records its pid"
        );
        s.stop().await;
        assert_eq!(s.state(), SidecarState::Stopped);
        assert!(
            !dir.join("rt").join(PID_FILE).exists(),
            "pid file removed on stop"
        );
        assert!(!ep.socket.exists(), "socket removed on stop");
        tokio::time::sleep(Duration::from_millis(300)).await;
        assert!(
            http.get(format!("{}/health", ep.base_url))
                .send()
                .await
                .is_err(),
            "process still running after stop"
        );
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn kill_stale_ignores_pids_that_are_not_llama_server() {
        let dir = std::env::temp_dir().join(format!("bob-stale-{}", std::process::id()));
        std::fs::create_dir_all(&dir).unwrap();
        // Our own PID: a real process that is not llama-server must survive.
        std::fs::write(dir.join(PID_FILE), std::process::id().to_string()).unwrap();
        assert!(!kill_stale(&dir));
        assert!(
            !dir.join(PID_FILE).exists(),
            "the stale pid file is always removed"
        );
        std::fs::write(dir.join(PID_FILE), "not a pid").unwrap();
        assert!(!kill_stale(&dir));
        assert!(!kill_stale(&dir.join("missing")));
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[tokio::test]
    async fn restarts_after_a_crash() {
        if !python_available() {
            eprintln!("SKIPPED: python3 not available");
            return;
        }
        let dir = std::env::temp_dir().join(format!("bob-side-crash-{}", std::process::id()));
        std::fs::create_dir_all(&dir).unwrap();
        let model = dir.join("m.gguf");
        std::fs::write(&model, b"x").unwrap();
        let bin = fake_server(&dir, true);
        let fast = Backoff {
            base: Duration::from_millis(50),
            max: Duration::from_millis(200),
        };
        let mut s = Sidecar::start(
            cfg(bin, model, dir.join("rt")),
            // Generous: a cold CI runner once needed over 15 s to start Python (code review TEST-08).
            FAKE_START,
            fast,
        )
        .unwrap();
        s.ready(FAKE_START * 2).await.unwrap();
        let deadline = Instant::now() + Duration::from_secs(20);
        while launches(&dir) < 2 {
            assert!(
                Instant::now() < deadline,
                "sidecar was not restarted after it died"
            );
            tokio::time::sleep(Duration::from_millis(100)).await;
        }
        s.stop().await;
        let _ = std::fs::remove_dir_all(&dir);
    }

    /// Real llama-server + real model. Run manually after `make sidecars` and downloading a model:
    /// `BOB_TEST_MODEL=/path/to/model.gguf cargo test real_llama_server -- --ignored --nocapture`
    #[tokio::test]
    #[ignore = "needs the real llama-server binary and a GGUF model"]
    async fn real_llama_server_streams_a_ghost_completion() {
        use crate::brain::client::HttpBrain;
        use crate::brain::{registry, BrainConfig, CompletionRequest};
        use futures_util::StreamExt;
        // Skip, not fail, without the binary or a model (code review TEST-04).
        let (Some(bin), Some(model)) = (locate_binary(), std::env::var_os("BOB_TEST_MODEL")) else {
            eprintln!("SKIPPED: needs `make sidecars` and BOB_TEST_MODEL=/path/to/model.gguf");
            return;
        };
        let model = PathBuf::from(model);
        let rt = std::env::temp_dir().join(format!("bob-real-{}", std::process::id()));
        let mut s = Sidecar::start(
            cfg(bin, model, rt),
            Duration::from_secs(120),
            Backoff::default(),
        )
        .unwrap();
        let ep = s.ready(Duration::from_secs(180)).await.unwrap();
        let brain = HttpBrain::over_socket(
            BrainConfig {
                endpoint: ep.base_url.clone(),
                ..registry::builtin_brain()
            },
            ep.api_key.clone(),
            &ep.socket,
        )
        .unwrap();
        for prompt in [
            "The quick brown fox jumps over the",
            "Thanks for your email. I will get back to you",
        ] {
            let t0 = Instant::now();
            let mut stream = brain
                .complete_stream(&CompletionRequest::ghost(prompt))
                .await
                .unwrap();
            let mut first = None;
            let mut text = String::new();
            while let Some(tok) = stream.next().await {
                first.get_or_insert(t0.elapsed());
                match tok {
                    Ok(t) => text.push_str(&t),
                    // The Ghost request's 12-token limit (code review GT-19: llama-server says "limit").
                    Err(crate::brain::BrainError::Cut) => break,
                    Err(e) => panic!("{e}"),
                }
            }
            println!(
                "prompt={prompt:?} first_token={:?} total={:?} text={text:?}",
                first,
                t0.elapsed()
            );
            assert!(!text.is_empty());
        }
        s.stop().await;
    }
}
