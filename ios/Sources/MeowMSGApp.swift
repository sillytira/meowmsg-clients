import ActivityKit
import SwiftUI
import UIKit
import UserNotifications
import WebKit

private let meowDarkBg = Color(red: 17.0 / 255.0, green: 17.0 / 255.0, blue: 20.0 / 255.0)
private let meowDarkUIColor = UIColor(red: 17.0 / 255.0, green: 17.0 / 255.0, blue: 20.0 / 255.0, alpha: 1.0)
private let meowAccentColor = Color(red: 1.0, green: 176.0 / 255.0, blue: 103.0 / 255.0)

final class MeowNotificationDelegate: NSObject, UNUserNotificationCenterDelegate {
    static let shared = MeowNotificationDelegate()

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        if #available(iOS 14.0, *) {
            completionHandler([.banner, .list, .sound, .badge])
        } else {
            completionHandler([.alert, .sound, .badge])
        }
    }
}

@main
struct MeowMSGApp: App {
    @State private var isReady = false
    @State private var deepLinkUrl: URL? = nil

    init() {
        let center = UNUserNotificationCenter.current()
        center.delegate = MeowNotificationDelegate.shared
        center.requestAuthorization(options: [.alert, .badge, .sound]) { _, _ in }
    }

    private func normalizeIncomingUrl(_ incoming: URL) -> URL? {
        if incoming.scheme?.lowercased() == "meowmsg" {
            let hostPart = incoming.host ?? ""
            let pathPart = incoming.path
            let combined = (hostPart.isEmpty ? "" : "/\(hostPart)") + pathPart
            let cleanPath = combined.isEmpty ? "/" : combined
            return URL(string: "\(String(cString: meow_app_origin()))\(cleanPath)")
        }
        if incoming.host == "meow.tira.cat" {
            return incoming
        }
        return nil
    }

    var body: some Scene {
        WindowGroup {
            ZStack {
                meowDarkBg.ignoresSafeArea()

                MeowWebContainer(
                    deepLinkUrl: $deepLinkUrl,
                    onFirstLoad: {
                        withAnimation(.spring(response: 0.44, dampingFraction: 0.84)) {
                            isReady = true
                        }
                    }
                )
                .ignoresSafeArea()
                .opacity(isReady ? 1.0 : 0.0)
                .scaleEffect(isReady ? 1.0 : 0.985)

                if !isReady {
                    VStack(spacing: 14) {
                        Image(systemName: "sparkles")
                            .font(.system(size: 38, weight: .semibold))
                            .foregroundColor(meowAccentColor)
                        Text("MeowMSG")
                            .font(.system(size: 20, weight: .bold))
                            .foregroundColor(.white)
                    }
                    .transition(.opacity.combined(with: .scale(scale: 0.94)))
                }
            }
            .preferredColorScheme(.dark)
            .onOpenURL { url in
                if let resolved = normalizeIncomingUrl(url) {
                    deepLinkUrl = resolved
                }
            }
            .onContinueUserActivity(NSUserActivityTypeBrowsingWeb) { activity in
                if let webUrl = activity.webpageURL, let resolved = normalizeIncomingUrl(webUrl) {
                    deepLinkUrl = resolved
                }
            }
        }
    }
}

struct MeowWebContainer: UIViewRepresentable {
    @Binding var deepLinkUrl: URL?
    let onFirstLoad: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onFirstLoad: onFirstLoad)
    }

    func makeUIView(context: Context) -> WKWebView {
        let contentController = WKUserContentController()
        let bootstrapJs = String(cString: meow_ios_bootstrap_js())
        let script = WKUserScript(source: bootstrapJs, injectionTime: .atDocumentStart, forMainFrameOnly: false)
        contentController.addUserScript(script)
        contentController.add(context.coordinator, name: "meowHaptic")
        contentController.add(context.coordinator, name: "meowNotify")
        contentController.add(context.coordinator, name: "meowNotifPerm")
        contentController.add(context.coordinator, name: "meowVoiceActivity")
        contentController.add(context.coordinator, name: "meowShare")
        contentController.add(context.coordinator, name: "meowScreenControl")
        contentController.addScriptMessageHandler(context.coordinator, contentWorld: .page, name: "meowScreenFrame")

        let config = WKWebViewConfiguration()
        config.userContentController = contentController
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        config.applicationNameForUserAgent = String(cString: meow_user_agent_ios())

        let webView = WKWebView(frame: .zero, configuration: config)
        webView.isOpaque = false
        webView.backgroundColor = meowDarkUIColor
        webView.scrollView.backgroundColor = meowDarkUIColor
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        webView.scrollView.bounces = true
        webView.allowsBackForwardNavigationGestures = true
        webView.navigationDelegate = context.coordinator

        context.coordinator.bind(webView: webView)

        let originStr = String(cString: meow_app_origin())
        if let targetUrl = deepLinkUrl ?? URL(string: originStr) {
            webView.load(URLRequest(url: targetUrl))
            if deepLinkUrl != nil {
                DispatchQueue.main.async { self.deepLinkUrl = nil }
            }
        }

        context.coordinator.startOtaCheck(webView: webView)
        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {
        if let nextUrl = deepLinkUrl {
            uiView.load(URLRequest(url: nextUrl))
            DispatchQueue.main.async { self.deepLinkUrl = nil }
        }
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKScriptMessageHandler, WKScriptMessageHandlerWithReply {
        private let onFirstLoad: () -> Void
        private weak var webView: WKWebView?
        private var didFinishInitialLoad = false
        private var lastKnownBuild: String?
        private var voiceActionObserver: NSObjectProtocol?
        private var cachedAvatarUrl: String = ""
        private var cachedAvatarData: Data?
        private var currentActivityId: String?
        private var voiceSyncTask: Task<Void, Never>?
        private var pendingScreenShareStart = false
        private var lastLiveActivityError: String = ""

        init(onFirstLoad: @escaping () -> Void) {
            self.onFirstLoad = onFirstLoad
            super.init()
            voiceActionObserver = NotificationCenter.default.addObserver(
                forName: .meowVoiceAction,
                object: nil,
                queue: .main
            ) { [weak self] note in
                guard let self, let action = note.object as? String else { return }
                let safeAction = action.replacingOccurrences(of: "'", with: "")
                self.webView?.evaluateJavaScript(
                    "window.__meowNativeVoiceAction && window.__meowNativeVoiceAction('\(safeAction)');",
                    completionHandler: nil
                )
            }
        }

        deinit {
            if let obs = voiceActionObserver {
                NotificationCenter.default.removeObserver(obs)
            }
        }

        func bind(webView: WKWebView) {
            self.webView = webView
            BroadcastBridgeServer.shared.onFirstFrame = { [weak self] in
                guard let self, self.pendingScreenShareStart else { return }
                self.pendingScreenShareStart = false
                self.webView?.evaluateJavaScript(
                    "window.__resolveMeowScreenShare && window.__resolveMeowScreenShare(true, '');",
                    completionHandler: nil
                )
            }
            BroadcastBridgeServer.shared.onBroadcastEnded = { [weak self] in
                self?.webView?.evaluateJavaScript(
                    "window.__meowOnNativeScreenEnded && window.__meowOnNativeScreenEnded();",
                    completionHandler: nil
                )
            }
            BroadcastBridgeServer.shared.ensureStarted()
            syncNotificationStatus()
            syncLiveActivityDiag()
        }

        func userContentController(
            _ userContentController: WKUserContentController,
            didReceive message: WKScriptMessage,
            replyHandler: @escaping (Any?, String?) -> Void
        ) {
            if message.name == "meowScreenFrame" {
                let lastSeq = (message.body as? Int) ?? (message.body as? NSNumber)?.intValue ?? 0
                replyHandler(BroadcastBridgeServer.shared.popLatestFrameIfNewer(than: lastSeq), nil)
                return
            }
            replyHandler(nil, nil)
        }

        private func syncLiveActivityDiag() {
            let hasWidgetPlugin = FileManager.default.fileExists(
                atPath: Bundle.main.builtInPlugInsPath?.appending("/MeowMSGWidget.appex") ?? ""
            )
            var enabled = false
            if #available(iOS 16.2, *) {
                enabled = ActivityAuthorizationInfo().areActivitiesEnabled
            }
            let escapedErr = lastLiveActivityError
                .replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: "'", with: "\\'")
            let activeId = currentActivityId ?? ""
            let js = "window.__meowLiveActivityDiag = { enabled: \(enabled), hasWidgetPlugin: \(hasWidgetPlugin), activeId: '\(activeId)', error: '\(escapedErr)', appBuild: '1.0.1-ios-rust' };"
            DispatchQueue.main.async {
                self.webView?.evaluateJavaScript(js, completionHandler: nil)
            }
        }

        private func syncNotificationStatus() {
            UNUserNotificationCenter.current().getNotificationSettings { [weak self] settings in
                let status: String
                switch settings.authorizationStatus {
                case .authorized, .provisional, .ephemeral:
                    status = "granted"
                case .denied:
                    status = "denied"
                default:
                    status = "default"
                }
                DispatchQueue.main.async {
                    self?.webView?.evaluateJavaScript(
                        "window.__meowNativeNotifPerm = '\(status)';",
                        completionHandler: nil
                    )
                }
            }
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            syncNotificationStatus()
            syncLiveActivityDiag()
            if !didFinishInitialLoad {
                didFinishInitialLoad = true
                DispatchQueue.main.async {
                    self.onFirstLoad()
                }
            }
        }

        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            switch message.name {
            case "meowHaptic":
                let kind = (message.body as? String) ?? "light"
                DispatchQueue.main.async {
                    switch kind {
                    case "success":
                        UINotificationFeedbackGenerator().notificationOccurred(.success)
                    case "warning":
                        UINotificationFeedbackGenerator().notificationOccurred(.warning)
                    case "error":
                        UINotificationFeedbackGenerator().notificationOccurred(.error)
                    case "medium":
                        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                    default:
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    }
                }
            case "meowNotifPerm":
                UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .badge, .sound]) { [weak self] granted, _ in
                    UNUserNotificationCenter.current().getNotificationSettings { settings in
                        let resolved: String
                        if granted || settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional {
                            resolved = "granted"
                        } else if settings.authorizationStatus == .denied {
                            resolved = "denied"
                        } else {
                            resolved = "default"
                        }
                        DispatchQueue.main.async {
                            self?.webView?.evaluateJavaScript(
                                "window.__meowNativeNotifPerm='\(resolved)'; window.__resolveMeowNotifPerm && window.__resolveMeowNotifPerm('\(resolved)');",
                                completionHandler: nil
                            )
                        }
                    }
                }
            case "meowNotify":
                guard let dict = message.body as? [String: Any] else { return }
                let content = UNMutableNotificationContent()
                content.title = (dict["title"] as? String) ?? "MeowMSG"
                content.body = (dict["body"] as? String) ?? ""
                content.sound = .default
                let id = (dict["tag"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? UUID().uuidString
                let request = UNNotificationRequest(identifier: id, content: content, trigger: nil)
                UNUserNotificationCenter.current().add(request, withCompletionHandler: nil)
            case "meowVoiceActivity":
                guard let dict = message.body as? [String: Any] else { return }
                if #available(iOS 16.2, *) {
                    handleVoiceActivityUpdate(dict: dict)
                }
            case "meowShare":
                guard let dict = message.body as? [String: Any] else { return }
                let text = (dict["text"] as? String) ?? ""
                guard !text.isEmpty else { return }
                DispatchQueue.main.async {
                    let av = UIActivityViewController(activityItems: [text], applicationActivities: nil)
                    if let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene,
                       let root = scene.windows.first?.rootViewController {
                        root.present(av, animated: true)
                    }
                }
            case "meowScreenControl":
                guard let dict = message.body as? [String: Any],
                      let action = dict["action"] as? String else { return }
                switch action {
                case "start":
                    BroadcastBridgeServer.shared.ensureStarted()
                    pendingScreenShareStart = true
                    DispatchQueue.main.async { [weak self] in
                        guard let self, let webView = self.webView else { return }
                        BroadcastBridgeServer.shared.presentSystemBroadcastPicker(in: webView)
                    }
                case "stop":
                    pendingScreenShareStart = false
                    BroadcastBridgeServer.shared.stopAll()
                case "callActive":
                    let active = (dict["active"] as? Bool) ?? false
                    BroadcastBridgeServer.shared.setBackgroundAudioKeepalive(active)
                default:
                    break
                }
            default:
                break
            }
        }

        @available(iOS 16.2, *)
        private func handleVoiceActivityUpdate(dict: [String: Any]) {
            let isActive = (dict["active"] as? Bool) ?? false
            if !isActive {
                currentActivityId = nil
                lastLiveActivityError = ""
                voiceSyncTask?.cancel()
                voiceSyncTask = Task {
                    for activity in Activity<MeowVoiceCallAttributes>.activities {
                        await activity.end(nil, dismissalPolicy: .immediate)
                    }
                    self.syncLiveActivityDiag()
                }
                return
            }

            let info = ActivityAuthorizationInfo()
            guard info.areActivitiesEnabled else {
                lastLiveActivityError = "Live Activities are disabled in iOS Settings -> MeowMSG (or widget extension missing)."
                syncLiveActivityDiag()
                return
            }

            let roomId = (dict["roomId"] as? String) ?? "voice"
            let displayName = (dict["displayName"] as? String) ?? "MeowMSG Call"
            let subtitle = (dict["subtitle"] as? String) ?? "Connected"
            let avatarUrl = (dict["avatarUrl"] as? String) ?? ""
            let startMs = (dict["startTimeMs"] as? Double) ?? (Date().timeIntervalSince1970 * 1000.0)
            let startDate = Date(timeIntervalSince1970: startMs / 1000.0)
            let muted = (dict["muted"] as? Bool) ?? false
            let deafened = (dict["deafened"] as? Bool) ?? false

            let applyState: (Data?) -> Void = { [weak self] thumbData in
                guard let self else { return }
                let state = MeowVoiceCallAttributes.ContentState(
                    displayName: displayName,
                    subtitle: subtitle,
                    avatarThumbData: thumbData,
                    callStartDate: startDate,
                    muted: muted,
                    deafened: deafened
                )
                let prevTask = self.voiceSyncTask
                self.voiceSyncTask = Task {
                    _ = await prevTask?.value
                    if Task.isCancelled { return }
                    if let existing = Activity<MeowVoiceCallAttributes>.activities.first(where: { $0.attributes.roomId == roomId }) {
                        await existing.update(ActivityContent(state: state, staleDate: nil))
                        self.currentActivityId = existing.id
                        self.lastLiveActivityError = ""
                    } else {
                        for old in Activity<MeowVoiceCallAttributes>.activities {
                            await old.end(nil, dismissalPolicy: .immediate)
                        }
                        let attrs = MeowVoiceCallAttributes(roomId: roomId)
                        do {
                            let created = try Activity.request(
                                attributes: attrs,
                                content: ActivityContent(state: state, staleDate: nil),
                                pushType: nil
                            )
                            self.currentActivityId = created.id
                            self.lastLiveActivityError = ""
                        } catch {
                            self.lastLiveActivityError = error.localizedDescription
                        }
                    }
                    self.syncLiveActivityDiag()
                }
            }

            if !avatarUrl.isEmpty, avatarUrl == cachedAvatarUrl, let cachedAvatarData {
                applyState(cachedAvatarData)
                return
            }

            applyState(nil)

            if !avatarUrl.isEmpty, let url = URL(string: avatarUrl) {
                URLSession.shared.dataTask(with: url) { [weak self] data, _, _ in
                    guard let self, let data, let image = UIImage(data: data) else { return }
                    let renderer = UIGraphicsImageRenderer(size: CGSize(width: 36, height: 36))
                    let scaled = renderer.image { _ in
                        image.draw(in: CGRect(x: 0, y: 0, width: 36, height: 36))
                    }
                    guard let jpeg = scaled.jpegData(compressionQuality: 0.42), jpeg.count <= 1800 else { return }
                    DispatchQueue.main.async {
                        self.cachedAvatarUrl = avatarUrl
                        self.cachedAvatarData = jpeg
                        applyState(jpeg)
                    }
                }.resume()
            }
        }

        func startOtaCheck(webView: WKWebView) {
            let manifestStr = String(cString: meow_manifest_url())
            guard let manifestUrl = URL(string: manifestStr) else { return }
            URLSession.shared.dataTask(with: manifestUrl) { [weak self, weak webView] data, _, _ in
                guard let self, let data,
                      let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let build = obj["webBuild"] as? String else { return }
                if self.lastKnownBuild == nil {
                    self.lastKnownBuild = build
                } else if self.lastKnownBuild != build {
                    self.lastKnownBuild = build
                    DispatchQueue.main.async {
                        webView?.reload()
                    }
                }
            }.resume()
        }
    }
}
