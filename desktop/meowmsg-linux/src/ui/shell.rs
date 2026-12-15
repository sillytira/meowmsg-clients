use std::cell::RefCell;
use std::collections::HashMap;
use std::rc::Rc;
use std::sync::Arc;
use std::time::Duration;

use gtk4::prelude::*;
use gtk4::{
    Align, Box as GtkBox, Button, CssProvider, Entry, Label, ListBox, ListBoxRow, Orientation,
    Overlay, PasswordEntry, ScrolledWindow, SelectionMode, Stack,
};
use libadwaita as adw;
use libadwaita::prelude::*;
use tokio::sync::mpsc::{self, UnboundedSender};
use tokio::sync::Mutex;

use crate::api::{load_session, LoginOutcome, MeowApiClient};
use crate::e2ee::{decrypt_direct_message, encrypt_direct_message, ensure_local_identity, StoredIdentityBundle};
use crate::models::{AuthUser, DmThreadSummary, MessageRecord, NotchKind, NotchNotification, RpcActivity, ServerSummary};
use crate::portal_screencast::start_portal_screencast;
use crate::socket::{MeowSocketClient, SocketEvent};
use crate::tray::{spawn_linux_rpc_scanner, spawn_status_notifier_tray, TrayCommand};
use crate::ui::notch::MeowNotchWidget;
use crate::webrtc_gst::{GstWebRtcEngine, RtcSignalOut};

const OBSIDIAN_CSS: &str = r#"
window, .meow-void {
    background-color: #0E0F13;
    color: #F4F4F6;
}
.meow-surface {
    background-color: #16171D;
    border-color: #272935;
}
.meow-elevated {
    background-color: #1E2028;
    border: 1px solid #272935;
    border-radius: 10px;
}
.meow-notch {
    background-color: rgba(22, 23, 29, 0.96);
    border: 1px solid #353848;
    border-radius: 18px;
    padding: 6px 14px;
}
.notch-title {
    color: #F4F4F6;
    font-weight: 600;
    font-size: 12px;
}
.notch-body {
    color: #9A9AA6;
    font-size: 12px;
}
.notch-badge {
    color: #FFB067;
    font-weight: 700;
    font-size: 11px;
}
.notch-dot-ok {
    color: #34D399;
}
.notch-dot-live {
    color: #FFB067;
}
.accent-btn {
    background: #FFB067;
    color: #0E0F13;
    font-weight: 700;
    border-radius: 10px;
}
.success-btn {
    background: #34D399;
    color: #0E0F13;
    font-weight: 700;
    border-radius: 10px;
}
.danger-btn {
    background: #F87171;
    color: #0E0F13;
    font-weight: 700;
    border-radius: 10px;
}
.ghost-btn {
    background: #1E2028;
    color: #F4F4F6;
    border: 1px solid #272935;
    border-radius: 10px;
}
.meow-brand {
    color: #FFB067;
    font-size: 24px;
    font-weight: 800;
}
.meow-muted {
    color: #9A9AA6;
    font-size: 12px;
}
.meow-msg-card {
    background-color: #16171D;
    border-radius: 10px;
    padding: 8px 12px;
    margin: 3px 0;
}
.meow-stage-banner {
    background-color: #16171D;
    border: 1px solid #FFB067;
    border-radius: 12px;
    padding: 12px;
}
"#;

#[derive(Debug, Clone)]
enum UiMsg {
    Authenticated {
        user: AuthUser,
        api: MeowApiClient,
    },
    AuthNeeds2fa(String),
    AuthError(String),
    ServersLoaded(Vec<ServerSummary>),
    DmsLoaded(Vec<DmThreadSummary>),
    ChannelsLoaded {
        title: String,
        items: Vec<(String, String, String)>, // (id, kind, label)
    },
    MessagesLoaded(Vec<MessageRecord>),
    AppendMessage(MessageRecord),
    ShowNotch(NotchNotification),
    PipeWireStarted {
        node_id: u32,
        encoder: String,
    },
    PipeWireError(String),
    RpcUpdated(Option<RpcActivity>),
    TrayCmd(TrayCommand),
}

#[derive(Clone)]
struct AppState {
    api: Option<MeowApiClient>,
    user: Option<AuthUser>,
    identity: Option<StoredIdentityBundle>,
    dms: HashMap<String, DmThreadSummary>,
    active_kind: Option<String>,
    active_id: Option<String>,
    active_room_id: Option<String>,
    muted: bool,
    screen_sharing: bool,
}

pub fn build_ui(app: &adw::Application) {
    if let Some(display) = gtk4::gdk::Display::default() {
        let provider = CssProvider::new();
        provider.load_from_data(OBSIDIAN_CSS);
        gtk4::style_context_add_provider_for_display(
            &display,
            &provider,
            gtk4::STYLE_PROVIDER_PRIORITY_APPLICATION,
        );
    }

    let window = adw::ApplicationWindow::builder()
        .application(app)
        .title("MeowMSG")
        .default_width(1160)
        .default_height(740)
        .build();
    // Hide to StatusNotifierItem tray instead of terminating active voice/screencast/RPC
    window.set_hide_on_close(true);

    let (ui_tx, mut ui_rx) = mpsc::unbounded_channel::<UiMsg>();
    let (sock_tx, mut sock_rx) = mpsc::unbounded_channel::<SocketEvent>();
    let (rtc_sig_tx, mut rtc_sig_rx) = mpsc::unbounded_channel::<RtcSignalOut>();
    let (tray_cmd_tx, mut tray_cmd_rx) = mpsc::unbounded_channel::<TrayCommand>();
    let (rpc_act_tx, mut rpc_act_rx) = mpsc::unbounded_channel::<Option<RpcActivity>>();

    let tray_handle = spawn_status_notifier_tray(tray_cmd_tx);
    let api_slot: Arc<Mutex<Option<MeowApiClient>>> = Arc::new(Mutex::new(None));
    spawn_linux_rpc_scanner(Arc::clone(&api_slot), tray_handle.clone(), rpc_act_tx);

    let socket_client = MeowSocketClient::new();
    let rtc_engine = Arc::new(GstWebRtcEngine::new(rtc_sig_tx));

    let state = Rc::new(RefCell::new(AppState {
        api: None,
        user: None,
        identity: None,
        dms: HashMap::new(),
        active_kind: None,
        active_id: None,
        active_room_id: None,
        muted: false,
        screen_sharing: false,
    }));

    // Forward tray & RPC channels to UI channel
    let ui_tx_tray = ui_tx.clone();
    tokio::spawn(async move {
        while let Some(cmd) = tray_cmd_rx.recv().await {
            let _ = ui_tx_tray.send(UiMsg::TrayCmd(cmd));
        }
    });
    let ui_tx_rpc = ui_tx.clone();
    tokio::spawn(async move {
        while let Some(act) = rpc_act_rx.recv().await {
            let _ = ui_tx_rpc.send(UiMsg::RpcUpdated(act));
        }
    });

    // Forward GStreamer webrtcbin signaling to Socket.IO
    let sock_for_rtc = socket_client.clone();
    tokio::spawn(async move {
        while let Some(sig) = rtc_sig_rx.recv().await {
            match sig {
                RtcSignalOut::Offer { target_socket_id, sdp, stream_meta } => {
                    sock_for_rtc.emit_offer(&target_socket_id, &sdp, &stream_meta).await;
                }
                RtcSignalOut::Answer { target_socket_id, sdp, stream_meta } => {
                    sock_for_rtc.emit_answer(&target_socket_id, &sdp, &stream_meta).await;
                }
                RtcSignalOut::IceCandidate { target_socket_id, candidate, sdp_mline_index } => {
                    sock_for_rtc.emit_ice(&target_socket_id, &candidate, sdp_mline_index).await;
                }
            }
        }
    });

    // Forward Socket.IO events to WebRTC engine + UI
    let rtc_for_sock = Arc::clone(&rtc_engine);
    let ui_tx_sock = ui_tx.clone();
    let sock_for_events = socket_client.clone();
    tokio::spawn(async move {
        while let Some(ev) = sock_rx.recv().await {
            match ev {
                SocketEvent::Connected => {}
                SocketEvent::MessageNew(msg) => {
                    let _ = ui_tx_sock.send(UiMsg::AppendMessage(msg));
                }
                SocketEvent::MentionNew { title, body, channel_id } => {
                    let _ = ui_tx_sock.send(UiMsg::ShowNotch(NotchNotification {
                        kind: NotchKind::Mention,
                        title: format!("{title} mentioned you"),
                        body,
                        target_kind: Some("channel".into()),
                        target_id: Some(channel_id),
                        caller_user_id: None,
                    }));
                }
                SocketEvent::IncomingCall { dm_thread_id, caller_id, caller_name, with_video } => {
                    let _ = ui_tx_sock.send(UiMsg::ShowNotch(NotchNotification {
                        kind: NotchKind::IncomingCall,
                        title: format!("Incoming {}Call • {caller_name}", if with_video { "Video " } else { "" }),
                        body: "Encrypted P2P WebRTC Stage".into(),
                        target_kind: Some("dm".into()),
                        target_id: Some(dm_thread_id),
                        caller_user_id: Some(caller_id),
                    }));
                }
                SocketEvent::VoicePeerJoined { participant, .. } => {
                    let _ = rtc_for_sock.create_peer_pipeline(&participant.socket_id, true);
                }
                SocketEvent::VoicePeerLeft { socket_id, .. } => {
                    rtc_for_sock.cleanup_peer(&socket_id);
                }
                SocketEvent::WebRtcOffer { from_socket_id, sdp } => {
                    let _ = rtc_for_sock.handle_remote_offer(&from_socket_id, &sdp);
                }
                SocketEvent::WebRtcAnswer { from_socket_id, sdp } => {
                    let _ = rtc_for_sock.handle_remote_answer(&from_socket_id, &sdp);
                }
                SocketEvent::WebRtcIce { from_socket_id, candidate, mline_index } => {
                    rtc_for_sock.add_remote_ice(&from_socket_id, &candidate, mline_index);
                }
                SocketEvent::RpcActivity(act) => {
                    let _ = ui_tx_sock.send(UiMsg::RpcUpdated(act));
                }
            }
        }
        drop(sock_for_events);
    });

    // Root Layout with Top HeaderBar & Floating MeowNotchWidget Overlay
    let outer_overlay = Overlay::new();
    let main_vbox = GtkBox::new(Orientation::Vertical, 0);
    main_vbox.add_css_class("meow-void");

    let header_bar = adw::HeaderBar::new();
    let brand_hdr = Label::new(Some("MeowMSG • GTK4 Native"));
    brand_hdr.add_css_class("meow-muted");
    header_bar.pack_start(&brand_hdr);

    let root_stack = Stack::new();
    root_stack.set_vexpand(true);
    main_vbox.append(&header_bar);
    main_vbox.append(&root_stack);
    outer_overlay.set_child(Some(&main_vbox));

    // Notch Overlay
    let state_join = Rc::clone(&state);
    let sock_join = socket_client.clone();
    let state_reply = Rc::clone(&state);
    let notch = MeowNotchWidget::new(
        move |notif| {
            if let (Some(caller), Some(dm_id)) = (notif.caller_user_id.clone(), notif.target_id.clone()) {
                let sock = sock_join.clone();
                let room_id = format!("dm:{dm_id}");
                state_join.borrow_mut().active_room_id = Some(room_id.clone());
                tokio::spawn(async move {
                    sock.emit_json("call:accept", serde_json::json!({ "callerUserId": caller, "dmThreadId": dm_id })).await;
                    sock.join_voice(&room_id, "dm", &dm_id).await;
                });
            }
        },
        move |notif, reply_text| {
            let st = state_reply.borrow();
            let Some(api) = st.api.clone() else { return };
            let target_kind = notif.target_kind.clone().unwrap_or_default();
            let target_id = notif.target_id.clone().unwrap_or_default();
            let identity = st.identity.clone();
            let peer_pub = st
                .dms
                .get(&target_id)
                .and_then(|d| d.peer.as_ref())
                .and_then(|p| p.e2ee_public_key.clone());

            tokio::spawn(async move {
                if target_kind == "dm" {
                    if let (Some(id), Some(pub_k)) = (identity, peer_pub) {
                        if let Ok(env) = encrypt_direct_message(&id, &pub_k, &target_id, &reply_text) {
                            let _ = api
                                .send_dm_message(
                                    &target_id,
                                    "",
                                    true,
                                    Some(&env.ciphertext),
                                    Some(&env.iv),
                                    Some(&env.signature),
                                    Some(&env.sender_key_fingerprint),
                                )
                                .await;
                            return;
                        }
                    }
                    let _ = api.send_dm_message(&target_id, &reply_text, false, None, None, None, None).await;
                } else if target_kind == "channel" {
                    let _ = api.send_channel_message(&target_id, &reply_text).await;
                }
            });
        },
    );
    outer_overlay.add_overlay(&notch.root);

    // --- Auth View ---
    let auth_box = GtkBox::builder()
        .orientation(Orientation::Vertical)
        .halign(Align::Center)
        .valign(Align::Center)
        .spacing(12)
        .width_request(360)
        .build();
    auth_box.add_css_class("meow-elevated");
    auth_box.set_margin_top(24);
    auth_box.set_margin_bottom(24);
    auth_box.set_margin_start(24);
    auth_box.set_margin_end(24);

    let auth_title = Label::new(Some("MeowMSG"));
    auth_title.add_css_class("meow-brand");
    let auth_sub = Label::new(Some("Encrypted Space • Linux Native (Zero WebView)"));
    auth_sub.add_css_class("meow-muted");
    let id_entry = Entry::builder().placeholder_text("Handle, username, or email (@meow#0001)").build();
    let pw_entry = PasswordEntry::builder().placeholder_text("Password").show_peek_icon(true).build();
    let totp_entry = Entry::builder().placeholder_text("2FA TOTP Code (if enabled)").visible(false).build();
    let auth_err = Label::new(None);
    auth_err.set_visible(false);
    let login_btn = Button::with_label("Sign In");
    login_btn.add_css_class("accent-btn");

    auth_box.append(&auth_title);
    auth_box.append(&auth_sub);
    auth_box.append(&id_entry);
    auth_box.append(&pw_entry);
    auth_box.append(&totp_entry);
    auth_box.append(&auth_err);
    auth_box.append(&login_btn);
    root_stack.add_named(&auth_box, Some("auth"));

    // --- Main Authenticated Shell ---
    let shell_hbox = GtkBox::new(Orientation::Horizontal, 0);

    // Server Rail
    let rail_box = GtkBox::builder()
        .orientation(Orientation::Vertical)
        .width_request(72)
        .spacing(8)
        .margin_top(10)
        .margin_start(8)
        .margin_end(8)
        .build();
    let dm_btn = Button::with_label("DM");
    dm_btn.add_css_class("ghost-btn");
    let server_list = ListBox::builder().selection_mode(SelectionMode::Single).build();
    let server_scroll = ScrolledWindow::builder().vexpand(true).child(&server_list).build();
    rail_box.append(&dm_btn);
    rail_box.append(&server_scroll);
    shell_hbox.append(&rail_box);

    // Channel/DM Sidebar + RPC & Voice Dock
    let sidebar_box = GtkBox::builder()
        .orientation(Orientation::Vertical)
        .width_request(250)
        .spacing(8)
        .build();
    sidebar_box.add_css_class("meow-surface");

    let sidebar_title = Label::new(Some("Direct Messages"));
    sidebar_title.set_margin_top(12);
    let channel_list = ListBox::builder().selection_mode(SelectionMode::Single).build();
    let channel_scroll = ScrolledWindow::builder().vexpand(true).child(&channel_list).build();

    let rpc_card = GtkBox::builder()
        .orientation(Orientation::Vertical)
        .spacing(3)
        .margin_start(8)
        .margin_end(8)
        .build();
    rpc_card.add_css_class("meow-elevated");
    let rpc_hdr = Label::new(Some("GAME RICH PRESENCE"));
    rpc_hdr.add_css_class("notch-badge");
    rpc_hdr.set_xalign(0.0);
    let rpc_label = Label::new(Some("Scanning /proc..."));
    rpc_label.add_css_class("meow-muted");
    rpc_label.set_xalign(0.0);
    rpc_card.append(&rpc_hdr);
    rpc_card.append(&rpc_label);

    let dock_box = GtkBox::builder()
        .orientation(Orientation::Horizontal)
        .spacing(6)
        .margin_start(8)
        .margin_end(8)
        .margin_bottom(10)
        .build();
    let mute_btn = Button::with_label("Mic");
    mute_btn.add_css_class("ghost-btn");
    let share_btn = Button::with_label("Share Screen");
    share_btn.add_css_class("accent-btn");
    let leave_btn = Button::with_label("Leave");
    leave_btn.add_css_class("danger-btn");
    leave_btn.set_visible(false);
    dock_box.append(&mute_btn);
    dock_box.append(&share_btn);
    dock_box.append(&leave_btn);

    sidebar_box.append(&sidebar_title);
    sidebar_box.append(&channel_scroll);
    sidebar_box.append(&rpc_card);
    sidebar_box.append(&dock_box);
    shell_hbox.append(&sidebar_box);

    // Chat & PipeWire Stage
    let content_vbox = GtkBox::builder()
        .orientation(Orientation::Vertical)
        .hexpand(true)
        .spacing(8)
        .build();

    let chat_header = GtkBox::builder()
        .orientation(Orientation::Horizontal)
        .margin_start(14)
        .margin_end(14)
        .margin_top(10)
        .spacing(10)
        .build();
    let active_title = Label::new(Some("# general"));
    active_title.set_hexpand(true);
    active_title.set_xalign(0.0);
    let e2ee_badge = Label::new(Some("ECDH P-256 + AES-256-GCM"));
    e2ee_badge.add_css_class("notch-dot-ok");
    e2ee_badge.set_visible(false);
    let join_voice_btn = Button::with_label("Join Voice");
    join_voice_btn.add_css_class("ghost-btn");
    chat_header.append(&active_title);
    chat_header.append(&e2ee_badge);
    chat_header.append(&join_voice_btn);

    let stage_banner = GtkBox::builder()
        .orientation(Orientation::Horizontal)
        .margin_start(14)
        .margin_end(14)
        .spacing(10)
        .visible(false)
        .build();
    stage_banner.add_css_class("meow-stage-banner");
    let stage_label = Label::new(Some("PipeWire DMA-BUF ScreenCast Active"));
    stage_label.set_hexpand(true);
    stage_label.set_xalign(0.0);
    let stop_share_btn = Button::with_label("Stop Share");
    stop_share_btn.add_css_class("danger-btn");
    stage_banner.append(&stage_label);
    stage_banner.append(&stop_share_btn);

    let messages_list = ListBox::builder().selection_mode(SelectionMode::None).build();
    let messages_scroll = ScrolledWindow::builder()
        .vexpand(true)
        .margin_start(14)
        .margin_end(14)
        .child(&messages_list)
        .build();

    let composer_box = GtkBox::builder()
        .orientation(Orientation::Horizontal)
        .spacing(8)
        .margin_start(14)
        .margin_end(14)
        .margin_bottom(12)
        .build();
    let msg_entry = Entry::builder()
        .placeholder_text("Message (E2EE enabled in DMs)...")
        .hexpand(true)
        .build();
    let send_btn = Button::with_label("Send");
    send_btn.add_css_class("accent-btn");
    composer_box.append(&msg_entry);
    composer_box.append(&send_btn);

    content_vbox.append(&chat_header);
    content_vbox.append(&stage_banner);
    content_vbox.append(&messages_scroll);
    content_vbox.append(&composer_box);
    shell_hbox.append(&content_vbox);
    root_stack.add_named(&shell_hbox, Some("shell"));

    // --- Event Wiring ---
    let ui_tx_login = ui_tx.clone();
    let id_login = id_entry.clone();
    let pw_login = pw_entry.clone();
    let totp_login = totp_entry.clone();
    login_btn.connect_clicked(move |_| {
        let ident = id_login.text().to_string();
        let pass = pw_login.text().to_string();
        let totp = totp_login.text().to_string();
        let tx = ui_tx_login.clone();
        tokio::spawn(async move {
            let mut api = MeowApiClient::new(None, None);
            let totp_opt = if totp.trim().is_empty() { None } else { Some(totp.as_str()) };
            match api.login(&ident, &pass, totp_opt).await {
                LoginOutcome::Authenticated { user, .. } => {
                    let _ = tx.send(UiMsg::Authenticated { user, api });
                }
                LoginOutcome::Requires2fa(msg) => {
                    let _ = tx.send(UiMsg::AuthNeeds2fa(msg));
                }
                LoginOutcome::Error(err) => {
                    let _ = tx.send(UiMsg::AuthError(err));
                }
            }
        });
    });

    // Try restoring persisted session
    let ui_tx_boot = ui_tx.clone();
    tokio::spawn(async move {
        let saved = load_session();
        if let Some(tok) = saved.session_token {
            let api = MeowApiClient::new(Some(tok), saved.rpc_token);
            if let Ok(user) = api.fetch_me().await {
                let _ = ui_tx_boot.send(UiMsg::Authenticated { user, api });
            }
        }
    });

    // DM button
    let state_dm = Rc::clone(&state);
    let ui_tx_dm = ui_tx.clone();
    dm_btn.connect_clicked(move |_| {
        let items: Vec<(String, String, String)> = state_dm
            .borrow()
            .dms
            .values()
            .map(|d| (d.id.clone(), "dm".to_string(), format!("@ {}", d.name)))
            .collect();
        let _ = ui_tx_dm.send(UiMsg::ChannelsLoaded {
            title: "Direct Messages".to_string(),
            items,
        });
    });

    // Server selection
    let state_srv = Rc::clone(&state);
    let ui_tx_srv = ui_tx.clone();
    let servers_store: Rc<RefCell<Vec<ServerSummary>>> = Rc::new(RefCell::new(Vec::new()));
    let servers_for_sel = Rc::clone(&servers_store);
    server_list.connect_row_selected(move |_, row| {
        let Some(row) = row else { return };
        let idx = row.index() as usize;
        let Some(srv) = servers_for_sel.borrow().get(idx).cloned() else { return };
        let Some(api) = state_srv.borrow().api.clone() else { return };
        let tx = ui_tx_srv.clone();
        tokio::spawn(async move {
            if let Ok(detail) = api.fetch_server_detail(&srv.id).await {
                let items = detail
                    .channels
                    .into_iter()
                    .map(|c| {
                        let prefix = if c.r#type == "voice" { "🔊 " } else { "# " };
                        (c.id, "channel".to_string(), format!("{prefix}{}", c.name))
                    })
                    .collect();
                let _ = tx.send(UiMsg::ChannelsLoaded {
                    title: detail.name,
                    items,
                });
            }
        });
    });

    // Channel/DM selection
    let channel_store: Rc<RefCell<Vec<(String, String, String)>>> = Rc::new(RefCell::new(Vec::new()));
    let ch_for_sel = Rc::clone(&channel_store);
    let state_ch = Rc::clone(&state);
    let sock_ch = socket_client.clone();
    let ui_tx_ch = ui_tx.clone();
    let active_title_sel = active_title.clone();
    let e2ee_badge_sel = e2ee_badge.clone();
    channel_list.connect_row_selected(move |_, row| {
        let Some(row) = row else { return };
        let idx = row.index() as usize;
        let Some((id, kind, label)) = ch_for_sel.borrow().get(idx).cloned() else { return };
        {
            let mut st = state_ch.borrow_mut();
            st.active_id = Some(id.clone());
            st.active_kind = Some(kind.clone());
        }
        active_title_sel.set_text(&label);
        e2ee_badge_sel.set_visible(kind == "dm");

        let Some(api) = state_ch.borrow().api.clone() else { return };
        let sock = sock_ch.clone();
        let tx = ui_tx_ch.clone();
        tokio::spawn(async move {
            sock.join_room(&kind, &id).await;
            let msgs = if kind == "dm" {
                api.fetch_dm_messages(&id).await.unwrap_or_default()
            } else {
                api.fetch_channel_messages(&id).await.unwrap_or_default()
            };
            let _ = tx.send(UiMsg::MessagesLoaded(msgs));
        });
    });

    // Send message
    let send_handler = {
        let state_send = Rc::clone(&state);
        let entry = msg_entry.clone();
        move || {
            let text = entry.text().to_string();
            if text.trim().is_empty() {
                return;
            }
            entry.set_text("");
            let st = state_send.borrow();
            let (Some(api), Some(kind), Some(id)) = (st.api.clone(), st.active_kind.clone(), st.active_id.clone()) else {
                return;
            };
            let identity = st.identity.clone();
            let peer_pub = st
                .dms
                .get(&id)
                .and_then(|d| d.peer.as_ref())
                .and_then(|p| p.e2ee_public_key.clone());
            let clean = text.trim().to_string();
            tokio::spawn(async move {
                if kind == "dm" {
                    if let (Some(ident), Some(pub_k)) = (identity, peer_pub) {
                        if let Ok(env) = encrypt_direct_message(&ident, &pub_k, &id, &clean) {
                            let _ = api
                                .send_dm_message(
                                    &id,
                                    "",
                                    true,
                                    Some(&env.ciphertext),
                                    Some(&env.iv),
                                    Some(&env.signature),
                                    Some(&env.sender_key_fingerprint),
                                )
                                .await;
                            return;
                        }
                    }
                    let _ = api.send_dm_message(&id, &clean, false, None, None, None, None).await;
                } else {
                    let _ = api.send_channel_message(&id, &clean).await;
                }
            });
        }
    };
    let send_click = send_handler.clone();
    send_btn.connect_clicked(move |_| send_click());
    msg_entry.connect_activate(move |_| send_handler());

    // Voice & PipeWire ScreenCast
    let state_voice = Rc::clone(&state);
    let sock_voice = socket_client.clone();
    let leave_btn_v = leave_btn.clone();
    join_voice_btn.connect_clicked(move |_| {
        let mut st = state_voice.borrow_mut();
        let (Some(kind), Some(id)) = (st.active_kind.clone(), st.active_id.clone()) else { return };
        let room_id = format!("{kind}:{id}");
        st.active_room_id = Some(room_id.clone());
        leave_btn_v.set_visible(true);
        let sock = sock_voice.clone();
        tokio::spawn(async move {
            sock.join_voice(&room_id, &kind, &id).await;
        });
    });

    let state_leave = Rc::clone(&state);
    let sock_leave = socket_client.clone();
    let rtc_leave = Arc::clone(&rtc_engine);
    let leave_btn_l = leave_btn.clone();
    let stage_banner_l = stage_banner.clone();
    leave_btn.connect_clicked(move |_| {
        let mut st = state_leave.borrow_mut();
        st.active_room_id = None;
        st.screen_sharing = false;
        leave_btn_l.set_visible(false);
        stage_banner_l.set_visible(false);
        rtc_leave.stop_all();
        let sock = sock_leave.clone();
        tokio::spawn(async move {
            sock.leave_voice().await;
        });
    });

    let state_mute = Rc::clone(&state);
    let sock_mute = socket_client.clone();
    let tray_mute = tray_handle.clone();
    let mute_btn_c = mute_btn.clone();
    mute_btn.connect_clicked(move |_| {
        let mut st = state_mute.borrow_mut();
        st.muted = !st.muted;
        let muted = st.muted;
        let ss = st.screen_sharing;
        mute_btn_c.set_label(if muted { "Unmute" } else { "Mic" });
        tray_mute.update(|t| t.muted = muted);
        let sock = sock_mute.clone();
        tokio::spawn(async move {
            sock.emit_voice_state(muted, ss).await;
        });
    });

    let rtc_share = Arc::clone(&rtc_engine);
    let ui_tx_share = ui_tx.clone();
    let state_share = Rc::clone(&state);
    let sock_share = socket_client.clone();
    share_btn.connect_clicked(move |_| {
        let rtc = Arc::clone(&rtc_share);
        let tx = ui_tx_share.clone();
        let sock = sock_share.clone();
        let (kind, id, room_opt) = {
            let st = state_share.borrow();
            (st.active_kind.clone(), st.active_id.clone(), st.active_room_id.clone())
        };
        tokio::spawn(async move {
            if room_opt.is_none() {
                if let (Some(k), Some(target_id)) = (kind, id) {
                    let rid = format!("{k}:{target_id}");
                    sock.join_voice(&rid, &k, &target_id).await;
                }
            }
            match start_portal_screencast().await {
                Ok(session) => {
                    let node_id = session.node_id;
                    rtc.set_screencast(Some(session));
                    let enc = rtc.encoder_label.lock().map(|g| g.clone()).unwrap_or_else(|_| "x264enc".into());
                    sock.emit_voice_state(false, true).await;
                    let _ = tx.send(UiMsg::PipeWireStarted { node_id, encoder: enc });
                }
                Err(err) => {
                    let _ = tx.send(UiMsg::PipeWireError(err));
                }
            }
        });
    });

    let rtc_stop = Arc::clone(&rtc_engine);
    let sock_stop = socket_client.clone();
    let tray_stop = tray_handle.clone();
    let state_stop = Rc::clone(&state);
    let stage_banner_s = stage_banner.clone();
    let notch_stop = notch.clone();
    stop_share_btn.connect_clicked(move |_| {
        rtc_stop.stop_all();
        state_stop.borrow_mut().screen_sharing = false;
        stage_banner_s.set_visible(false);
        tray_stop.update(|t| t.screen_sharing = false);
        notch_stop.set_pipewire_status("MeowMSG • E2EE + PipeWire Ready", "P-256", false);
        let sock = sock_stop.clone();
        tokio::spawn(async move {
            sock.emit_voice_state(false, false).await;
        });
    });

    // Main UI Message Pump (polls unbounded mpsc safely on GTK main thread)
    let app_clone = app.clone();
    let win_clone = window.clone();
    let state_ui = Rc::clone(&state);
    let api_slot_ui = Arc::clone(&api_slot);
    let sock_ui = socket_client.clone();
    let rtc_ui = Arc::clone(&rtc_engine);
    let tray_ui = tray_handle.clone();
    let servers_store_ui = Rc::clone(&servers_store);
    let channel_store_ui = Rc::clone(&channel_store);
    let notch_ui = notch.clone();

    gtk4::glib::timeout_add_local(Duration::from_millis(30), move || {
        while let Ok(msg) = ui_rx.try_recv() {
            match msg {
                UiMsg::Authenticated { user, api } => {
                    let synced = crate::e2ee::sync_or_ensure_identity(
                        &user.id,
                        user.e2ee_account_vault.as_deref(),
                        user.e2ee_key_fingerprint.as_deref(),
                    )
                    .ok();
                    let ident = synced.as_ref().map(|(b, _)| b.clone());
                    let vault_to_upload = synced.and_then(|(_, v)| v);
                    let expected_fp = user.e2ee_key_fingerprint.clone();
                    {
                        let mut st = state_ui.borrow_mut();
                        st.user = Some(user.clone());
                        st.api = Some(api.clone());
                        st.identity = ident.clone();
                    }
                    root_stack.set_visible_child_name("shell");
                    let slot = Arc::clone(&api_slot_ui);
                    let sock = sock_ui.clone();
                    let stx = sock_tx.clone();
                    let utx = ui_tx.clone();
                    tokio::spawn(async move {
                        *slot.lock().await = Some(api.clone());
                        if let Some(ref id) = ident {
                            if vault_to_upload.is_some() || expected_fp.as_deref() != Some(id.fingerprint.as_str()) {
                                let _ = api
                                    .publish_e2ee_keys(
                                        &id.ecdh_public_spki_b64,
                                        &id.ecdsa_public_spki_b64,
                                        &id.fingerprint,
                                        vault_to_upload.as_deref(),
                                    )
                                    .await;
                            }
                        }
                        if let Some(ref tok) = api.session_token {
                            let _ = sock.connect(tok, stx).await;
                        }
                        if let Ok(srvs) = api.fetch_servers().await {
                            let _ = utx.send(UiMsg::ServersLoaded(srvs));
                        }
                        if let Ok(dms) = api.fetch_dms().await {
                            let _ = utx.send(UiMsg::DmsLoaded(dms));
                        }
                    });
                }
                UiMsg::AuthNeeds2fa(m) => {
                    totp_entry.set_visible(true);
                    auth_err.set_text(&m);
                    auth_err.set_visible(true);
                }
                UiMsg::AuthError(e) => {
                    auth_err.set_text(&e);
                    auth_err.set_visible(true);
                }
                UiMsg::ServersLoaded(srvs) => {
                    while let Some(child) = server_list.first_child() {
                        server_list.remove(&child);
                    }
                    *servers_store_ui.borrow_mut() = srvs.clone();
                    for s in srvs {
                        let lbl = Label::new(Some(&s.name.chars().take(4).collect::<String>()));
                        lbl.set_margin_top(8);
                        lbl.set_margin_bottom(8);
                        let row = ListBoxRow::new();
                        row.set_child(Some(&lbl));
                        server_list.append(&row);
                    }
                }
                UiMsg::DmsLoaded(dms) => {
                    let mut map = HashMap::new();
                    let mut items = Vec::new();
                    for d in dms {
                        items.push((d.id.clone(), "dm".to_string(), format!("@ {}", d.name)));
                        map.insert(d.id.clone(), d);
                    }
                    state_ui.borrow_mut().dms = map;
                    *channel_store_ui.borrow_mut() = items.clone();
                    sidebar_title.set_text("Direct Messages");
                    populate_channels(&channel_list, &items);
                }
                UiMsg::ChannelsLoaded { title, items } => {
                    sidebar_title.set_text(&title);
                    *channel_store_ui.borrow_mut() = items.clone();
                    populate_channels(&channel_list, &items);
                }
                UiMsg::MessagesLoaded(msgs) => {
                    while let Some(child) = messages_list.first_child() {
                        messages_list.remove(&child);
                    }
                    let st = state_ui.borrow();
                    for m in msgs {
                        append_message_row(&messages_list, &m, &st);
                    }
                }
                UiMsg::AppendMessage(m) => {
                    let st = state_ui.borrow();
                    let matches = match (st.active_kind.as_deref(), st.active_id.as_deref()) {
                        (Some("dm"), Some(id)) => m.dm_thread_id.as_deref() == Some(id),
                        (Some("channel"), Some(id)) => m.channel_id.as_deref() == Some(id),
                        _ => false,
                    };
                    if matches {
                        append_message_row(&messages_list, &m, &st);
                    } else if let Some(dm_id) = m.dm_thread_id.clone() {
                        let my_id = st.user.as_ref().map(|u| u.id.as_str()).unwrap_or("");
                        if m.author_id != my_id {
                            let author = m.author.as_ref().map(|a| a.display_name.clone()).unwrap_or_else(|| "DM".into());
                            let preview = resolve_message_text(&m, &st).0;
                            notch_ui.show(NotchNotification {
                                kind: NotchKind::DirectMessage,
                                title: author,
                                body: preview,
                                target_kind: Some("dm".into()),
                                target_id: Some(dm_id),
                                caller_user_id: None,
                            });
                        }
                    }
                }
                UiMsg::ShowNotch(n) => notch_ui.show(n),
                UiMsg::PipeWireStarted { node_id, encoder } => {
                    state_ui.borrow_mut().screen_sharing = true;
                    tray_ui.update(|t| t.screen_sharing = true);
                    stage_label.set_text(&format!("LIVE PipeWire Node {node_id} • Encoder: {encoder} (DMA-BUF)"));
                    stage_banner.set_visible(true);
                    leave_btn.set_visible(true);
                    notch_ui.set_pipewire_status(&format!("PipeWire Live • {encoder}"), "LIVE", true);
                }
                UiMsg::PipeWireError(err) => {
                    notch_ui.show(NotchNotification {
                        kind: NotchKind::ScreenShareLive,
                        title: "PipeWire Portal".into(),
                        body: err,
                        target_kind: None,
                        target_id: None,
                        caller_user_id: None,
                    });
                }
                UiMsg::RpcUpdated(act) => {
                    if let Some(a) = act {
                        rpc_label.set_text(&format!("Playing {}", a.game_name));
                    } else {
                        rpc_label.set_text("Scanning /proc...");
                    }
                }
                UiMsg::TrayCmd(cmd) => match cmd {
                    TrayCommand::OpenWindow => win_clone.present(),
                    TrayCommand::ToggleMute => {
                        let mut st = state_ui.borrow_mut();
                        st.muted = !st.muted;
                        mute_btn.set_label(if st.muted { "Unmute" } else { "Mic" });
                    }
                    TrayCommand::StopScreenShare => {
                        rtc_ui.stop_all();
                        state_ui.borrow_mut().screen_sharing = false;
                        stage_banner.set_visible(false);
                        notch_ui.set_pipewire_status("MeowMSG • E2EE + PipeWire Ready", "P-256", false);
                    }
                    TrayCommand::Quit => {
                        rtc_ui.stop_all();
                        app_clone.quit();
                    }
                },
            }
        }
        gtk4::glib::ControlFlow::Continue
    });

    window.set_content(Some(&outer_overlay));
    window.present();
}

fn populate_channels(list: &ListBox, items: &[(String, String, String)]) {
    while let Some(child) = list.first_child() {
        list.remove(&child);
    }
    for (_, _, label) in items {
        let lbl = Label::new(Some(label));
        lbl.set_xalign(0.0);
        lbl.set_margin_top(6);
        lbl.set_margin_bottom(6);
        lbl.set_margin_start(8);
        let row = ListBoxRow::new();
        row.set_child(Some(&lbl));
        list.append(&row);
    }
}

fn resolve_message_text(m: &MessageRecord, st: &AppState) -> (String, &'static str) {
    if m.is_encrypted {
        if let (Some(ct), Some(iv), Some(dm_id), Some(ident)) = (&m.ciphertext, &m.iv, &m.dm_thread_id, &st.identity) {
            if let Some(peer_pub) = st
                .dms
                .get(dm_id)
                .and_then(|d| d.peer.as_ref())
                .and_then(|p| p.e2ee_public_key.as_deref())
            {
                let sign_pub = m
                    .author
                    .as_ref()
                    .and_then(|a| a.e2ee_signing_public_key.as_deref())
                    .or_else(|| {
                        st.dms
                            .get(dm_id)
                            .and_then(|d| d.peer.as_ref())
                            .and_then(|p| p.e2ee_signing_public_key.as_deref())
                    });
                if let Ok((pt, verified)) = decrypt_direct_message(ident, peer_pub, dm_id, ct, iv, m.signature.as_deref(), sign_pub) {
                    return (pt, if verified { "E2EE Verified" } else { "E2EE" });
                }
                return ("[Encrypted message — key mismatch]".into(), "E2EE Locked");
            }
        }
    }
    (m.content.clone(), "")
}

fn append_message_row(list: &ListBox, m: &MessageRecord, st: &AppState) {
    let (body, badge) = resolve_message_text(m, st);
    let author = m.author.as_ref().map(|a| a.display_name.as_str()).unwrap_or("User");

    let card = GtkBox::new(Orientation::Vertical, 3);
    card.add_css_class("meow-msg-card");

    let hdr = GtkBox::new(Orientation::Horizontal, 8);
    let author_lbl = Label::new(Some(author));
    author_lbl.add_css_class("notch-badge");
    hdr.append(&author_lbl);
    if !badge.is_empty() {
        let b_lbl = Label::new(Some(badge));
        b_lbl.add_css_class("notch-dot-ok");
        hdr.append(&b_lbl);
    }

    let body_lbl = Label::new(Some(&body));
    body_lbl.set_wrap(true);
    body_lbl.set_xalign(0.0);

    card.append(&hdr);
    card.append(&body_lbl);
    list.append(&card);
}
