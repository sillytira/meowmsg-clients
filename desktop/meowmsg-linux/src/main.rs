mod api;
mod e2ee;
mod models;
mod portal_screencast;
mod socket;
mod tray;
mod ui;
mod webrtc_gst;

use libadwaita as adw;
use libadwaita::prelude::*;

fn main() {
    let rt = tokio::runtime::Builder::new_multi_thread()
        .enable_all()
        .build()
        .expect("Failed to start Tokio runtime");
    let _guard = rt.enter();

    let app = adw::Application::builder()
        .application_id("cat.tira.meowmsg")
        .build();

    app.connect_activate(|app| {
        ui::shell::build_ui(app);
    });

    app.run();
}
