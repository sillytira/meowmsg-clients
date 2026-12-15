import ActivityKit
import AVFoundation
import CallKit
import Combine
import Foundation
import ReplayKit
import SwiftUI
import UIKit
import WebRTC

public struct RemotePeerRenderState: Identifiable {
    public let socketId: String
    public let userId: String
    public var cameraTrack: RTCVideoTrack?
    public var screenTrack: RTCVideoTrack?
    public var connectionState: RTCPeerConnectionState

    public var id: String { socketId }
}

@MainActor
public final class MeowWebRTCManager: NSObject, ObservableObject {
    public static let shared = MeowWebRTCManager()

    @Published public private(set) var activeRoomId: String?
    @Published public private(set) var activeRoomLabel: String = ""
    @Published public private(set) var activeKind: String?
    @Published public private(set) var activeTargetId: String?
    @Published public private(set) var connectedAt: Date?

    @Published public private(set) var muted = false
    @Published public private(set) var deafened = false
    @Published public private(set) var cameraOn = false
    @Published public private(set) var screenSharing = false
    @Published public private(set) var resolutionLabel = "720p60"
    @Published public private(set) var participants: [VoiceParticipant] = []
    @Published public private(set) var remotePeers: [RemotePeerRenderState] = []
    @Published public private(set) var localCameraTrack: RTCVideoTrack?
    @Published public private(set) var localScreenTrack: RTCVideoTrack?
    @Published public private(set) var rttMs: Int = 0
    @Published public private(set) var bitrateKbps: Int = 0

    private let factory: RTCPeerConnectionFactory
    private var iceServers: [RTCIceServer] = [
        RTCIceServer(urlStrings: ["stun:stun.l.google.com:19302", "stun:stun1.l.google.com:19302"])
    ]

    private var peers: [String: RTCPeerConnection] = [:]
    private var peerUserIds: [String: String] = [:]
    private var peerStreamMeta: [String: [String: String]] = [:]
    private var pendingIce: [String: [RTCIceCandidate]] = [:]
    private var makingOffer: [String: Bool] = [:]

    private var localAudioTrack: RTCAudioTrack?
    private let localAudioStreamId = "meow_audio_stream"
    private let localCameraStreamId = "meow_camera_stream"
    private let localScreenStreamId = "meow_screen_stream"

    private var cameraSource: RTCVideoSource?
    private var cameraCapturer: RTCCameraVideoCapturer?
    private var screenSource: RTCVideoSource?
    private let screenCapturer = RTCVideoCapturer()

    private let ipcServer = BroadcastIPCServer()
    private let callController = CXCallController()
    private let callProvider: CXProvider
    private var activeCallUUID: UUID?
    private var pendingIncomingCalls: [String: (uuid: UUID, payload: IncomingCallPayload)] = [:]

    private var statsTask: Task<Void, Never>?
    private var lastBytesSent: Int64 = 0
    private var lastStatsDate = Date()
    private var voiceActionObserver: NSObjectProtocol?

    private override init() {
        RTCInitializeSSL()
        let encoderFactory = RTCDefaultVideoEncoderFactory()
        let decoderFactory = RTCDefaultVideoDecoderFactory()
        self.factory = RTCPeerConnectionFactory(encoderFactory: encoderFactory, decoderFactory: decoderFactory)

        let config = CXProviderConfiguration()
        config.supportsVideo = true
        config.maximumCallsPerCallGroup = 1
        config.maximumCallGroups = 1
        config.supportedHandleTypes = [.generic]
        config.includesCallsInRecents = false
        self.callProvider = CXProvider(configuration: config)

        super.init()

        self.callProvider.setDelegate(self, queue: .main)
        self.ipcServer.delegate = self

        let rtcAudio = RTCAudioSession.sharedInstance()
        rtcAudio.useManualAudio = true

        bindSocketEvents()
        voiceActionObserver = NotificationCenter.default.addObserver(
            forName: .meowVoiceAction,
            object: nil,
            queue: .main
        ) { [weak self] note in
            guard let self, let action = note.object as? String else { return }
            Task { @MainActor in
                switch action {
                case "mute": self.setMuted(!self.muted)
                case "deafen": self.setDeafened(!self.deafened)
                case "disconnect": self.leaveRoom()
                default: break
                }
            }
        }
    }

    public func updateIceServers(_ configs: [IceServerConfig]) {
        let mapped = configs.compactMap { cfg -> RTCIceServer? in
            let urls = cfg.urls.allStrings
            guard !urls.isEmpty else { return nil }
            if let user = cfg.username, let cred = cfg.credential {
                return RTCIceServer(urlStrings: urls, username: user, credential: cred)
            }
            return RTCIceServer(urlStrings: urls)
        }
        if !mapped.isEmpty {
            self.iceServers = mapped
        }
    }

    private func bindSocketEvents() {
        let socket = MeowSocketService.shared

        socket.onVoiceRoster = { [weak self] roomId, roster in
            guard let self, self.activeRoomId == roomId else { return }
            self.participants = roster
            self.syncRosterMedia(roster)
        }

        socket.onVoicePeerJoined = { [weak self] roomId, participant in
            guard let self, self.activeRoomId == roomId else { return }
            guard participant.socketId != MeowSocketService.shared.socketId else { return }
            Task { @MainActor in
                await self.connectToPeer(targetSocketId: participant.socketId, targetUserId: participant.userId, initiateOffer: true)
            }
        }

        socket.onVoicePeerLeft = { [weak self] roomId, socketId in
            guard let self, self.activeRoomId == roomId else { return }
            self.cleanupPeer(socketId)
        }

        socket.onVoiceForceMuted = { [weak self] in
            self?.setMuted(true)
        }

        socket.onVoiceForceDisconnected = { [weak self] in
            self?.leaveRoom()
        }

        socket.onWebRTCOffer = { [weak self] fromSocketId, fromUserId, sdpDict, streamMeta in
            guard let self, self.activeRoomId != nil else { return }
            Task { @MainActor in
                await self.handleRemoteOffer(fromSocketId: fromSocketId, fromUserId: fromUserId, sdpDict: sdpDict, streamMeta: streamMeta)
            }
        }

        socket.onWebRTCAnswer = { [weak self] fromSocketId, sdpDict, streamMeta in
            guard let self else { return }
            Task { @MainActor in
                await self.handleRemoteAnswer(fromSocketId: fromSocketId, sdpDict: sdpDict, streamMeta: streamMeta)
            }
        }

        socket.onWebRTCIceCandidate = { [weak self] fromSocketId, candDict in
            guard let self else { return }
            Task { @MainActor in
                self.handleRemoteIceCandidate(fromSocketId: fromSocketId, candDict: candDict)
            }
        }
    }

    public func reportIncomingCall(_ payload: IncomingCallPayload) {
        let uuid = UUID()
        pendingIncomingCalls[payload.dmThreadId] = (uuid, payload)
        let update = CXCallUpdate()
        update.remoteHandle = CXHandle(type: .generic, value: payload.callerDisplayName)
        update.localizedCallerName = payload.callerDisplayName
        update.hasVideo = payload.withVideo
        callProvider.reportNewIncomingCall(with: uuid, update: update) { _ in }
    }

    public func joinRoom(
        roomId: String,
        kind: String,
        targetId: String,
        label: String,
        withVideo: Bool = false
    ) async -> Result<Void, Error> {
        if activeRoomId == roomId {
            return .success(())
        }
        if activeRoomId != nil {
            leaveRoom()
        }

        configureAudioSession()
        startCallKitOutgoingCall(label: label, hasVideo: withVideo)
        ipcServer.start()

        setupLocalAudioTrack()
        if withVideo {
            await enableCamera()
        }

        let res = await MeowSocketService.shared.joinVoiceRoom(
            roomId: roomId,
            kind: kind,
            targetId: targetId,
            muted: muted,
            deafened: deafened,
            cameraOn: cameraOn
        )
        guard res.ok else {
            stopLocalMedia()
            endCallKitSession()
            ipcServer.stop()
            return .failure(MeowApiError.httpError(statusCode: 400, message: res.error ?? "Unable to join voice room"))
        }

        self.activeRoomId = roomId
        self.activeRoomLabel = label
        self.activeKind = kind
        self.activeTargetId = targetId
        self.connectedAt = Date()
        self.participants = res.participants

        startStatsLoop()
        updateLiveActivity()
        return .success(())
    }

    public func leaveRoom() {
        guard activeRoomId != nil else { return }
        MeowSocketService.shared.emitVoiceLeave()
        for sid in Array(peers.keys) {
            cleanupPeer(sid)
        }
        stopLocalMedia()
        ipcServer.stop()
        endCallKitSession()

        statsTask?.cancel()
        statsTask = nil

        activeRoomId = nil
        activeRoomLabel = ""
        activeKind = nil
        activeTargetId = nil
        connectedAt = nil
        cameraOn = false
        screenSharing = false
        participants = []
        remotePeers = []
        rttMs = 0
        bitrateKbps = 0

        endLiveActivity()
    }

    public func setMuted(_ muted: Bool) {
        self.muted = muted
        localAudioTrack?.isEnabled = !muted && !deafened
        MeowSocketService.shared.emitVoiceState(["muted": self.muted, "speaking": false])
        updateLiveActivity()
    }

    public func setDeafened(_ deafened: Bool) {
        self.deafened = deafened
        if deafened { self.muted = true }
        localAudioTrack?.isEnabled = !self.muted && !self.deafened
        for pc in peers.values {
            for transceiver in pc.transceivers where transceiver.mediaType == .audio {
                transceiver.receiver.track?.isEnabled = !deafened
            }
        }
        MeowSocketService.shared.emitVoiceState(["muted": self.muted, "deafened": self.deafened, "speaking": false])
        updateLiveActivity()
    }

    public func toggleCamera() async {
        if cameraOn {
            disableCamera()
            MeowSocketService.shared.emitVoiceState(["cameraOn": false])
            await renegotiateAllPeers()
        } else {
            await enableCamera()
            if cameraOn {
                MeowSocketService.shared.emitVoiceState(["cameraOn": true])
                await renegotiateAllPeers()
            }
        }
    }

    // MARK: - Audio Session & CallKit (Keeps Background / Home-Screen Screen Share Alive)

    private func configureAudioSession() {
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(
                .playAndRecord,
                mode: .voiceChat,
                options: [.allowBluetooth, .allowBluetoothA2DP, .defaultToSpeaker, .mixWithOthers]
            )
            try session.setActive(true)
        } catch {
            // Audio session fallback handled by CallKit activation
        }
    }

    private func startCallKitOutgoingCall(label: String, hasVideo: Bool) {
        let uuid = UUID()
        activeCallUUID = uuid
        let handle = CXHandle(type: .generic, value: label)
        let startAction = CXStartCallAction(call: uuid, handle: handle)
        startAction.isVideo = hasVideo
        let tx = CXTransaction(action: startAction)
        callController.request(tx) { [weak self] err in
            if err == nil {
                self?.callProvider.reportOutgoingCall(with: uuid, connectedAt: Date())
            }
        }
    }

    private func endCallKitSession() {
        guard let uuid = activeCallUUID else { return }
        activeCallUUID = nil
        let endAction = CXEndCallAction(call: uuid)
        callController.request(CXTransaction(action: endAction)) { _ in }
    }

    // MARK: - Local Tracks

    private func setupLocalAudioTrack() {
        let constraints = RTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: nil)
        let audioSource = factory.audioSource(with: constraints)
        let track = factory.audioTrack(with: audioSource, trackId: "meow_mic_0")
        track.isEnabled = !muted && !deafened
        self.localAudioTrack = track
    }

    private func enableCamera() async {
        let source = factory.videoSource()
        let capturer = RTCCameraVideoCapturer(delegate: source)
        guard let frontDevice = RTCCameraVideoCapturer.captureDevices().first(where: { $0.position == .front })
                ?? RTCCameraVideoCapturer.captureDevices().first else {
            return
        }
        let formats = RTCCameraVideoCapturer.supportedFormats(for: frontDevice)
        let chosen = formats.first(where: {
            let dim = CMVideoFormatDescriptionGetDimensions($0.formatDescription)
            return dim.width >= 1280 && dim.height >= 720
        }) ?? formats.last

        if let chosen {
            try? await capturer.startCapture(with: frontDevice, format: chosen, fps: 30)
            let track = factory.videoTrack(with: source, trackId: "meow_cam_0")
            self.cameraSource = source
            self.cameraCapturer = capturer
            self.localCameraTrack = track
            self.cameraOn = true
        }
    }

    private func disableCamera() {
        cameraCapturer?.stopCapture()
        cameraCapturer = nil
        cameraSource = nil
        if let track = localCameraTrack {
            for pc in peers.values {
                for sender in pc.senders where sender.track?.trackId == track.trackId {
                    pc.removeTrack(sender)
                }
            }
        }
        localCameraTrack = nil
        cameraOn = false
    }

    private func ensureScreenTrack() -> RTCVideoTrack {
        if let existing = localScreenTrack {
            return existing
        }
        let source = factory.videoSource(forScreenCast: true)
        let track = factory.videoTrack(with: source, trackId: "meow_screen_0")
        self.screenSource = source
        self.localScreenTrack = track
        return track
    }

    private func stopLocalMedia() {
        cameraCapturer?.stopCapture()
        cameraCapturer = nil
        cameraSource = nil
        localCameraTrack = nil
        localScreenTrack = nil
        screenSource = nil
        localAudioTrack = nil
    }

    // MARK: - Perfect Negotiation WebRTC Peer Management

    private func buildStreamMeta() -> [String: String] {
        var meta: [String: String] = [:]
        if localAudioTrack != nil { meta[localAudioStreamId] = "audio" }
        if localCameraTrack != nil { meta[localCameraStreamId] = "camera" }
        if localScreenTrack != nil { meta[localScreenStreamId] = "screen" }
        return meta
    }

    private func connectToPeer(targetSocketId: String, targetUserId: String, initiateOffer: Bool) async -> RTCPeerConnection {
        if let existing = peers[targetSocketId] {
            if initiateOffer {
                await renegotiatePeer(targetSocketId: targetSocketId, pc: existing)
            }
            return existing
        }

        let config = RTCConfiguration()
        config.iceServers = iceServers
        config.sdpSemantics = .unifiedPlan
        config.continualGatheringPolicy = .gatherContinually

        let constraints = RTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: nil)
        guard let pc = factory.peerConnection(with: config, constraints: constraints, delegate: self) else {
            fatalError("Failed to create RTCPeerConnection")
        }

        peers[targetSocketId] = pc
        peerUserIds[targetSocketId] = targetUserId
        upsertRemotePeerState(socketId: targetSocketId, userId: targetUserId, state: pc.connectionState)
        attachLocalTracks(to: pc)

        if initiateOffer {
            await renegotiatePeer(targetSocketId: targetSocketId, pc: pc)
        }
        return pc
    }

    private func attachLocalTracks(to pc: RTCPeerConnection) {
        let existingIds = Set(pc.senders.compactMap { $0.track?.trackId })
        if let audio = localAudioTrack, !existingIds.contains(audio.trackId) {
            pc.add(audio, streamIds: [localAudioStreamId])
        }
        if let cam = localCameraTrack, !existingIds.contains(cam.trackId) {
            pc.add(cam, streamIds: [localCameraStreamId])
        }
        if let screen = localScreenTrack, !existingIds.contains(screen.trackId) {
            pc.add(screen, streamIds: [localScreenStreamId])
        }
    }

    private func renegotiatePeer(targetSocketId: String, pc: RTCPeerConnection) async {
        if makingOffer[targetSocketId] == true { return }
        makingOffer[targetSocketId] = true
        defer { makingOffer[targetSocketId] = false }

        let constraints = RTCMediaConstraints(
            mandatoryConstraints: ["OfferToReceiveAudio": "true", "OfferToReceiveVideo": "true"],
            optionalConstraints: nil
        )
        do {
            let offer = try await pc.offer(for: constraints)
            try await pc.setLocalDescription(offer)
            guard let localSdp = pc.localDescription else { return }
            MeowSocketService.shared.emitWebRTCOffer(
                targetSocketId: targetSocketId,
                sdp: ["type": RTCSessionDescription.string(for: localSdp.type), "sdp": localSdp.sdp],
                streamMeta: buildStreamMeta()
            )
        } catch {
            // Transient SDP negotiation failure
        }
    }

    private func renegotiateAllPeers() async {
        for (sid, pc) in peers {
            attachLocalTracks(to: pc)
            await renegotiatePeer(targetSocketId: sid, pc: pc)
        }
    }

    private func handleRemoteOffer(fromSocketId: String, fromUserId: String, sdpDict: [String: Any], streamMeta: [String: String]) async {
        if !streamMeta.isEmpty {
            peerStreamMeta[fromSocketId] = streamMeta
        }
        guard let sdpStr = sdpDict["sdp"] as? String,
              let typeStr = sdpDict["type"] as? String else { return }
        let sdpType = RTCSessionDescription.type(for: typeStr)
        let pc = await connectToPeer(targetSocketId: fromSocketId, targetUserId: fromUserId, initiateOffer: false)

        let offerCollision = (makingOffer[fromSocketId] == true) || pc.signalingState != .stable
        let myId = MeowSocketService.shared.socketId ?? ""
        let isPolite = myId < fromSocketId

        if offerCollision && !isPolite {
            return
        }

        do {
            if offerCollision {
                try? await pc.setLocalDescription(RTCSessionDescription(type: .rollback, sdp: ""))
            }
            try await pc.setRemoteDescription(RTCSessionDescription(type: sdpType, sdp: sdpStr))
            await flushPendingIce(for: fromSocketId, pc: pc)
            let answerConstraints = RTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: nil)
            let answer = try await pc.answer(for: answerConstraints)
            try await pc.setLocalDescription(answer)
            guard let localDesc = pc.localDescription else { return }
            MeowSocketService.shared.emitWebRTCAnswer(
                targetSocketId: fromSocketId,
                sdp: ["type": RTCSessionDescription.string(for: localDesc.type), "sdp": localDesc.sdp],
                streamMeta: buildStreamMeta()
            )
        } catch {
            // Ignore transient SDP race
        }
    }

    private func handleRemoteAnswer(fromSocketId: String, sdpDict: [String: Any], streamMeta: [String: String]) async {
        if !streamMeta.isEmpty {
            peerStreamMeta[fromSocketId] = streamMeta
        }
        guard let pc = peers[fromSocketId],
              pc.signalingState == .haveLocalOffer,
              let sdpStr = sdpDict["sdp"] as? String,
              let typeStr = sdpDict["type"] as? String else { return }
        let sdpType = RTCSessionDescription.type(for: typeStr)
        try? await pc.setRemoteDescription(RTCSessionDescription(type: sdpType, sdp: sdpStr))
        await flushPendingIce(for: fromSocketId, pc: pc)
    }

    private func handleRemoteIceCandidate(fromSocketId: String, candDict: [String: Any]) {
        guard let sdp = candDict["candidate"] as? String else { return }
        let sdpMid = candDict["sdpMid"] as? String
        let sdpMLineIndex = Int32((candDict["sdpMLineIndex"] as? Int) ?? 0)
        let candidate = RTCIceCandidate(sdp: sdp, sdpMLineIndex: sdpMLineIndex, sdpMid: sdpMid)

        if let pc = peers[fromSocketId], pc.remoteDescription != nil {
            pc.add(candidate) { _ in }
        } else {
            pendingIce[fromSocketId, default: []].append(candidate)
        }
    }

    private func flushPendingIce(for socketId: String, pc: RTCPeerConnection) async {
        guard let queued = pendingIce.removeValue(forKey: socketId) else { return }
        for cand in queued {
            try? await pc.add(cand)
        }
    }

    private func cleanupPeer(_ socketId: String) {
        if let pc = peers.removeValue(forKey: socketId) {
            pc.close()
        }
        peerUserIds.removeValue(forKey: socketId)
        peerStreamMeta.removeValue(forKey: socketId)
        pendingIce.removeValue(forKey: socketId)
        makingOffer.removeValue(forKey: socketId)
        remotePeers.removeAll { $0.socketId == socketId }
    }

    private func syncRosterMedia(_ roster: [VoiceParticipant]) {
        for p in roster {
            guard let idx = remotePeers.firstIndex(where: { $0.socketId == p.socketId }) else { continue }
            if !p.cameraOn { remotePeers[idx].cameraTrack = nil }
            if !p.screenSharing { remotePeers[idx].screenTrack = nil }
        }
    }

    private func upsertRemotePeerState(socketId: String, userId: String, state: RTCPeerConnectionState) {
        if let idx = remotePeers.firstIndex(where: { $0.socketId == socketId }) {
            remotePeers[idx].connectionState = state
        } else {
            remotePeers.append(RemotePeerRenderState(socketId: socketId, userId: userId, connectionState: state))
        }
    }

    private func socketId(for pc: RTCPeerConnection) -> String? {
        peers.first(where: { $0.value === pc })?.key
    }

    // MARK: - Live Activity & Stats

    private func updateLiveActivity() {
        guard #available(iOS 16.2, *), let roomId = activeRoomId else { return }
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        let state = MeowVoiceCallAttributes.ContentState(
            displayName: activeRoomLabel.isEmpty ? "MeowMSG Voice" : activeRoomLabel,
            subtitle: screenSharing ? "Sharing \(resolutionLabel)" : "\(max(1, participants.count)) connected",
            avatarThumbData: nil,
            callStartDate: connectedAt ?? Date(),
            muted: muted,
            deafened: deafened,
            isScreenSharing: screenSharing,
            resolutionLabel: resolutionLabel
        )
        Task {
            if let existing = Activity<MeowVoiceCallAttributes>.activities.first(where: { $0.attributes.roomId == roomId }) {
                await existing.update(ActivityContent(state: state, staleDate: nil))
            } else {
                for old in Activity<MeowVoiceCallAttributes>.activities {
                    await old.end(nil, dismissalPolicy: .immediate)
                }
                _ = try? Activity.request(
                    attributes: MeowVoiceCallAttributes(roomId: roomId),
                    content: ActivityContent(state: state, staleDate: nil),
                    pushType: nil
                )
            }
        }
    }

    private func endLiveActivity() {
        guard #available(iOS 16.2, *) else { return }
        Task {
            for activity in Activity<MeowVoiceCallAttributes>.activities {
                await activity.end(nil, dismissalPolicy: .immediate)
            }
        }
    }

    private func startStatsLoop() {
        statsTask?.cancel()
        lastBytesSent = 0
        lastStatsDate = Date()
        statsTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self, self.activeRoomId != nil else { break }
                let ping = await MeowApiClient.shared.measureHealthRttMs()
                if ping > 0 { self.rttMs = ping }
                var totalOut: Int64 = 0
                for pc in self.peers.values {
                    let report = await pc.statistics()
                    for (_, stat) in report.statistics where stat.type == "outbound-rtp" {
                        if let bytes = stat.values["bytesSent"] as? NSNumber {
                            totalOut += bytes.int64Value
                        }
                    }
                }
                let now = Date()
                let dt = max(0.5, now.timeIntervalSince(self.lastStatsDate))
                let delta = max(0, totalOut - self.lastBytesSent)
                self.bitrateKbps = Int((Double(delta) * 8.0 / dt / 1000.0).rounded())
                self.lastBytesSent = totalOut
                self.lastStatsDate = now
                try? await Task.sleep(nanoseconds: 2_000_000_000)
            }
        }
    }
}

// MARK: - RTCPeerConnectionDelegate

extension MeowWebRTCManager: RTCPeerConnectionDelegate {
    nonisolated public func peerConnection(_ peerConnection: RTCPeerConnection, didChange stateChanged: RTCSignalingState) {}

    nonisolated public func peerConnection(_ peerConnection: RTCPeerConnection, didAdd stream: RTCMediaStream) {
        Task { @MainActor [weak self] in
            guard let self, let sid = self.socketId(for: peerConnection) else { return }
            let kindTag = self.peerStreamMeta[sid]?[stream.streamId]
            let userId = self.peerUserIds[sid] ?? ""
            if let idx = self.remotePeers.firstIndex(where: { $0.socketId == sid }) {
                if kindTag == "screen" {
                    self.remotePeers[idx].screenTrack = stream.videoTracks.first
                } else if let vid = stream.videoTracks.first {
                    self.remotePeers[idx].cameraTrack = vid
                }
            } else {
                var state = RemotePeerRenderState(socketId: sid, userId: userId, connectionState: peerConnection.connectionState)
                if kindTag == "screen" {
                    state.screenTrack = stream.videoTracks.first
                } else {
                    state.cameraTrack = stream.videoTracks.first
                }
                self.remotePeers.append(state)
            }
        }
    }

    nonisolated public func peerConnection(_ peerConnection: RTCPeerConnection, didRemove stream: RTCMediaStream) {
        Task { @MainActor [weak self] in
            guard let self, let sid = self.socketId(for: peerConnection),
                  let idx = self.remotePeers.firstIndex(where: { $0.socketId == sid }) else { return }
            let kindTag = self.peerStreamMeta[sid]?[stream.streamId]
            if kindTag == "screen" {
                self.remotePeers[idx].screenTrack = nil
            } else {
                self.remotePeers[idx].cameraTrack = nil
            }
        }
    }

    nonisolated public func peerConnectionShouldNegotiate(_ peerConnection: RTCPeerConnection) {}

    nonisolated public func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCIceConnectionState) {}

    nonisolated public func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCIceGatheringState) {}

    nonisolated public func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCPeerConnectionState) {
        Task { @MainActor [weak self] in
            guard let self, let sid = self.socketId(for: peerConnection) else { return }
            self.upsertRemotePeerState(socketId: sid, userId: self.peerUserIds[sid] ?? "", state: newState)
        }
    }

    nonisolated public func peerConnection(_ peerConnection: RTCPeerConnection, didGenerate candidate: RTCIceCandidate) {
        Task { @MainActor [weak self] in
            guard let self, let sid = self.socketId(for: peerConnection) else { return }
            MeowSocketService.shared.emitWebRTCIceCandidate(
                targetSocketId: sid,
                candidate: [
                    "candidate": candidate.sdp,
                    "sdpMid": candidate.sdpMid ?? "",
                    "sdpMLineIndex": candidate.sdpMLineIndex,
                ]
            )
        }
    }

    nonisolated public func peerConnection(_ peerConnection: RTCPeerConnection, didRemove candidates: [RTCIceCandidate]) {}

    nonisolated public func peerConnection(_ peerConnection: RTCPeerConnection, didOpen dataChannel: RTCDataChannel) {}
}

// MARK: - CXProviderDelegate

extension MeowWebRTCManager: CXProviderDelegate {
    nonisolated public func providerDidReset(_ provider: CXProvider) {
        Task { @MainActor in
            self.leaveRoom()
        }
    }

    nonisolated public func provider(_ provider: CXProvider, perform action: CXAnswerCallAction) {
        Task { @MainActor in
            if let entry = self.pendingIncomingCalls.first(where: { $0.value.uuid == action.callUUID }) {
                let payload = entry.value.payload
                self.pendingIncomingCalls.removeValue(forKey: entry.key)
                self.activeCallUUID = action.callUUID
                MeowSocketService.shared.emitCallAccept(callerUserId: payload.callerId, dmThreadId: payload.dmThreadId)
                _ = await self.joinRoom(
                    roomId: "dm:\(payload.dmThreadId)",
                    kind: "dm",
                    targetId: payload.dmThreadId,
                    label: payload.callerDisplayName,
                    withVideo: payload.withVideo
                )
            }
            action.fulfill()
        }
    }

    nonisolated public func provider(_ provider: CXProvider, perform action: CXEndCallAction) {
        Task { @MainActor in
            if let entry = self.pendingIncomingCalls.first(where: { $0.value.uuid == action.callUUID }) {
                MeowSocketService.shared.emitCallDecline(
                    callerUserId: entry.value.payload.callerId,
                    dmThreadId: entry.value.payload.dmThreadId
                )
                self.pendingIncomingCalls.removeValue(forKey: entry.key)
            } else {
                self.leaveRoom()
            }
            action.fulfill()
        }
    }

    nonisolated public func provider(_ provider: CXProvider, perform action: CXSetMutedCallAction) {
        Task { @MainActor in
            self.setMuted(action.isMuted)
            action.fulfill()
        }
    }

    nonisolated public func provider(_ provider: CXProvider, didActivate audioSession: AVAudioSession) {
        let rtcAudio = RTCAudioSession.sharedInstance()
        rtcAudio.lockForConfiguration()
        rtcAudio.audioSessionDidActivate(audioSession)
        rtcAudio.isAudioEnabled = true
        rtcAudio.unlockForConfiguration()
    }

    nonisolated public func provider(_ provider: CXProvider, didDeactivate audioSession: AVAudioSession) {
        let rtcAudio = RTCAudioSession.sharedInstance()
        rtcAudio.lockForConfiguration()
        rtcAudio.audioSessionDidDeactivate(audioSession)
        rtcAudio.isAudioEnabled = false
        rtcAudio.unlockForConfiguration()
    }
}

// MARK: - BroadcastIPCServerDelegate (ReplayKit -> Native WebRTC)

extension MeowWebRTCManager: BroadcastIPCServerDelegate {
    nonisolated public func broadcastIPCServerDidStartStream() {
        Task { @MainActor [weak self] in
            guard let self else { return }
            _ = self.ensureScreenTrack()
            self.screenSharing = true
            MeowSocketService.shared.emitVoiceState(["screenSharing": true])
            await self.renegotiateAllPeers()
            self.updateLiveActivity()
        }
    }

    nonisolated public func broadcastIPCServerDidStopStream() {
        Task { @MainActor [weak self] in
            guard let self else { return }
            if let track = self.localScreenTrack {
                for pc in self.peers.values {
                    for sender in pc.senders where sender.track?.trackId == track.trackId {
                        pc.removeTrack(sender)
                    }
                }
            }
            self.localScreenTrack = nil
            self.screenSource = nil
            self.screenSharing = false
            MeowSocketService.shared.emitVoiceState(["screenSharing": false])
            await self.renegotiateAllPeers()
            self.updateLiveActivity()
        }
    }

    nonisolated public func broadcastIPCServer(
        _ server: BroadcastIPCServer,
        didReceiveVideoBuffer pixelBuffer: CVPixelBuffer,
        timestampNs: Int64
    ) {
        let width = CVPixelBufferGetWidth(pixelBuffer)
        let height = CVPixelBufferGetHeight(pixelBuffer)
        let rtcBuffer = RTCCVPixelBuffer(pixelBuffer: pixelBuffer)
        let frame = RTCVideoFrame(buffer: rtcBuffer, rotation: ._0, timeStampNs: timestampNs)
        Task { @MainActor [weak self] in
            guard let self else { return }
            let source = self.screenSource ?? {
                _ = self.ensureScreenTrack()
                return self.screenSource
            }()
            self.resolutionLabel = "\(width)x\(height)"
            source?.capturer(self.screenCapturer, didCapture: frame)
        }
    }

    nonisolated public func broadcastIPCServer(
        _ server: BroadcastIPCServer,
        didReceiveAudioPCM data: Data,
        sampleRate: Int,
        channels: Int,
        isMic: Bool
    ) {
        // ReplayKit app/mic PCM frames delivered for external WebRTC audio mixer routing
        _ = (data, sampleRate, channels, isMic)
    }
}

// MARK: - SwiftUI Wrappers for Metal Video & ReplayKit Broadcast Picker

public struct MeowRTCVideoView: UIViewRepresentable {
    public let track: RTCVideoTrack?
    public var contentMode: UIView.ContentMode = .scaleAspectFit

    public init(track: RTCVideoTrack?, contentMode: UIView.ContentMode = .scaleAspectFit) {
        self.track = track
        self.contentMode = contentMode
    }

    public func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    public func makeUIView(context: Context) -> RTCMTLVideoView {
        let view = RTCMTLVideoView(frame: .zero)
        view.videoContentMode = contentMode
        view.backgroundColor = .clear
        return view
    }

    public func updateUIView(_ uiView: RTCMTLVideoView, context: Context) {
        uiView.videoContentMode = contentMode
        if context.coordinator.boundTrack !== track {
            context.coordinator.boundTrack?.remove(uiView)
            track?.add(uiView)
            context.coordinator.boundTrack = track
        }
    }

    public static func dismantleUIView(_ uiView: RTCMTLVideoView, coordinator: Coordinator) {
        coordinator.boundTrack?.remove(uiView)
        coordinator.boundTrack = nil
    }

    public final class Coordinator {
        public var boundTrack: RTCVideoTrack?
    }
}

public struct MeowBroadcastPickerButton: UIViewRepresentable {
    public init() {}

    public func makeUIView(context: Context) -> RPSystemBroadcastPickerView {
        let picker = RPSystemBroadcastPickerView(frame: CGRect(x: 0, y: 0, width: 44, height: 44))
        picker.preferredExtension = MeowConfig.broadcastExtensionBundleId
        picker.showsMicrophoneButton = true
        for subview in picker.subviews {
            if let btn = subview as? UIButton {
                btn.tintColor = UIColor(red: 1.0, green: 176.0 / 255.0, blue: 103.0 / 255.0, alpha: 1.0)
            }
        }
        return picker
    }

    public func updateUIView(_ uiView: RPSystemBroadcastPickerView, context: Context) {
        uiView.preferredExtension = MeowConfig.broadcastExtensionBundleId
    }
}
