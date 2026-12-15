import SwiftUI

public struct MainTabShellView: View {
    @ObservedObject private var store = MeowAppStore.shared
    @ObservedObject private var webrtc = MeowWebRTCManager.shared
    @Namespace private var glassNamespace

    public init() {}

    public var body: some View {
        ZStack(alignment: .bottom) {
            MeowTheme.canvas.ignoresSafeArea()

            Group {
                switch store.selectedTab {
                case .servers:
                    ServerChatView()
                case .dms:
                    DmListView()
                case .voice:
                    VoiceStageView()
                case .profile:
                    ProfileView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            VStack(spacing: 8) {
                if webrtc.activeRoomId != nil && store.selectedTab != .voice {
                    activeCallFloatingPill
                }
                floatingLiquidGlassTabBar
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 8)

            InAppDynamicIslandNotch(
                onJump: { payload in
                    Task { await store.jump(to: payload) }
                },
                onReply: { payload, replyText in
                    Task {
                        if let dmId = payload.dmThreadId {
                            await store.sendDmMessage(dmId: dmId, text: replyText)
                        } else if let cid = payload.channelId {
                            await store.sendChannelMessage(channelId: cid, text: replyText)
                        }
                    }
                },
                onAcceptCall: { payload in
                    guard let callerId = payload.callerUserId else { return }
                    MeowSocketService.shared.emitCallAccept(callerUserId: callerId, dmThreadId: payload.dmThreadId ?? "")
                    Task {
                        if let dmId = payload.dmThreadId {
                            _ = await webrtc.joinRoom(
                                roomId: "dm:\(dmId)",
                                kind: "dm",
                                targetId: dmId,
                                label: payload.senderName,
                                withVideo: payload.withVideo
                            )
                            store.selectedTab = .voice
                        }
                    }
                },
                onDeclineCall: { payload in
                    guard let callerId = payload.callerUserId else { return }
                    MeowSocketService.shared.emitCallDecline(callerUserId: callerId, dmThreadId: payload.dmThreadId ?? "")
                }
            )
        }
    }

    private var activeCallFloatingPill: some View {
        Button {
            withAnimation(.spring(response: 0.35, dampingFraction: 0.82)) {
                store.selectedTab = .voice
            }
        } label: {
            HStack(spacing: 10) {
                Circle()
                    .fill(webrtc.screenSharing ? MeowTheme.accent : MeowTheme.online)
                    .frame(width: 8, height: 8)
                Text(webrtc.activeRoomLabel.isEmpty ? "Voice Connected" : webrtc.activeRoomLabel)
                    .font(.system(size: 13, weight: .bold))
                    .foregroundColor(.white)
                    .lineLimit(1)
                if webrtc.screenSharing {
                    Text("LIVE • \(webrtc.resolutionLabel)")
                        .font(.system(size: 10, weight: .heavy))
                        .foregroundColor(MeowTheme.accentInk)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(MeowTheme.accent)
                        .clipShape(Capsule())
                }
                Spacer()
                Button {
                    webrtc.setMuted(!webrtc.muted)
                } label: {
                    Image(systemName: webrtc.muted ? "mic.slash.fill" : "mic.fill")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(webrtc.muted ? MeowTheme.danger : .white)
                }
                Button {
                    webrtc.leaveRoom()
                } label: {
                    Image(systemName: "phone.down.fill")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundColor(MeowTheme.danger)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .meowGlassCapsule(interactive: true)
        }
        .buttonStyle(.plain)
    }

    private var floatingLiquidGlassTabBar: some View {
        MeowGlassContainer(spacing: 8) {
            HStack(spacing: 4) {
                tabItem(tab: .servers, title: "Servers", icon: "square.stack.3d.up.fill")
                tabItem(tab: .dms, title: "DMs", icon: "bubble.left.and.bubble.right.fill")
                tabItem(tab: .voice, title: "Voice", icon: "waveform.circle.fill", badge: webrtc.activeRoomId != nil)
                tabItem(tab: .profile, title: "Profile", icon: "person.crop.circle.fill")
            }
            .padding(6)
            .meowGlassCapsule(interactive: true)
            .meowGlassUnion(id: "main-tab-bar", namespace: glassNamespace)
        }
    }

    private func tabItem(tab: MeowMainTab, title: String, icon: String, badge: Bool = false) -> some View {
        let isSelected = store.selectedTab == tab
        return Button {
            withAnimation(.spring(response: 0.34, dampingFraction: 0.8)) {
                store.selectedTab = tab
            }
        } label: {
            VStack(spacing: 3) {
                ZStack(alignment: .topTrailing) {
                    Image(systemName: icon)
                        .font(.system(size: 17, weight: .semibold))
                    if badge {
                        Circle()
                            .fill(MeowTheme.online)
                            .frame(width: 7, height: 7)
                            .offset(x: 4, y: -2)
                    }
                }
                Text(title)
                    .font(.system(size: 10, weight: .bold))
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .foregroundColor(isSelected ? MeowTheme.accentInk : MeowTheme.textSecondary)
            .background {
                if isSelected {
                    Capsule()
                        .fill(MeowTheme.accent)
                        .meowGlassID("selected-tab", in: glassNamespace)
                }
            }
        }
        .buttonStyle(.plain)
    }
}
