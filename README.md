# MeowMSG Native Clients

Official native client wrappers and Rich Presence companion apps for **[MeowMSG](https://meow.tira.cat)**, along with their full inspectable source code.

> **Important:** Download prebuilt installers directly from the **[Releases](https://github.com/sillytira/meowmsg-clients/releases)** page.

---

## Available Clients

| Platform | Binary | Minimum OS | Notes | Source |
| :--- | :--- | :--- | :--- | :--- |
| **Windows Desktop** | `MeowMSG.exe` | Windows 10 / 11 (x64) | Rust + WebView2 desktop shell | [`desktop/meowmsg-rust/`](desktop/meowmsg-rust) |
| **Windows PC Game RPC** | `MeowMSG-RPC.exe` | Windows 10 / 11 (x64) | System tray companion + live game detection | [`desktop/meowmsg-rpc-tray/`](desktop/meowmsg-rpc-tray) |
| **Android** | `MeowMSG.apk` | Android 7.0+ (API 24) | Kotlin WebView + Rust JNI (`arm64-v8a` / `armeabi-v7a`) | [`android/`](android) |
| **Android 5 Lite (Experimental)** | `MeowMSG-Android5-Lite.apk` | Android 5.0+ (API 21) | Minimal zero-dependency Java shell (`?lite=1`) | [`android-legacy/`](android-legacy) |
| **iOS** | `MeowMSG-iOS.ipa` | iOS 16.0+ (WidgetKit 16.2+) | Unsigned IPA for SideStore / AltStore + Live Activities | [`ios/`](ios) |

All native builds use the shared Rust core crate in [`native-rust/meowmsg-core/`](native-rust/meowmsg-core).

---

## Important Things to Know

### 1. Official Origin & Security Model
- Every official client connects **only** to `https://meow.tira.cat` (`APP_ORIGIN` in [`native-rust/meowmsg-core/src/lib.rs`](native-rust/meowmsg-core/src/lib.rs)) — there is no custom server endpoint override in the UI.
- Web UI updates, End-to-End Encryption (E2EE) DM keys, and new platform features load directly from `https://meow.tira.cat` (OTA web updates), so you only need to reinstall from **Releases** when the native wrapper, Rust core, or tray app changes.

### 2. Windows (`MeowMSG.exe` & `MeowMSG-RPC.exe`)
- **SmartScreen Warning:** Both Windows binaries are currently **unsigned**. Windows Defender SmartScreen may display *"Windows protected your PC"*. Verify the file's SHA-256 hash against the Release's `SHA256SUMS.txt`, then click **More info -> Run anyway**.
- **WebView2 Requirement:** `MeowMSG.exe` uses Microsoft Edge WebView2 (already preinstalled on Windows 11 and modern Windows 10).
- **PC Game Rich Presence (`MeowMSG-RPC.exe`):**
  - Sign in using your MeowMSG handle/email and password (supports 2FA prompts if enabled).
  - Lives in the Windows system tray and checks running local process names against MeowMSG's server-maintained game directory, sending RPC heartbeats when a match is found.
  - Also opens a local localhost IPC listener for custom details/state integrations and respects your account's `activityPrivacy` setting.

### 3. Android (`MeowMSG.apk` & `MeowMSG-Android5-Lite.apk`)
- **Sideloading:** Allow **"Install unknown apps"** for your browser or file manager on Android before tapping the `.apk`.
- **Which APK should I pick?**
  - Use **`MeowMSG.apk`** for Android 7.0+ devices (supports `meowmsg://` deep links, `https://meow.tira.cat` App Links, hardware-accelerated WebView, and Rust JNI bridge).
  - Use **`MeowMSG-Android5-Lite.apk`** (**Experimental**) on Android 5.0/5.1 or low-RAM legacy devices — it has zero external libraries (~26 KB) and boots into Lite Mode (`/?lite=1`) to maximize frame rate and memory stability.
- **Xiaomi / MIUI / HyperOS Dark Mode Note:** If an older APK shows inverted image colors while system Dark Mode is forced on MeowMSG, disable per-app Dark Mode for MeowMSG under *Settings -> Display -> More Dark mode options*. Current [`MainActivity.kt`](android/app/src/main/java/com/meowmsg/app/MainActivity.kt) source and the live web app explicitly opt out of Force Dark (`isAlgorithmicDarkeningAllowed = false`, `<meta name="color-scheme">`).

### 4. iOS (`MeowMSG-iOS.ipa`)
- `MeowMSG-iOS.ipa` is an **unsigned IPA** intended for sideloading via **SideStore** or **AltStore** (or personal Apple Developer signing).
- **Important for Live Activities / Dynamic Island:** When prompted during installation in SideStore or AltStore, choose **"Keep App Extensions"** so the `MeowMSGWidget` extension (`com.meowmsg.ios.widget`, iOS 16.2+) stays active for live voice-channel status and Dynamic Island controls.
- Background audio playback and camera/microphone permissions are preconfigured for WebRTC voice/video calls.

### 5. Web / PWA Alternative
- On desktop macOS/Linux, Chromebooks, or browsers where you don't want a wrapper, you can install MeowMSG directly from **`https://meow.tira.cat`** as a Progressive Web App (Chrome/Edge *"Install MeowMSG"*, or Safari *"Share -> Add to Home Screen"* on iOS/iPadOS).

---

## Building from Source

### Windows Desktop & RPC Tray (Rust)
Requires the Rust toolchain (`rustup`) on Windows (with MSVC target `x86_64-pc-windows-msvc`):

```powershell
# Desktop WebView2 client -> target/release/meowmsg-desktop.exe
cargo build --manifest-path desktop/meowmsg-rust/Cargo.toml --release

# PC Game RPC tray companion -> target/release/meowmsg-rpc-tray.exe
cargo build --manifest-path desktop/meowmsg-rpc-tray/Cargo.toml --release
```

### Android APKs (Kotlin / Java + Gradle + NDK)
- Build `native-rust/meowmsg-core` for `aarch64-linux-android` and `armv7-linux-androideabi` into `android/app/src/main/jniLibs/{arm64-v8a,armeabi-v7a}/libmeowmsg_core.so`, then build with Gradle (`assembleRelease`) in [`android/`](android) (see [`scripts/build-android-apk.ps1`](scripts/build-android-apk.ps1) for reference).
- For Android 5 Lite, build [`android-legacy/`](android-legacy) with Gradle (`assembleRelease`) — no NDK required.

### iOS (`ios/`)
- Build `native-rust/meowmsg-core` static library for `aarch64-apple-ios` into `ios/Vendor/libmeowmsg_core.a`, generate the Xcode project via `xcodegen` from [`ios/project.yml`](ios/project.yml), and archive/export using Xcode on macOS.
