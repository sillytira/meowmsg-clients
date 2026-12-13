use std::fs::{self, OpenOptions};
use std::io::{BufRead, Read};
use std::net::{TcpListener, TcpStream};
use std::path::PathBuf;
use std::sync::{
    atomic::{AtomicBool, AtomicUsize, Ordering},
    Arc, Mutex,
};
use std::thread;
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};

use serde::Deserialize;
use sysinfo::{ProcessesToUpdate, System};

use crate::api::{MeowRpcApi, RpcActivity, RpcGame};

#[derive(Debug, Clone, Default)]
pub struct IpcOverride {
    pub game_id: Option<String>,
    pub details: String,
    pub state: String,
    pub updated_at: Option<Instant>,
}

#[derive(Debug, Clone, Default)]
pub struct RpcState {
    pub enabled: bool,
    pub directory: Vec<RpcGame>,
    pub detected_game_name: Option<String>,
    pub detected_executable: Option<String>,
    pub active_activity: Option<RpcActivity>,
    pub custom_details: String,
    pub custom_state: String,
    pub manual_game_id: Option<String>,
    pub last_error: Option<String>,
    pub ipc_listening: bool,
}

#[derive(Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
struct IpcMessage {
    #[serde(default)]
    token: String,
    game_id: Option<String>,
    #[serde(default)]
    details: String,
    #[serde(default)]
    state: String,
    #[serde(default)]
    clear: bool,
}

fn ipc_token_file_path() -> PathBuf {
    #[cfg(target_os = "windows")]
    let base = std::env::var_os("APPDATA")
        .map(PathBuf::from)
        .unwrap_or_else(|| PathBuf::from("."));
    #[cfg(not(target_os = "windows"))]
    let base = std::env::var_os("XDG_CONFIG_HOME")
        .map(PathBuf::from)
        .or_else(|| std::env::var_os("HOME").map(|h| PathBuf::from(h).join(".config")))
        .unwrap_or_else(|| PathBuf::from("."));
    base.join("MeowMSG").join("rpc_ipc_token")
}

#[cfg(unix)]
fn generate_ipc_secret() -> String {
    if let Ok(mut f) = fs::File::open("/dev/urandom") {
        let mut buf = [0u8; 24];
        if f.read_exact(&mut buf).is_ok() {
            return buf.iter().map(|b| format!("{b:02x}")).collect();
        }
    }
    fallback_secret()
}

#[cfg(not(unix))]
fn generate_ipc_secret() -> String {
    fallback_secret()
}

fn fallback_secret() -> String {
    use std::collections::hash_map::RandomState;
    use std::hash::{BuildHasher, Hasher};
    let mut out = String::with_capacity(48);
    for round in 0..3u64 {
        let s = RandomState::new();
        let mut h = s.build_hasher();
        h.write_u64(now_ms() ^ round);
        h.write_u32(std::process::id());
        out.push_str(&format!("{:016x}", h.finish()));
    }
    out
}

fn load_or_create_ipc_token() -> String {
    let token = generate_ipc_secret();
    let p = ipc_token_file_path();
    if let Some(dir) = p.parent() {
        #[cfg(unix)]
        {
            use std::os::unix::fs::DirBuilderExt;
            let _ = fs::DirBuilder::new().recursive(true).mode(0o700).create(dir);
        }
        #[cfg(not(unix))]
        let _ = fs::create_dir_all(dir);
    }
    #[cfg(unix)]
    {
        use std::io::Write;
        use std::os::unix::fs::OpenOptionsExt;
        if let Ok(mut f) = OpenOptions::new().create(true).write(true).truncate(true).mode(0o600).open(&p) {
            let _ = f.write_all(token.as_bytes());
        }
    }
    #[cfg(not(unix))]
    {
        let _ = fs::write(&p, &token);
    }
    token
}

fn handle_ipc_client(stream: TcpStream, expected_token: &str, ipc_override: &Arc<Mutex<IpcOverride>>) {
    let _ = stream.set_read_timeout(Some(Duration::from_secs(1)));
    let _ = stream.set_write_timeout(Some(Duration::from_secs(1)));
    let limited = stream.take(4096);
    let mut reader = std::io::BufReader::new(limited);
    let mut first_line = String::new();
    if reader.read_line(&mut first_line).is_err() || first_line.is_empty() {
        return;
    }
    let upper = first_line.trim_start().to_ascii_uppercase();
    for verb in ["GET ", "POST ", "PUT ", "DELETE ", "HEAD ", "OPTIONS ", "PATCH "] {
        if upper.starts_with(verb) {
            return;
        }
    }
    if let Ok(msg) = serde_json::from_str::<IpcMessage>(&first_line) {
        if msg.token.is_empty() || msg.token != expected_token {
            return;
        }
        if let Ok(mut ov) = ipc_override.lock() {
            if msg.clear {
                *ov = IpcOverride::default();
            } else {
                *ov = IpcOverride {
                    game_id: msg.game_id.map(|g| g.chars().take(64).collect()),
                    details: msg.details.chars().take(128).collect(),
                    state: msg.state.chars().take(128).collect(),
                    updated_at: Some(Instant::now()),
                };
            }
        }
    }
}

fn now_ms() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_millis() as u64)
        .unwrap_or(0)
}

pub fn spawn_rpc_engine(
    api_slot: Arc<Mutex<Option<MeowRpcApi>>>,
    state: Arc<Mutex<RpcState>>,
    stop_flag: Arc<AtomicBool>,
) {
    let ipc_override = Arc::new(Mutex::new(IpcOverride::default()));
    let ipc_override_reader = Arc::clone(&ipc_override);
    let state_ipc_flag = Arc::clone(&state);
    let stop_ipc = Arc::clone(&stop_flag);

    let ipc_secret = Arc::new(load_or_create_ipc_token());
    let active_workers = Arc::new(AtomicUsize::new(0));
    thread::spawn(move || {
        if let Ok(listener) = TcpListener::bind("127.0.0.1:17459") {
            let _ = listener.set_nonblocking(true);
            if let Ok(mut st) = state_ipc_flag.lock() {
                st.ipc_listening = true;
            }
            while !stop_ipc.load(Ordering::Relaxed) {
                match listener.accept() {
                    Ok((stream, _)) => {
                        if active_workers.load(Ordering::Relaxed) >= 8 {
                            drop(stream);
                            continue;
                        }
                        active_workers.fetch_add(1, Ordering::Relaxed);
                        let ov = Arc::clone(&ipc_override_reader);
                        let tok = Arc::clone(&ipc_secret);
                        let workers = Arc::clone(&active_workers);
                        thread::spawn(move || {
                            handle_ipc_client(stream, &tok, &ov);
                            workers.fetch_sub(1, Ordering::Relaxed);
                        });
                    }
                    Err(ref e) if e.kind() == std::io::ErrorKind::WouldBlock => {
                        thread::sleep(Duration::from_millis(250));
                    }
                    Err(_) => {
                        thread::sleep(Duration::from_millis(500));
                    }
                }
            }
        }
    });

    thread::spawn(move || {
        let mut sys = System::new();
        let mut last_dir_fetch: Option<Instant> = None;
        let mut last_heartbeat_sent: Option<Instant> = None;
        let mut active_game_id: Option<String> = None;
        let mut active_started_ms: Option<u64> = None;

        while !stop_flag.load(Ordering::Relaxed) {
            let api_opt = api_slot.lock().ok().and_then(|g| g.clone());
            let Some(api) = api_opt else {
                thread::sleep(Duration::from_secs(2));
                continue;
            };

            let should_fetch_dir = last_dir_fetch
                .map(|t| t.elapsed() >= Duration::from_secs(300))
                .unwrap_or(true);
            if should_fetch_dir {
                if let Ok(games) = api.fetch_rpc_directory() {
                    if let Ok(mut st) = state.lock() {
                        st.directory = games;
                    }
                    last_dir_fetch = Some(Instant::now());
                }
            }

            let (enabled, directory, custom_details, custom_state, manual_game_id) = match state.lock() {
                Ok(st) => (
                    st.enabled,
                    st.directory.clone(),
                    st.custom_details.clone(),
                    st.custom_state.clone(),
                    st.manual_game_id.clone(),
                ),
                Err(_) => {
                    thread::sleep(Duration::from_secs(3));
                    continue;
                }
            };

            if !enabled {
                if active_game_id.is_some() {
                    let _ = api.clear_rpc_heartbeat();
                    active_game_id = None;
                    active_started_ms = None;
                    if let Ok(mut st) = state.lock() {
                        st.detected_game_name = None;
                        st.detected_executable = None;
                        st.active_activity = None;
                    }
                }
                thread::sleep(Duration::from_secs(3));
                continue;
            }

            sys.refresh_processes(ProcessesToUpdate::All, true);
            let mut matched: Option<(&RpcGame, String)> = None;
            'scan: for proc_ in sys.processes().values() {
                let proc_exe = proc_.name().to_string_lossy().to_lowercase();
                for game in &directory {
                    if game.executables.iter().any(|e| e == &proc_exe) {
                        matched = Some((game, proc_exe));
                        break 'scan;
                    }
                }
            }

            let ipc_ov = ipc_override.lock().ok().and_then(|g| {
                if g.updated_at.map(|t| t.elapsed() < Duration::from_secs(60)).unwrap_or(false) {
                    Some(g.clone())
                } else {
                    None
                }
            });

            let chosen_id = matched
                .as_ref()
                .map(|(g, _)| g.id.clone())
                .or_else(|| ipc_ov.as_ref().and_then(|o| o.game_id.clone()))
                .or(manual_game_id);
            let chosen_exe = matched.as_ref().map(|(_, exe)| exe.clone());
            let source = if matched.is_some() {
                if ipc_ov.is_some() { "ipc" } else { "desktop_rust" }
            } else if ipc_ov.is_some() {
                "ipc"
            } else {
                "manual"
            };

            let eff_details = ipc_ov
                .as_ref()
                .map(|o| o.details.clone())
                .filter(|s| !s.is_empty())
                .unwrap_or(custom_details);
            let eff_state = ipc_ov
                .as_ref()
                .map(|o| o.state.clone())
                .filter(|s| !s.is_empty())
                .unwrap_or(custom_state);

            if let Some(gid) = chosen_id {
                let changed_game = active_game_id.as_deref() != Some(gid.as_str());
                if changed_game {
                    active_game_id = Some(gid.clone());
                    active_started_ms = Some(now_ms());
                }
                let due_heartbeat = changed_game
                    || last_heartbeat_sent
                        .map(|t| t.elapsed() >= Duration::from_secs(15))
                        .unwrap_or(true);

                if due_heartbeat {
                    match api.send_rpc_heartbeat(
                        Some(&gid),
                        chosen_exe.as_deref(),
                        &eff_details,
                        &eff_state,
                        active_started_ms,
                        source,
                    ) {
                        Ok(act) => {
                            last_heartbeat_sent = Some(Instant::now());
                            if let Ok(mut st) = state.lock() {
                                st.detected_game_name = Some(act.game_name.clone());
                                st.detected_executable = chosen_exe;
                                st.active_activity = Some(act);
                                st.last_error = None;
                            }
                        }
                        Err(e) => {
                            if let Ok(mut st) = state.lock() {
                                st.last_error = Some(e);
                            }
                        }
                    }
                }
            } else if active_game_id.is_some() {
                let _ = api.clear_rpc_heartbeat();
                active_game_id = None;
                active_started_ms = None;
                last_heartbeat_sent = None;
                if let Ok(mut st) = state.lock() {
                    st.detected_game_name = None;
                    st.detected_executable = None;
                    st.active_activity = None;
                }
            }

            thread::sleep(Duration::from_secs(5));
        }

        if active_game_id.is_some() {
            if let Ok(Some(api)) = api_slot.lock().map(|g| g.clone()) {
                let _ = api.clear_rpc_heartbeat();
            }
        }
    });
}
