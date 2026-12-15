import SwiftUI
import WebRTC

public struct ServerChatView: View {
    @ObservedObject private var store = MeowAppStore.shared
    @ObservedObject private var webrtc = MeowWebRTCManager.shared

    @State private var composerText = ""
    @State private var showServerDrawer = false
    @State private var showSearchAlert = false
    @State private var searchQuery = ""
    @State private var replyToMessage: MessageRecord?
    @Namespace private var composerGlassNS

    public init() {}

    private var activeChannel: ChannelSummary? {
        store.selectedServerDetail?.channels.first(where: { $0.id == store.selectedChannelId })
    }

    private var currentMessages: [MessageRecord] {
        guard let cid = store.selectedChannelId else { return [] }
        let base = store.channelMessages[cid] ?? []
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if q.isEmpty { return base }
        return base.filter {
            ($0.decryptedContent ?? $0.content).lowercased().contains(q) ||
                $0.author.displayName.lowercased().contains(q)
        }
    }

    private var activeScreenPreviewTrack: RTCVideoTrack? {
        if webrtc.screenSharing, let local = webrtc.localScreenTrack {
            return local
        }
        return webrtc.remotePeers.first(where: { $0.screenTrack != nil })?.screenTrack
    }

    public var body: some View {
        ZStack(alignment: .top) {
            MeowTheme.canvas.ignoresSafeArea()

            // Subtle showcase warm-amber ambient glow behind obsidian chat
            RadialGradient(
                colors: [MeowTheme.accent.opacity(0.09), Color.clear],
                center: .top,
                startRadius: 10,
                endRadius: 340
            )
            .ignoresSafeArea()

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 12) {
                        Color.clear.frame(height: 66)

                        if let screenTrack = activeScreenPreviewTrack {
                            inlineLiveScreenShareCard(track: screenTrack)
                        }

                        if currentMessages.isEmpty {
                            emptyChannelState
                        } else {
                            ForEach(currentMessages) { msg in
                                MessageBubbleRow(message: msg) {
                                    replyToMessage = msg
                                }
                                .id(msg.id)
                            }
                        }

                        Color.clear.frame(height: 148)
                    }
                    .padding(.horizontal, 14)
                }
                .onChange(of: currentMessages.count) { _ in
                    if let lastId = currentMessages.last?.id {
                        withAnimation(.easeOut(duration: 0.2)) {
                            proxy.scrollTo(lastId, anchor: .bottom)
                        }
                    }
                }
            }

            VStack(spacing: 0) {
                floatingChannelHeaderPill
                    .padding(.horizontal, 14)
                    .padding(.top, 8)
                Spacer()
                if activeChannel?.isVoice != true {
                    floatingComposerCapsule
                        .padding(.horizontal, 14)
                        .padding(.bottom, 86)
                }
            }
        }
        .sheet(isPresented: $showServerDrawer) {
            ServerChannelDrawerSheet(isPresented: $showServerDrawer)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
        .alert("Search Channel", isPresented: $showSearchAlert) {
            TextField("Filter messages...", text: $searchQuery)
            Button("Clear", role: .destructive) { searchQuery = "" }
            Button("Done", role: .cancel) {}
        }
    }

    private var floatingChannelHeaderPill: some View {
        HStack(spacing: 10) {
            Button {
                showServerDrawer = true
            } label: {
                HStack(spacing: 7) {
                    Text("#")
                        .font(.system(size: 16, weight: .heavy))
                        .foregroundColor(MeowTheme.textSecondary)
                    Text(activeChannel?.name ?? store.selectedServerDetail?.name ?? "general")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundColor(.white)
                        .lineLimit(1)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundColor(MeowTheme.textSecondary)
                }
            }
            .buttonStyle(.plain)

            Spacer(minLength: 4)

            if webrtc.screenSharing || activeScreenPreviewTrack != nil {
                Button {
                    store.selectedTab = .voice
                } label: {
                    HStack(spacing: 5) {
                        Circle()
                            .fill(MeowTheme.online)
                            .frame(width: 6, height: 6)
                        Text("Sharing • \(webrtc.resolutionLabel)")
                            .font(.system(size: 10.5, weight: .bold))
                            .foregroundColor(MeowTheme.online)
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(MeowTheme.online.opacity(0.16))
                    .overlay(Capsule().stroke(MeowTheme.online.opacity(0.45), lineWidth: 1))
                    .clipShape(Capsule())
                }
                .buttonStyle(.plain)
            } else if let ch = activeChannel, ch.isVoice {
                Button {
                    Task {
                        _ = await webrtc.joinRoom(
                            roomId: "channel:\(ch.id)",
                            kind: "channel",
                            targetId: ch.id,
                            label: "#\(ch.name)"
                        )
                        store.selectedTab = .voice
                    }
                } label: {
                    Label("Join VC", systemImage: "waveform")
                        .font(.system(size: 11.5, weight: .bold))
                        .foregroundColor(MeowTheme.accentInk)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 6)
                        .background(MeowTheme.accent)
                        .clipShape(Capsule())
                }
                .buttonStyle(.plain)
            }

            Button {
                showSearchAlert = true
            } label: {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(.white.opacity(0.9))
                    .frame(width: 30, height: 30)
            }
            .buttonStyle(.plain)

            Button {
                showServerDrawer = true
            } label: {
                Image(systemName: "person.2.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(.white.opacity(0.9))
                    .frame(width: 30, height: 30)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .meowGlassCapsule(interactive: true)
    }

    private func inlineLiveScreenShareCard(track: RTCVideoTrack) -> some View {
        Button {
            store.selectedTab = .voice
        } label: {
            ZStack(alignment: .topLeading) {
                MeowRTCVideoView(track: track, contentMode: .scaleAspectFill)
                    .frame(height: 172)
                    .frame(maxWidth: .infinity)
                    .background(Color.black)
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .stroke(MeowTheme.accent.opacity(0.45), lineWidth: 1)
                    )

                HStack(spacing: 6) {
                    Text("LIVE • \(webrtc.resolutionLabel)")
                        .font(.system(size: 10.5, weight: .heavy))
                        .foregroundColor(MeowTheme.accentInk)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(MeowTheme.accent)
                        .clipShape(Capsule())
                    Text("System Audio")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color.black.opacity(0.66))
                        .clipShape(Capsule())
                }
                .padding(10)
            }
        }
        .buttonStyle(.plain)
    }

    private var floatingComposerCapsule: some View {
        VStack(spacing: 6) {
            if let reply = replyToMessage {
                HStack(spacing: 8) {
                    Text("Replying to \(reply.author.displayName)")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(MeowTheme.accent)
                    Spacer()
                    Button {
                        replyToMessage = nil
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 14))
                            .foregroundColor(MeowTheme.textSecondary)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
                .meowGlassCapsule(interactive: false)
            }

            MeowGlassContainer(spacing: 8) {
                HStack(spacing: 8) {
                    Button {
                        showServerDrawer = true
                    } label: {
                        Image(systemName: "plus")
                            .font(.system(size: 17, weight: .bold))
                            .foregroundColor(.white)
                            .frame(width: 42, height: 42)
                    }
                    .buttonStyle(.plain)
                    .meowGlassCapsule(interactive: true)
                    .meowGlassID("composer-plus", in: composerGlassNS)

                    HStack(spacing: 8) {
                        TextField(
                            activeChannel.map { "Message #\($0.name)..." } ?? "Message #general...",
                            text: $composerText,
                            axis: .vertical
                        )
                        .lineLimit(1...4)
                        .font(.system(size: 14))
                        .foregroundColor(.white)

                        Button {
                            guard let cid = store.selectedChannelId else { return }
                            let text = composerText
                            let replyId = replyToMessage?.id
                            composerText = ""
                            replyToMessage = nil
                            Task {
                                await store.sendChannelMessage(channelId: cid, text: text, replyToId: replyId)
                            }
                        } label: {
                            Image(systemName: "arrow.up")
                                .font(.system(size: 14, weight: .heavy))
                                .foregroundColor(MeowTheme.accentInk)
                                .frame(width: 32, height: 32)
                                .background(
                                    composerText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                        ? MeowTheme.accent.opacity(0.45)
                                        : MeowTheme.accent
                                )
                                .clipShape(Circle())
                        }
                        .disabled(composerText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || store.selectedChannelId == nil)
                    }
                    .padding(.leading, 14)
                    .padding(.trailing, 6)
                    .padding(.vertical, 5)
                    .meowGlassCapsule(interactive: true)
                    .meowGlassUnion(id: "composer-input", namespace: composerGlassNS)
                }
            }
        }
    }

    private var emptyChannelState: some View {
        VStack(spacing: 10) {
            Image(systemName: activeChannel?.isVoice == true ? "waveform.circle.fill" : "number.circle.fill")
                .font(.system(size: 42))
                .foregroundColor(MeowTheme.accent)
            Text(activeChannel.map { "Welcome to #\($0.name)" } ?? "No Server Selected")
                .font(.system(size: 17, weight: .bold))
                .foregroundColor(.white)
            Text(activeChannel?.topic?.isEmpty == false ? (activeChannel?.topic ?? "") : "Tap #general above to switch servers and channels.")
                .font(.system(size: 13))
                .foregroundColor(MeowTheme.textSecondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 24)
        }
        .padding(.vertical, 64)
    }
}

public struct MessageBubbleRow: View {
    public let message: MessageRecord
    public let onReply: () -> Void

    private var bodyText: String {
        if let dec = message.decryptedContent, !dec.isEmpty {
            return dec
        }
        if message.isEncrypted && message.content.isEmpty {
            return "[Encrypted payload]"
        }
        return message.content
    }

    public var body: some View {
        HStack(alignment: .top, spacing: 10) {
            MeowAvatarView(urlString: message.author.avatarUrl, name: message.author.displayName, size: 36)

            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    Text(message.author.displayName)
                        .font(.system(size: 14, weight: .bold))
                        .foregroundColor(.white)
                    if message.isEncrypted {
                        Image(systemName: message.signatureVerified == true ? "lock.shield.fill" : "lock.fill")
                            .font(.system(size: 11))
                            .foregroundColor(MeowTheme.accent)
                    }
                    Text(formatTimestamp(message.createdAt))
                        .font(.system(size: 11))
                        .foregroundColor(MeowTheme.textMuted)
                }

                if let reply = message.replyPreview {
                    Text("↳ \(reply.authorName): \(reply.isEncrypted == true ? "Encrypted" : reply.content)")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(MeowTheme.textSecondary)
                        .lineLimit(1)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(MeowTheme.elevated)
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                }

                if !bodyText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text(bodyText)
                        .font(.system(size: 14))
                        .foregroundColor(MeowTheme.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 9)
                        .background(MeowTheme.surface)
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .stroke(MeowTheme.border, lineWidth: 1)
                        )
                }

                if let attachments = message.attachments, !attachments.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(attachments) { att in
                            let fullUrl: URL? = {
                                if att.url.hasPrefix("http://") || att.url.hasPrefix("https://") {
                                    return URL(string: att.url)
                                }
                                let path = att.url.hasPrefix("/") ? att.url : "/\(att.url)"
                                return URL(string: "https://meow.tira.cat\(path)")
                            }()
                            if (att.mimeType ?? "").lowercased().hasPrefix("image/"), let url = fullUrl {
                                AsyncImage(url: url) { phase in
                                    switch phase {
                                    case .success(let image):
                                        image
                                            .resizable()
                                            .scaledToFill()
                                            .frame(maxWidth: 240, maxHeight: 220)
                                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                                            .overlay(
                                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                                    .stroke(MeowTheme.border, lineWidth: 1)
                                            )
                                    case .failure:
                                        Label(att.filename, systemImage: "photo")
                                            .font(.system(size: 12, weight: .medium))
                                            .foregroundColor(MeowTheme.textSecondary)
                                    default:
                                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                                            .fill(MeowTheme.elevated)
                                            .frame(width: 200, height: 140)
                                            .overlay(ProgressView().tint(MeowTheme.accent))
                                    }
                                }
                            } else {
                                HStack(spacing: 8) {
                                    Image(systemName: "paperclip")
                                        .font(.system(size: 12, weight: .semibold))
                                        .foregroundColor(MeowTheme.accent)
                                    Text(att.filename)
                                        .font(.system(size: 12, weight: .medium))
                                        .foregroundColor(MeowTheme.textPrimary)
                                        .lineLimit(1)
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 7)
                                .background(MeowTheme.elevated)
                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .stroke(MeowTheme.border, lineWidth: 1)
                                )
                            }
                        }
                    }
                }

                if let reactions = message.reactions, !reactions.isEmpty {
                    HStack(spacing: 6) {
                        ForEach(reactions) { reaction in
                            Button {
                                Task {
                                    try? await MeowApiClient.shared.toggleReaction(messageId: message.id, emoji: reaction.emoji)
                                }
                            } label: {
                                Text("\(reaction.emoji) \(reaction.count)")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundColor(reaction.reactedByMe == true ? MeowTheme.accentInk : .white)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background(reaction.reactedByMe == true ? MeowTheme.accent : MeowTheme.elevated)
                                    .clipShape(Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .contextMenu {
            Button("Reply", systemImage: "arrowshape.turn.up.left.fill", action: onReply)
        }
    }

    private func formatTimestamp(_ ms: Double) -> String {
        let date = Date(timeIntervalSince1970: ms / 1000.0)
        let fmt = DateFormatter()
        fmt.timeStyle = .short
        return fmt.string(from: date)
    }
}

private struct ServerChannelDrawerSheet: View {
    @ObservedObject private var store = MeowAppStore.shared
    @ObservedObject private var webrtc = MeowWebRTCManager.shared
    @Binding var isPresented: Bool

    var body: some View {
        NavigationStack {
            ZStack {
                MeowTheme.canvas.ignoresSafeArea()
                HStack(spacing: 0) {
                    ScrollView {
                        VStack(spacing: 12) {
                            ForEach(store.servers) { srv in
                                Button {
                                    Task { await store.selectServer(srv.id) }
                                } label: {
                                    MeowAvatarView(urlString: srv.iconUrl, name: srv.name, size: 46)
                                        .overlay(
                                            Circle()
                                                .stroke(
                                                    store.selectedServerId == srv.id ? MeowTheme.accent : Color.clear,
                                                    lineWidth: 2.5
                                                )
                                        )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.vertical, 14)
                        .padding(.horizontal, 10)
                    }
                    .frame(width: 72)
                    .background(MeowTheme.surface)

                    ScrollView {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(store.selectedServerDetail?.name ?? "Channels")
                                .font(.system(size: 17, weight: .bold))
                                .foregroundColor(.white)
                                .padding(.bottom, 6)

                            ForEach(store.selectedServerDetail?.channels ?? []) { ch in
                                Button {
                                    Task {
                                        if ch.isVoice {
                                            _ = await webrtc.joinRoom(
                                                roomId: "channel:\(ch.id)",
                                                kind: "channel",
                                                targetId: ch.id,
                                                label: "#\(ch.name)"
                                            )
                                            store.selectedTab = .voice
                                        } else {
                                            await store.selectChannel(ch.id)
                                        }
                                        isPresented = false
                                    }
                                } label: {
                                    HStack(spacing: 10) {
                                        Image(systemName: ch.isVoice ? "speaker.wave.2.fill" : "number")
                                            .font(.system(size: 13, weight: .bold))
                                            .foregroundColor(store.selectedChannelId == ch.id ? MeowTheme.accentInk : MeowTheme.accent)
                                        Text(ch.name)
                                            .font(.system(size: 14, weight: .semibold))
                                            .foregroundColor(store.selectedChannelId == ch.id ? MeowTheme.accentInk : .white)
                                        Spacer()
                                    }
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 10)
                                    .background(store.selectedChannelId == ch.id ? MeowTheme.accent : MeowTheme.elevated)
                                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(14)
                    }
                }
            }
            .navigationTitle("Servers & Channels")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { isPresented = false }
                        .foregroundColor(MeowTheme.accent)
                }
            }
        }
        .preferredColorScheme(.dark)
    }
}
