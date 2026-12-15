use std::ffi::c_char;

pub const APP_ORIGIN: &str = "https://meow.tira.cat";
pub const MANIFEST_URL: &str = "https://meow.tira.cat/api/app/manifest";
pub const CORE_VERSION: &str = "2.0.2";
pub const USER_AGENT_IOS: &str = "MeowMSGiOS/2.0.2-rust";
pub const USER_AGENT_ANDROID: &str = "MeowMSGAndroid/2.0.2-rust";
pub const USER_AGENT_DESKTOP: &str = "MeowMSGDesktop/2.0.2-rust-native";

const ORIGIN_CSTR: &[u8] = b"https://meow.tira.cat\0";
const MANIFEST_CSTR: &[u8] = b"https://meow.tira.cat/api/app/manifest\0";
const CORE_VER_CSTR: &[u8] = b"2.0.2-rust\0";
const UA_IOS_CSTR: &[u8] = b"MeowMSGiOS/2.0.2-rust\0";
const UA_DESKTOP_CSTR: &[u8] = b"MeowMSGDesktop/2.0.2-rust\0";

pub const DESKTOP_BOOTSTRAP_JS: &str = r#"
window.MeowNative = Object.assign(window.MeowNative || {}, {
  isNativeApp: function() { return true; },
  getAppVersion: function() { return '2.0.2-desktop-rust'; }
});
"#;

const IOS_BOOTSTRAP_CSTR: &[u8] = concat!(
    "window.MeowNative = Object.assign(window.MeowNative || {}, {",
    "isNativeApp: function() { return true; },",
    "getAppVersion: function() { return '2.0.2-ios-rust'; },",
    "hasScreenShareBridge: function() { return true; },",
    "getLiveActivityStatus: function() { return window.__meowLiveActivityDiag || null; },",
    "getNotificationPermission: function() { return window.__meowNativeNotifPerm || 'default'; },",
    "requestNotificationPermission: function() {",
    "  return new Promise(function(resolve) {",
    "    window.__resolveMeowNotifPerm = function(p) { window.__meowNativeNotifPerm = p; resolve(p); };",
    "    try {",
    "      if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.meowNotifPerm) {",
    "        window.webkit.messageHandlers.meowNotifPerm.postMessage('request');",
    "      } else { resolve('granted'); }",
    "    } catch(_) { resolve('granted'); }",
    "  });",
    "},",
    "setCallAudioMode: function(active) { try { window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.meowScreenControl && window.webkit.messageHandlers.meowScreenControl.postMessage({ action: 'callActive', active: !!active }); } catch(_) {} },",
    "setCallActive: function(active) { try { window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.meowScreenControl && window.webkit.messageHandlers.meowScreenControl.postMessage({ action: 'callActive', active: !!active }); } catch(_) {} },",
    "startScreenShare: function(fps) {",
    "  return new Promise(function(resolve) {",
    "    window.__resolveMeowScreenShare = function(ok, err) { resolve({ ok: !!ok, error: err || '' }); };",
    "    try {",
    "      window.webkit.messageHandlers.meowScreenControl.postMessage({ action: 'start', fps: Number(fps || 24) });",
    "    } catch(e) { resolve({ ok: false, error: String(e) }); }",
    "  });",
    "},",
    "stopScreenShare: function() { try { window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.meowScreenControl && window.webkit.messageHandlers.meowScreenControl.postMessage({ action: 'stop' }); } catch(_) {} },",
    "haptic: function(kind) { try { window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.meowHaptic && window.webkit.messageHandlers.meowHaptic.postMessage(String(kind || 'light')); } catch(_) {} },",
    "notify: function(title, body, tag) { try { window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.meowNotify && window.webkit.messageHandlers.meowNotify.postMessage({ title: String(title || 'MeowMSG'), body: String(body || ''), tag: String(tag || '') }); } catch(_) {} },",
    "updateVoiceActivity: function(payload) { try { window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.meowVoiceActivity && window.webkit.messageHandlers.meowVoiceActivity.postMessage(payload || { active: false }); } catch(_) {} },",
    "shareText: function(title, text) { try { window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.meowShare && window.webkit.messageHandlers.meowShare.postMessage({ title: String(title || 'MeowMSG'), text: String(text || '') }); } catch(_) {} }",
    "});\0"
).as_bytes();

#[no_mangle]
pub extern "C" fn meow_app_origin() -> *const c_char {
    ORIGIN_CSTR.as_ptr() as *const c_char
}

#[no_mangle]
pub extern "C" fn meow_manifest_url() -> *const c_char {
    MANIFEST_CSTR.as_ptr() as *const c_char
}

#[no_mangle]
pub extern "C" fn meow_core_version() -> *const c_char {
    CORE_VER_CSTR.as_ptr() as *const c_char
}

#[no_mangle]
pub extern "C" fn meow_user_agent_ios() -> *const c_char {
    UA_IOS_CSTR.as_ptr() as *const c_char
}

#[no_mangle]
pub extern "C" fn meow_user_agent_desktop() -> *const c_char {
    UA_DESKTOP_CSTR.as_ptr() as *const c_char
}

#[no_mangle]
pub extern "C" fn meow_ios_bootstrap_js() -> *const c_char {
    IOS_BOOTSTRAP_CSTR.as_ptr() as *const c_char
}

#[cfg(target_os = "android")]
mod android_jni {
    use super::*;
    use jni::objects::JClass;
    use jni::sys::jstring;
    use jni::JNIEnv;

    fn to_jstring(env: JNIEnv, value: &str) -> jstring {
        env.new_string(value)
            .map(|s| s.into_raw())
            .unwrap_or(std::ptr::null_mut())
    }

    #[no_mangle]
    pub extern "system" fn Java_com_meowmsg_app_MainActivity_nativeOrigin(
        env: JNIEnv,
        _class: JClass,
    ) -> jstring {
        to_jstring(env, APP_ORIGIN)
    }

    #[no_mangle]
    pub extern "system" fn Java_com_meowmsg_app_MainActivity_nativeManifestUrl(
        env: JNIEnv,
        _class: JClass,
    ) -> jstring {
        to_jstring(env, MANIFEST_URL)
    }

    #[no_mangle]
    pub extern "system" fn Java_com_meowmsg_app_MainActivity_nativeUserAgent(
        env: JNIEnv,
        _class: JClass,
    ) -> jstring {
        to_jstring(env, USER_AGENT_ANDROID)
    }

    #[no_mangle]
    pub extern "system" fn Java_com_meowmsg_app_MainActivity_nativeCoreVersion(
        env: JNIEnv,
        _class: JClass,
    ) -> jstring {
        to_jstring(env, "2.0.2-android-rust")
    }
}
