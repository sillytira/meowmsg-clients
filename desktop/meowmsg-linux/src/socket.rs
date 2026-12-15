use std::collections::HashMap;
use std::sync::Arc;

use futures_util::future::BoxFuture;
use rust_socketio::asynchronous::{Client, ClientBuilder};
use rust_socketio::{Payload, TransportType};
use serde_json::json;
use tokio::sync::mpsc::UnboundedSender;
use tokio::sync::Mutex;

use crate::api::{APP_ORIGIN, USER_AGENT_LINUX};
use crate::models::{MessageRecord, RpcActivity, VoiceParticipant};

#[derive(Debug, Clone)]
pub enum SocketEvent {
    Connected,
    MessageNew(MessageRecord),
    MentionNew {
        title: String,
        body: String,
        channel_id: String,
    },
    IncomingCall {
        dm_thread_id: String,
        caller_id: String,
        caller_name: String,
        with_video: bool,
    },
    VoicePeerJoined {
        room_id: String,
        participant: VoiceParticipant,
    },
    VoicePeerLeft {
        room_id: String,
        socket_id: String,
    },
    WebRtcOffer {
        from_socket_id: String,
        sdp: String,
    },
    WebRtcAnswer {
        from_socket_id: String,
        sdp: String,
    },
    WebRtcIce {
        from_socket_id: String,
        candidate: String,
        mline_index: u32,
    },
    RpcActivity(Option<RpcActivity>),
}

#[derive(Clone)]
pub struct MeowSocketClient {
    client: Arc<Mutex<Option<Client>>>,
}

impl MeowSocketClient {
    pub fn new() -> Self {
        Self {
            client: Arc::new(Mutex::new(None)),
        }
    }

    pub async fn connect(&self, session_token: &str, tx: UnboundedSender<SocketEvent>) -> Result<(), String> {
        let tx_conn = tx.clone();
        let tx_msg = tx.clone();
        let tx_mention = tx.clone();
        let tx_call = tx.clone();
        let tx_join = tx.clone();
        let tx_left = tx.clone();
        let tx_offer = tx.clone();
        let tx_ans = tx.clone();
        let tx_ice = tx.clone();
        let tx_rpc = tx.clone();

        let client = ClientBuilder::new(APP_ORIGIN)
            .transport_type(TransportType::Websocket)
            .opening_header("Cookie", format!("meowmsg_sid={session_token}"))
            .opening_header("Authorization", format!("Bearer {session_token}"))
            .opening_header("Origin", APP_ORIGIN)
            .opening_header("User-Agent", USER_AGENT_LINUX)
            .on("connect", move |_, _| -> BoxFuture<'static, ()> {
                let tx_c = tx_conn.clone();
                Box::pin(async move {
                    let _ = tx_c.send(SocketEvent::Connected);
                })
            })
            .on("message:new", move |payload, _| -> BoxFuture<'static, ()> {
                let tx_m = tx_msg.clone();
                Box::pin(async move {
                    if let Some(val) = extract_json(payload) {
                        if let Ok(msg) = serde_json::from_value::<MessageRecord>(val) {
                            let _ = tx_m.send(SocketEvent::MessageNew(msg));
                        }
                    }
                })
            })
            .on("mention:new", move |payload, _| -> BoxFuture<'static, ()> {
                let tx_m = tx_mention.clone();
                Box::pin(async move {
                    if let Some(val) = extract_json(payload) {
                        let title = val.get("authorDisplayName").and_then(|v| v.as_str()).unwrap_or("Mention").to_string();
                        let body = val.get("excerpt").and_then(|v| v.as_str()).unwrap_or("Mentioned you").to_string();
                        let ch_id = val.get("channelId").and_then(|v| v.as_str()).unwrap_or("").to_string();
                        let _ = tx_m.send(SocketEvent::MentionNew { title, body, channel_id: ch_id });
                    }
                })
            })
            .on("call:incoming", move |payload, _| -> BoxFuture<'static, ()> {
                let tx_c = tx_call.clone();
                Box::pin(async move {
                    if let Some(val) = extract_json(payload) {
                        let dm_id = val.get("dmThreadId").and_then(|v| v.as_str()).unwrap_or("").to_string();
                        let with_video = val.get("withVideo").and_then(|v| v.as_bool()).unwrap_or(false);
                        let caller_id = val.pointer("/caller/id").and_then(|v| v.as_str()).unwrap_or("").to_string();
                        let caller_name = val.pointer("/caller/displayName").and_then(|v| v.as_str()).unwrap_or("Caller").to_string();
                        let _ = tx_c.send(SocketEvent::IncomingCall {
                            dm_thread_id: dm_id,
                            caller_id,
                            caller_name,
                            with_video,
                        });
                    }
                })
            })
            .on("voice:peerJoined", move |payload, _| -> BoxFuture<'static, ()> {
                let tx_j = tx_join.clone();
                Box::pin(async move {
                    if let Some(val) = extract_json(payload) {
                        let room_id = val.get("roomId").and_then(|v| v.as_str()).unwrap_or("").to_string();
                        if let Ok(p) = serde_json::from_value::<VoiceParticipant>(val.get("participant").cloned().unwrap_or_default()) {
                            let _ = tx_j.send(SocketEvent::VoicePeerJoined { room_id, participant: p });
                        }
                    }
                })
            })
            .on("voice:peerLeft", move |payload, _| -> BoxFuture<'static, ()> {
                let tx_l = tx_left.clone();
                Box::pin(async move {
                    if let Some(val) = extract_json(payload) {
                        let room_id = val.get("roomId").and_then(|v| v.as_str()).unwrap_or("").to_string();
                        let socket_id = val.get("socketId").and_then(|v| v.as_str()).unwrap_or("").to_string();
                        let _ = tx_l.send(SocketEvent::VoicePeerLeft { room_id, socket_id });
                    }
                })
            })
            .on("webrtc:offer", move |payload, _| -> BoxFuture<'static, ()> {
                let tx_o = tx_offer.clone();
                Box::pin(async move {
                    if let Some(val) = extract_json(payload) {
                        let from_socket_id = val.get("fromSocketId").and_then(|v| v.as_str()).unwrap_or("").to_string();
                        let sdp = val.pointer("/sdp/sdp").and_then(|v| v.as_str()).unwrap_or("").to_string();
                        if !from_socket_id.is_empty() && !sdp.is_empty() {
                            let _ = tx_o.send(SocketEvent::WebRtcOffer { from_socket_id, sdp });
                        }
                    }
                })
            })
            .on("webrtc:answer", move |payload, _| -> BoxFuture<'static, ()> {
                let tx_a = tx_ans.clone();
                Box::pin(async move {
                    if let Some(val) = extract_json(payload) {
                        let from_socket_id = val.get("fromSocketId").and_then(|v| v.as_str()).unwrap_or("").to_string();
                        let sdp = val.pointer("/sdp/sdp").and_then(|v| v.as_str()).unwrap_or("").to_string();
                        if !from_socket_id.is_empty() && !sdp.is_empty() {
                            let _ = tx_a.send(SocketEvent::WebRtcAnswer { from_socket_id, sdp });
                        }
                    }
                })
            })
            .on("webrtc:ice-candidate", move |payload, _| -> BoxFuture<'static, ()> {
                let tx_i = tx_ice.clone();
                Box::pin(async move {
                    if let Some(val) = extract_json(payload) {
                        let from_socket_id = val.get("fromSocketId").and_then(|v| v.as_str()).unwrap_or("").to_string();
                        let candidate = val.pointer("/candidate/candidate").and_then(|v| v.as_str()).unwrap_or("").to_string();
                        let mline_index = val.pointer("/candidate/sdpMLineIndex").and_then(|v| v.as_u64()).unwrap_or(0) as u32;
                        if !from_socket_id.is_empty() && !candidate.is_empty() {
                            let _ = tx_i.send(SocketEvent::WebRtcIce { from_socket_id, candidate, mline_index });
                        }
                    }
                })
            })
            .on("presence:activity_update", move |payload, _| -> BoxFuture<'static, ()> {
                let tx_r = tx_rpc.clone();
                Box::pin(async move {
                    if let Some(val) = extract_json(payload) {
                        let act = serde_json::from_value::<RpcActivity>(val.get("activity").cloned().unwrap_or_default()).ok();
                        let _ = tx_r.send(SocketEvent::RpcActivity(act));
                    }
                })
            })
            .connect()
            .await
            .map_err(|e| format!("Socket.IO connect failed: {e}"))?;

        *self.client.lock().await = Some(client);
        Ok(())
    }

    pub async fn emit_json(&self, event: &str, data: serde_json::Value) {
        if let Some(ref client) = *self.client.lock().await {
            let _ = client.emit(event, data).await;
        }
    }

    pub async fn join_room(&self, kind: &str, id: &str) {
        self.emit_json("room:join", json!({ "kind": kind, "id": id })).await;
    }

    pub async fn join_voice(&self, room_id: &str, kind: &str, target_id: &str) {
        self.emit_json(
            "voice:join",
            json!({
                "roomId": room_id,
                "kind": kind,
                "targetId": target_id,
                "muted": false,
                "deafened": false,
                "cameraOn": false
            }),
        )
        .await;
    }

    pub async fn leave_voice(&self) {
        self.emit_json("voice:leave", json!({})).await;
    }

    pub async fn emit_voice_state(&self, muted: bool, screen_sharing: bool) {
        self.emit_json("voice:state", json!({ "muted": muted, "screenSharing": screen_sharing })).await;
    }

    pub async fn emit_offer(&self, target_socket_id: &str, sdp: &str, stream_meta: &HashMap<String, String>) {
        self.emit_json(
            "webrtc:offer",
            json!({
                "targetSocketId": target_socket_id,
                "sdp": { "type": "offer", "sdp": sdp },
                "streamMeta": stream_meta
            }),
        )
        .await;
    }

    pub async fn emit_answer(&self, target_socket_id: &str, sdp: &str, stream_meta: &HashMap<String, String>) {
        self.emit_json(
            "webrtc:answer",
            json!({
                "targetSocketId": target_socket_id,
                "sdp": { "type": "answer", "sdp": sdp },
                "streamMeta": stream_meta
            }),
        )
        .await;
    }

    pub async fn emit_ice(&self, target_socket_id: &str, candidate: &str, mline_index: u32) {
        self.emit_json(
            "webrtc:ice-candidate",
            json!({
                "targetSocketId": target_socket_id,
                "candidate": { "candidate": candidate, "sdpMLineIndex": mline_index }
            }),
        )
        .await;
    }
}

fn extract_json(payload: Payload) -> Option<serde_json::Value> {
    match payload {
        Payload::Text(mut list) => list.drain(..).next(),
        _ => None,
    }
}
