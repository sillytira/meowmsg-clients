#![cfg_attr(not(debug_assertions), windows_subsystem = "windows")]

use tao::dpi::LogicalSize;
use tao::event::{Event, WindowEvent};
use tao::event_loop::{ControlFlow, EventLoopBuilder};
use tao::window::WindowBuilder;
use wry::{PageLoadEvent, WebViewBuilder};

use meowmsg_core::{APP_ORIGIN, DESKTOP_BOOTSTRAP_JS, USER_AGENT_DESKTOP};

#[derive(Debug)]
enum UserEvent {
    PageReady,
}

fn main() -> wry::Result<()> {
    let event_loop = EventLoopBuilder::<UserEvent>::with_user_event().build();
    let proxy = event_loop.create_proxy();

    let window = WindowBuilder::new()
        .with_title("MeowMSG")
        .with_inner_size(LogicalSize::new(1240.0, 800.0))
        .with_min_inner_size(LogicalSize::new(420.0, 560.0))
        .with_visible(true)
        .build(&event_loop)
        .expect("Failed to create MeowMSG desktop window");

    let _webview = WebViewBuilder::new()
        .with_url(APP_ORIGIN)
        .with_user_agent(USER_AGENT_DESKTOP)
        .with_background_color((17, 17, 20, 255))
        .with_initialization_script(DESKTOP_BOOTSTRAP_JS)
        .with_on_page_load_handler(move |event, _url| {
            if matches!(event, PageLoadEvent::Finished) {
                let _ = proxy.send_event(UserEvent::PageReady);
            }
        })
        .build(&window)?;

    event_loop.run(move |event, _, control_flow| {
        *control_flow = ControlFlow::Wait;
        match event {
            Event::UserEvent(UserEvent::PageReady) => {
                window.set_focus();
            }
            Event::WindowEvent {
                event: WindowEvent::CloseRequested,
                ..
            } => *control_flow = ControlFlow::Exit,
            _ => {}
        }
    });
}
