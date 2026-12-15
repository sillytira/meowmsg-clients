use serde::{Deserialize, Serialize};

#[derive(Debug, Clone, Serialize, Deserialize, Default)]
#[serde(rename_all = "camelCase")]
pub struct AuthUser {
    pub id: String,
    pub username: String,
    #[serde(default)]
    pub discriminator: String,
    #[serde(default)]
    pub handle: String,
    #[serde(default)]
    pub display_name: String,
    pub avatar_url: Option<String>,
    pub e2ee_public_key: Option<String>,
    pub e2ee_signing_public_key: Option<String>,
    pub e2ee_key_fingerprint: Option<String>,
    pub e2ee_account_vault: Option<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize, Default)]
#[serde(rename_all = "camelCase")]
pub struct ServerSummary {
    pub id: String,
    pub name: String,
    pub icon_url: Option<String>,
    #[serde(default)]
    pub member_count: u64,
}

#[derive(Debug, Clone, Serialize, Deserialize, Default)]
#[serde(rename_all = "camelCase")]
pub struct ChannelModel {
    pub id: String,
    pub server_id: String,
    pub name: String,
    #[serde(default)]
    pub topic: String,
    #[serde(default)]
    pub r#type: String,
    #[serde(default)]
    pub is_encrypted: bool,
}

#[derive(Debug, Clone, Serialize, Deserialize, Default)]
#[serde(rename_all = "camelCase")]
pub struct ServerDetail {
    pub id: String,
    pub name: String,
    #[serde(default)]
    pub channels: Vec<ChannelModel>,
}

#[derive(Debug, Clone, Serialize, Deserialize, Default)]
#[serde(rename_all = "camelCase")]
pub struct DmThreadSummary {
    pub id: String,
    pub name: String,
    #[serde(default)]
    pub is_group: bool,
    pub peer: Option<AuthUser>,
    #[serde(default)]
    pub is_peer_verified: bool,
}

#[derive(Debug, Clone, Serialize, Deserialize, Default)]
#[serde(rename_all = "camelCase")]
pub struct MessageAuthor {
    pub id: String,
    pub username: String,
    #[serde(default)]
    pub display_name: String,
    pub e2ee_signing_public_key: Option<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize, Default)]
#[serde(rename_all = "camelCase")]
pub struct MessageRecord {
    pub id: String,
    pub channel_id: Option<String>,
    pub dm_thread_id: Option<String>,
    #[serde(default)]
    pub author_id: String,
    pub author: Option<MessageAuthor>,
    #[serde(default)]
    pub content: String,
    #[serde(default)]
    pub is_encrypted: bool,
    pub ciphertext: Option<String>,
    pub iv: Option<String>,
    pub signature: Option<String>,
    pub sender_key_fingerprint: Option<String>,
    #[serde(default)]
    pub created_at: u64,
}

#[derive(Debug, Clone, Serialize, Deserialize, Default)]
#[serde(rename_all = "camelCase")]
pub struct VoiceParticipant {
    pub user_id: String,
    pub socket_id: String,
    pub username: String,
    #[serde(default)]
    pub display_name: String,
    #[serde(default)]
    pub muted: bool,
    #[serde(default)]
    pub deafened: bool,
    #[serde(default)]
    pub camera_on: bool,
    #[serde(default)]
    pub screen_sharing: bool,
    #[serde(default)]
    pub speaking: bool,
}

#[derive(Debug, Clone, Serialize, Deserialize, Default)]
#[serde(rename_all = "camelCase")]
pub struct RpcGame {
    pub id: String,
    pub slug: String,
    pub name: String,
    pub icon_url: Option<String>,
    #[serde(default)]
    pub executables: Vec<String>,
    #[serde(default)]
    pub window_title_hints: Vec<String>,
    #[serde(default)]
    pub category: String,
    #[serde(default)]
    pub is_verified: bool,
}

#[derive(Debug, Clone, Serialize, Deserialize, Default)]
#[serde(rename_all = "camelCase")]
pub struct RpcActivity {
    pub game_id: Option<String>,
    pub game_name: String,
    #[serde(default)]
    pub details: String,
    #[serde(default)]
    pub state: String,
    #[serde(default)]
    pub started_at: u64,
    #[serde(default)]
    pub updated_at: u64,
    #[serde(default)]
    pub source: String,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum NotchKind {
    Idle,
    DirectMessage,
    Mention,
    IncomingCall,
    ScreenShareLive,
}

#[derive(Debug, Clone)]
pub struct NotchNotification {
    pub kind: NotchKind,
    pub title: String,
    pub body: String,
    pub target_kind: Option<String>,
    pub target_id: Option<String>,
    pub caller_user_id: Option<String>,
}
