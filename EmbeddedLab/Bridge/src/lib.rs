// SPDX-License-Identifier: AGPL-3.0-or-later
//! Experimental in-process Outpace adapter. No child executable, no shell.
use ace_engine::{config::{CacheType, Config}, runtime};
use std::{ffi::{c_char, CStr}, path::PathBuf, sync::Mutex, thread};
use tokio::sync::oneshot;

const STOPPED: i32 = 0;
const STARTING: i32 = 1;
const RUNNING: i32 = 2;
const STOPPING: i32 = 3;
const FAILED: i32 = -1;

struct Control {
    status: i32,
    shutdown: Option<oneshot::Sender<()>>,
    error: String,
}
static CONTROL: Mutex<Control> = Mutex::new(Control {
    status: STOPPED,
    shutdown: None,
    error: String::new(),
});

fn control() -> std::sync::MutexGuard<'static, Control> {
    CONTROL.lock().unwrap_or_else(|e| e.into_inner())
}

fn finish(result: Result<(), String>) {
    let mut state = control();
    state.shutdown = None;
    match result {
        Ok(()) => { state.status = STOPPED; state.error.clear(); }
        Err(error) => { state.status = FAILED; state.error = error; }
    }
}

fn run_engine(data_dir: PathBuf, shutdown: oneshot::Receiver<()>) -> Result<(), String> {
    std::fs::create_dir_all(&data_dir).map_err(|e| format!("Cannot create engine directory: {e}"))?;
    std::fs::create_dir_all(data_dir.join("cache")).map_err(|e| format!("Cannot create cache: {e}"))?;
    let mut config = Config::default();
    // Only the iPhone app may access the engine's unauthenticated HTTP/RTMP endpoints.
    config.bind = "127.0.0.1:6878".parse().map_err(|e| format!("HTTP bind: {e}"))?;
    config.rtmp_bind = "127.0.0.1:0".parse().map_err(|e| format!("RTMP bind: {e}"))?;
    config.data_dir = data_dir.clone();
    config.cache_dir = data_dir.join("cache");
    config.networks = vec!["ace".to_owned()];
    config.max_sessions = 1;
    config.enable_seeding = false;
    config.enable_inbound = false;
    config.adopt_inbound = false;
    config.enable_port_mapping = false;
    config.cache_type = CacheType::Disk;
    config.seed_store_bytes = 32 * 1024 * 1024;
    config.startup_buffer.max_bytes = 32 * 1024 * 1024;
    config.session_buffer = 64;

    let tokio = tokio::runtime::Builder::new_multi_thread()
        .worker_threads(2).enable_all().build()
        .map_err(|e| format!("Cannot start async runtime: {e}"))?;
    tokio.block_on(async move {
        let engine = runtime::build_runtime(config, runtime::bootstrap_peers_from_env())
            .await.map_err(|e| format!("Outpace setup failed: {e}"))?;
        runtime::serve_http_with_shutdown(engine, async move { let _ = shutdown.await; }, || {
            let mut state = control();
            if state.status == STARTING { state.status = RUNNING; }
        }).await.map_err(|e| format!("Outpace server failed: {e}"))
    })
}

/// Copies the caller's NUL-terminated application sandbox path before returning.
/// Returns 0 on acceptance, 1 if active, -1 if invalid or worker creation failed.
#[no_mangle]
pub unsafe extern "C" fn rw_engine_start(path: *const c_char) -> i32 {
    if path.is_null() { return -1; }
    let dir = match CStr::from_ptr(path).to_str() {
        Ok(s) if !s.is_empty() => PathBuf::from(s),
        _ => return -1,
    };
    let mut state = control();
    if matches!(state.status, STARTING | RUNNING | STOPPING) { return 1; }
    let (tx, rx) = oneshot::channel();
    state.status = STARTING;
    state.error.clear();
    state.shutdown = Some(tx);
    let worker = thread::Builder::new().name("outpace-ios".into()).spawn(move || {
        let result = std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| run_engine(dir, rx)));
        finish(result.unwrap_or_else(|_| Err("Outpace panicked during engine execution.".into())));
    });
    if let Err(e) = worker {
        state.status = FAILED;
        state.shutdown = None;
        state.error = format!("Cannot create engine worker: {e}");
        return -1;
    }
    0
}

#[no_mangle]
pub extern "C" fn rw_engine_stop() {
    rw_airplay_stop();
    let mut state = control();
    if matches!(state.status, STARTING | RUNNING) {
        state.status = STOPPING;
        if let Some(tx) = state.shutdown.take() { let _ = tx.send(()); }
    }
}

#[no_mangle]
pub extern "C" fn rw_engine_status() -> i32 { control().status }

/// Copies up to capacity bytes of the last error. Returns the number of bytes copied.
#[no_mangle]
pub unsafe extern "C" fn rw_engine_error(out: *mut u8, capacity: usize) -> usize {
    if out.is_null() || capacity == 0 { return 0; }
    let state = control();
    let bytes = state.error.as_bytes();
    let n = bytes.len().min(capacity);
    std::ptr::copy_nonoverlapping(bytes.as_ptr(), out, n);
    n
}

// A deliberately narrow HLS relay for the pinned Outpace v1.6.0 native live API.
// The engine itself remains bound to loopback; the relay cannot call its control API.
// Do not change this into a general HTTP proxy.
mod airplay {
    use axum::{
        extract::{ConnectInfo, Path, State},
        http::{header, HeaderMap, HeaderValue, StatusCode},
        response::{IntoResponse, Response},
        routing::get,
        Router,
    };
    use reqwest::{Client, Url};
    use std::{
        collections::VecDeque,
        net::{IpAddr, Ipv4Addr, SocketAddr, TcpListener},
        sync::{atomic::{AtomicBool, AtomicU32, Ordering}, Arc, Mutex},
        time::Duration,
    };
    use tokio::sync::{oneshot, Semaphore};

    const MAX_PLAYLIST: usize = 256 * 1024;
    const MAX_SEGMENT: usize = 16 * 1024 * 1024;
    const MAX_REMEMBERED: usize = 128;

    struct Relay {
        ip: Ipv4Addr,
        mask: u32,
        id: String,
        secret: String,
        playlist: Url,
        client: Client,
        segments: Mutex<VecDeque<(u64, Url)>>,
        permits: Semaphore,
        active: AtomicBool,
        remote: AtomicU32,
    }

    struct Control {
        state: Arc<Relay>,
        cancel: oneshot::Sender<()>,
    }

    static CONTROL: Mutex<Option<Control>> = Mutex::new(None);

    fn control() -> std::sync::MutexGuard<'static, Option<Control>> {
        CONTROL.lock().unwrap_or_else(|e| e.into_inner())
    }

    fn hex(value: &str, count: usize) -> bool {
        value.len() == count && value.bytes().all(|c| c.is_ascii_hexdigit())
    }

    fn same_subnet(ip: Ipv4Addr, mask: u32, peer: IpAddr) -> bool {
        let IpAddr::V4(peer) = peer else { return false; };
        peer.is_loopback() || (peer.is_private() && (u32::from(ip) & mask) == (u32::from(peer) & mask))
    }

    // Only the chosen stream's native HLS segment URLs are accepted.
    fn segment_url(base: &Url, id: &str, line: &str) -> Option<(u64, Url)> {
        let url = base.join(line).ok()?;
        if url.scheme() != "http" || url.host_str() != Some("127.0.0.1") ||
            url.port() != Some(6878) || !url.username().is_empty() ||
            url.password().is_some() || url.query().is_some() || url.fragment().is_some() {
            return None;
        }
        let components: Vec<_> = url.path_segments()?.collect();
        let ["streams", "ace", stream, "seg", filename] = components.as_slice() else {
            return None;
        };
        let canonical = format!("cid:{id}");
        if *stream != id && *stream != canonical.as_str() { return None; }
        let number = filename.strip_suffix(".ts")?;
        if number.is_empty() || !number.bytes().all(|c| c.is_ascii_digit()) { return None; }
        Some((number.parse().ok()?, url))
    }

    // Outpace's native live playlist is a single media playlist with one TS URI per
    // segment. Rewrite references to relative, token-protected relay paths.
    // Reject encryption, master variants, origin redirects and URI attributes rather
    // than leak a loopback URL or accidentally fetch an arbitrary destination.
    fn rewrite_playlist(base: &Url, id: &str, bytes: &[u8])
        -> Option<(String, Vec<(u64, Url)>)> {
        let source = std::str::from_utf8(bytes).ok()?;
        if !source.starts_with("#EXTM3U") { return None; }
        let mut output = String::new();
        let mut segments = Vec::new();
        for line in source.lines() {
            let line = line.trim();
            if line.is_empty() { continue; }
            if line.starts_with('#') {
                if line.contains("URI=") || line.starts_with("#EXT-X-KEY") ||
                    line.starts_with("#EXT-X-STREAM-INF") || line.starts_with("#EXT-X-BYTERANGE") {
                    return None;
                }
                output.push_str(line);
                output.push('\n');
            } else {
                let (seq, url) = segment_url(base, id, line)?;
                output.push_str(&format!("./{seq}.ts\n"));
                segments.push((seq, url));
                if segments.len() > MAX_REMEMBERED { return None; }
            }
        }
        if segments.is_empty() { return None; }
        Some((output, segments))
    }

    async fn fetch(client: &Client, url: Url, limit: usize) -> Result<Vec<u8>, StatusCode> {
        // This client does not use proxies or redirect to external hosts.
        let mut upstream = client.get(url).send().await.map_err(|_| StatusCode::BAD_GATEWAY)?;
        let status = upstream.status();
        if !status.is_success() {
            return Err(if status.is_redirection() {
                StatusCode::BAD_GATEWAY
            } else { StatusCode::from_u16(status.as_u16()).unwrap_or(StatusCode::BAD_GATEWAY) });
        }
        if upstream.content_length().is_some_and(|n| n > limit as u64) {
            return Err(StatusCode::PAYLOAD_TOO_LARGE);
        }
        let mut data = Vec::new();
        while let Some(chunk) = upstream.chunk().await.map_err(|_| StatusCode::BAD_GATEWAY)? {
            if chunk.len() > limit.saturating_sub(data.len()) {
                return Err(StatusCode::PAYLOAD_TOO_LARGE);
            }
            data.extend_from_slice(&chunk);
        }
        Ok(data)
    }

    fn retryable(status: StatusCode) -> Response {
        if status == StatusCode::SERVICE_UNAVAILABLE {
            return (status, [(header::RETRY_AFTER, "1")]).into_response();
        }
        status.into_response()
    }

    // A single RFC 7233 byte range (no multipart or unbounded allocation).
    fn byte_range(value: &str, len: usize) -> Option<(usize, usize)> {
        if len == 0 { return None; }
        let (start, end) = value.strip_prefix("bytes=")?.split_once('-')?;
        if end.contains(',') { return None; }
        if start.is_empty() {
            let suffix: usize = end.parse().ok()?;
            if suffix == 0 { return None; }
            return Some((len.saturating_sub(suffix), len - 1));
        }
        let first: usize = start.parse().ok()?;
        let last = if end.is_empty() { len - 1 } else { end.parse::<usize>().ok()?.min(len - 1) };
        if first > last || first >= len { return None; }
        Some((first, last))
    }

    fn media_response(data: Vec<u8>, content_type: &'static str, range: Option<&HeaderValue>) -> Response {
        let mut headers = HeaderMap::new();
        headers.insert(header::CONTENT_TYPE, HeaderValue::from_static(content_type));
        headers.insert(header::CACHE_CONTROL, HeaderValue::from_static("no-store"));
        if content_type != "video/mp2t" {
            return (StatusCode::OK, headers, data).into_response();
        }
        headers.insert(header::ACCEPT_RANGES, HeaderValue::from_static("bytes"));
        if let Some(value) = range {
            let len = data.len();
            let parsed = value.to_str().ok().and_then(|v| byte_range(v, len));
            let Some((first, last)) = parsed else {
                if let Ok(value) = HeaderValue::from_str(&format!("bytes */{len}")) {
                    headers.insert(header::CONTENT_RANGE, value);
                }
                return (StatusCode::RANGE_NOT_SATISFIABLE, headers).into_response();
            };
            if let Ok(value) = HeaderValue::from_str(&format!("bytes {first}-{last}/{len}")) {
                headers.insert(header::CONTENT_RANGE, value);
            }
            return (StatusCode::PARTIAL_CONTENT, headers, data[first..=last].to_vec()).into_response();
        }
        (StatusCode::OK, headers, data).into_response()
    }

    async fn serve(
        State(state): State<Arc<Relay>>,
        ConnectInfo(peer): ConnectInfo<SocketAddr>,
        Path((secret, file)): Path<(String, String)>,
        headers: HeaderMap,
    ) -> Response {
        if !state.active.load(Ordering::Acquire) || secret != state.secret ||
            !same_subnet(state.ip, state.mask, peer.ip()) {
            return StatusCode::NOT_FOUND.into_response();
        }
        let Ok(_permit) = state.permits.try_acquire() else {
            return retryable(StatusCode::SERVICE_UNAVAILABLE);
        };
        let remote = !peer.ip().is_loopback() && peer.ip() != IpAddr::V4(state.ip);
        if file == "index.m3u8" {
            let bytes = match fetch(&state.client, state.playlist.clone(), MAX_PLAYLIST).await {
                Ok(data) => data,
                Err(status) => return retryable(status),
            };
            let Some((playlist, new_segments)) = rewrite_playlist(&state.playlist, &state.id, &bytes) else {
                return StatusCode::BAD_GATEWAY.into_response();
            };
            if !state.active.load(Ordering::Acquire) { return StatusCode::NOT_FOUND.into_response(); }
            {
                let mut segments = state.segments.lock().unwrap_or_else(|e| e.into_inner());
                for (seq, url) in new_segments {
                    segments.retain(|(n, _)| *n != seq);
                    segments.push_back((seq, url));
                }
                while segments.len() > MAX_REMEMBERED { segments.pop_front(); }
            }
            if remote { state.remote.fetch_add(1, Ordering::Relaxed); }
            return media_response(playlist.into_bytes(), "application/vnd.apple.mpegurl", None);
        }
        let Some(number) = file.strip_suffix(".ts") else { return StatusCode::NOT_FOUND.into_response(); };
        if number.is_empty() || !number.bytes().all(|c| c.is_ascii_digit()) {
            return StatusCode::NOT_FOUND.into_response();
        }
        let Ok(seq) = number.parse::<u64>() else { return StatusCode::NOT_FOUND.into_response(); };
        // A request can only retrieve a segment the selected playlist actually advertised.
        let url = {
            let segments = state.segments.lock().unwrap_or_else(|e| e.into_inner());
            segments.iter().find(|(n, _)| *n == seq).map(|(_, url)| url.clone())
        };
        let Some(url) = url else { return StatusCode::NOT_FOUND.into_response(); };
        let data = match fetch(&state.client, url, MAX_SEGMENT).await {
            Ok(data) => data,
            Err(status) => return retryable(status),
        };
        if !state.active.load(Ordering::Acquire) { return StatusCode::NOT_FOUND.into_response(); }
        if remote { state.remote.fetch_add(1, Ordering::Relaxed); }
        media_response(data, "video/mp2t", headers.get(header::RANGE))
    }

    pub(super) fn stop() {
        if let Some(control) = control().take() {
            control.state.active.store(false, Ordering::Release);
            let _ = control.cancel.send(());
        }
    }

    pub(super) fn start(ip: &str, mask: &str, id: &str, secret: &str) -> Result<i32, ()> {
        if super::rw_engine_status() != super::RUNNING || !hex(id, 40) || !hex(secret, 32) {
            return Err(());
        }
        let ip: Ipv4Addr = ip.parse().map_err(|_| ())?;
        let mask: Ipv4Addr = mask.parse().map_err(|_| ())?;
        let mask = u32::from(mask);
        let bits = mask.count_ones();
        if !ip.is_private() || !(8..=30).contains(&bits) || mask != u32::MAX << (32 - bits) {
            return Err(());
        }
        let id = id.to_ascii_lowercase();
        let playlist = Url::parse(&format!("http://127.0.0.1:6878/streams/ace/{id}.m3u8")).map_err(|_| ())?;
        // Never listen on all interfaces; the app passes its Wi-Fi IPv4 and subnet.
        let listener = TcpListener::bind(SocketAddr::new(IpAddr::V4(ip), 0)).map_err(|_| ())?;
        listener.set_nonblocking(true).map_err(|_| ())?;
        let port = i32::from(listener.local_addr().map_err(|_| ())?.port());

        let client = Client::builder()
            .no_proxy()
            .redirect(reqwest::redirect::Policy::none())
            .connect_timeout(Duration::from_secs(5))
            .timeout(Duration::from_secs(90))
            .build().map_err(|_| ())?;
        let state = Arc::new(Relay {
            ip, mask, id, secret: secret.to_owned(), playlist, client,
            segments: Mutex::new(VecDeque::new()),
            permits: Semaphore::new(6),
            active: AtomicBool::new(true),
            remote: AtomicU32::new(0),
        });
        let (cancel, shutdown) = oneshot::channel();
        let runtime = tokio::runtime::Builder::new_multi_thread()
            .worker_threads(2).enable_all().build().map_err(|_| ())?;
        stop();
        let worker_state = state.clone();
        let worker = std::thread::Builder::new().name("relaywave-airplay".into()).spawn(move || {
            let cleanup = worker_state.clone();
            let _ = std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| {
                runtime.block_on(async move {
                    let Ok(listener) = tokio::net::TcpListener::from_std(listener) else { return; };
                    let app = Router::new()
                        .route("/relay/{secret}/{file}", get(serve))
                        .with_state(worker_state);
                    // On revocation stop accepting immediately; dropping the dedicated
                    // runtime cancels outstanding request tasks as well.
                    tokio::select! {
                        _ = shutdown => {},
                        _ = async { let _ = axum::serve(listener, app.into_make_service_with_connect_info::<SocketAddr>()).await; } => {},
                    }
                });
            }));
            cleanup.active.store(false, Ordering::Release);
        });
        if worker.is_err() { state.active.store(false, Ordering::Release); return Err(()); }
        *control() = Some(Control { state, cancel });
        Ok(port)
    }

    pub(super) fn active() -> bool {
        control().as_ref().is_some_and(|c| c.state.active.load(Ordering::Acquire))
    }

    pub(super) fn remote_requests() -> u32 {
        control().as_ref().map(|c| c.state.remote.load(Ordering::Relaxed)).unwrap_or(0)
    }

    #[cfg(test)]
    mod tests {
        use super::*;

        const ID: &str = "0123456789abcdef0123456789abcdef01234567";

        fn base() -> Url {
            Url::parse(&format!("http://127.0.0.1:6878/streams/ace/{ID}.m3u8")).unwrap()
        }

        #[test]
        fn rewrites_only_selected_stream() {
            let playlist = format!("#EXTM3U\n#EXTINF:2.0,\n./cid:{ID}/seg/32.ts\n");
            let (out, segments) = rewrite_playlist(&base(), ID, playlist.as_bytes()).unwrap();
            assert!(out.ends_with("./32.ts\n"));
            assert_eq!(segments[0].0, 32);
            assert!(segment_url(&base(), ID, "http://example.com/stream.ts").is_none());
            assert!(segment_url(&base(), ID, "/server/api").is_none());
            assert!(segment_url(&base(), ID, "/streams/ace/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa/seg/1.ts").is_none());
            assert!(segment_url(&base(), ID, &format!("./{ID}/seg/1.ts?url=bad")).is_none());
            assert!(rewrite_playlist(&base(), ID, b"#EXTM3U\n#EXT-X-KEY:METHOD=AES-128,URI=\"bad\"\n").is_none());
        }

        #[test]
        fn restricts_peers_and_ranges() {
            let ip = "192.168.1.8".parse().unwrap();
            let mask = u32::from(Ipv4Addr::new(255, 255, 255, 0));
            assert!(same_subnet(ip, mask, "192.168.1.10".parse().unwrap()));
            assert!(!same_subnet(ip, mask, "192.168.2.10".parse().unwrap()));
            assert!(same_subnet(ip, mask, "127.0.0.1".parse().unwrap()));
            assert_eq!(byte_range("bytes=0-9", 100), Some((0, 9)));
            assert_eq!(byte_range("bytes=-5", 100), Some((95, 99)));
            assert_eq!(byte_range("bytes=100-110", 100), None);
            assert_eq!(byte_range("bytes=0-9,20-29", 100), None);
        }
    }
}

#[no_mangle]
pub unsafe extern "C" fn rw_airplay_start(
    ip: *const c_char, mask: *const c_char, id: *const c_char, secret: *const c_char,
) -> i32 {
    if [ip, mask, id, secret].iter().any(|p| p.is_null()) { return -1; }
    let result = std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| {
        let ip = unsafe { CStr::from_ptr(ip) }.to_str().map_err(|_| ())?;
        let mask = unsafe { CStr::from_ptr(mask) }.to_str().map_err(|_| ())?;
        let id = unsafe { CStr::from_ptr(id) }.to_str().map_err(|_| ())?;
        let secret = unsafe { CStr::from_ptr(secret) }.to_str().map_err(|_| ())?;
        airplay::start(ip, mask, id, secret)
    }));
    match result { Ok(Ok(port)) => port, _ => -1 }
}

#[no_mangle]
pub extern "C" fn rw_airplay_stop() { airplay::stop(); }

#[no_mangle]
pub extern "C" fn rw_airplay_remote_requests() -> u32 { airplay::remote_requests() }

#[no_mangle]
pub extern "C" fn rw_airplay_active() -> i32 { if airplay::active() { 1 } else { 0 } }
