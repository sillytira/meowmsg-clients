import SwiftUI
import UIKit
import UserNotifications

final class MeowNotificationDelegate: NSObject, UNUserNotificationCenterDelegate {
    static let shared = MeowNotificationDelegate()

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        let userInfo = notification.request.content.userInfo
        let title = notification.request.content.title
        let body = notification.request.content.body

        Task { @MainActor in
            if UIApplication.shared.applicationState == .active {
                let dmId = userInfo["dmThreadId"] as? String
                let channelId = userInfo["channelId"] as? String
                let serverId = userInfo["serverId"] as? String
                let kindRaw = userInfo["kind"] as? String
                let kind: InAppNotchKind = kindRaw == "call" ? .call : (dmId != nil ? .dm : .mention)

                InAppNotchCenter.shared.present(
                    InAppNotchPayload(
                        kind: kind,
                        senderName: title.isEmpty ? "MeowMSG" : title,
                        senderHandle: "",
                        avatarUrl: nil,
                        previewText: body,
                        channelId: channelId,
                        dmThreadId: dmId,
                        serverId: serverId,
                        callerUserId: userInfo["callerUserId"] as? String,
                        withVideo: (userInfo["withVideo"] as? Bool) ?? false
                    )
                )
                // Suppress duplicate system banner when active in-app
                completionHandler([])
            } else {
                if #available(iOS 14.0, *) {
                    completionHandler([.banner, .list, .sound, .badge])
                } else {
                    completionHandler([.alert, .sound, .badge])
                }
            }
        }
    }
}

@main
struct MeowMSGApp: App {
    @ObservedObject private var auth = MeowAuthService.shared
    @ObservedObject private var store = MeowAppStore.shared
    @Environment(\.scenePhase) private var scenePhase

    init() {
        let center = UNUserNotificationCenter.current()
        center.delegate = MeowNotificationDelegate.shared
        center.requestAuthorization(options: [.alert, .badge, .sound]) { _, _ in }
    }

    var body: some Scene {
        WindowGroup {
            ZStack {
                MeowTheme.canvas.ignoresSafeArea()

                if auth.isCheckingSession {
                    VStack(spacing: 12) {
                        Image(systemName: "cat.fill")
                            .font(.system(size: 40, weight: .bold))
                            .foregroundColor(MeowTheme.accent)
                        Text("MeowMSG")
                            .font(.system(size: 22, weight: .heavy))
                            .foregroundColor(.white)
                        ProgressView()
                            .tint(MeowTheme.accent)
                    }
                } else if auth.currentUser != nil {
                    MainTabShellView()
                        .transition(.opacity)
                } else {
                    AuthView()
                        .transition(.opacity)
                }
            }
            .preferredColorScheme(.dark)
            .task {
                await auth.bootstrapAndRestoreSession()
                if auth.currentUser != nil {
                    await store.startSessionIfAuthenticated()
                }
            }
            .onChange(of: scenePhase) { newPhase in
                MeowSocketService.shared.emitWindowFocus(newPhase == .active)
            }
            .onOpenURL { url in
                handleIncomingURL(url)
            }
            .onContinueUserActivity(NSUserActivityTypeBrowsingWeb) { activity in
                if let url = activity.webpageURL {
                    handleIncomingURL(url)
                }
            }
        }
    }

    private func handleIncomingURL(_ url: URL) {
        if url.scheme?.lowercased() == "meowmsg", url.host == "voice-call" {
            store.selectedTab = .voice
            return
        }
        let comps = url.pathComponents
        if let idx = comps.firstIndex(of: "invite"), idx + 1 < comps.count {
            let code = comps[idx + 1]
            Task {
                try? await MeowApiClient.shared.joinServerByInvite(code: code)
                await store.refreshWorkspace()
            }
        }
    }
}
