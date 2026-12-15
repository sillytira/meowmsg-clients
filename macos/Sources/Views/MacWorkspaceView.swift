import SwiftUI

public struct MacWorkspaceView: View {
    @ObservedObject private var store = MeowMacStore.shared
    @ObservedObject private var auth = MeowMacAuthService.shared
    @ObservedObject private var webrtc = MeowMacWebRTCManager.shared
    @ObservedObject private var sck = ScreenCaptureKitManager.shared

    @State private var composerText = ""

    public init() {}

    public var body: some View {
        ZStack(alignment: .top) {
            MeowMacTheme.canvas.ignoresSafeArea()

            HStack(spacing: 0) {
                serverRailColumn
                Divider().overlay(MeowMacTheme.border)
                channelsAndVoiceColumn
                Divider().overlay(MeowMacTheme.border)
                centerStageAndChatColumn
                Divider().overlay(MeowMacTheme.border)
                membersColumn
            }
            .padding(.top, 26)

            MacNotificationNotchView(
                onView: { payload in
                    Task { await store.viewPayload(payload) }
                },
                onReply: { payload, text in
                    Task {
                        if let dmId = payload.dmThreadId {
                            await store.sendDmMessage(dmId: dmId, text: text)
                        } else if let cid = payload.channelId {
                            await store.sendChannelMessage(channelId: cid, text: text)
                        }
                    }
                },
                onAcceptCall: { payload in
                    guard let callerId = payload.callerUserId, let dmId = payload.dmThreadId else { return }
                    MeowMacSocketService.shared.emitCallAccept(callerUserId: callerId, dmThreadId: dmId)
                    Task {
                        await webrtc.joinRoom(roomId: "dm:\(dmId)", kind: "dm", targetId: dmId, label: payload.senderName)
                        store.selection = .stage
                    }
                },
                onDeclineCall: { payload in
                    guard let callerId = payload.callerUserId, let dmId = payload.dmThreadId else { return }
                    MeowMacSocketService.shared.emitCallDecline(callerUserId: callerId, dmThreadId: dmId)
                }
            )
        }
    }

    // MARK: - Column 1: Server Rail

    private var serverRailColumn: some View {
        VStack(spacing: 12) {
            Button {
                store.showingDmsSidebar = true
                if let first = store.dms.first {
                    Task { await store.selectDm(first.id) }
                }
            } label: {
                Image(systemName: "bubble.left.and.bubble.right.fill")
                    .font(.system(size: 18, weight: .bold))
                    .foregroundColor(store.showingDmsSidebar ? MeowMacTheme.accentInk : MeowMacTheme.accent)
                    .frame(width: 44, height: 44)
                    .background(store.showingDmsSidebar ? MeowMacTheme.accent : MeowMacTheme.elevated)
                    .clipShape(Circle())
            }
            .buttonStyle(.plain)

            Divider().frame(width: 28).overlay(MeowMacTheme.border)

            ScrollView {
                VStack(spacing: 10) {
                    ForEach(store.servers) { srv in
                        Button {
                            Task { await store.selectServer(srv.id) }
                        } label: {
                            MeowMacAvatarView(urlString: srv.iconUrl, name: srv.name, size: 44)
                                .overlay(
                                    Circle()
                                        .stroke(
                                            (!store.showingDmsSidebar && store.selectedServerId == srv.id) ? MeowMacTheme.accent : .clear,
                                            lineWidth: 2.5
                                        )
                                )
                        }
                        .buttonStyle(.plain)
                        .help(srv.name)
                    }
                }
            }

            Spacer()

            Button {
                Task {
                    store.stopSession()
                    await auth.logout()
                }
            } label: {
                Image(systemName: "rectangle.portrait.and.arrow.right")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(MeowMacTheme.textSecondary)
                    .frame(width: 38, height: 38)
                    .background(MeowMacTheme.elevated)
                    .clipShape(Circle())
            }
            .buttonStyle(.plain)
            .help("Sign Out")
        }
        .padding(.vertical, 14)
        .frame(width: 72)
        .background(MeowMacTheme.surface)
    }

    // MARK: - Column 2: Channels & Voice Rooms (or DMs)

    private var channelsAndVoiceColumn: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(store.showingDmsSidebar ? "Encrypted DMs" : (store.selectedServerDetail?.name ?? "Workspace"))
                .font(.system(size: 15, weight: .bold))
                .foregroundColor(.white)
                .padding(.horizontal, 14)
                .padding(.vertical, 14)

            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    if store.showingDmsSidebar {
                        ForEach(store.dms) { dm in
                            let selected = store.selection == .dm(dm.id)
                            Button {
                                Task { await store.selectDm(dm.id) }
                            } label: {
                                HStack(spacing: 8) {
                                    MeowMacAvatarView(urlString: dm.peer.avatarUrl, name: dm.displayTitle, size: 28, presence: dm.peer.resolvedPresence)
                                    Text(dm.displayTitle)
                                        .font(.system(size: 13, weight: .semibold))
                                        .foregroundColor(selected ? MeowMacTheme.accentInk : .white)
                                        .lineLimit(1)
                                    Spacer()
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 7)
                                .background(selected ? MeowMacTheme.accent : Color.clear)
                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                            }
                            .buttonStyle(.plain)
                        }
                    } else {
                        ForEach(store.selectedServerDetail?.channels ?? []) { ch in
                            let selected = store.selection == .channel(ch.id)
                            Button {
                                Task {
                                    if ch.isVoice {
                                        await webrtc.joinRoom(
                                            roomId: "channel:\(ch.id)",
                                            kind: "channel",
                                            targetId: ch.id,
                                            label: "#\(ch.name)"
                                        )
                                        store.selection = .stage
                                    } else {
                                        await store.selectChannel(ch.id)
                                    }
                                }
                            } label: {
                                HStack(spacing: 8) {
                                    Image(systemName: ch.isVoice ? "speaker.wave.2.fill" : "number")
                                        .font(.system(size: 12, weight: .bold))
                                        .foregroundColor(selected ? MeowMacTheme.accentInk : MeowMacTheme.accent)
                                    Text(ch.name)
                                        .font(.system(size: 13, weight: .semibold))
                                        .foregroundColor(selected ? MeowMacTheme.accentInk : .white)
                                        .lineLimit(1)
                                    Spacer()
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 7)
                                .background(selected ? MeowMacTheme.accent : Color.clear)
                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(.horizontal, 10)
            }

            Spacer()

            if webrtc.activeRoomId != nil {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 6) {
                        Circle().fill(MeowMacTheme.online).frame(width: 8, height: 8)
                        Text(webrtc.activeRoomLabel)
                            .font(.system(size: 12, weight: .bold))
                            .foregroundColor(.white)
                            .lineLimit(1)
                    }
                    HStack(spacing: 8) {
                        Button {
                            webrtc.setMuted(!webrtc.muted)
                        } label: {
                            Image(systemName: webrtc.muted ? "mic.slash.fill" : "mic.fill")
                                .foregroundColor(webrtc.muted ? MeowMacTheme.danger : .white)
                        }
                        .buttonStyle(.plain)

                        Button {
                            webrtc.setDeafened(!webrtc.deafened)
                        } label: {
                            Image(systemName: webrtc.deafened ? "speaker.slash.fill" : "headphones")
                                .foregroundColor(webrtc.deafened ? MeowMacTheme.danger : .white)
                        }
                        .buttonStyle(.plain)

                        Button {
                            sck.isCapturing ? webrtc.stopScreenShare() : webrtc.startScreenSharePicker()
                        } label: {
                            Image(systemName: "rectangle.inset.filled.and.person.filled")
                                .foregroundColor(sck.isCapturing ? MeowMacTheme.accent : .white)
                        }
                        .buttonStyle(.plain)

                        Spacer()

                        Button {
                            webrtc.leaveRoom()
                        } label: {
                            Image(systemName: "phone.down.fill")
                                .foregroundColor(MeowMacTheme.danger)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(12)
                .background(MeowMacTheme.elevated)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .padding(10)
            }
        }
        .frame(width: 230)
        .background(MeowMacTheme.surface.opacity(0.75))
    }

    // MARK: - Column 3: 1440p60 Stage + Chat

    private var centerStageAndChatColumn: some View {
        VStack(spacing: 0) {
            if webrtc.activeRoomId != nil {
                stageHeaderSection
                Divider().overlay(MeowMacTheme.border)
            }

            chatMessagesSection
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var stageHeaderSection: some View {
        VStack(spacing: 10) {
            HStack {
                Text("1440p60 Live Stage • \(webrtc.activeRoomLabel)")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundColor(.white)
                Spacer()
                Text("\(webrtc.rttMs) ms • \(webrtc.bitrateKbps) kbps")
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundColor(MeowMacTheme.accent)

                Button(sck.isCapturing ? "Switch Window" : "Share Screen (1440p60)") {
                    webrtc.startScreenSharePicker()
                }
                .font(.system(size: 11, weight: .bold))
                .foregroundColor(MeowMacTheme.accentInk)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(MeowMacTheme.accent)
                .clipShape(Capsule())
                .buttonStyle(.plain)

                if sck.isCapturing {
                    Button("Stop Share") {
                        webrtc.stopScreenShare()
                    }
                    .font(.system(size: 11, weight: .bold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(MeowMacTheme.danger)
                    .clipShape(Capsule())
                    .buttonStyle(.plain)
                }
            }

            if let remoteScreen = webrtc.remotePeers.first(where: { $0.screenTrack != nil })?.screenTrack {
                MeowMacRTCVideoView(track: remoteScreen)
                    .frame(height: 240)
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            } else if let localScreen = webrtc.localScreenTrack, webrtc.screenSharing {
                MeowMacRTCVideoView(track: localScreen)
                    .frame(height: 240)
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
        }
        .padding(14)
        .background(MeowMacTheme.surface.opacity(0.6))
    }

    private var activeMessages: [MessageRecord] {
        switch store.selection {
        case .channel(let cid): return store.channelMessages[cid] ?? []
        case .dm(let dmId): return store.dmMessages[dmId] ?? []
        case .stage: return []
        }
    }

    private var chatMessagesSection: some View {
        VStack(spacing: 0) {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    ForEach(activeMessages) { msg in
                        HStack(alignment: .top, spacing: 10) {
                            MeowMacAvatarView(urlString: msg.author.avatarUrl, name: msg.author.displayName, size: 34)
                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 6) {
                                    Text(msg.author.displayName)
                                        .font(.system(size: 13, weight: .bold))
                                        .foregroundColor(.white)
                                    if msg.isEncrypted {
                                        Image(systemName: msg.signatureVerified == true ? "lock.shield.fill" : "lock.fill")
                                            .font(.system(size: 11))
                                            .foregroundColor(MeowMacTheme.accent)
                                    }
                                }
                                Text(msg.decryptedContent ?? msg.content)
                                    .font(.system(size: 13))
                                    .foregroundColor(MeowMacTheme.textPrimary)
                                    .textSelection(.enabled)
                            }
                            Spacer()
                        }
                        .padding(10)
                        .background(MeowMacTheme.surface.opacity(0.75))
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                }
                .padding(14)
            }

            HStack(spacing: 10) {
                TextField("Send a message...", text: $composerText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
                    .foregroundColor(.white)
                    .onSubmit { sendCurrentMessage() }

                Button {
                    sendCurrentMessage()
                } label: {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.system(size: 24))
                        .foregroundColor(MeowMacTheme.accent)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(MeowMacTheme.surface.opacity(0.92))
            .macGlassCapsule(interactive: true)
            .padding(14)
        }
    }

    private func sendCurrentMessage() {
        let text = composerText
        composerText = ""
        Task {
            switch store.selection {
            case .channel(let cid):
                await store.sendChannelMessage(channelId: cid, text: text)
            case .dm(let dmId):
                await store.sendDmMessage(dmId: dmId, text: text)
            case .stage:
                break
            }
        }
    }

    // MARK: - Column 4: Members

    private var membersColumn: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Members (\(store.selectedServerDetail?.members.count ?? 0))")
                .font(.system(size: 13, weight: .bold))
                .foregroundColor(MeowMacTheme.textSecondary)
                .padding(.horizontal, 12)
                .padding(.top, 14)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 6) {
                    ForEach(store.selectedServerDetail?.members ?? []) { member in
                        HStack(spacing: 8) {
                            MeowMacAvatarView(
                                urlString: member.user.avatarUrl,
                                name: member.effectiveName,
                                size: 28,
                                presence: member.user.resolvedPresence
                            )
                            VStack(alignment: .leading, spacing: 1) {
                                Text(member.effectiveName)
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundColor(.white)
                                    .lineLimit(1)
                                if let status = member.user.customStatus, !status.isEmpty {
                                    Text(status)
                                        .font(.system(size: 10))
                                        .foregroundColor(MeowMacTheme.textMuted)
                                        .lineLimit(1)
                                }
                            }
                            Spacer()
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                    }
                }
            }
        }
        .frame(width: 210)
        .background(MeowMacTheme.surface.opacity(0.65))
    }
}
