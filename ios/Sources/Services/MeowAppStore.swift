import Foundation
import SwiftUI

public enum MeowMainTab: Hashable {
    case servers
    case dms
    case voice
    case profile
}

@MainActor
public final class MeowAppStore: ObservableObject {
    public static let shared = MeowAppStore()

    @Published public var selectedTab: MeowMainTab = .servers
    @Published public var servers: [ServerSummary] = []
    @Published public var selectedServerId: String?
    @Published public var selectedServerDetail: ServerDetail?
    @Published public var selectedChannelId: String?

    @Published public var dms: [DmThreadSummary] = []
    @Published public var selectedDmId: String?

    @Published public var channelMessages: [String: [MessageRecord]] = [:]
    @Published public var dmMessages: [String: [MessageRecord]] = [:]
    @Published public var activeIncomingCall: IncomingCallPayload?
    @Published public var isLoadingWorkspace = false
    @Published public var bannerError: String?

    private let api = MeowApiClient.shared
    private let socket = MeowSocketService.shared
    private let auth = MeowAuthService.shared
    private let webrtc = MeowWebRTCManager.shared

    private init() {
        bindRealtime()
    }

    public func startSessionIfAuthenticated() async {
        guard let token = auth.sessionToken, !token.isEmpty else { return }
        webrtc.updateIceServers(auth.iceServers)
        socket.connect(token: token)
        await refreshWorkspace()
    }

    public func stopSession() {
        webrtc.leaveRoom()
        socket.disconnect()
        servers = []
        selectedServerId = nil
        selectedServerDetail = nil
        selectedChannelId = nil
        dms = []
        selectedDmId = nil
        channelMessages = [:]
        dmMessages = [:]
    }

    public func refreshWorkspace() async {
        isLoadingWorkspace = true
        defer { isLoadingWorkspace = false }

        async let fetchedServers = api.fetchServers()
        async let fetchedDms = api.fetchDms()

        if let sList = try? await fetchedServers {
            self.servers = sList
            if selectedServerId == nil, let first = sList.first {
                await selectServer(first.id)
            } else if let cur = selectedServerId {
                await selectServer(cur)
            }
        }
        if let dList = try? await fetchedDms {
            self.dms = dList
            if selectedDmId == nil, let firstDm = dList.first {
                selectedDmId = firstDm.id
            }
        }
    }

    public func selectServer(_ serverId: String) async {
        selectedServerId = serverId
        guard let detail = try? await api.fetchServerDetail(serverId: serverId) else { return }
        self.selectedServerDetail = detail

        let validChannel = detail.channels.first(where: { $0.id == selectedChannelId })
        if validChannel == nil {
            if let firstText = detail.channels.first(where: { !$0.isVoice }) {
                await selectChannel(firstText.id)
            } else if let firstAny = detail.channels.first {
                await selectChannel(firstAny.id)
            }
        }
    }

    public func selectChannel(_ channelId: String) async {
        selectedChannelId = channelId
        if let msgs = try? await api.fetchChannelMessages(channelId: channelId) {
            channelMessages[channelId] = msgs
        }
    }

    public func selectDm(_ dmId: String) async {
        selectedDmId = dmId
        if let msgs = try? await api.fetchDmMessages(dmId: dmId) {
            dmMessages[dmId] = decryptDmMessages(msgs, dmId: dmId)
        }
    }

    public func sendChannelMessage(channelId: String, text: String, replyToId: String? = nil) async {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        do {
            let created = try await api.sendChannelMessage(channelId: channelId, content: trimmed, replyToId: replyToId)
            appendMessageIfNeeded(created)
        } catch {
            bannerError = error.localizedDescription
        }
    }

    public func sendDmMessage(dmId: String, text: String, replyToId: String? = nil) async {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        do {
            var encTuple: (ciphertext: String, iv: String, signature: String, senderKeyFingerprint: String)?
            if let dm = dms.first(where: { $0.id == dmId }),
               dm.isGroup != true,
               let peerPub = dm.peer.e2eePublicKey,
               let myId = auth.identityBundle {
                encTuple = try MeowE2EE.encryptDirectMessage(
                    myIdentity: myId,
                    peerPublicSpkiB64: peerPub,
                    dmThreadId: dmId,
                    plaintext: trimmed
                )
            }
            let created = try await api.sendDmMessage(dmId: dmId, content: trimmed, encryptedPayload: encTuple, replyToId: replyToId)
            let hydrated = decryptDmMessages([created], dmId: dmId)
            if let first = hydrated.first {
                appendMessageIfNeeded(first)
            }
        } catch {
            bannerError = error.localizedDescription
        }
    }

    private func decryptDmMessages(_ messages: [MessageRecord], dmId: String) -> [MessageRecord] {
        guard let dm = dms.first(where: { $0.id == dmId }),
              let myId = auth.identityBundle else {
            return messages
        }
        return messages.map { msg in
            guard msg.isEncrypted,
                  let ct = msg.ciphertext,
                  let iv = msg.iv,
                  let peerPub = dm.peer.e2eePublicKey else {
                return msg
            }
            var copy = msg
            if let res = try? MeowE2EE.decryptDirectMessage(
                myIdentity: myId,
                peerPublicSpkiB64: peerPub,
                dmThreadId: dmId,
                ciphertext: ct,
                ivB64: iv,
                signature: msg.signature,
                authorSigningPubKey: msg.author.e2eeSigningPublicKey
            ) {
                copy.decryptedContent = res.plaintext
                copy.signatureVerified = res.signatureValid
            } else {
                copy.decryptedContent = "[Encrypted message]"
            }
            return copy
        }
    }

    private func appendMessageIfNeeded(_ message: MessageRecord) {
        if let cid = message.channelId {
            var list = channelMessages[cid] ?? []
            if !list.contains(where: { $0.id == message.id }) {
                list.append(message)
                channelMessages[cid] = list
            }
        } else if let dmId = message.dmThreadId {
            let decrypted = decryptDmMessages([message], dmId: dmId).first ?? message
            var list = dmMessages[dmId] ?? []
            if !list.contains(where: { $0.id == decrypted.id }) {
                list.append(decrypted)
                dmMessages[dmId] = list
            }
        }
    }

    private func bindRealtime() {
        socket.onNewMessage = { [weak self] msg in
            guard let self else { return }
            self.appendMessageIfNeeded(msg)

            let myId = self.auth.currentUser?.id
            guard msg.authorId != myId else { return }

            if let dmId = msg.dmThreadId {
                let decrypted = self.decryptDmMessages([msg], dmId: dmId).first ?? msg
                let preview = decrypted.decryptedContent ?? (decrypted.isEncrypted ? "Encrypted message" : decrypted.content)
                let alreadyViewing = (self.selectedTab == .dms && self.selectedDmId == dmId)
                if !alreadyViewing {
                    InAppNotchCenter.shared.present(
                        InAppNotchPayload(
                            kind: .dm,
                            senderName: msg.author.displayName,
                            senderHandle: msg.author.resolvedHandle,
                            avatarUrl: msg.author.avatarUrl,
                            previewText: preview,
                            channelId: nil,
                            dmThreadId: dmId,
                            serverId: nil,
                            callerUserId: nil,
                            withVideo: false
                        )
                    )
                }
            }
        }

        socket.onUpdatedMessage = { [weak self] msg in
            guard let self else { return }
            if let cid = msg.channelId, var list = self.channelMessages[cid],
               let idx = list.firstIndex(where: { $0.id == msg.id }) {
                list[idx] = msg
                self.channelMessages[cid] = list
            } else if let dmId = msg.dmThreadId, var list = self.dmMessages[dmId],
                      let idx = list.firstIndex(where: { $0.id == msg.id }) {
                list[idx] = self.decryptDmMessages([msg], dmId: dmId).first ?? msg
                self.dmMessages[dmId] = list
            }
        }

        socket.onDeletedMessage = { [weak self] id, channelId, dmId in
            if let cid = channelId {
                self?.channelMessages[cid]?.removeAll { $0.id == id }
            }
            if let dmId {
                self?.dmMessages[dmId]?.removeAll { $0.id == id }
            }
        }

        socket.onMention = { mention in
            InAppNotchCenter.shared.present(
                InAppNotchPayload(
                    kind: .mention,
                    senderName: mention.authorDisplayName,
                    senderHandle: mention.authorHandle ?? "",
                    avatarUrl: mention.authorAvatarUrl,
                    previewText: mention.excerpt,
                    channelId: mention.channelId,
                    dmThreadId: mention.dmThreadId,
                    serverId: mention.serverId,
                    callerUserId: nil,
                    withVideo: false
                )
            )
        }

        socket.onIncomingCall = { [weak self] payload in
            self?.activeIncomingCall = payload
            self?.webrtc.reportIncomingCall(payload)
            InAppNotchCenter.shared.present(
                InAppNotchPayload(
                    kind: .call,
                    senderName: payload.callerDisplayName,
                    senderHandle: payload.callerUsername,
                    avatarUrl: payload.callerAvatarUrl,
                    previewText: payload.withVideo ? "Incoming E2EE Video Call" : "Incoming E2EE Voice Call",
                    channelId: nil,
                    dmThreadId: payload.dmThreadId,
                    serverId: nil,
                    callerUserId: payload.callerId,
                    withVideo: payload.withVideo
                )
            )
        }

        socket.onCallCancelled = { [weak self] dmId in
            if self?.activeIncomingCall?.dmThreadId == dmId {
                self?.activeIncomingCall = nil
            }
            if InAppNotchCenter.shared.current?.dmThreadId == dmId,
               InAppNotchCenter.shared.current?.kind == .call {
                InAppNotchCenter.shared.dismiss()
            }
        }
    }

    public func jump(to payload: InAppNotchPayload) async {
        if let dmId = payload.dmThreadId {
            selectedTab = .dms
            await selectDm(dmId)
        } else if let cid = payload.channelId {
            selectedTab = .servers
            if let sid = payload.serverId {
                await selectServer(sid)
            }
            await selectChannel(cid)
        }
    }
}
