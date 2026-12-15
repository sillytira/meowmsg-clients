import AppKit
import SwiftUI
import UserNotifications

@MainActor
final class MeowMacAppDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    private var statusItem: NSStatusItem?
    private var popover: NSPopover?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        center.requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }

        setupStatusItem()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = item.button {
            button.image = NSImage(systemSymbolName: "cat.fill", accessibilityDescription: "MeowMSG")
            button.action = #selector(togglePopover(_:))
            button.target = self
        }
        let pop = NSPopover()
        pop.behavior = .transient
        pop.contentSize = NSSize(width: 280, height: 240)
        pop.contentViewController = NSHostingController(rootView: MeowMenuBarPopoverView(onOpenWindow: { [weak self] in
            self?.openMainWindow()
        }))
        self.statusItem = item
        self.popover = pop
    }

    @objc private func togglePopover(_ sender: AnyObject?) {
        guard let button = statusItem?.button, let popover else { return }
        if popover.isShown {
            popover.performClose(sender)
        } else {
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        }
    }

    private func openMainWindow() {
        popover?.performClose(nil)
        NSApp.activate(ignoringOtherApps: true)
        if let win = NSApp.windows.first(where: { $0.canBecomeMain }) {
            win.makeKeyAndOrderFront(nil)
        }
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        let title = notification.request.content.title
        let body = notification.request.content.body
        Task { @MainActor in
            if NSApp.isActive {
                MacNotchCenter.shared.present(
                    MacNotchPayload(
                        kind: .dm,
                        senderName: title.isEmpty ? "MeowMSG" : title,
                        avatarUrl: nil,
                        previewText: body,
                        channelId: nil,
                        dmThreadId: nil,
                        serverId: nil,
                        callerUserId: nil,
                        withVideo: false
                    )
                )
                completionHandler([])
            } else {
                completionHandler([.banner, .sound])
            }
        }
    }
}

struct MeowMenuBarPopoverView: View {
    @ObservedObject private var webrtc = MeowMacWebRTCManager.shared
    @ObservedObject private var sck = ScreenCaptureKitManager.shared
    let onOpenWindow: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Circle()
                    .fill(sck.isCapturing ? MeowMacTheme.accent : (webrtc.activeRoomId != nil ? MeowMacTheme.online : Color.gray))
                    .frame(width: 9, height: 9)
                Text(sck.isCapturing ? "Broadcast Active • Background Safe" : "MeowMSG Native")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundColor(.white)
            }

            Divider().overlay(MeowMacTheme.border)

            Button {
                ScreenCaptureKitManager.shared.presentPicker()
            } label: {
                Label("Switch Window", systemImage: "macwindow.on.rectangle")
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.plain)

            Button {
                webrtc.setMuted(!webrtc.muted)
            } label: {
                Label(webrtc.muted ? "Unmute Microphone" : "Mute Microphone", systemImage: webrtc.muted ? "mic.slash.fill" : "mic.fill")
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.plain)

            if sck.isCapturing {
                Button {
                    webrtc.stopScreenShare()
                } label: {
                    Label("Stop Broadcast", systemImage: "stop.circle.fill")
                        .foregroundColor(MeowMacTheme.danger)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.plain)
            }

            Divider().overlay(MeowMacTheme.border)

            HStack {
                Button("Open MeowMSG") {
                    onOpenWindow()
                }
                .font(.system(size: 12, weight: .bold))
                .foregroundColor(MeowMacTheme.accentInk)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(MeowMacTheme.accent)
                .clipShape(Capsule())
                .buttonStyle(.plain)

                Spacer()

                Button("Quit") {
                    NSApp.terminate(nil)
                }
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(MeowMacTheme.textSecondary)
                .buttonStyle(.plain)
            }
        }
        .padding(16)
        .background(MeowMacTheme.canvas)
        .preferredColorScheme(.dark)
    }
}

@main
struct MeowMacApp: App {
    @NSApplicationDelegateAdaptor(MeowMacAppDelegate.self) private var appDelegate
    @ObservedObject private var auth = MeowMacAuthService.shared
    @ObservedObject private var store = MeowMacStore.shared

    var body: some Scene {
        WindowGroup {
            ZStack {
                MeowMacTheme.canvas.ignoresSafeArea()
                if auth.isCheckingSession {
                    VStack(spacing: 12) {
                        Image(systemName: "cat.fill")
                            .font(.system(size: 38, weight: .bold))
                            .foregroundColor(MeowMacTheme.accent)
                        ProgressView()
                    }
                } else if auth.currentUser != nil {
                    MacWorkspaceView()
                } else {
                    MacAuthView()
                }
            }
            .frame(minWidth: 1020, minHeight: 680)
            .preferredColorScheme(.dark)
            .task {
                await auth.bootstrapAndRestoreSession()
                if auth.currentUser != nil {
                    await store.startSessionIfAuthenticated()
                }
            }
        }
        .windowStyle(.hiddenTitleBar)
        .windowToolbarStyle(.unified(showsTitle: false))
    }
}
