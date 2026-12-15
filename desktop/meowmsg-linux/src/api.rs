use std::fs::{self, OpenOptions};
use std::io::Write;
use std::os::unix::fs::{DirBuilderExt, OpenOptionsExt};
use std::path::PathBuf;
use std::time::Duration;

use reqwest::Client;
use serde::{Deserialize, Serialize};

use crate::models::{AuthUser, DmThreadSummary, MessageRecord, RpcActivity, RpcGame, ServerDetail, ServerSummary};

pub const APP_ORIGIN: &str = "https://meow.tira.cat";
pub const USER_AGENT_LINUX: &str = "MeowMSGDesktop/2.0.0-linux-gtk4";

#[derive(Debug, Clone, Serialize, Deserialize, Default)]
#[serde(rename_all = "camelCase")]
pub struct PersistedSession {
    pub session_token: Option<String>,
    pub rpc_token: Option<String>,
    pub auto_rpc_enabled: bool,
}

fn session_path() -> PathBuf {
    let base = std::env::var_os("XDG_CONFIG_HOME")
        .map(PathBuf::from)
        .or_else(|| std::env::var_os("HOME").map(|h| PathBuf::from(h).join(".config")))
        .unwrap_or_else(|| PathBuf::from("."));
    base.join("MeowMSG").join("linux_session.json")
}

pub fn load_session() -> PersistedSession {
    fs::read_to_string(session_path())
        .ok()
        .and_then(|s| serde_json::from_str(&s).ok())
        .unwrap_or(PersistedSession {
            session_token: None,
            rpc_token: None,
            auto_rpc_enabled: true,
        })
}

pub fn save_session(cfg: &PersistedSession) {
    let p = session_path();
    if let Some(dir) = p.parent() {
        let _ = fs::DirBuilder::new().recursive(true).mode(0o700).create(dir);
    }
    if let Ok(json) = serde_json::to_string_pretty(cfg) {
        if let Ok(mut f) = OpenOptions::new().create(true).write(true).truncate(true).mode(0o600).open(&p) {
            let _ = f.write_all(json.as_bytes());
        }
    }
}

#[derive(Debug, Clone)]
pub enum LoginOutcome {
    Authenticated {
        user: AuthUser,
        session_token: String,
        rpc_token: Option<String>,
    },
    Requires2fa(String),
    Error(String),
}

#[derive(Debug, Clone)]
pub struct MeowApiClient {
    http: Client,
    pub session_token: Option<String>,
    pub rpc_token: Option<String>,
}

impl MeowApiClient {
    pub fn new(session_token: Option<String>, rpc_token: Option<String>) -> Self {
        let http = Client::builder()
            .user_agent(USER_AGENT_LINUX)
            .timeout(Duration::from_secs(15))
            .build()
            .unwrap_or_else(|_| Client::new());
        Self {
            http,
            session_token,
            rpc_token,
        }
    }

    fn url(&self, path: &str) -> String {
        format!("{APP_ORIGIN}/api{path}")
    }

    fn authed(&self, req: reqwest::RequestBuilder) -> reqwest::RequestBuilder {
        let mut r = req
            .header("Origin", APP_ORIGIN)
            .header("x-meow-client", "desktop-linux-gtk4");
        if let Some(tok) = &self.session_token {
            r = r
                .bearer_auth(tok)
                .header("Cookie", format!("meowmsg_sid={tok}"));
        }
        if let Some(rpc) = &self.rpc_token {
            r = r.header("x-meow-rpc-token", rpc);
        }
        r
    }

    pub async fn login(
        &mut self,
        identifier: &str,
        password: &str,
        totp_code: Option<&str>,
    ) -> LoginOutcome {
        let mut body = serde_json::json!({
            "identifier": identifier.trim(),
            "password": password,
            "returnToken": true
        });
        if let Some(code) = totp_code.filter(|c| !c.trim().is_empty()) {
            body["totpCode"] = serde_json::Value::String(code.trim().to_string());
        }

        let resp = match self
            .http
            .post(self.url("/auth/login"))
            .header("Origin", APP_ORIGIN)
            .header("x-meow-client", "desktop-linux-gtk4")
            .json(&body)
            .send()
            .await
        {
            Ok(r) => r,
            Err(e) => return LoginOutcome::Error(format!("Connection error: {e}")),
        };

        let status = resp.status();
        let val: serde_json::Value = match resp.json().await {
            Ok(v) => v,
            Err(e) => return LoginOutcome::Error(format!("Invalid response ({status}): {e}")),
        };

        if val.get("requires2fa").and_then(|v| v.as_bool()) == Some(true)
            || val.get("requires3fa").and_then(|v| v.as_bool()) == Some(true)
        {
            return LoginOutcome::Requires2fa("Two-factor authentication code required.".to_string());
        }

        if !status.is_success() {
            let msg = val.get("error").and_then(|v| v.as_str()).unwrap_or("Login failed");
            return LoginOutcome::Error(msg.to_string());
        }

        let user = match serde_json::from_value::<AuthUser>(val.get("user").cloned().unwrap_or_default()) {
            Ok(u) => u,
            Err(e) => return LoginOutcome::Error(format!("Malformed user object: {e}")),
        };
        let session_token = val
            .get("sessionToken")
            .and_then(|v| v.as_str())
            .unwrap_or("")
            .to_string();

        self.session_token = Some(session_token.clone());
        let rpc_token = self.mint_rpc_token().await.ok();
        self.rpc_token = rpc_token.clone();

        save_session(&PersistedSession {
            session_token: Some(session_token.clone()),
            rpc_token: rpc_token.clone(),
            auto_rpc_enabled: true,
        });

        LoginOutcome::Authenticated {
            user,
            session_token,
            rpc_token,
        }
    }

    pub async fn mint_rpc_token(&self) -> Result<String, String> {
        #[derive(Deserialize)]
        #[serde(rename_all = "camelCase")]
        struct Resp {
            rpc_token: String,
        }
        let r = self.authed(self.http.post(self.url("/rpc/token"))).send().await.map_err(|e| e.to_string())?;
        if !r.status().is_success() {
            return Err(format!("HTTP {}", r.status()));
        }
        Ok(r.json::<Resp>().await.map_err(|e| e.to_string())?.rpc_token)
    }

    pub async fn fetch_me(&self) -> Result<AuthUser, String> {
        #[derive(Deserialize)]
        struct Resp {
            user: AuthUser,
        }
        let r = self.authed(self.http.get(self.url("/auth/me"))).send().await.map_err(|e| e.to_string())?;
        if !r.status().is_success() {
            return Err(format!("HTTP {}", r.status()));
        }
        Ok(r.json::<Resp>().await.map_err(|e| e.to_string())?.user)
    }

    pub async fn publish_e2ee_keys(
        &self,
        ecdh_pub: &str,
        ecdsa_pub: &str,
        fingerprint: &str,
        account_vault: Option<&str>,
    ) -> Result<(), String> {
        let mut body = serde_json::json!({
            "publicKey": ecdh_pub,
            "signingPublicKey": ecdsa_pub,
            "fingerprint": fingerprint
        });
        if let Some(vault) = account_vault {
            body["accountVault"] = serde_json::json!(vault);
        }
        let _ = self
            .authed(self.http.post(self.url("/users/me/e2ee-keys")))
            .json(&body)
            .send()
            .await
            .map_err(|e| e.to_string())?;
        Ok(())
    }

    pub async fn fetch_servers(&self) -> Result<Vec<ServerSummary>, String> {
        #[derive(Deserialize)]
        struct Resp {
            servers: Vec<ServerSummary>,
        }
        let r = self.authed(self.http.get(self.url("/servers"))).send().await.map_err(|e| e.to_string())?;
        if !r.status().is_success() {
            return Err(format!("HTTP {}", r.status()));
        }
        Ok(r.json::<Resp>().await.map_err(|e| e.to_string())?.servers)
    }

    pub async fn fetch_server_detail(&self, server_id: &str) -> Result<ServerDetail, String> {
        #[derive(Deserialize)]
        struct Resp {
            server: ServerDetail,
        }
        let r = self
            .authed(self.http.get(self.url(&format!("/servers/{server_id}"))))
            .send()
            .await
            .map_err(|e| e.to_string())?;
        if !r.status().is_success() {
            return Err(format!("HTTP {}", r.status()));
        }
        Ok(r.json::<Resp>().await.map_err(|e| e.to_string())?.server)
    }

    pub async fn fetch_dms(&self) -> Result<Vec<DmThreadSummary>, String> {
        #[derive(Deserialize)]
        struct Resp {
            dms: Vec<DmThreadSummary>,
        }
        let r = self.authed(self.http.get(self.url("/dms"))).send().await.map_err(|e| e.to_string())?;
        if !r.status().is_success() {
            return Err(format!("HTTP {}", r.status()));
        }
        Ok(r.json::<Resp>().await.map_err(|e| e.to_string())?.dms)
    }

    pub async fn fetch_channel_messages(&self, channel_id: &str) -> Result<Vec<MessageRecord>, String> {
        #[derive(Deserialize)]
        struct Resp {
            messages: Vec<MessageRecord>,
        }
        let r = self
            .authed(self.http.get(self.url(&format!("/channels/{channel_id}/messages?limit=50"))))
            .send()
            .await
            .map_err(|e| e.to_string())?;
        if !r.status().is_success() {
            return Err(format!("HTTP {}", r.status()));
        }
        Ok(r.json::<Resp>().await.map_err(|e| e.to_string())?.messages)
    }

    pub async fn fetch_dm_messages(&self, dm_id: &str) -> Result<Vec<MessageRecord>, String> {
        #[derive(Deserialize)]
        struct Resp {
            messages: Vec<MessageRecord>,
        }
        let r = self
            .authed(self.http.get(self.url(&format!("/dms/{dm_id}/messages?limit=50"))))
            .send()
            .await
            .map_err(|e| e.to_string())?;
        if !r.status().is_success() {
            return Err(format!("HTTP {}", r.status()));
        }
        Ok(r.json::<Resp>().await.map_err(|e| e.to_string())?.messages)
    }

    pub async fn send_channel_message(&self, channel_id: &str, content: &str) -> Result<(), String> {
        let body = serde_json::json!({ "content": content, "isEncrypted": false });
        let r = self
            .authed(self.http.post(self.url(&format!("/channels/{channel_id}/messages"))))
            .json(&body)
            .send()
            .await
            .map_err(|e| e.to_string())?;
        if !r.status().is_success() {
            return Err(format!("HTTP {}", r.status()));
        }
        Ok(())
    }

    pub async fn send_dm_message(
        &self,
        dm_id: &str,
        content: &str,
        is_encrypted: bool,
        ciphertext: Option<&str>,
        iv: Option<&str>,
        signature: Option<&str>,
        fingerprint: Option<&str>,
    ) -> Result<(), String> {
        let body = serde_json::json!({
            "content": content,
            "isEncrypted": is_encrypted,
            "ciphertext": ciphertext,
            "iv": iv,
            "signature": signature,
            "senderKeyFingerprint": fingerprint
        });
        let r = self
            .authed(self.http.post(self.url(&format!("/dms/{dm_id}/messages"))))
            .json(&body)
            .send()
            .await
            .map_err(|e| e.to_string())?;
        if !r.status().is_success() {
            return Err(format!("HTTP {}", r.status()));
        }
        Ok(())
    }

    pub async fn fetch_rpc_directory(&self) -> Result<Vec<RpcGame>, String> {
        #[derive(Deserialize)]
        struct Resp {
            games: Vec<RpcGame>,
        }
        let r = self.authed(self.http.get(self.url("/rpc/directory"))).send().await.map_err(|e| e.to_string())?;
        if !r.status().is_success() {
            return Err(format!("HTTP {}", r.status()));
        }
        Ok(r.json::<Resp>().await.map_err(|e| e.to_string())?.games)
    }

    pub async fn send_rpc_heartbeat(
        &self,
        game_id: Option<&str>,
        executable: Option<&str>,
        details: &str,
        state: &str,
        started_at_ms: Option<u64>,
        source: &str,
    ) -> Result<RpcActivity, String> {
        #[derive(Deserialize)]
        struct Resp {
            activity: RpcActivity,
        }
        let mut body = serde_json::json!({
            "details": details,
            "state": state,
            "source": source,
        });
        if let Some(gid) = game_id {
            body["gameId"] = serde_json::Value::String(gid.to_string());
        }
        if let Some(exe) = executable {
            body["executable"] = serde_json::Value::String(exe.to_string());
        }
        if let Some(ts) = started_at_ms {
            body["startedAt"] = serde_json::Value::Number(serde_json::Number::from(ts));
        }

        let r = self
            .authed(self.http.post(self.url("/rpc/heartbeat")))
            .json(&body)
            .send()
            .await
            .map_err(|e| e.to_string())?;
        if !r.status().is_success() {
            return Err(format!("HTTP {}", r.status()));
        }
        Ok(r.json::<Resp>().await.map_err(|e| e.to_string())?.activity)
    }

    pub async fn clear_rpc_heartbeat(&self) -> Result<(), String> {
        let _ = self.authed(self.http.delete(self.url("/rpc/heartbeat"))).send().await;
        Ok(())
    }
}
