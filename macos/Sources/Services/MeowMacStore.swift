import Foundation
import SwiftUI

public enum MacMainSelection: Hashable {
    case channel(String)
    case dm(String)
    case stage
}

@MainActor
public final class MeowMacStore: ObservableObject {
    public static let shared = MeowMacStore()

    @Published public var servers: [ServerSummary] = []
    @Published public var selectedServerId: String?
    @Published public var selectedServerDetail: ServerDetail?
    @Published public var dms: [DmThreadSummary] = []
    @Published public var selection: MacMainSelection = .stage

    @Published public var channelMessages: [String: [MessageRecord]] = [:]
    @Published public var dmMessages: [String: [MessageRecord]] = [:]
    @Published public var showingDmsSidebar = false

    private let api = MeowMacApiClient.shared
    private let socket = MeowMacSocketService.shared
    private let auth = MeowMacAuthService.shared
    private let webrtc = MeowMacWebRTCManager.shared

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
        dms = []
        channelMessages = [:]
        dmMessages = [:]
    }

    public func refreshWorkspace() async {
        async let sReq = api.fetchServers()
        async let dReq = api.fetchDms()
        if let sList = try? await sReq {
            self.servers = sList
            if selectedServerId == nil, let first = sList.first {
                await selectServer(first.id)
            } else if let sid = selectedServerId {
                await selectServer(sid)
            }
        }
        if let dList = try? await dReq {
            self.dms = dList
        }
    }

    public func selectServer(_ serverId: String) async {
        showingDmsSidebar = false
        selectedServerId = serverId
        guard let detail = try? await api.fetchServerDetail(serverId: serverId) else { return }
        selectedServerDetail = detail
        if let firstText = detail.channels.first(where: { !$0.isVoice }) {
            await selectChannel(firstText.id)
        }
    }

    public func selectChannel(_ channelId: String) async {
        selection = .channel(channelId)
        if let msgs = try? await api.fetchChannelMessages(channelId: channelId) {
            channelMessages[channelId] = msgs
        }
    }

    public func selectDm(_ dmId: String) async {
        showingDmsSidebar = true
        selection = .dm(dmId)
        if let msgs = try? await api.fetchDmMessages(dmId: dmId) {
            dmMessages[dmId] = decryptDmMessages(msgs, dmId: dmId)
        }
    }

    public func sendChannelMessage(channelId: String, text: String) async {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if let created = try? await api.sendChannelMessage(channelId: channelId, content: trimmed) {
            appendMessage(created)
        }
    }

    public func sendDmMessage(dmId: String, text: String) async {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        var enc: (ciphertext: String, iv: String, signature: String, senderKeyFingerprint: String)?
        if let dm = dms.first(where: { $0.id == dmId }),
           dm.isGroup != true,
           let peerPub = dm.peer.e2eePublicKey,
           let myId = auth.identityBundle {
            enc = try? MeowMacE2EE.encryptDirectMessage(
                myIdentity: myId,
                peerPublicSpkiB64: peerPub,
                dmThreadId: dmId,
                plaintext: trimmed
            )
        }
        if let created = try? await api.sendDmMessage(dmId: dmId, content: trimmed, encryptedPayload: enc) {
            appendMessage(decryptDmMessages([created], dmId: dmId).first ?? created)
        }
    }

    private func decryptDmMessages(_ messages: [MessageRecord], dmId: String) -> [MessageRecord] {
        guard let dm = dms.first(where: { $0.id == dmId }),
              let myId = auth.identityBundle else { return messages }
        return messages.map { msg in
            guard msg.isEncrypted, let ct = msg.ciphertext, let iv = msg.iv,
                  let peerPub = dm.peer.e2eePublicKey else { return msg }
            var copy = msg
            if let res = try? MeowMacE2EE.decryptDirectMessage(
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

    private func appendMessage(_ msg: MessageRecord) {
        if let cid = msg.channelId {
            var arr = channelMessages[cid] ?? []
            if !arr.contains(where: { $0.id == msg.id }) {
                arr.append(msg)
                channelMessages[cid] = arr
            }
        } else if let dmId = msg.dmThreadId {
            let dec = decryptDmMessages([msg], dmId: dmId).first ?? msg
            var arr = dmMessages[dmId] ?? []
            if !arr.contains(where: { $0.id == dec.id }) {
                arr.append(dec)
                dmMessages[dmId] = arr
            }
        }
    }

    private func bindRealtime() {
        socket.onNewMessage = { [weak self] msg in
            guard let self else { return }
            self.appendMessage(msg)
            guard msg.authorId != self.auth.currentUser?.id else { return }
            if let dmId = msg.dmThreadId {
                let dec = self.decryptDmMessages([msg], dmId: dmId).first ?? msg
                let preview = dec.decryptedContent ?? (dec.isEncrypted ? "Encrypted message" : dec.content)
                MacNotchCenter.shared.present(
                    MacNotchPayload(
                        kind: .dm,
                        senderName: msg.author.displayName,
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

        socket.onMention = { mention in
            MacNotchCenter.shared.present(
                MacNotchPayload(
                    kind: .mention,
                    senderName: mention.authorDisplayName,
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

        socket.onIncomingCall = { call in
            MacNotchCenter.shared.present(
                MacNotchPayload(
                    kind: .call,
                    senderName: call.callerDisplayName,
                    avatarUrl: call.callerAvatarUrl,
                    previewText: call.withVideo ? "Incoming 1440p60 Video Call" : "Incoming Voice Call",
                    channelId: nil,
                    dmThreadId: call.dmThreadId,
                    serverId: nil,
                    callerUserId: call.callerId,
                    withVideo: call.withVideo
                )
            )
        }
    }

    public func viewPayload(_ payload: MacNotchPayload) async {
        if let dmId = payload.dmThreadId {
            await selectDm(dmId)
        } else if let cid = payload.channelId {
            if let sid = payload.serverId {
                await selectServer(sid)
            }
            await selectChannel(cid)
        }
    }
}
