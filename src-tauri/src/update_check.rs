//! Update check: asks GitHub which releases exist, compares them with the running version as semver and
//! tells the user. It never downloads or installs anything; the release page opens in the browser only
//! when the user clicks "Open release page".
//!
//! Privacy: one HTTPS GET of the public releases list. The only headers are `User-Agent: BOB/<version>`
//! and `Accept`; no cookies, no account, no identifier. A manual click is the default; the automatic
//! daily check is opt-in (`AppSettings::check_updates_automatically`, off by default).
use semver::Version;
use serde::{Deserialize, Serialize};
use std::future::Future;
use std::sync::Mutex;
use std::time::{Duration, SystemTime, UNIX_EPOCH};

/// The GitHub API the production check talks to.
pub const API_BASE: &str = "https://api.github.com";
/// Releases list for this project (newest first; `/releases/latest` would hide pre-releases).
const RELEASES_PATH: &str = "/repos/KoraiD/bob-assistant/releases?per_page=5";
/// The only release pages BOB will open: this project's releases on github.com.
const RELEASES_HOST: &str = "github.com";
const RELEASES_URL_PATH: &str = "/KoraiD/bob-assistant/releases";
pub const TIMEOUT: Duration = Duration::from_secs(8);
pub const MAX_BYTES: usize = 512 * 1024;
const MAX_REDIRECTS: usize = 3;
/// How often the opt-in automatic check repeats.
pub const AUTO_INTERVAL: Duration = Duration::from_secs(24 * 60 * 60);

/// One published release.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Release {
    /// The tag as published, for example `v0.5.0`.
    pub tag: String,
    pub version: Version,
    pub url: String,
    pub prerelease: bool,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
#[serde(tag = "state", rename_all = "snake_case")]
pub enum UpdateStatus {
    UpToDate {
        current: String,
    },
    Available {
        version: String,
        url: String,
        prerelease: bool,
    },
}

/// Plain-language failures; `Display` is what the Settings panel shows.
#[derive(Debug, Clone, PartialEq, Eq, thiserror::Error)]
pub enum UpdateError {
    #[error("Could not reach GitHub. Check your connection and try again.")]
    Offline,
    #[error("GitHub is limiting requests right now. Try again later.")]
    RateLimited,
    #[error("GitHub answered with an error (status {0}). Try again later.")]
    Status(u16),
    #[error("GitHub sent an answer BOB could not read.")]
    BadAnswer,
    #[error("GitHub's answer was larger than expected, so BOB ignored it.")]
    TooLarge,
}

#[derive(Deserialize)]
struct RawRelease {
    tag_name: Option<String>,
    html_url: Option<String>,
    #[serde(default)]
    prerelease: bool,
    #[serde(default)]
    draft: bool,
}

/// `Some(normalized url)` when `url` is https://github.com/KoraiD/bob-assistant/releases or below it.
pub fn release_url(url: &str) -> Option<String> {
    let u = url::Url::parse(url).ok()?;
    let sub = u
        .path()
        .strip_prefix(RELEASES_URL_PATH)
        .is_some_and(|rest| rest.is_empty() || rest.starts_with('/'));
    let ok = u.scheme() == "https"
        && u.host_str() == Some(RELEASES_HOST)
        && u.port().is_none()
        && u.username().is_empty()
        && u.password().is_none()
        && sub;
    ok.then(|| u.to_string())
}

/// Parses the GitHub releases list. Drafts, unparsable tags and pages outside the project are dropped.
pub fn parse_releases(bytes: &[u8]) -> Result<Vec<Release>, UpdateError> {
    if bytes.len() > MAX_BYTES {
        return Err(UpdateError::TooLarge);
    }
    let raw: Vec<RawRelease> = serde_json::from_slice(bytes).map_err(|_| UpdateError::BadAnswer)?;
    Ok(raw
        .into_iter()
        .filter(|r| !r.draft)
        .filter_map(|r| {
            let tag = r.tag_name?;
            let version = Version::parse(tag.strip_prefix('v').unwrap_or(&tag)).ok()?;
            let url = release_url(&r.html_url?)?;
            Some(Release {
                tag,
                prerelease: r.prerelease || !version.pre.is_empty(),
                version,
                url,
            })
        })
        .collect())
}

/// The highest release strictly newer than `current`. Pre-releases count only when the running version
/// is itself a pre-release, so a beta user sees later betas and the stable build, a stable user only stable.
pub fn newest(current: &Version, releases: &[Release]) -> Option<Release> {
    let beta_user = !current.pre.is_empty();
    releases
        .iter()
        .filter(|r| r.version > *current && (beta_user || !r.prerelease))
        .max_by(|a, b| a.version.cmp(&b.version))
        .cloned()
}

pub fn status_for(current: &Version, releases: &[Release]) -> UpdateStatus {
    match newest(current, releases) {
        Some(r) => UpdateStatus::Available {
            version: r.version.to_string(),
            url: r.url,
            prerelease: r.prerelease,
        },
        None => UpdateStatus::UpToDate {
            current: current.to_string(),
        },
    }
}

/// Production check: HTTPS to GitHub, 8 s timeout.
pub async fn check(current: &Version) -> Result<UpdateStatus, UpdateError> {
    check_with(current, API_BASE, TIMEOUT).await
}

/// `base` and `timeout` are parameters so tests can use a local fake server.
pub async fn check_with(
    current: &Version,
    base: &str,
    timeout: Duration,
) -> Result<UpdateStatus, UpdateError> {
    let policy = reqwest::redirect::Policy::custom(|attempt| {
        let same_host = attempt
            .previous()
            .last()
            .is_some_and(|p| p.host_str() == attempt.url().host_str());
        if attempt.previous().len() > MAX_REDIRECTS {
            attempt.error("too many redirects")
        } else if !same_host {
            attempt.error("redirect to another host")
        } else {
            attempt.follow()
        }
    });
    let client = reqwest::Client::builder()
        .user_agent(format!("BOB/{current}"))
        .default_headers(
            [(
                reqwest::header::ACCEPT,
                reqwest::header::HeaderValue::from_static("application/vnd.github+json"),
            )]
            .into_iter()
            .collect(),
        )
        .redirect(policy)
        .timeout(timeout)
        .build()
        .map_err(|_| UpdateError::Offline)?;
    let mut resp = client
        .get(format!("{}{RELEASES_PATH}", base.trim_end_matches('/')))
        .send()
        .await
        .map_err(|e| {
            if e.is_redirect() || e.is_decode() {
                UpdateError::BadAnswer
            } else {
                UpdateError::Offline
            }
        })?;
    match resp.status().as_u16() {
        200 => {}
        403 | 429 => return Err(UpdateError::RateLimited),
        s => return Err(UpdateError::Status(s)),
    }
    let mut body = Vec::new();
    while let Some(chunk) = resp.chunk().await.map_err(|_| UpdateError::Offline)? {
        if body.len() + chunk.len() > MAX_BYTES {
            return Err(UpdateError::TooLarge);
        }
        body.extend_from_slice(&chunk);
    }
    Ok(status_for(current, &parse_releases(&body)?))
}

/// The newest result, kept for the Settings panel.
#[derive(Debug, Clone, Serialize)]
pub struct UpdateReport {
    /// Unix seconds.
    pub at: u64,
    pub status: Option<UpdateStatus>,
    pub error: Option<String>,
}

#[derive(Default)]
pub struct UpdateState {
    last: Mutex<Option<UpdateReport>>,
}

impl UpdateState {
    pub fn store(&self, result: &Result<UpdateStatus, UpdateError>) {
        let at = SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .map_or(0, |d| d.as_secs());
        let report = UpdateReport {
            at,
            status: result.as_ref().ok().cloned(),
            error: result.as_ref().err().map(ToString::to_string),
        };
        *self
            .last
            .lock()
            .unwrap_or_else(std::sync::PoisonError::into_inner) = Some(report);
    }
    pub fn last(&self) -> Option<UpdateReport> {
        self.last
            .lock()
            .unwrap_or_else(std::sync::PoisonError::into_inner)
            .clone()
    }
}

/// One automatic round: asks `check` only when `enabled()` is true. Returns whether a request was made.
pub async fn auto_round<E, C, Fut, S>(enabled: E, check: C, store: S) -> bool
where
    E: Fn() -> bool,
    C: Fn() -> Fut,
    Fut: Future<Output = Result<UpdateStatus, UpdateError>>,
    S: Fn(&Result<UpdateStatus, UpdateError>),
{
    if !enabled() {
        return false;
    }
    store(&check().await);
    true
}

/// Launch task: a round at start, then one per `interval`. With the setting off, no round sends anything.
pub async fn auto_loop<E, C, Fut, S>(enabled: E, interval: Duration, check: C, store: S)
where
    E: Fn() -> bool,
    C: Fn() -> Fut,
    Fut: Future<Output = Result<UpdateStatus, UpdateError>>,
    S: Fn(&Result<UpdateStatus, UpdateError>),
{
    loop {
        auto_round(&enabled, &check, &store).await;
        tokio::time::sleep(interval).await;
    }
}

/// Opens a release page with macOS `open` after checking it belongs to this project. No shell is involved.
pub fn open_release(url: &str) -> Result<(), String> {
    let url = release_url(url).ok_or("That is not a BOB release page.")?;
    std::process::Command::new("/usr/bin/open")
        .arg(url)
        .status()
        .map_err(|e| format!("cannot open the browser: {e}"))
        .and_then(|s| {
            s.success()
                .then_some(())
                .ok_or_else(|| "cannot open the browser".to_string())
        })
}

#[cfg(test)]
mod tests {
    use super::*;
    use proptest::prelude::*;
    use std::sync::atomic::{AtomicUsize, Ordering};
    use std::sync::Arc;
    use tokio::io::{AsyncReadExt, AsyncWriteExt};
    use tokio::net::TcpListener;

    fn v(s: &str) -> Version {
        Version::parse(s).expect("version")
    }
    fn rel(tag: &str, pre: bool) -> Release {
        let version = v(tag.trim_start_matches('v'));
        Release {
            tag: tag.into(),
            url: format!("https://github.com/KoraiD/bob-assistant/releases/tag/{tag}"),
            prerelease: pre || !version.pre.is_empty(),
            version,
        }
    }
    fn json(items: &[(&str, &str, bool, bool)]) -> Vec<u8> {
        let list: Vec<_> = items
            .iter()
            .map(|(t, u, p, d)| {
                serde_json::json!({"tag_name": t, "html_url": u, "prerelease": p, "draft": d, "body": "x"})
            })
            .collect();
        serde_json::to_vec(&list).expect("json")
    }
    const PAGE: &str = "https://github.com/KoraiD/bob-assistant/releases/tag/";

    #[test]
    fn parse_drops_drafts_bad_tags_and_foreign_urls() {
        let body = json(&[
            ("v0.5.0", &format!("{PAGE}v0.5.0"), false, false),
            ("v0.6.0", &format!("{PAGE}v0.6.0"), false, true),
            ("nightly", &format!("{PAGE}nightly"), false, false),
            (
                "v0.4.0",
                "https://evil.example/KoraiD/bob-assistant/releases/tag/v0.4.0",
                false,
                false,
            ),
            (
                "v0.3.0",
                "http://github.com/KoraiD/bob-assistant/releases/tag/v0.3.0",
                false,
                false,
            ),
            ("v0.2.0", &format!("{PAGE}v0.2.0"), true, false),
        ]);
        let got = parse_releases(&body).expect("parse");
        let tags: Vec<_> = got.iter().map(|r| r.tag.as_str()).collect();
        assert_eq!(tags, ["v0.5.0", "v0.2.0"]);
        assert!(got[1].prerelease);
        assert_eq!(got[0].version, v("0.5.0"));
    }

    #[test]
    fn parse_rejects_garbage_and_huge_input() {
        assert_eq!(parse_releases(b"not json"), Err(UpdateError::BadAnswer));
        assert_eq!(parse_releases(b"{}"), Err(UpdateError::BadAnswer));
        assert_eq!(
            parse_releases(&vec![b' '; MAX_BYTES + 1]),
            Err(UpdateError::TooLarge)
        );
        assert_eq!(parse_releases(b"[]"), Ok(vec![]));
    }

    #[test]
    fn release_url_accepts_only_this_projects_releases() {
        let ok = "https://github.com/KoraiD/bob-assistant/releases/tag/v0.5.0";
        assert_eq!(release_url(ok).as_deref(), Some(ok));
        assert!(release_url("https://github.com/KoraiD/bob-assistant/releases").is_some());
        for bad in [
            "http://github.com/KoraiD/bob-assistant/releases/tag/v1",
            "https://github.com/KoraiD/bob-assistant/releases-evil",
            "https://github.com/KoraiD/bob-assistant/releases/../../../evil/x",
            "https://github.com/KoraiD/other/releases/tag/v1",
            "https://github.com.evil.example/KoraiD/bob-assistant/releases/tag/v1",
            "https://user@github.com/KoraiD/bob-assistant/releases/tag/v1",
            "https://github.com:8443/KoraiD/bob-assistant/releases/tag/v1",
            "file:///etc/passwd",
            "javascript:alert(1)",
            "-a /Applications/Calculator.app",
            "",
        ] {
            assert_eq!(release_url(bad), None, "{bad}");
        }
    }

    #[test]
    fn open_release_refuses_foreign_urls() {
        assert!(open_release("https://example.org/").is_err());
        assert!(open_release("/Applications/Calculator.app").is_err());
    }

    #[test]
    fn newest_orders_by_semver() {
        let all = [
            rel("v0.5.0-beta.1", true),
            rel("v0.5.0-beta.2", true),
            rel("v0.5.0", false),
            rel("v0.5.1", false),
        ];
        assert!(v("0.5.0-beta.1") < v("0.5.0-beta.2") && v("0.5.0-beta.2") < v("0.5.0"));
        // A beta user sees later betas and the stable build.
        assert_eq!(
            newest(&v("0.5.0-beta.1"), &all).map(|r| r.tag),
            Some("v0.5.1".into())
        );
        assert_eq!(
            newest(&v("0.5.0-beta.1"), &all[..2]).map(|r| r.tag),
            Some("v0.5.0-beta.2".into())
        );
        assert_eq!(newest(&v("0.5.0-beta.1"), &all[..1]), None);
        // A stable user ignores pre-releases.
        assert_eq!(
            newest(&v("0.4.0"), &all).map(|r| r.tag),
            Some("v0.5.1".into())
        );
        assert_eq!(newest(&v("0.4.0"), &all[..2]), None);
        assert_eq!(newest(&v("0.5.1"), &all), None);
        assert_eq!(newest(&v("0.5.0"), &all[..3]), None);
    }

    #[test]
    fn status_reports_current_or_available() {
        let all = [rel("v0.5.0", false)];
        assert_eq!(
            status_for(&v("0.5.0"), &all),
            UpdateStatus::UpToDate {
                current: "0.5.0".into()
            }
        );
        match status_for(&v("0.4.0"), &all) {
            UpdateStatus::Available {
                version,
                url,
                prerelease,
            } => {
                assert_eq!(version, "0.5.0");
                assert_eq!(url, format!("{PAGE}v0.5.0"));
                assert!(!prerelease);
            }
            other => panic!("{other:?}"),
        }
    }

    fn arb_version() -> impl Strategy<Value = Version> {
        (0u64..4, 0u64..4, 0u64..4, proptest::option::of(1u64..4)).prop_map(|(a, b, c, pre)| {
            let s = match pre {
                Some(n) => format!("{a}.{b}.{c}-beta.{n}"),
                None => format!("{a}.{b}.{c}"),
            };
            Version::parse(&s).expect("version")
        })
    }
    fn release_of(version: Version) -> Release {
        Release {
            tag: format!("v{version}"),
            url: format!("{PAGE}v{version}"),
            prerelease: !version.pre.is_empty(),
            version,
        }
    }

    proptest! {
        #[test]
        fn newest_is_the_maximum_of_the_eligible(
            current in arb_version(),
            versions in proptest::collection::vec(arb_version(), 0..8),
        ) {
            let releases: Vec<_> = versions.into_iter().map(release_of).collect();
            let beta_user = !current.pre.is_empty();
            let eligible = |r: &&Release| r.version > current && (beta_user || !r.prerelease);
            match newest(&current, &releases) {
                None => prop_assert!(releases.iter().find(eligible).is_none()),
                Some(best) => {
                    prop_assert!(best.version > current);
                    prop_assert!(releases.iter().filter(eligible).all(|r| r.version <= best.version));
                }
            }
        }

        #[test]
        fn semver_order_is_total_and_consistent(a in arb_version(), b in arb_version(), c in arb_version()) {
            prop_assert_eq!(a.cmp(&b), b.cmp(&a).reverse());
            if a <= b && b <= c {
                prop_assert!(a <= c);
            }
            // The tag round trip used by parse_releases keeps the order.
            let back = Version::parse(&a.to_string()).expect("round trip");
            prop_assert_eq!(back, a);
        }

        #[test]
        fn parse_never_panics(bytes in proptest::collection::vec(any::<u8>(), 0..2048)) {
            let _ = parse_releases(&bytes);
        }
    }

    /// A canned HTTP server on a loopback port chosen by the OS. `reply` gets the raw request text.
    struct Fake {
        base: String,
        requests: Arc<Mutex<Vec<String>>>,
    }
    async fn serve<F>(reply: F) -> Fake
    where
        F: Fn(&str) -> Vec<u8> + Send + Sync + 'static,
    {
        let listener = TcpListener::bind("127.0.0.1:0").await.expect("bind");
        let port = listener.local_addr().expect("addr").port();
        let requests = Arc::new(Mutex::new(Vec::new()));
        let seen = requests.clone();
        tokio::spawn(async move {
            while let Ok((mut sock, _)) = listener.accept().await {
                let mut buf = vec![0u8; 8192];
                let n = sock.read(&mut buf).await.unwrap_or(0);
                let text = String::from_utf8_lossy(&buf[..n]).to_string();
                seen.lock().expect("lock").push(text.clone());
                let out = reply(&text);
                // The client may hang up early (oversized or slow cases).
                let _ = sock.write_all(&out).await;
                let _ = sock.shutdown().await;
            }
        });
        Fake {
            base: format!("http://127.0.0.1:{port}"),
            requests,
        }
    }
    fn http(status: &str, body: &[u8]) -> Vec<u8> {
        let mut out = format!(
            "HTTP/1.1 {status}\r\nContent-Type: application/json\r\nContent-Length: {}\r\nConnection: close\r\n\r\n",
            body.len()
        )
        .into_bytes();
        out.extend_from_slice(body);
        out
    }

    #[tokio::test]
    async fn check_success_and_request_headers() {
        let body = json(&[("v0.5.0", &format!("{PAGE}v0.5.0"), false, false)]);
        let fake = serve(move |_| http("200 OK", &body)).await;
        let got = check_with(&v("0.4.0"), &fake.base, TIMEOUT).await;
        assert_eq!(
            got,
            Ok(UpdateStatus::Available {
                version: "0.5.0".into(),
                url: format!("{PAGE}v0.5.0"),
                prerelease: false
            })
        );
        let req = fake.requests.lock().expect("lock")[0].clone();
        assert!(req.starts_with("GET /repos/KoraiD/bob-assistant/releases?per_page=5 HTTP/1.1"));
        let names: Vec<String> = req
            .lines()
            .skip(1)
            .filter_map(|l| l.split_once(':').map(|(k, _)| k.to_ascii_lowercase()))
            .collect();
        for n in &names {
            assert!(
                ["host", "user-agent", "accept"].contains(&n.as_str()),
                "unexpected header {n}"
            );
        }
        assert!(req.contains("user-agent: BOB/0.4.0"));
        assert!(req.contains("accept: application/vnd.github+json"));
        let up = check_with(&v("0.5.0"), &fake.base, TIMEOUT).await;
        assert_eq!(
            up,
            Ok(UpdateStatus::UpToDate {
                current: "0.5.0".into()
            })
        );
    }

    #[tokio::test]
    async fn check_maps_http_errors() {
        let limited = serve(|_| http("403 Forbidden", b"{}")).await;
        assert_eq!(
            check_with(&v("0.4.0"), &limited.base, TIMEOUT).await,
            Err(UpdateError::RateLimited)
        );
        let busy = serve(|_| http("429 Too Many Requests", b"{}")).await;
        assert_eq!(
            check_with(&v("0.4.0"), &busy.base, TIMEOUT).await,
            Err(UpdateError::RateLimited)
        );
        let broken = serve(|_| http("500 Internal Server Error", b"oops")).await;
        assert_eq!(
            check_with(&v("0.4.0"), &broken.base, TIMEOUT).await,
            Err(UpdateError::Status(500))
        );
        let junk = serve(|_| http("200 OK", b"<html>")).await;
        assert_eq!(
            check_with(&v("0.4.0"), &junk.base, TIMEOUT).await,
            Err(UpdateError::BadAnswer)
        );
    }

    #[tokio::test]
    async fn check_times_out_on_a_slow_server() {
        let listener = TcpListener::bind("127.0.0.1:0").await.expect("bind");
        let base = format!(
            "http://127.0.0.1:{}",
            listener.local_addr().expect("addr").port()
        );
        tokio::spawn(async move {
            // Accept and never answer.
            let _held = listener.accept().await;
            tokio::time::sleep(Duration::from_secs(30)).await;
        });
        let got = check_with(&v("0.4.0"), &base, Duration::from_millis(300)).await;
        assert_eq!(got, Err(UpdateError::Offline));
    }

    #[tokio::test]
    async fn check_refuses_an_oversized_body() {
        let fake = serve(|_| http("200 OK", &vec![b'x'; MAX_BYTES + 4096])).await;
        assert_eq!(
            check_with(&v("0.4.0"), &fake.base, TIMEOUT).await,
            Err(UpdateError::TooLarge)
        );
    }

    #[tokio::test]
    async fn check_refuses_a_redirect_to_another_host() {
        let other = serve(|_| http("200 OK", b"[]")).await;
        let target = other.base.replace("127.0.0.1", "localhost");
        let fake = serve(move |_| {
            format!("HTTP/1.1 302 Found\r\nLocation: {target}/x\r\nContent-Length: 0\r\nConnection: close\r\n\r\n").into_bytes()
        })
        .await;
        assert_eq!(
            check_with(&v("0.4.0"), &fake.base, TIMEOUT).await,
            Err(UpdateError::BadAnswer)
        );
        assert!(
            other.requests.lock().expect("lock").is_empty(),
            "the other host must never be contacted"
        );
    }

    #[tokio::test]
    async fn check_follows_a_same_host_redirect_but_not_a_loop() {
        let body = json(&[("v0.5.0", &format!("{PAGE}v0.5.0"), false, false)]);
        let once = serve(move |req| {
            if req.starts_with("GET /moved") {
                http("200 OK", &body)
            } else {
                b"HTTP/1.1 302 Found\r\nLocation: /moved\r\nContent-Length: 0\r\nConnection: close\r\n\r\n".to_vec()
            }
        })
        .await;
        assert!(matches!(
            check_with(&v("0.4.0"), &once.base, TIMEOUT).await,
            Ok(UpdateStatus::Available { .. })
        ));
        let looping = serve(|_| b"HTTP/1.1 302 Found\r\nLocation: /again\r\nContent-Length: 0\r\nConnection: close\r\n\r\n".to_vec()).await;
        assert_eq!(
            check_with(&v("0.4.0"), &looping.base, TIMEOUT).await,
            Err(UpdateError::BadAnswer)
        );
    }

    #[tokio::test]
    async fn check_reports_offline_when_nothing_listens() {
        let port = {
            let l = TcpListener::bind("127.0.0.1:0").await.expect("bind");
            l.local_addr().expect("addr").port()
        };
        let got = check_with(&v("0.4.0"), &format!("http://127.0.0.1:{port}"), TIMEOUT).await;
        assert_eq!(got, Err(UpdateError::Offline));
    }

    #[tokio::test]
    async fn automatic_round_makes_no_request_while_the_setting_is_off() {
        let calls = Arc::new(AtomicUsize::new(0));
        let stored = Arc::new(AtomicUsize::new(0));
        let run = |on: bool| {
            let calls = calls.clone();
            let stored = stored.clone();
            async move {
                auto_round(
                    || on,
                    || {
                        calls.fetch_add(1, Ordering::SeqCst);
                        async {
                            Ok(UpdateStatus::UpToDate {
                                current: "0.5.0".into(),
                            })
                        }
                    },
                    |_| {
                        stored.fetch_add(1, Ordering::SeqCst);
                    },
                )
                .await
            }
        };
        assert!(!run(false).await);
        assert_eq!(calls.load(Ordering::SeqCst), 0);
        assert_eq!(stored.load(Ordering::SeqCst), 0);
        assert!(run(true).await);
        assert_eq!(calls.load(Ordering::SeqCst), 1);
        assert_eq!(stored.load(Ordering::SeqCst), 1);
    }

    #[tokio::test(start_paused = true)]
    async fn automatic_loop_checks_at_start_then_every_interval_only_when_on() {
        let calls = Arc::new(AtomicUsize::new(0));
        let on = Arc::new(std::sync::atomic::AtomicBool::new(false));
        let (c, o) = (calls.clone(), on.clone());
        let task = tokio::spawn(auto_loop(
            move || o.load(Ordering::SeqCst),
            AUTO_INTERVAL,
            move || {
                c.fetch_add(1, Ordering::SeqCst);
                async { Err(UpdateError::Offline) }
            },
            |_| {},
        ));
        tokio::time::sleep(Duration::from_secs(1)).await;
        assert_eq!(calls.load(Ordering::SeqCst), 0);
        tokio::time::sleep(AUTO_INTERVAL).await;
        assert_eq!(
            calls.load(Ordering::SeqCst),
            0,
            "off means no request, ever"
        );
        on.store(true, Ordering::SeqCst);
        tokio::time::sleep(AUTO_INTERVAL).await;
        assert_eq!(calls.load(Ordering::SeqCst), 1);
        task.abort();
    }

    #[test]
    fn state_keeps_the_last_report() {
        let s = UpdateState::default();
        assert!(s.last().is_none());
        s.store(&Err(UpdateError::Offline));
        let r = s.last().expect("report");
        assert!(r.status.is_none());
        assert_eq!(
            r.error.as_deref(),
            Some(UpdateError::Offline.to_string().as_str())
        );
        s.store(&Ok(UpdateStatus::UpToDate {
            current: "0.5.0".into(),
        }));
        assert!(s.last().expect("report").error.is_none());
    }
}
