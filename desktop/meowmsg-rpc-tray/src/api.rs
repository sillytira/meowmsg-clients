use std::fs::{self, OpenOptions};
use std::io::Read;
use std::path::PathBuf;
use std::time::Duration;

use reqwest::blocking::{Client, Response};
use serde::{de::DeserializeOwned, Deserialize, Serialize};

use meowmsg_core::{APP_ORIGIN, USER_AGENT_DESKTOP};

const MAX_API_RESPONSE_BYTES: u64 = 4 * 1024 * 1024;

fn read_json_capped<T: DeserializeOwned>(resp: Response) -> Result<T, String> {
    let mut limited = resp.take(MAX_API_RESPONSE_BYTES);
    let mut buf = Vec::new();
    limited.read_to_end(&mut buf).map_err(|e| e.to_string())?;
    if buf.len() as u64 >= MAX_API_RESPONSE_BYTES {
        return Err("Server response exceeded maximum allowed size".to_string());
    }
    serde_json::from_slice::<T>(&buf).map_err(|e| e.to_string())
}

#[derive(Debug, Clone, Serialize, Deserialize, Default)]
#[serde(rename_all = "camelCase")]
pub struct RpcActivity {
    pub game_id: Option<String>,
    pub game_name: String,
    pub icon_url: Option<String>,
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
pub struct AuthUser {
    pub id: String,
    pub username: String,
    #[serde(default)]
    pub discriminator: String,
    #[serde(default)]
    pub handle: String,
    #[serde(default)]
    pub display_name: String,
    #[serde(default)]
    pub current_activity: Option<RpcActivity>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct PersistedRpcSession {
    pub session_token: Option<String>,
    pub rpc_token: Option<String>,
    pub auto_rpc_enabled: bool,
}

impl Default for PersistedRpcSession {
    fn default() -> Self {
        Self {
            session_token: None,
            rpc_token: None,
            auto_rpc_enabled: true,
        }
    }
}

pub fn config_file_path() -> PathBuf {
    #[cfg(target_os = "windows")]
    let base = std::env::var_os("APPDATA")
        .map(PathBuf::from)
        .unwrap_or_else(|| PathBuf::from("."));
    #[cfg(not(target_os = "windows"))]
    let base = std::env::var_os("XDG_CONFIG_HOME")
        .map(PathBuf::from)
        .or_else(|| std::env::var_os("HOME").map(|h| PathBuf::from(h).join(".config")))
        .unwrap_or_else(|| PathBuf::from("."));
    base.join("MeowMSG").join("rpc_companion.json")
}

pub fn load_persisted_session() -> PersistedRpcSession {
    let p = config_file_path();
    if let Ok(raw) = fs::read_to_string(p) {
        if let Ok(parsed) = serde_json::from_str::<PersistedRpcSession>(&raw) {
            return parsed;
        }
    }
    PersistedRpcSession::default()
}

pub fn save_persisted_session(cfg: &PersistedRpcSession) {
    let p = config_file_path();
    if let Some(dir) = p.parent() {
        #[cfg(unix)]
        {
            use std::os::unix::fs::DirBuilderExt;
            let _ = fs::DirBuilder::new().recursive(true).mode(0o700).create(dir);
        }
        #[cfg(not(unix))]
        let _ = fs::create_dir_all(dir);
    }
    if let Ok(json) = serde_json::to_string_pretty(cfg) {
        #[cfg(unix)]
        {
            use std::io::Write;
            use std::os::unix::fs::OpenOptionsExt;
            if let Ok(mut f) = OpenOptions::new().create(true).write(true).truncate(true).mode(0o600).open(&p) {
                let _ = f.write_all(json.as_bytes());
            }
        }
        #[cfg(not(unix))]
        let _ = fs::write(&p, json);
    }
}

#[derive(Debug, Clone)]
pub enum LoginOutcome {
    Authenticated {
        user: AuthUser,
        session_token: String,
        rpc_token: Option<String>,
    },
    Requires2fa {
        message: String,
    },
    Error(String),
}

#[derive(Clone)]
pub struct MeowRpcApi {
    http: Client,
    pub session_token: Option<String>,
    pub rpc_token: Option<String>,
}

impl MeowRpcApi {
    pub fn new(session_token: Option<String>, rpc_token: Option<String>) -> Self {
        let http = Client::builder()
            .user_agent(USER_AGENT_DESKTOP)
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
        format!("{}/api{}", APP_ORIGIN.trim_end_matches('/'), path)
    }

    fn auth_headers(&self, req: reqwest::blocking::RequestBuilder) -> reqwest::blocking::RequestBuilder {
        let mut r = req.header("x-meow-client", "desktop-rust-rpc");
        if let Some(tok) = &self.session_token {
            r = r.bearer_auth(tok);
        }
        if let Some(rpc) = &self.rpc_token {
            r = r.header("x-meow-rpc-token", rpc);
        }
        r
    }

    pub fn login(
        &self,
        identifier: &str,
        password: &str,
        totp_code: Option<&str>,
        recovery_code: Option<&str>,
    ) -> LoginOutcome {
        let mut body = serde_json::json!({
            "identifier": identifier.trim(),
            "password": password,
            "returnToken": true
        });
        if let Some(code) = totp_code.filter(|c| !c.trim().is_empty()) {
            body["totpCode"] = serde_json::Value::String(code.trim().to_string());
        }
        if let Some(rec) = recovery_code.filter(|c| !c.trim().is_empty()) {
            body["recoveryCode"] = serde_json::Value::String(rec.trim().to_string());
        }

        let resp = match self
            .http
            .post(self.url("/auth/login"))
            .header("x-meow-client", "desktop-rust-rpc")
            .json(&body)
            .send()
        {
            Ok(r) => r,
            Err(e) => return LoginOutcome::Error(format!("Connection error: {e}")),
        };

        let status = resp.status();
        let val: serde_json::Value = match read_json_capped(resp) {
            Ok(v) => v,
            Err(e) => return LoginOutcome::Error(format!("Invalid response ({status}): {e}")),
        };

        if val.get("requires2fa").and_then(|v| v.as_bool()) == Some(true)
            || val.get("requires3fa").and_then(|v| v.as_bool()) == Some(true)
        {
            return LoginOutcome::Requires2fa {
                message: "Two-factor code required (enter 6-digit TOTP or recovery code).".to_string(),
            };
        }

        if !status.is_success() {
            let msg = val
                .get("error")
                .and_then(|v| v.as_str())
                .unwrap_or("Login failed");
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

        // Provision a dedicated personal RPC companion token automatically when possible
        let mut rpc_token = None;
        if !session_token.is_empty() {
            let authed = Self::new(Some(session_token.clone()), None);
            if let Ok(tok) = authed.mint_rpc_token() {
                rpc_token = Some(tok);
            }
        }

        LoginOutcome::Authenticated {
            user,
            session_token,
            rpc_token,
        }
    }

    pub fn mint_rpc_token(&self) -> Result<String, String> {
        #[derive(Deserialize)]
        #[serde(rename_all = "camelCase")]
        struct Resp {
            rpc_token: String,
        }
        let r = self
            .auth_headers(self.http.post(self.url("/rpc/token")))
            .send()
            .map_err(|e| e.to_string())?;
        if !r.status().is_success() {
            return Err(format!("HTTP {}", r.status()));
        }
        Ok(read_json_capped::<Resp>(r)?.rpc_token)
    }

    pub fn fetch_me(&self) -> Result<AuthUser, String> {
        #[derive(Deserialize)]
        struct Resp {
            user: AuthUser,
        }
        let r = self
            .auth_headers(self.http.get(self.url("/auth/me")))
            .send()
            .map_err(|e| e.to_string())?;
        if !r.status().is_success() {
            return Err(format!("HTTP {}", r.status()));
        }
        Ok(read_json_capped::<Resp>(r)?.user)
    }

    pub fn fetch_rpc_directory(&self) -> Result<Vec<RpcGame>, String> {
        #[derive(Deserialize)]
        struct Resp {
            games: Vec<RpcGame>,
        }
        let r = self
            .auth_headers(self.http.get(self.url("/rpc/directory")))
            .send()
            .map_err(|e| e.to_string())?;
        if !r.status().is_success() {
            return Err(format!("HTTP {}", r.status()));
        }
        Ok(read_json_capped::<Resp>(r)?.games)
    }

    pub fn send_rpc_heartbeat(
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
            .auth_headers(self.http.post(self.url("/rpc/heartbeat")))
            .json(&body)
            .send()
            .map_err(|e| e.to_string())?;
        if !r.status().is_success() {
            let txt = r.text().unwrap_or_default();
            return Err(txt);
        }
        Ok(read_json_capped::<Resp>(r)?.activity)
    }

    pub fn clear_rpc_heartbeat(&self) -> Result<(), String> {
        let r = self
            .auth_headers(self.http.delete(self.url("/rpc/heartbeat")))
            .send()
            .map_err(|e| e.to_string())?;
        if !r.status().is_success() {
            return Err(format!("HTTP {}", r.status()));
        }
        Ok(())
    }
}
