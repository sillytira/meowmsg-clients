use std::sync::Arc;
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};

use ksni::menu::{CheckmarkItem, StandardItem};
use ksni::{MenuItem, Tray, TrayService};
use sysinfo::{ProcessesToUpdate, System};
use tokio::sync::mpsc::UnboundedSender;
use tokio::sync::Mutex;

use crate::api::MeowApiClient;
use crate::models::{RpcActivity, RpcGame};

#[derive(Debug, Clone)]
pub enum TrayCommand {
    OpenWindow,
    ToggleMute,
    StopScreenShare,
    Quit,
}

#[derive(Debug, Clone)]
pub struct MeowTrayState {
    pub muted: bool,
    pub screen_sharing: bool,
    pub active_game: Option<String>,
    pub cmd_tx: UnboundedSender<TrayCommand>,
}

impl Tray for MeowTrayState {
    fn id(&self) -> String {
        "cat.tira.meowmsg".to_string()
    }

    fn title(&self) -> String {
        match &self.active_game {
            Some(g) => format!("MeowMSG • Playing {g}"),
            None => "MeowMSG • E2EE & PipeWire Active".to_string(),
        }
    }

    fn icon_name(&self) -> String {
        "applications-internet".to_string()
    }

    fn menu(&self) -> Vec<MenuItem<Self>> {
        let mut items = vec![
            MenuItem::Standard(StandardItem {
                label: "Open Window".into(),
                activate: Box::new(|this: &mut Self| {
                    let _ = this.cmd_tx.send(TrayCommand::OpenWindow);
                }),
                ..Default::default()
            }),
            MenuItem::Separator,
            MenuItem::Checkmark(CheckmarkItem {
                label: "Mute Mic".into(),
                checked: self.muted,
                activate: Box::new(|this: &mut Self| {
                    this.muted = !this.muted;
                    let _ = this.cmd_tx.send(TrayCommand::ToggleMute);
                }),
                ..Default::default()
            }),
        ];

        if self.screen_sharing {
            items.push(MenuItem::Standard(StandardItem {
                label: "Stop Screen Share".into(),
                activate: Box::new(|this: &mut Self| {
                    this.screen_sharing = false;
                    let _ = this.cmd_tx.send(TrayCommand::StopScreenShare);
                }),
                ..Default::default()
            }));
        }

        if let Some(ref game) = self.active_game {
            items.push(MenuItem::Standard(StandardItem {
                label: format!("Game RPC: {game}"),
                enabled: false,
                ..Default::default()
            }));
        }

        items.push(MenuItem::Separator);
        items.push(MenuItem::Standard(StandardItem {
            label: "Quit".into(),
            activate: Box::new(|this: &mut Self| {
                let _ = this.cmd_tx.send(TrayCommand::Quit);
            }),
            ..Default::default()
        }));
        items
    }
}

pub fn spawn_status_notifier_tray(cmd_tx: UnboundedSender<TrayCommand>) -> ksni::Handle<MeowTrayState> {
    let service = TrayService::new(MeowTrayState {
        muted: false,
        screen_sharing: false,
        active_game: None,
        cmd_tx,
    });
    let handle = service.handle();
    service.spawn();
    handle
}

/// Scans `/proc` via `sysinfo` for verified games in `/api/rpc/directory` and pushes heartbeats.
pub fn spawn_linux_rpc_scanner(
    api_slot: Arc<Mutex<Option<MeowApiClient>>>,
    tray_handle: ksni::Handle<MeowTrayState>,
    activity_tx: UnboundedSender<Option<RpcActivity>>,
) {
    tokio::spawn(async move {
        let mut sys = System::new();
        let mut directory: Vec<RpcGame> = Vec::new();
        let mut last_dir_fetch: Option<Instant> = None;
        let mut last_hb: Option<Instant> = None;
        let mut active_game_id: Option<String> = None;
        let mut started_ms: Option<u64> = None;

        loop {
            let api_opt = api_slot.lock().await.clone();
            let Some(api) = api_opt else {
                tokio::time::sleep(Duration::from_secs(3)).await;
                continue;
            };

            if last_dir_fetch.map(|t| t.elapsed() >= Duration::from_secs(300)).unwrap_or(true) {
                if let Ok(games) = api.fetch_rpc_directory().await {
                    directory = games;
                    last_dir_fetch = Some(Instant::now());
                }
            }

            sys.refresh_processes(ProcessesToUpdate::All, true);
            let mut matched: Option<(&RpcGame, String)> = None;
            'scan: for proc_ in sys.processes().values() {
                let pname = proc_.name().to_string_lossy().to_lowercase();
                for game in &directory {
                    if game.executables.iter().any(|e| e == &pname || e.trim_end_matches(".exe") == pname) {
                        matched = Some((game, pname));
                        break 'scan;
                    }
                }
            }

            if let Some((game, exe)) = matched {
                let changed = active_game_id.as_deref() != Some(game.id.as_str());
                if changed {
                    active_game_id = Some(game.id.clone());
                    started_ms = Some(
                        SystemTime::now()
                            .duration_since(UNIX_EPOCH)
                            .map(|d| d.as_millis() as u64)
                            .unwrap_or(0),
                    );
                }

                if changed || last_hb.map(|t| t.elapsed() >= Duration::from_secs(15)).unwrap_or(true) {
                    if let Ok(act) = api
                        .send_rpc_heartbeat(Some(&game.id), Some(&exe), "", "", started_ms, "desktop_rust")
                        .await
                    {
                        last_hb = Some(Instant::now());
                        tray_handle.update(|t| t.active_game = Some(act.game_name.clone()));
                        let _ = activity_tx.send(Some(act));
                    }
                }
            } else if active_game_id.is_some() {
                let _ = api.clear_rpc_heartbeat().await;
                active_game_id = None;
                started_ms = None;
                last_hb = None;
                tray_handle.update(|t| t.active_game = None);
                let _ = activity_tx.send(None);
            }

            tokio::time::sleep(Duration::from_secs(5)).await;
        }
    });
}
