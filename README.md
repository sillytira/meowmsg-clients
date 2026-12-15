# MeowMSG Native Clients (v2.0.0)

Official pure-native client applications and Rich Presence companion apps for **[MeowMSG](https://meow.tira.cat)**, along with their inspectable source code.

> **Important:** Download prebuilt installers directly from the **[Releases](https://github.com/star-glower/meowmsg-clients/releases)** page or **[https://meow.tira.cat/downloads](https://meow.tira.cat/downloads)**.

---

## Available Clients

| Platform | Binary | Minimum OS | Notes | Source |
| :--- | :--- | :--- | :--- | :--- |
| **Windows 11 Desktop** | `MeowMSG-Windows-WinUI3-x64.zip` (`MeowMSG.exe`) | Windows 10 / 11 (x64) | Native WinUI 3 + Mica, Titlebar Notification Notch, `Windows.Graphics.Capture` + WASAPI Loopback, Tray/RPC | [`desktop/meowmsg-win/`](desktop/meowmsg-win) |
| **Windows PC Game RPC** | `MeowMSG-RPC.exe` | Windows 10 / 11 (x64) | Standalone system tray Rich Presence companion + live game detection | [`desktop/meowmsg-rpc-tray/`](desktop/meowmsg-rpc-tray) |
| **macOS** | `MeowMSG-macOS.dmg` | macOS 14.0+ (macOS 26 Liquid Glass) | Native SwiftUI + Liquid Glass, Menu Bar daemon, Top Notification Notch, ScreenCaptureKit 1440p60 + Passkeys | [`macos/`](macos) |
| **Linux** | `MeowMSG-Linux.AppImage` | x86_64 Wayland / X11 | Native GTK4 + libadwaita, Top Notification Notch, `xdg-desktop-portal` PipeWire + GStreamer WebRTC, Tray | [`desktop/meowmsg-linux/`](desktop/meowmsg-linux) |
| **Android** | `MeowMSG.apk` | Android 7.0+ (API 24) | Kotlin + Jetpack Compose Material 3, MediaProjection ForegroundService screenshare + PiP + Passkeys | [`android/`](android) |
| **Android 5 Lite (Experimental)** | `MeowMSG-Android5-Lite.apk` | Android 5.0+ (API 21) | Minimal zero-dependency Java shell (`?lite=1`) | [`android-legacy/`](android-legacy) |
| **iOS** | `MeowMSG-iOS.ipa` | iOS 16.0+ (iOS 26 Liquid Glass) | Native SwiftUI + UIKit Liquid Glass, In-App Dynamic Island Notch, ReplayKit background screenshare (`MeowMSGBroadcast`) + Live Activities (`MeowMSGWidget`) + Passkeys | [`ios/`](ios) |

---

## Important Things to Know

### 1. Official Origin & Security Model
- Every official client connects exclusively to `https://meow.tira.cat` — there is no arbitrary server override in the consumer UI.
- Direct Messages use **ECDH P-256 + AES-256-GCM End-to-End Encryption (E2EE)** synchronized natively via your OS keystore (Apple Keychain / Android Keystore & Tink / Windows DPAPI).

### 2. Windows (`MeowMSG-Windows-WinUI3-x64.zip`, `MeowMSG.exe` & `MeowMSG-RPC.exe`)
- **Recommended Download:** Extract `MeowMSG-Windows-WinUI3-x64.zip` and launch `MeowMSG.exe` inside the extracted folder (bundles the self-contained .NET 8 + Windows App SDK 1.6 WinUI 3 runtime and `MeowMSG-RPC.exe`).
- **SmartScreen Warning:** Windows binaries are currently **unsigned**. Verify the SHA-256 hash against the Release's `SHA256SUMS.txt`, then click **More info -> Run anyway**.

### 3. macOS (`MeowMSG-macOS.dmg`)
- Built natively with Xcode 26.3 (`SWIFT_VERSION 5.9`) featuring `#available(macOS 26.0, *)` Apple Liquid Glass, Menu Bar background persistence (`ScreenCaptureKit` 1440p60 + per-app audio), and native Passkeys.
- Since the `.dmg` is unsigned for open distribution, right-click `MeowMSG.app` -> **Open** (or allow in *System Settings -> Privacy & Security*) on first launch, and grant **Screen Recording** when prompted.

### 4. Linux (`MeowMSG-Linux.AppImage`)
- Make executable and launch: `chmod +x MeowMSG-Linux.AppImage && ./MeowMSG-Linux.AppImage`.
- Supports native Wayland `xdg-desktop-portal` + PipeWire screen casting cleanly when switching workspaces/windows.

### 5. Android (`MeowMSG.apk` & `MeowMSG-Android5-Lite.apk`)
- Allow **"Install unknown apps"** for your browser or file manager before tapping the `.apk`.
- Use **`MeowMSG.apk`** for Android 7.0+ (Jetpack Compose native client with `MediaProjection` foreground-service background screenshare + PiP).
- Use **`MeowMSG-Android5-Lite.apk`** (**Experimental**) on Android 5.0/5.1 or low-RAM devices.

### 6. iOS (`MeowMSG-iOS.ipa`)
- Unsigned IPA built with **Xcode 26.3 / Swift 6.2.4** for sideloading via **SideStore**, **AltStore**, or personal developer signing.
- **Keep App Extensions:** When installing in SideStore or AltStore, choose **"Keep App Extensions"** so both `MeowMSGBroadcast` (background ReplayKit screensharing) and `MeowMSGWidget` (Live Activities) remain active.
- Native **Apple Liquid Glass** (`GlassEffectContainer`, `.glassEffect`) activates automatically on iOS 26+ (with smooth `.ultraThinMaterial` fallback on iOS 16–18).

---

## Building from Source

See [`.github/workflows/`](.github/workflows) for reproducible CI build definitions across all platforms (`build-ios-ipa.yml`, `build-macos-dmg.yml`, `build-windows-exe.yml`, `build-linux-appimage.yml`, `build-android-apk.yml`, `build-android-lite-apk.yml`).
