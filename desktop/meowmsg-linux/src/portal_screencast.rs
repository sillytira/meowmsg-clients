use std::fs::{self, OpenOptions};
use std::io::Write;
use std::os::fd::OwnedFd;
use std::os::unix::fs::{DirBuilderExt, OpenOptionsExt};
use std::path::PathBuf;

use ashpd::desktop::screencast::{CursorMode, Screencast, SourceType};
use ashpd::desktop::PersistMode;

pub struct ScreenCastSession {
    pub node_id: u32,
    pub pipewire_fd: OwnedFd,
    pub restore_token: Option<String>,
}

fn restore_token_path() -> PathBuf {
    let base = std::env::var_os("XDG_CONFIG_HOME")
        .map(PathBuf::from)
        .or_else(|| std::env::var_os("HOME").map(|h| PathBuf::from(h).join(".config")))
        .unwrap_or_else(|| PathBuf::from("."));
    base.join("MeowMSG").join("screencast_restore_token")
}

fn load_restore_token() -> Option<String> {
    fs::read_to_string(restore_token_path())
        .ok()
        .map(|s| s.trim().to_string())
        .filter(|s| !s.is_empty())
}

fn save_restore_token(token: &str) {
    let p = restore_token_path();
    if let Some(dir) = p.parent() {
        let _ = fs::DirBuilder::new().recursive(true).mode(0o700).create(dir);
    }
    if let Ok(mut f) = OpenOptions::new().create(true).write(true).truncate(true).mode(0o600).open(&p) {
        let _ = f.write_all(token.as_bytes());
    }
}

/// Requests a PipeWire ScreenCast stream from xdg-desktop-portal (GNOME Mutter, KDE KWin, Hyprland, wlroots).
pub async fn start_portal_screencast() -> Result<ScreenCastSession, String> {
    let saved_token = load_restore_token();
    let proxy = Screencast::new().await.map_err(|e| format!("Portal unavailable: {e}"))?;
    let session = proxy
        .create_session()
        .await
        .map_err(|e| format!("Failed to create ScreenCast session: {e}"))?;

    proxy
        .select_sources(
            &session,
            CursorMode::Embedded,
            SourceType::Monitor | SourceType::Window,
            false,
            saved_token.as_deref(),
            PersistMode::ExplicitlyRevoked,
        )
        .await
        .map_err(|e| format!("Source selection cancelled: {e}"))?;

    let response = proxy
        .start(&session, &ashpd::WindowIdentifier::default())
        .await
        .map_err(|e| format!("ScreenCast start failed: {e}"))?
        .response()
        .map_err(|e| format!("ScreenCast response error: {e}"))?;

    let node_id = response
        .streams()
        .first()
        .map(|s| s.pipe_wire_node_id())
        .ok_or_else(|| "No PipeWire stream returned by portal".to_string())?;

    let restore_token = response.restore_token().map(|s| s.to_string());
    if let Some(ref tok) = restore_token {
        save_restore_token(tok);
    }

    let pipewire_fd = proxy
        .open_pipe_wire_remote(&session)
        .await
        .map_err(|e| format!("Failed to open PipeWire remote FD: {e}"))?;

    Ok(ScreenCastSession {
        node_id,
        pipewire_fd,
        restore_token,
    })
}
