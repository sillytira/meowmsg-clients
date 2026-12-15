use std::cell::RefCell;
use std::rc::Rc;

use gtk4::prelude::*;
use gtk4::{Align, Box as GtkBox, Button, Entry, Label, Orientation, Revealer, RevealerTransitionType};

use crate::models::{NotchKind, NotchNotification};

#[derive(Clone)]
pub struct MeowNotchWidget {
    pub root: GtkBox,
    compact_dot: Label,
    compact_title: Label,
    compact_badge: Label,
    revealer: Revealer,
    body_label: Label,
    reply_box: GtkBox,
    reply_entry: Entry,
    join_btn: Button,
    reply_toggle_btn: Button,
    current: Rc<RefCell<Option<NotchNotification>>>,
}

impl MeowNotchWidget {
    pub fn new<FJoin, FReply>(on_join: FJoin, on_reply: FReply) -> Self
    where
        FJoin: Fn(NotchNotification) + 'static,
        FReply: Fn(NotchNotification, String) + 'static,
    {
        let root = GtkBox::builder()
            .orientation(Orientation::Vertical)
            .halign(Align::Center)
            .valign(Align::Start)
            .spacing(6)
            .margin_top(4)
            .build();
        root.add_css_class("meow-notch");

        let compact_row = GtkBox::builder()
            .orientation(Orientation::Horizontal)
            .spacing(8)
            .build();

        let compact_dot = Label::new(Some("●"));
        compact_dot.add_css_class("notch-dot-ok");

        let compact_title = Label::new(Some("MeowMSG • E2EE + PipeWire Ready"));
        compact_title.add_css_class("notch-title");
        compact_title.set_ellipsize(gtk4::pango::EllipsizeMode::End);
        compact_title.set_max_width_chars(38);

        let compact_badge = Label::new(Some("P-256"));
        compact_badge.add_css_class("notch-badge");

        compact_row.append(&compact_dot);
        compact_row.append(&compact_title);
        compact_row.append(&compact_badge);
        root.append(&compact_row);

        let revealer = Revealer::builder()
            .transition_type(RevealerTransitionType::SlideDown)
            .transition_duration(220)
            .reveal_child(false)
            .build();

        let expanded = GtkBox::builder()
            .orientation(Orientation::Vertical)
            .spacing(8)
            .build();

        let body_label = Label::new(None);
        body_label.add_css_class("notch-body");
        body_label.set_wrap(true);
        body_label.set_xalign(0.0);

        let reply_box = GtkBox::builder()
            .orientation(Orientation::Horizontal)
            .spacing(6)
            .visible(false)
            .build();
        let reply_entry = Entry::builder()
            .placeholder_text("Quick encrypted reply...")
            .hexpand(true)
            .build();
        let reply_send_btn = Button::with_label("Send");
        reply_send_btn.add_css_class("accent-btn");
        reply_box.append(&reply_entry);
        reply_box.append(&reply_send_btn);

        let actions = GtkBox::builder()
            .orientation(Orientation::Horizontal)
            .spacing(6)
            .halign(Align::End)
            .build();
        let join_btn = Button::with_label("Join");
        join_btn.add_css_class("success-btn");
        join_btn.set_visible(false);

        let reply_toggle_btn = Button::with_label("Reply");
        reply_toggle_btn.add_css_class("accent-btn");
        reply_toggle_btn.set_visible(false);

        let dismiss_btn = Button::with_label("Dismiss");
        dismiss_btn.add_css_class("ghost-btn");

        actions.append(&join_btn);
        actions.append(&reply_toggle_btn);
        actions.append(&dismiss_btn);

        expanded.append(&body_label);
        expanded.append(&reply_box);
        expanded.append(&actions);
        revealer.set_child(Some(&expanded));
        root.append(&revealer);

        let widget = Self {
            root,
            compact_dot,
            compact_title,
            compact_badge,
            revealer,
            body_label,
            reply_box,
            reply_entry,
            join_btn,
            reply_toggle_btn,
            current: Rc::new(RefCell::new(None)),
        };

        let w_join = widget.clone();
        widget.join_btn.connect_clicked(move |_| {
            if let Some(notif) = w_join.current.borrow().clone() {
                on_join(notif);
            }
            w_join.collapse();
        });

        let w_toggle = widget.clone();
        widget.reply_toggle_btn.connect_clicked(move |_| {
            let show = !w_toggle.reply_box.is_visible();
            w_toggle.reply_box.set_visible(show);
            if show {
                w_toggle.reply_entry.grab_focus();
            }
        });

        let w_send = widget.clone();
        let on_reply_rc = Rc::new(on_reply);
        let on_reply_click = Rc::clone(&on_reply_rc);
        reply_send_btn.connect_clicked(move |_| {
            let text = w_send.reply_entry.text().to_string();
            if !text.trim().is_empty() {
                if let Some(notif) = w_send.current.borrow().clone() {
                    on_reply_click(notif, text.trim().to_string());
                }
                w_send.collapse();
            }
        });

        let w_enter = widget.clone();
        let on_reply_enter = Rc::clone(&on_reply_rc);
        widget.reply_entry.connect_activate(move |entry| {
            let text = entry.text().to_string();
            if !text.trim().is_empty() {
                if let Some(notif) = w_enter.current.borrow().clone() {
                    on_reply_enter(notif, text.trim().to_string());
                }
                w_enter.collapse();
            }
        });

        let w_dismiss = widget.clone();
        dismiss_btn.connect_clicked(move |_| {
            w_dismiss.collapse();
        });

        widget
    }

    pub fn set_pipewire_status(&self, title: &str, badge: &str, live: bool) {
        if self.revealer.reveals_child() {
            return;
        }
        self.compact_title.set_text(title);
        self.compact_badge.set_text(badge);
        if live {
            self.compact_dot.remove_css_class("notch-dot-ok");
            self.compact_dot.add_css_class("notch-dot-live");
        } else {
            self.compact_dot.remove_css_class("notch-dot-live");
            self.compact_dot.add_css_class("notch-dot-ok");
        }
    }

    pub fn show(&self, notif: NotchNotification) {
        self.compact_title.set_text(&notif.title);
        self.body_label.set_text(&notif.body);
        self.compact_badge.set_text(match notif.kind {
            NotchKind::IncomingCall => "CALL",
            NotchKind::Mention => "@MENTION",
            NotchKind::DirectMessage => "DM • E2EE",
            NotchKind::ScreenShareLive => "PIPEWIRE",
            NotchKind::Idle => "P-256",
        });

        self.join_btn.set_visible(notif.kind == NotchKind::IncomingCall);
        self.reply_toggle_btn.set_visible(
            notif.kind == NotchKind::DirectMessage || notif.kind == NotchKind::Mention,
        );
        self.reply_box.set_visible(false);
        *self.current.borrow_mut() = Some(notif);
        self.revealer.set_reveal_child(true);
    }

    pub fn collapse(&self) {
        *self.current.borrow_mut() = None;
        self.reply_entry.set_text("");
        self.reply_box.set_visible(false);
        self.revealer.set_reveal_child(false);
        self.set_pipewire_status("MeowMSG • E2EE + PipeWire Ready", "P-256", false);
    }
}
