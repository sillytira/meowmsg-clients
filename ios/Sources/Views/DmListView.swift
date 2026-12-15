import SwiftUI

public struct DmListView: View {
    @ObservedObject private var store = MeowAppStore.shared
    @ObservedObject private var auth = MeowAuthService.shared
    @ObservedObject private var webrtc = MeowWebRTCManager.shared

    @State private var composerText = ""
    @State private var showSasSheet = false

    public init() {}

    private var activeDm: DmThreadSummary? {
        store.dms.first(where: { $0.id == store.selectedDmId })
    }

    public var body: some View {
        NavigationStack {
            ZStack {
                MeowTheme.canvas.ignoresSafeArea()

                if let dm = activeDm {
                    dmConversationView(dm)
                } else {
                    dmThreadPickerList
                }
            }
            .sheet(isPresented: $showSasSheet) {
                if let dm = activeDm {
                    SasVerificationSheet(dm: dm)
                        .presentationDetents([.medium])
                }
            }
        }
    }

    private var dmThreadPickerList: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                Text("Encrypted Direct Messages")
                    .font(.system(size: 22, weight: .bold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 16)
                    .padding(.top, 16)

                ForEach(store.dms) { dm in
                    Button {
                        Task { await store.selectDm(dm.id) }
                    } label: {
                        HStack(spacing: 12) {
                            MeowAvatarView(
                                urlString: dm.iconUrl ?? dm.peer.avatarUrl,
                                name: dm.displayTitle,
                                size: 44,
                                presence: dm.peer.resolvedPresence
                            )
                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 6) {
                                    Text(dm.displayTitle)
                                        .font(.system(size: 15, weight: .bold))
                                        .foregroundColor(.white)
                                    if dm.isPeerVerified == true {
                                        Image(systemName: "checkmark.shield.fill")
                                            .font(.system(size: 12))
                                            .foregroundColor(MeowTheme.online)
                                    }
                                }
                                Text(dm.peer.resolvedHandle)
                                    .font(.system(size: 12))
                                    .foregroundColor(MeowTheme.textSecondary)
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundColor(MeowTheme.textMuted)
                        }
                        .padding(12)
                        .background(MeowTheme.surface)
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .stroke(MeowTheme.border, lineWidth: 1)
                        )
                    }
                    .buttonStyle(.plain)
                    .padding(.horizontal, 16)
                }

                Color.clear.frame(height: 110)
            }
        }
    }

    private func dmConversationView(_ dm: DmThreadSummary) -> some View {
        let msgs = store.dmMessages[dm.id] ?? []
        return ZStack(alignment: .top) {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 10) {
                        Color.clear.frame(height: 70)
                        ForEach(msgs) { msg in
                            MessageBubbleRow(message: msg) {}
                                .id(msg.id)
                        }
                        Color.clear.frame(height: 140)
                    }
                    .padding(.horizontal, 14)
                }
                .onChange(of: msgs.count) { _ in
                    if let last = msgs.last?.id {
                        withAnimation(.easeOut(duration: 0.2)) {
                            proxy.scrollTo(last, anchor: .bottom)
                        }
                    }
                }
            }

            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    Button {
                        store.selectedDmId = nil
                    } label: {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundColor(.white)
                            .padding(8)
                            .background(Color.white.opacity(0.08))
                            .clipShape(Circle())
                    }
                    .buttonStyle(.plain)

                    MeowAvatarView(urlString: dm.peer.avatarUrl, name: dm.displayTitle, size: 32, presence: dm.peer.resolvedPresence)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(dm.displayTitle)
                            .font(.system(size: 14, weight: .bold))
                            .foregroundColor(.white)
                            .lineLimit(1)
                        Text("P-256 E2EE")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundColor(MeowTheme.accent)
                    }
                    Spacer()

                    Button {
                        showSasSheet = true
                    } label: {
                        Image(systemName: dm.isPeerVerified == true ? "checkmark.shield.fill" : "shield.lefthalf.filled")
                            .font(.system(size: 15))
                            .foregroundColor(dm.isPeerVerified == true ? MeowTheme.online : MeowTheme.accent)
                    }
                    .buttonStyle(.plain)

                    Button {
                        startDmCall(dm: dm, withVideo: false)
                    } label: {
                        Image(systemName: "phone.fill")
                            .font(.system(size: 14))
                            .foregroundColor(.white)
                            .padding(8)
                            .background(Color.white.opacity(0.1))
                            .clipShape(Circle())
                    }
                    .buttonStyle(.plain)

                    Button {
                        startDmCall(dm: dm, withVideo: true)
                    } label: {
                        Image(systemName: "video.fill")
                            .font(.system(size: 14))
                            .foregroundColor(MeowTheme.accentInk)
                            .padding(8)
                            .background(MeowTheme.accent)
                            .clipShape(Circle())
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .meowGlassCapsule(interactive: true)
                .padding(.horizontal, 14)
                .padding(.top, 8)

                Spacer()

                HStack(spacing: 10) {
                    TextField("Encrypted message...", text: $composerText, axis: .vertical)
                        .lineLimit(1...4)
                        .font(.system(size: 14))
                        .foregroundColor(.white)
                    Button {
                        let text = composerText
                        composerText = ""
                        Task { await store.sendDmMessage(dmId: dm.id, text: text) }
                    } label: {
                        Image(systemName: "arrow.up.circle.fill")
                            .font(.system(size: 28, weight: .bold))
                            .foregroundColor(composerText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? MeowTheme.textMuted : MeowTheme.accent)
                    }
                    .disabled(composerText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .meowGlassCapsule(interactive: true)
                .padding(.horizontal, 14)
                .padding(.bottom, 86)
            }
        }
        .task(id: dm.id) {
            await store.selectDm(dm.id)
        }
    }

    private func startDmCall(dm: DmThreadSummary, withVideo: Bool) {
        MeowSocketService.shared.emitCallInvite(peerUserId: dm.peer.id, dmThreadId: dm.id, withVideo: withVideo)
        Task {
            _ = await webrtc.joinRoom(
                roomId: "dm:\(dm.id)",
                kind: "dm",
                targetId: dm.id,
                label: dm.displayTitle,
                withVideo: withVideo
            )
            store.selectedTab = .voice
        }
    }
}

private struct SasVerificationSheet: View {
    let dm: DmThreadSummary
    @ObservedObject private var auth = MeowAuthService.shared
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack {
            MeowTheme.canvas.ignoresSafeArea()
            VStack(spacing: 16) {
                Text("Safety Number & SAS")
                    .font(.system(size: 18, weight: .bold))
                    .foregroundColor(.white)

                if let myId = auth.currentUser?.id,
                   let myFp = auth.identityBundle?.fingerprint,
                   let peerFp = dm.peer.e2eeKeyFingerprint {
                    let sas = MeowE2EE.computeSasVerification(
                        myUserId: myId,
                        myFingerprint: myFp,
                        peerUserId: dm.peer.id,
                        peerFingerprint: peerFp
                    )
                    HStack(spacing: 10) {
                        ForEach(sas.symbols.indices, id: \.self) { idx in
                            let sym = sas.symbols[idx]
                            VStack(spacing: 4) {
                                Image(systemName: sym.sfSymbol)
                                    .font(.system(size: 18, weight: .semibold))
                                    .foregroundColor(MeowTheme.accent)
                                Text(sym.label)
                                    .font(.system(size: 10, weight: .medium))
                                    .foregroundColor(MeowTheme.textSecondary)
                            }
                            .frame(width: 44, height: 52)
                            .background(MeowTheme.elevated)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                    }

                    Text(sas.safetyNumber)
                        .font(.system(size: 13, weight: .semibold, design: .monospaced))
                        .foregroundColor(.white)
                        .multilineTextAlignment(.center)
                        .padding(12)
                        .background(MeowTheme.surface)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

                    Button("Mark Peer Verified") {
                        Task {
                            try? await MeowApiClient.shared.verifyPeerTrust(userId: dm.peer.id)
                            dismiss()
                        }
                    }
                    .font(.system(size: 14, weight: .bold))
                    .foregroundColor(MeowTheme.accentInk)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 10)
                    .background(MeowTheme.accent)
                    .clipShape(Capsule())
                } else {
                    Text("Peer has not published an E2EE identity key yet.")
                        .font(.system(size: 13))
                        .foregroundColor(MeowTheme.textSecondary)
                }
            }
            .padding(20)
        }
        .preferredColorScheme(.dark)
    }
}
