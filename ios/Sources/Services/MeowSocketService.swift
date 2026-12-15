import Foundation
import SocketIO

@MainActor
public final class MeowSocketService: ObservableObject {
    public static let shared = MeowSocketService()

    @Published public private(set) var isConnected = false
    @Published public private(set) var socketId: String?

    private var manager: SocketManager?
    private var socket: SocketIOClient?

    public var onNewMessage: ((MessageRecord) -> Void)?
    public var onUpdatedMessage: ((MessageRecord) -> Void)?
    public var onDeletedMessage: ((String, String?, String?) -> Void)?
    public var onMention: ((MentionRecord) -> Void)?
    public var onIncomingCall: ((IncomingCallPayload) -> Void)?
    public var onCallCancelled: ((String) -> Void)?

    public var onVoiceRoster: ((String, [VoiceParticipant]) -> Void)?
    public var onVoicePeerJoined: ((String, VoiceParticipant) -> Void)?
    public var onVoicePeerLeft: ((String, String) -> Void)?
    public var onVoiceForceMuted: (() -> Void)?
    public var onVoiceForceDisconnected: (() -> Void)?

    public var onWebRTCOffer: ((String, String, [String: Any], [String: String]) -> Void)?
    public var onWebRTCAnswer: ((String, [String: Any], [String: String]) -> Void)?
    public var onWebRTCIceCandidate: ((String, [String: Any]) -> Void)?

    private let decoder = JSONDecoder()

    private init() {}

    public func connect(token: String) {
        disconnect()
        guard let url = URL(string: MeowConfig.appOrigin) else { return }

        let headers: [String: String] = [
            "Authorization": "Bearer \(token)",
            "X-Meow-Native-Auth": "1",
            "X-Meow-Client": "ios-native",
            "Origin": MeowConfig.appOrigin,
            "Cookie": "\(MeowConfig.sessionCookieName)=\(token)",
        ]

        let mgr = SocketManager(
            socketURL: url,
            config: [
                .log(false),
                .compress,
                .reconnects(true),
                .reconnectWait(2),
                .connectParams(["token": token]),
                .extraHeaders(headers),
            ]
        )

        let sock = mgr.defaultSocket
        bindHandlers(sock)
        self.manager = mgr
        self.socket = sock
        sock.connect(withPayload: ["token": token])
    }

    public func disconnect() {
        socket?.disconnect()
        socket?.removeAllHandlers()
        manager?.disconnect()
        socket = nil
        manager = nil
        isConnected = false
        socketId = nil
    }

    private func bindHandlers(_ sock: SocketIOClient) {
        sock.on(clientEvent: .connect) { [weak self] _, _ in
            Task { @MainActor [weak self] in
                self?.isConnected = true
                self?.socketId = self?.socket?.sid
                self?.socket?.emit("window:focus", ["focused": true])
            }
        }

        sock.on(clientEvent: .disconnect) { [weak self] _, _ in
            Task { @MainActor [weak self] in
                self?.isConnected = false
                self?.socketId = nil
            }
        }

        sock.on("message:new") { [weak self] data, _ in
            guard let dict = data.first as? [String: Any],
                  let msg = self?.decode(MessageRecord.self, from: dict) else { return }
            Task { @MainActor [weak self] in
                self?.onNewMessage?(msg)
            }
        }

        sock.on("message:updated") { [weak self] data, _ in
            guard let dict = data.first as? [String: Any],
                  let msg = self?.decode(MessageRecord.self, from: dict) else { return }
            Task { @MainActor [weak self] in
                self?.onUpdatedMessage?(msg)
            }
        }

        sock.on("message:deleted") { [weak self] data, _ in
            guard let dict = data.first as? [String: Any],
                  let id = dict["id"] as? String else { return }
            let channelId = dict["channelId"] as? String
            let dmId = dict["dmThreadId"] as? String
            Task { @MainActor [weak self] in
                self?.onDeletedMessage?(id, channelId, dmId)
            }
        }

        sock.on("mention:new") { [weak self] data, _ in
            guard let dict = data.first as? [String: Any],
                  let mention = self?.decode(MentionRecord.self, from: dict) else { return }
            Task { @MainActor [weak self] in
                self?.onMention?(mention)
            }
        }

        let handleCallEvent: ([Any]) -> Void = { [weak self] data in
            guard let dict = data.first as? [String: Any],
                  let dmThreadId = dict["dmThreadId"] as? String,
                  let caller = dict["caller"] as? [String: Any],
                  let callerId = caller["id"] as? String else { return }
            let payload = IncomingCallPayload(
                dmThreadId: dmThreadId,
                withVideo: (dict["withVideo"] as? Bool) ?? false,
                callerId: callerId,
                callerUsername: (caller["username"] as? String) ?? "user",
                callerDisplayName: (caller["displayName"] as? String) ?? "Incoming Call",
                callerAvatarUrl: caller["avatarUrl"] as? String
            )
            Task { @MainActor [weak self] in
                self?.onIncomingCall?(payload)
            }
        }
        sock.on("call:incoming") { data, _ in handleCallEvent(data) }
        sock.on("call:ring") { data, _ in handleCallEvent(data) }

        sock.on("call:cancelled") { [weak self] data, _ in
            guard let dict = data.first as? [String: Any],
                  let dmId = dict["dmThreadId"] as? String else { return }
            Task { @MainActor [weak self] in
                self?.onCallCancelled?(dmId)
            }
        }

        sock.on("voice:roster") { [weak self] data, _ in
            guard let dict = data.first as? [String: Any],
                  let roomId = dict["roomId"] as? String,
                  let rawParticipants = dict["participants"] as? [[String: Any]],
                  let participants = self?.decode([VoiceParticipant].self, from: rawParticipants) else { return }
            Task { @MainActor [weak self] in
                self?.onVoiceRoster?(roomId, participants)
            }
        }

        sock.on("voice:peerJoined") { [weak self] data, _ in
            guard let dict = data.first as? [String: Any],
                  let roomId = dict["roomId"] as? String,
                  let rawP = dict["participant"] as? [String: Any],
                  let participant = self?.decode(VoiceParticipant.self, from: rawP) else { return }
            Task { @MainActor [weak self] in
                self?.onVoicePeerJoined?(roomId, participant)
            }
        }

        sock.on("voice:peerLeft") { [weak self] data, _ in
            guard let dict = data.first as? [String: Any],
                  let roomId = dict["roomId"] as? String,
                  let sid = dict["socketId"] as? String else { return }
            Task { @MainActor [weak self] in
                self?.onVoicePeerLeft?(roomId, sid)
            }
        }

        sock.on("voice:forceMuted") { [weak self] _, _ in
            Task { @MainActor [weak self] in
                self?.onVoiceForceMuted?()
            }
        }

        sock.on("voice:forceDisconnected") { [weak self] _, _ in
            Task { @MainActor [weak self] in
                self?.onVoiceForceDisconnected?()
            }
        }

        sock.on("webrtc:offer") { [weak self] data, _ in
            guard let dict = data.first as? [String: Any],
                  let fromSocketId = dict["fromSocketId"] as? String,
                  let fromUserId = dict["fromUserId"] as? String,
                  let sdp = dict["sdp"] as? [String: Any] else { return }
            let meta = (dict["streamMeta"] as? [String: String]) ?? [:]
            Task { @MainActor [weak self] in
                self?.onWebRTCOffer?(fromSocketId, fromUserId, sdp, meta)
            }
        }

        sock.on("webrtc:answer") { [weak self] data, _ in
            guard let dict = data.first as? [String: Any],
                  let fromSocketId = dict["fromSocketId"] as? String,
                  let sdp = dict["sdp"] as? [String: Any] else { return }
            let meta = (dict["streamMeta"] as? [String: String]) ?? [:]
            Task { @MainActor [weak self] in
                self?.onWebRTCAnswer?(fromSocketId, sdp, meta)
            }
        }

        sock.on("webrtc:ice-candidate") { [weak self] data, _ in
            guard let dict = data.first as? [String: Any],
                  let fromSocketId = dict["fromSocketId"] as? String,
                  let candidate = dict["candidate"] as? [String: Any] else { return }
            Task { @MainActor [weak self] in
                self?.onWebRTCIceCandidate?(fromSocketId, candidate)
            }
        }
    }

    // MARK: - Emitters

    public func joinVoiceRoom(
        roomId: String,
        kind: String,
        targetId: String,
        muted: Bool,
        deafened: Bool,
        cameraOn: Bool
    ) async -> (ok: Bool, error: String?, participants: [VoiceParticipant]) {
        guard let socket else {
            return (false, "Realtime socket disconnected", [])
        }
        let payload: [String: Any] = [
            "roomId": roomId,
            "kind": kind,
            "targetId": targetId,
            "muted": muted,
            "deafened": deafened,
            "cameraOn": cameraOn,
        ]
        return await withCheckedContinuation { continuation in
            socket.emitWithAck("voice:join", payload).timingOut(after: 8) { [weak self] items in
                guard let dict = items.first as? [String: Any] else {
                    continuation.resume(returning: (false, "Voice join timed out", []))
                    return
                }
                let ok = (dict["ok"] as? Bool) ?? false
                let err = dict["error"] as? String
                let rawPeers = (dict["participants"] as? [[String: Any]]) ?? []
                let peers = self?.decode([VoiceParticipant].self, from: rawPeers) ?? []
                continuation.resume(returning: (ok, err, peers))
            }
        }
    }

    public func emitVoiceLeave() {
        socket?.emit("voice:leave")
    }

    public func emitVoiceState(_ state: [String: Any]) {
        socket?.emit("voice:state", state)
    }

    public func emitWebRTCOffer(targetSocketId: String, sdp: [String: Any], streamMeta: [String: String]) {
        socket?.emit("webrtc:offer", [
            "targetSocketId": targetSocketId,
            "sdp": sdp,
            "streamMeta": streamMeta,
        ])
    }

    public func emitWebRTCAnswer(targetSocketId: String, sdp: [String: Any], streamMeta: [String: String]) {
        socket?.emit("webrtc:answer", [
            "targetSocketId": targetSocketId,
            "sdp": sdp,
            "streamMeta": streamMeta,
        ])
    }

    public func emitWebRTCIceCandidate(targetSocketId: String, candidate: [String: Any]) {
        socket?.emit("webrtc:ice-candidate", [
            "targetSocketId": targetSocketId,
            "candidate": candidate,
        ])
    }

    public func emitCallInvite(peerUserId: String, dmThreadId: String, withVideo: Bool) {
        socket?.emit("call:invite", [
            "peerUserId": peerUserId,
            "dmThreadId": dmThreadId,
            "withVideo": withVideo,
        ])
    }

    public func emitCallAccept(callerUserId: String, dmThreadId: String) {
        socket?.emit("call:accept", [
            "callerUserId": callerUserId,
            "dmThreadId": dmThreadId,
        ])
    }

    public func emitCallDecline(callerUserId: String, dmThreadId: String) {
        socket?.emit("call:decline", [
            "callerUserId": callerUserId,
            "dmThreadId": dmThreadId,
        ])
    }

    public func emitWindowFocus(_ focused: Bool) {
        socket?.emit("window:focus", ["focused": focused])
    }

    private func decode<T: Decodable>(_ type: T.Type, from object: Any) -> T? {
        guard JSONSerialization.isValidJSONObject(object),
              let data = try? JSONSerialization.data(withJSONObject: object) else {
            return nil
        }
        return try? decoder.decode(type, from: data)
    }
}
