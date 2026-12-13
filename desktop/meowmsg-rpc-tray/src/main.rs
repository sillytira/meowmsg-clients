#![cfg_attr(not(debug_assertions), windows_subsystem = "windows")]

use std::sync::{
    atomic::{AtomicBool, Ordering},
    mpsc::{self, Receiver},
    Arc, Mutex,
};
use std::thread;

use eframe::egui;
use tray_icon::{
    menu::{Menu, MenuEvent, MenuItem, PredefinedMenuItem},
    Icon, TrayIcon, TrayIconBuilder,
};

mod api;
mod rpc;

use api::{
    load_persisted_session, save_persisted_session, AuthUser, LoginOutcome, MeowRpcApi,
    PersistedRpcSession,
};
use rpc::{spawn_rpc_engine, RpcState};

#[derive(Debug, Clone)]
enum TrayAction {
    ShowWindow,
    ToggleRpc,
    Quit,
}

#[derive(Debug)]
enum AuthBgMsg {
    Success(LoginOutcome),
    Restored(Result<AuthUser, String>),
}

fn generate_tray_icon_rgba() -> Icon {
    let size = 32usize;
    let mut rgba = vec![0u8; size * size * 4];
    for y in 0..size {
        for x in 0..size {
            let idx = (y * size + x) * 4;
            let dx = (x as f32) - 15.5;
            let dy = (y as f32) - 15.5;
            let in_box = dx.abs() <= 14.0 && dy.abs() <= 14.0 && (dx.abs() + dy.abs() <= 23.0);
            if !in_box {
                continue;
            }
            // Warm amber MeowMSG emblem on dark charcoal badge
            let is_ear_left = x >= 6 && x <= 12 && y >= 6 && y <= 14 && ((x - 6) + (y - 6) <= 10);
            let is_ear_right = x >= 19 && x <= 25 && y >= 6 && y <= 14 && ((25 - x) + (y - 6) <= 10);
            let in_face = dx * dx + (dy - 2.0) * (dy - 2.0) <= 64.0;
            if is_ear_left || is_ear_right || in_face {
                rgba[idx] = 255;
                rgba[idx + 1] = 176;
                rgba[idx + 2] = 103;
                rgba[idx + 3] = 255;
            } else {
                rgba[idx] = 22;
                rgba[idx + 1] = 23;
                rgba[idx + 2] = 28;
                rgba[idx + 3] = 255;
            }
        }
    }
    Icon::from_rgba(rgba, size as u32, size as u32).expect("valid tray icon rgba")
}

struct RpcTrayApp {
    persisted: PersistedRpcSession,
    api_slot: Arc<Mutex<Option<MeowRpcApi>>>,
    rpc_state: Arc<Mutex<RpcState>>,
    stop_flag: Arc<AtomicBool>,
    tray_rx: Receiver<TrayAction>,
    _tray_icon: TrayIcon,
    auth_rx: Option<Receiver<AuthBgMsg>>,

    // Login screen fields (no server endpoint editing)
    identifier: String,
    password: String,
    totp_code: String,
    needs_2fa: bool,
    login_busy: bool,
    login_error: String,
    current_user: Option<AuthUser>,
    is_visible: bool,
    force_quit: bool,
}

impl RpcTrayApp {
    fn new(
        ctx_slot: Arc<Mutex<Option<egui::Context>>>,
        cc: &eframe::CreationContext<'_>,
        tray_rx: Receiver<TrayAction>,
        tray_icon: TrayIcon,
    ) -> Self {
        if let Ok(mut guard) = ctx_slot.lock() {
            *guard = Some(cc.egui_ctx.clone());
        }

        let mut visuals = egui::Visuals::dark();
        visuals.panel_fill = egui::Color32::from_rgb(17, 18, 22);
        visuals.window_fill = egui::Color32::from_rgb(24, 25, 31);
        cc.egui_ctx.set_visuals(visuals);

        let persisted = load_persisted_session();
        let api_slot = Arc::new(Mutex::new(None));
        let rpc_state = Arc::new(Mutex::new(RpcState {
            enabled: persisted.auto_rpc_enabled,
            ..Default::default()
        }));
        let stop_flag = Arc::new(AtomicBool::new(false));
        spawn_rpc_engine(
            Arc::clone(&api_slot),
            Arc::clone(&rpc_state),
            Arc::clone(&stop_flag),
        );

        let mut app = Self {
            persisted: persisted.clone(),
            api_slot,
            rpc_state,
            stop_flag,
            tray_rx,
            _tray_icon: tray_icon,
            auth_rx: None,
            identifier: String::new(),
            password: String::new(),
            totp_code: String::new(),
            needs_2fa: false,
            login_busy: false,
            login_error: String::new(),
            current_user: None,
            is_visible: true,
            force_quit: false,
        };

        if persisted.session_token.is_some() || persisted.rpc_token.is_some() {
            let api = MeowRpcApi::new(
                persisted.session_token.clone(),
                persisted.rpc_token.clone(),
            );
            if let Ok(mut g) = app.api_slot.lock() {
                *g = Some(api.clone());
            }
            app.login_busy = true;
            let (tx, rx) = mpsc::channel();
            app.auth_rx = Some(rx);
            let ctx_clone = cc.egui_ctx.clone();
            thread::spawn(move || {
                let res = api.fetch_me();
                let _ = tx.send(AuthBgMsg::Restored(res));
                ctx_clone.request_repaint();
            });
        }

        app
    }

    fn start_login(&mut self, ctx: &egui::Context) {
        if self.identifier.trim().is_empty() || self.password.is_empty() {
            self.login_error = "Please enter your email or handle and password.".to_string();
            return;
        }
        self.login_busy = true;
        self.login_error.clear();

        let id = self.identifier.clone();
        let pw = self.password.clone();
        let totp = if self.totp_code.trim().is_empty() {
            None
        } else {
            Some(self.totp_code.clone())
        };

        let (tx, rx) = mpsc::channel();
        self.auth_rx = Some(rx);
        let ctx_clone = ctx.clone();

        thread::spawn(move || {
            let api = MeowRpcApi::new(None, None);
            let outcome = api.login(&id, &pw, totp.as_deref(), None);
            let _ = tx.send(AuthBgMsg::Success(outcome));
            ctx_clone.request_repaint();
        });
    }

    fn sign_out(&mut self) {
        let old_api = self.api_slot.lock().ok().and_then(|mut g| g.take());
        if let Some(api) = old_api {
            thread::spawn(move || {
                let _ = api.clear_rpc_heartbeat();
            });
        }
        if let Ok(mut st) = self.rpc_state.lock() {
            st.detected_game_name = None;
            st.detected_executable = None;
            st.active_activity = None;
            st.manual_game_id = None;
        }
        self.current_user = None;
        self.persisted.session_token = None;
        self.persisted.rpc_token = None;
        save_persisted_session(&self.persisted);
        self.password.clear();
        self.totp_code.clear();
        self.needs_2fa = false;
        self.login_error.clear();
    }
}

impl Drop for RpcTrayApp {
    fn drop(&mut self) {
        self.stop_flag.store(true, Ordering::Relaxed);
    }
}

impl eframe::App for RpcTrayApp {
    fn update(&mut self, ctx: &egui::Context, _frame: &mut eframe::Frame) {
        if ctx.input(|i| i.viewport().close_requested()) && !self.force_quit {
            ctx.send_viewport_cmd(egui::ViewportCommand::CancelClose);
            self.is_visible = false;
            ctx.send_viewport_cmd(egui::ViewportCommand::Visible(false));
        }

        while let Ok(action) = self.tray_rx.try_recv() {
            match action {
                TrayAction::ShowWindow => {
                    self.is_visible = true;
                    ctx.send_viewport_cmd(egui::ViewportCommand::Visible(true));
                    ctx.send_viewport_cmd(egui::ViewportCommand::Focus);
                }
                TrayAction::ToggleRpc => {
                    self.persisted.auto_rpc_enabled = !self.persisted.auto_rpc_enabled;
                    save_persisted_session(&self.persisted);
                    if let Ok(mut st) = self.rpc_state.lock() {
                        st.enabled = self.persisted.auto_rpc_enabled;
                    }
                }
                TrayAction::Quit => {
                    self.force_quit = true;
                    self.stop_flag.store(true, Ordering::Relaxed);
                    ctx.send_viewport_cmd(egui::ViewportCommand::Close);
                }
            }
        }

        if let Some(rx) = &self.auth_rx {
            if let Ok(msg) = rx.try_recv() {
                self.login_busy = false;
                self.auth_rx = None;
                match msg {
                    AuthBgMsg::Success(outcome) => match outcome {
                        LoginOutcome::Authenticated {
                            user,
                            session_token,
                            rpc_token,
                        } => {
                            self.persisted.session_token = if session_token.is_empty() {
                                None
                            } else {
                                Some(session_token.clone())
                            };
                            self.persisted.rpc_token = rpc_token.clone();
                            save_persisted_session(&self.persisted);
                            let api = MeowRpcApi::new(
                                self.persisted.session_token.clone(),
                                self.persisted.rpc_token.clone(),
                            );
                            if let Ok(mut g) = self.api_slot.lock() {
                                *g = Some(api);
                            }
                            self.current_user = Some(user);
                            self.password.clear();
                            self.totp_code.clear();
                            self.needs_2fa = false;
                            self.login_error.clear();
                        }
                        LoginOutcome::Requires2fa { message } => {
                            self.needs_2fa = true;
                            self.login_error = message;
                        }
                        LoginOutcome::Error(err) => {
                            self.login_error = err;
                        }
                    },
                    AuthBgMsg::Restored(res) => match res {
                        Ok(user) => {
                            self.current_user = Some(user);
                            self.login_error.clear();
                        }
                        Err(_) => {
                            self.persisted.session_token = None;
                            self.persisted.rpc_token = None;
                            save_persisted_session(&self.persisted);
                            if let Ok(mut g) = self.api_slot.lock() {
                                *g = None;
                            }
                        }
                    },
                }
            }
        }

        egui::CentralPanel::default().show(ctx, |ui| {
            ui.add_space(6.0);
            ui.heading(egui::RichText::new("MeowMSG RPC Companion").color(egui::Color32::from_rgb(255, 176, 103)));
            ui.label(
                egui::RichText::new("System tray game detection & Rich Presence tracker")
                    .size(12.0)
                    .color(egui::Color32::from_rgb(156, 163, 175)),
            );
            ui.add_space(10.0);
            ui.separator();
            ui.add_space(10.0);

            if let Some(user) = self.current_user.clone() {
                ui.group(|ui| {
                    ui.set_width(ui.available_width());
                    ui.horizontal(|ui| {
                        ui.vertical(|ui| {
                            ui.strong(&user.display_name);
                            ui.label(
                                egui::RichText::new(format!("@{}", user.handle))
                                    .size(11.5)
                                    .color(egui::Color32::from_rgb(156, 163, 175)),
                            );
                        });
                        ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
                            if ui.button("Sign Out").clicked() {
                                self.sign_out();
                            }
                            if ui.button("Minimize to Tray").clicked() {
                                self.is_visible = false;
                                ctx.send_viewport_cmd(egui::ViewportCommand::Visible(false));
                            }
                        });
                    });
                });

                ui.add_space(10.0);

                if let Ok(mut st) = self.rpc_state.lock() {
                    let mut enabled = st.enabled;
                    if ui
                        .checkbox(&mut enabled, "Enable Automatic PC Game RPC Detection")
                        .changed()
                    {
                        st.enabled = enabled;
                        self.persisted.auto_rpc_enabled = enabled;
                        save_persisted_session(&self.persisted);
                    }

                    ui.add_space(6.0);
                    ui.group(|ui| {
                        ui.set_width(ui.available_width());
                        if let Some(act) = &st.active_activity {
                            ui.label(
                                egui::RichText::new(format!("Playing: {}", act.game_name))
                                    .strong()
                                    .color(egui::Color32::from_rgb(99, 217, 151)),
                            );
                            if !act.details.is_empty() {
                                ui.label(egui::RichText::new(&act.details).size(12.0));
                            }
                            if let Some(exe) = &st.detected_executable {
                                ui.label(
                                    egui::RichText::new(format!("Detected executable: {exe}"))
                                        .size(11.0)
                                        .color(egui::Color32::from_rgb(156, 163, 175)),
                                );
                            }
                        } else if st.enabled {
                            ui.label(
                                egui::RichText::new("Scanning running processes for MeowMSG games...")
                                    .size(12.5)
                                    .color(egui::Color32::from_rgb(203, 213, 225)),
                            );
                        } else {
                            ui.label(
                                egui::RichText::new("RPC sharing is paused.")
                                    .size(12.5)
                                    .color(egui::Color32::from_rgb(156, 163, 175)),
                            );
                        }
                        if let Some(err) = &st.last_error {
                            ui.add_space(4.0);
                            ui.label(
                                egui::RichText::new(format!("Sync warning: {err}"))
                                    .size(11.0)
                                    .color(egui::Color32::from_rgb(248, 113, 113)),
                            );
                        }
                    });

                    ui.add_space(8.0);
                    ui.horizontal(|ui| {
                        ui.label("Details:");
                        ui.text_edit_singleline(&mut st.custom_details);
                    });
                    ui.horizontal(|ui| {
                        ui.label("State:  ");
                        ui.text_edit_singleline(&mut st.custom_state);
                    });
                }

                ui.add_space(10.0);
                ui.label(
                    egui::RichText::new(
                        "Tip: Closing this window keeps MeowMSG RPC running in your system tray.",
                    )
                    .size(11.0)
                    .color(egui::Color32::from_rgb(148, 163, 184)),
                );
            } else {
                ui.label(egui::RichText::new("Sign in to your MeowMSG account").strong());
                ui.add_space(6.0);

                ui.label("Email or Handle");
                ui.add_sized(
                    [ui.available_width(), 28.0],
                    egui::TextEdit::singleline(&mut self.identifier).hint_text("you@example.com"),
                );
                ui.add_space(6.0);

                ui.label("Password");
                let pw_resp = ui.add_sized(
                    [ui.available_width(), 28.0],
                    egui::TextEdit::singleline(&mut self.password).password(true),
                );
                let enter_pressed = pw_resp.lost_focus() && ui.input(|i| i.key_pressed(egui::Key::Enter));

                if self.needs_2fa {
                    ui.add_space(6.0);
                    ui.label("2FA / Recovery Code");
                    ui.add_sized(
                        [ui.available_width(), 28.0],
                        egui::TextEdit::singleline(&mut self.totp_code).hint_text("123456"),
                    );
                }

                if !self.login_error.is_empty() {
                    ui.add_space(6.0);
                    ui.label(
                        egui::RichText::new(&self.login_error)
                            .size(12.0)
                            .color(egui::Color32::from_rgb(248, 113, 113)),
                    );
                }

                ui.add_space(12.0);
                let clicked = ui
                    .add_enabled(
                        !self.login_busy,
                        egui::Button::new(if self.login_busy { "Signing in..." } else { "Sign In" })
                            .min_size(egui::vec2(ui.available_width(), 34.0)),
                    )
                    .clicked();
                if (clicked || enter_pressed) && !self.login_busy {
                    self.start_login(ctx);
                }
            }
        });

        ctx.request_repaint_after(std::time::Duration::from_secs(2));
    }
}

fn main() -> eframe::Result<()> {
    let tray_menu = Menu::new();
    let show_item = MenuItem::new("Open MeowMSG RPC", true, None);
    let toggle_item = MenuItem::new("Pause / Resume RPC", true, None);
    let quit_item = MenuItem::new("Quit", true, None);
    let _ = tray_menu.append(&show_item);
    let _ = tray_menu.append(&toggle_item);
    let _ = tray_menu.append(&PredefinedMenuItem::separator());
    let _ = tray_menu.append(&quit_item);

    let tray_icon = TrayIconBuilder::new()
        .with_menu(Box::new(tray_menu))
        .with_tooltip("MeowMSG RPC Companion")
        .with_icon(generate_tray_icon_rgba())
        .build()
        .expect("Failed to create tray icon");

    let (tx, rx) = mpsc::channel();
    let ctx_slot: Arc<Mutex<Option<egui::Context>>> = Arc::new(Mutex::new(None));
    let ctx_for_tray = Arc::clone(&ctx_slot);

    let show_id = show_item.id().clone();
    let toggle_id = toggle_item.id().clone();
    let quit_id = quit_item.id().clone();

    thread::spawn(move || {
        let menu_rx = MenuEvent::receiver();
        while let Ok(event) = menu_rx.recv() {
            let mut should_break = false;
            if event.id == show_id {
                let _ = tx.send(TrayAction::ShowWindow);
            } else if event.id == toggle_id {
                let _ = tx.send(TrayAction::ToggleRpc);
            } else if event.id == quit_id {
                let _ = tx.send(TrayAction::Quit);
                should_break = true;
            }
            if let Ok(guard) = ctx_for_tray.lock() {
                if let Some(c) = guard.as_ref() {
                    c.request_repaint();
                }
            }
            if should_break {
                break;
            }
        }
    });

    let options = eframe::NativeOptions {
        viewport: egui::ViewportBuilder::default()
            .with_inner_size([380.0, 420.0])
            .with_min_inner_size([340.0, 360.0])
            .with_resizable(false),
        ..Default::default()
    };

    eframe::run_native(
        "MeowMSG RPC Companion",
        options,
        Box::new(move |cc| Ok(Box::new(RpcTrayApp::new(ctx_slot, cc, rx, tray_icon)))),
    )
}
