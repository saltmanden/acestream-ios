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
