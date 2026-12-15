# MeowMSG Clients (v2.0.2)

Official Rust + WebView client applications and Rich Presence companion apps for **[MeowMSG](https://meow.tira.cat)**, along with their full inspectable source code.

> **Important:** Download prebuilt installers directly from the **[Releases](https://github.com/star-glower/meowmsg-clients/releases)** page or **[https://meow.tira.cat/downloads](https://meow.tira.cat/downloads)**.

---

## Available Clients

| Platform | Binary | Minimum OS | Notes | Source |
| :--- | :--- | :--- | :--- | :--- |
| **Windows Desktop** | `MeowMSG.exe` | Windows 10 / 11 (x64) | Rust + `wry` WebView2 desktop shell (loads full web experience w/ extendable Notification Notch & OTA updates) | [`desktop/meowmsg-rust/`](desktop/meowmsg-rust) |
| **Windows PC Game RPC** | `MeowMSG-RPC.exe` | Windows 10 / 11 (x64) | System tray Rich Presence companion + live game detection | [`desktop/meowmsg-rpc-tray/`](desktop/meowmsg-rpc-tray) |
| **macOS** | `MeowMSG-macOS.dmg` | macOS 13.0+ (Universal) | Rust + `wry` WKWebView client loading `https://meow.tira.cat` | [`desktop/meowmsg-rust/`](desktop/meowmsg-rust) |
| **Linux** | `MeowMSG-Linux.AppImage` | x86_64 | Rust + `wry` WebKitGTK client loading `https://meow.tira.cat` | [`desktop/meowmsg-rust/`](desktop/meowmsg-rust) |
| **Android** | `MeowMSG.apk` | Android 7.0+ (API 24) | Rust JNI + WebView shell + `MediaProjection` foreground screen share across apps & PiP keepalive | [`android/`](android) |
| **Android 5 Lite (Experimental)** | `MeowMSG-Android5-Lite.apk` | Android 5.0+ (API 21) | Minimal zero-dependency Java shell (`?lite=1`) | [`android-legacy/`](android-legacy) |
| **iOS** | `MeowMSG-iOS.ipa` | iOS 16.0+ (WidgetKit 16.2+) | Rust + WKWebView shell + `MeowMSGBroadcast` ReplayKit background screen share & `MeowMSGWidget` Live Activities | [`ios/`](ios) |

All native builds share the core Rust crate in [`native-rust/meowmsg-core/`](native-rust/meowmsg-core).

---

## Phone Screen Sharing & Important Notes

### 1. Android Screen Share (`MeowMSG.apk`)
- Uses `ScreenShareBridgeService` (`foregroundServiceType="mediaProjection|microphone|mediaPlayback"`) + Picture-in-Picture (`onUserLeaveHint`) so screen capture and WebRTC stay live when switching apps or minimizing to the Home screen.
- Frames stream directly into the web client's `captureStream` WebRTC pipeline over a same-origin WebView bridge (`/__meow_native_screen.jpg`).

### 2. iOS Screen Share & Sideloading (`MeowMSG-iOS.ipa`)
- Built around `WKWebView` + `libmeowmsg_core.a` + `MeowMSGWidget` + `MeowMSGBroadcast` (`RPBroadcastSampleHandler`) with loopback TCP fallback (`127.0.0.1:48921`) alongside App Group UNIX sockets (`group.com.meowmsg.ios`).
- **SideStore / AltStore:** When prompted, choose **Keep App Extensions** so both `MeowMSGBroadcast` (background screen share) and `MeowMSGWidget` (Live Activities) remain active.

### 3. Desktop & Notification Features (`v2.0.2`)
- **Top Notification Notch:** Anchored at the top center on desktop/web (automatically hidden on phones); click the notch pill to extend quick voice controls / status, or let incoming DMs and `@mentions` expand it automatically.
- **Loud Message Chime:** Discord-style dual-tone Web Audio chime on incoming messages, DMs, and mentions.

See [`.github/workflows/`](.github/workflows) for reproducible CI build workflows.
