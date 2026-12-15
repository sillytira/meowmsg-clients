import AppKit
import CoreImage
import CoreVideo
import Foundation
import SwiftUI
import WebRTC

public struct MacRemotePeerRenderState: Identifiable {
    public let socketId: String
    public let userId: String
    public var cameraTrack: RTCVideoTrack?
    public var screenTrack: RTCVideoTrack?
    public var connectionState: RTCPeerConnectionState

    public var id: String { socketId }
}

@MainActor
public final class MeowMacWebRTCManager: NSObject, ObservableObject {
    public static let shared = MeowMacWebRTCManager()

    @Published public private(set) var activeRoomId: String?
    @Published public private(set) var activeRoomLabel = ""
    @Published public private(set) var connectedAt: Date?

    @Published public private(set) var muted = false
    @Published public private(set) var deafened = false
    @Published public private(set) var cameraOn = false
    @Published public private(set) var screenSharing = false
    @Published public private(set) var resolutionLabel = "1440p60"
    @Published public private(set) var participants: [VoiceParticipant] = []
    @Published public private(set) var remotePeers: [MacRemotePeerRenderState] = []
    @Published public private(set) var localScreenTrack: RTCVideoTrack?
    @Published public private(set) var rttMs = 0
    @Published public private(set) var bitrateKbps = 0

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
    private var screenSource: RTCVideoSource?
    private let screenCapturer = RTCVideoCapturer()

    private let localAudioStreamId = "meow_audio_stream"
    private let localScreenStreamId = "meow_screen_stream"

    private var statsTask: Task<Void, Never>?
    private var lastBytesSent: Int64 = 0
    private var lastStatsDate = Date()

    private override init() {
        RTCInitializeSSL()
        self.factory = RTCPeerConnectionFactory(
            encoderFactory: RTCDefaultVideoEncoderFactory(),
            decoderFactory: RTCDefaultVideoDecoderFactory()
        )
        super.init()
        bindSocketEvents()
        bindScreenCaptureKit()
    }

    public func updateIceServers(_ configs: [IceServerConfig]) {
        let mapped = configs.compactMap { cfg -> RTCIceServer? in
            let urls = cfg.urls.allStrings
            guard !urls.isEmpty else { return nil }
            if let u = cfg.username, let c = cfg.credential {
                return RTCIceServer(urlStrings: urls, username: u, credential: c)
            }
            return RTCIceServer(urlStrings: urls)
        }
        if !mapped.isEmpty { self.iceServers = mapped }
    }

    private func bindScreenCaptureKit() {
        let sck = ScreenCaptureKitManager.shared
        sck.onVideoFrame = { [weak self] pixelBuffer, tsNs in
            guard let self else { return }
            let w = CVPixelBufferGetWidth(pixelBuffer)
            let h = CVPixelBufferGetHeight(pixelBuffer)
            let frame = RTCVideoFrame(buffer: RTCCVPixelBuffer(pixelBuffer: pixelBuffer), rotation: ._0, timeStampNs: tsNs)
            Task { @MainActor [weak self] in
                guard let self else { return }
                let wasSharing = self.screenSharing
                let source = self.ensureScreenSource()
                self.screenSharing = true
                self.resolutionLabel = "\(w)x\(h)@60"
                source.capturer(self.screenCapturer, didCapture: frame)
                if !wasSharing {
                    MeowMacSocketService.shared.emitVoiceState(["screenSharing": true])
                    await self.renegotiateAllPeers()
                }
            }
        }
        sck.onCaptureStopped = { [weak self] in
            Task { @MainActor [weak self] in
                await self?.stopScreenShareCleanup()
            }
        }
    }

    private func ensureScreenSource() -> RTCVideoSource {
        if let screenSource { return screenSource }
        let src = factory.videoSource(forScreenCast: true)
        let track = factory.videoTrack(with: src, trackId: "meow_mac_screen_0")
        self.screenSource = src
        self.localScreenTrack = track
        return src
    }

    private func stopScreenShareCleanup() async {
        if let track = localScreenTrack {
            for pc in peers.values {
                for sender in pc.senders where sender.track?.trackId == track.trackId {
                    pc.removeTrack(sender)
                }
            }
        }
        localScreenTrack = nil
        screenSource = nil
        screenSharing = false
        MeowMacSocketService.shared.emitVoiceState(["screenSharing": false])
        await renegotiateAllPeers()
    }

    public func startScreenSharePicker() {
        ScreenCaptureKitManager.shared.presentPicker()
    }

    public func stopScreenShare() {
        Task {
            await ScreenCaptureKitManager.shared.stopCapture()
        }
    }

    public func joinRoom(roomId: String, kind: String, targetId: String, label: String) async {
        if activeRoomId == roomId { return }
        if activeRoomId != nil { leaveRoom() }

        let audioSource = factory.audioSource(with: RTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: nil))
        let audioTrack = factory.audioTrack(with: audioSource, trackId: "meow_mac_mic_0")
        audioTrack.isEnabled = !muted && !deafened
        self.localAudioTrack = audioTrack

        let res = await MeowMacSocketService.shared.joinVoiceRoom(
            roomId: roomId,
            kind: kind,
            targetId: targetId,
            muted: muted,
            deafened: deafened,
            cameraOn: cameraOn
        )
        guard res.ok else {
            self.localAudioTrack = nil
            return
        }

        self.activeRoomId = roomId
        self.activeRoomLabel = label
        self.connectedAt = Date()
        self.participants = res.participants
        startStatsLoop()
    }

    public func leaveRoom() {
        guard activeRoomId != nil else { return }
        MeowMacSocketService.shared.emitVoiceLeave()
        for sid in Array(peers.keys) { cleanupPeer(sid) }
        Task { await ScreenCaptureKitManager.shared.stopCapture() }
        localAudioTrack = nil
        localScreenTrack = nil
        screenSource = nil
        statsTask?.cancel()
        statsTask = nil
        activeRoomId = nil
        activeRoomLabel = ""
        connectedAt = nil
        screenSharing = false
        participants = []
        remotePeers = []
    }

    public func setMuted(_ muted: Bool) {
        self.muted = muted
        localAudioTrack?.isEnabled = !muted && !deafened
        MeowMacSocketService.shared.emitVoiceState(["muted": self.muted, "speaking": false])
    }

    public func setDeafened(_ deafened: Bool) {
        self.deafened = deafened
        if deafened { self.muted = true }
        localAudioTrack?.isEnabled = !self.muted && !self.deafened
        for pc in peers.values {
            for t in pc.transceivers where t.mediaType == .audio {
                t.receiver.track?.isEnabled = !deafened
            }
        }
        MeowMacSocketService.shared.emitVoiceState(["muted": self.muted, "deafened": self.deafened, "speaking": false])
    }

    private func bindSocketEvents() {
        let socket = MeowMacSocketService.shared
        socket.onVoiceRoster = { [weak self] roomId, roster in
            guard let self, self.activeRoomId == roomId else { return }
            self.participants = roster
        }
        socket.onVoicePeerJoined = { [weak self] roomId, p in
            guard let self, self.activeRoomId == roomId, p.socketId != MeowMacSocketService.shared.socketId else { return }
            Task { @MainActor in
                await self.connectToPeer(targetSocketId: p.socketId, targetUserId: p.userId, initiateOffer: true)
            }
        }
        socket.onVoicePeerLeft = { [weak self] roomId, sid in
            guard let self, self.activeRoomId == roomId else { return }
            self.cleanupPeer(sid)
        }
        socket.onVoiceForceMuted = { [weak self] in self?.setMuted(true) }
        socket.onVoiceForceDisconnected = { [weak self] in self?.leaveRoom() }
        socket.onWebRTCOffer = { [weak self] fromSid, fromUid, sdp, meta in
            guard let self, self.activeRoomId != nil else { return }
            Task { @MainActor in
                await self.handleRemoteOffer(fromSocketId: fromSid, fromUserId: fromUid, sdpDict: sdp, streamMeta: meta)
            }
        }
        socket.onWebRTCAnswer = { [weak self] fromSid, sdp, meta in
            guard let self else { return }
            Task { @MainActor in
                await self.handleRemoteAnswer(fromSocketId: fromSid, sdpDict: sdp, streamMeta: meta)
            }
        }
        socket.onWebRTCIceCandidate = { [weak self] fromSid, cand in
            guard let self else { return }
            Task { @MainActor in self.handleRemoteIceCandidate(fromSocketId: fromSid, candDict: cand) }
        }
    }

    private func buildStreamMeta() -> [String: String] {
        var meta: [String: String] = [:]
        if localAudioTrack != nil { meta[localAudioStreamId] = "audio" }
        if localScreenTrack != nil { meta[localScreenStreamId] = "screen" }
        return meta
    }

    private func connectToPeer(targetSocketId: String, targetUserId: String, initiateOffer: Bool) async -> RTCPeerConnection {
        if let existing = peers[targetSocketId] {
            if initiateOffer { await renegotiatePeer(targetSocketId: targetSocketId, pc: existing) }
            return existing
        }
        let cfg = RTCConfiguration()
        cfg.iceServers = iceServers
        cfg.sdpSemantics = .unifiedPlan
        let pc = factory.peerConnection(with: cfg, constraints: RTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: nil), delegate: self)!
        peers[targetSocketId] = pc
        peerUserIds[targetSocketId] = targetUserId
        upsertRemotePeerState(socketId: targetSocketId, userId: targetUserId, state: pc.connectionState)
        attachLocalTracks(to: pc)
        if initiateOffer { await renegotiatePeer(targetSocketId: targetSocketId, pc: pc) }
        return pc
    }

    private func attachLocalTracks(to pc: RTCPeerConnection) {
        let ids = Set(pc.senders.compactMap { $0.track?.trackId })
        if let audio = localAudioTrack, !ids.contains(audio.trackId) { pc.add(audio, streamIds: [localAudioStreamId]) }
        if let screen = localScreenTrack, !ids.contains(screen.trackId) { pc.add(screen, streamIds: [localScreenStreamId]) }
    }

    private func renegotiatePeer(targetSocketId: String, pc: RTCPeerConnection) async {
        if makingOffer[targetSocketId] == true { return }
        makingOffer[targetSocketId] = true
        defer { makingOffer[targetSocketId] = false }
        let constraints = RTCMediaConstraints(mandatoryConstraints: ["OfferToReceiveAudio": "true", "OfferToReceiveVideo": "true"], optionalConstraints: nil)
        if let offer = try? await pc.offer(for: constraints) {
            try? await pc.setLocalDescription(offer)
            if let localDesc = pc.localDescription {
                MeowMacSocketService.shared.emitWebRTCOffer(
                    targetSocketId: targetSocketId,
                    sdp: ["type": RTCSessionDescription.string(for: localDesc.type), "sdp": localDesc.sdp],
                    streamMeta: buildStreamMeta()
                )
            }
        }
    }

    private func renegotiateAllPeers() async {
        for (sid, pc) in peers {
            attachLocalTracks(to: pc)
            await renegotiatePeer(targetSocketId: sid, pc: pc)
        }
    }

    private func handleRemoteOffer(fromSocketId: String, fromUserId: String, sdpDict: [String: Any], streamMeta: [String: String]) async {
        if !streamMeta.isEmpty { peerStreamMeta[fromSocketId] = streamMeta }
        guard let sdpStr = sdpDict["sdp"] as? String, let typeStr = sdpDict["type"] as? String else { return }
        let pc = await connectToPeer(targetSocketId: fromSocketId, targetUserId: fromUserId, initiateOffer: false)
        let collision = (makingOffer[fromSocketId] == true) || pc.signalingState != .stable
        let isPolite = (MeowMacSocketService.shared.socketId ?? "") < fromSocketId
        if collision && !isPolite { return }
        if collision { try? await pc.setLocalDescription(RTCSessionDescription(type: .rollback, sdp: "")) }
        try? await pc.setRemoteDescription(RTCSessionDescription(type: RTCSessionDescription.type(for: typeStr), sdp: sdpStr))
        await flushPendingIce(for: fromSocketId, pc: pc)
        if let ans = try? await pc.answer(for: RTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: nil)) {
            try? await pc.setLocalDescription(ans)
            if let localDesc = pc.localDescription {
                MeowMacSocketService.shared.emitWebRTCAnswer(
                    targetSocketId: fromSocketId,
                    sdp: ["type": RTCSessionDescription.string(for: localDesc.type), "sdp": localDesc.sdp],
                    streamMeta: buildStreamMeta()
                )
            }
        }
    }

    private func handleRemoteAnswer(fromSocketId: String, sdpDict: [String: Any], streamMeta: [String: String]) async {
        if !streamMeta.isEmpty { peerStreamMeta[fromSocketId] = streamMeta }
        guard let pc = peers[fromSocketId], pc.signalingState == .haveLocalOffer,
              let sdpStr = sdpDict["sdp"] as? String, let typeStr = sdpDict["type"] as? String else { return }
        try? await pc.setRemoteDescription(RTCSessionDescription(type: RTCSessionDescription.type(for: typeStr), sdp: sdpStr))
        await flushPendingIce(for: fromSocketId, pc: pc)
    }

    private func handleRemoteIceCandidate(fromSocketId: String, candDict: [String: Any]) {
        guard let sdp = candDict["candidate"] as? String else { return }
        let cand = RTCIceCandidate(sdp: sdp, sdpMLineIndex: Int32((candDict["sdpMLineIndex"] as? Int) ?? 0), sdpMid: candDict["sdpMid"] as? String)
        if let pc = peers[fromSocketId], pc.remoteDescription != nil {
            pc.add(cand) { _ in }
        } else {
            pendingIce[fromSocketId, default: []].append(cand)
        }
    }

    private func flushPendingIce(for sid: String, pc: RTCPeerConnection) async {
        guard let queued = pendingIce.removeValue(forKey: sid) else { return }
        for c in queued { try? await pc.add(c) }
    }

    private func cleanupPeer(_ sid: String) {
        peers.removeValue(forKey: sid)?.close()
        peerUserIds.removeValue(forKey: sid)
        peerStreamMeta.removeValue(forKey: sid)
        pendingIce.removeValue(forKey: sid)
        makingOffer.removeValue(forKey: sid)
        remotePeers.removeAll { $0.socketId == sid }
    }

    private func upsertRemotePeerState(socketId: String, userId: String, state: RTCPeerConnectionState) {
        if let idx = remotePeers.firstIndex(where: { $0.socketId == socketId }) {
            remotePeers[idx].connectionState = state
        } else {
            remotePeers.append(MacRemotePeerRenderState(socketId: socketId, userId: userId, connectionState: state))
        }
    }

    private func socketId(for pc: RTCPeerConnection) -> String? {
        peers.first(where: { $0.value === pc })?.key
    }

    private func startStatsLoop() {
        statsTask?.cancel()
        lastBytesSent = 0
        lastStatsDate = Date()
        statsTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self, self.activeRoomId != nil else { break }
                let ping = await MeowMacApiClient.shared.measureHealthRttMs()
                if ping > 0 { self.rttMs = ping }
                var totalOut: Int64 = 0
                for pc in self.peers.values {
                    let report = await pc.statistics()
                    for (_, stat) in report.statistics where stat.type == "outbound-rtp" {
                        if let bytes = stat.values["bytesSent"] as? NSNumber { totalOut += bytes.int64Value }
                    }
                }
                let now = Date()
                let dt = max(0.5, now.timeIntervalSince(self.lastStatsDate))
                self.bitrateKbps = Int((Double(max(0, totalOut - self.lastBytesSent)) * 8.0 / dt / 1000.0).rounded())
                self.lastBytesSent = totalOut
                self.lastStatsDate = now
                try? await Task.sleep(nanoseconds: 2_000_000_000)
            }
        }
    }
}

extension MeowMacWebRTCManager: RTCPeerConnectionDelegate {
    nonisolated public func peerConnection(_ peerConnection: RTCPeerConnection, didChange stateChanged: RTCSignalingState) {}
    nonisolated public func peerConnection(_ peerConnection: RTCPeerConnection, didAdd stream: RTCMediaStream) {
        Task { @MainActor [weak self] in
            guard let self, let sid = self.socketId(for: peerConnection) else { return }
            let kindTag = self.peerStreamMeta[sid]?[stream.streamId]
            let uid = self.peerUserIds[sid] ?? ""
            if let idx = self.remotePeers.firstIndex(where: { $0.socketId == sid }) {
                if kindTag == "screen" { self.remotePeers[idx].screenTrack = stream.videoTracks.first }
                else if let v = stream.videoTracks.first { self.remotePeers[idx].cameraTrack = v }
            } else {
                var state = MacRemotePeerRenderState(socketId: sid, userId: uid, connectionState: peerConnection.connectionState)
                if kindTag == "screen" { state.screenTrack = stream.videoTracks.first } else { state.cameraTrack = stream.videoTracks.first }
                self.remotePeers.append(state)
            }
        }
    }
    nonisolated public func peerConnection(_ peerConnection: RTCPeerConnection, didRemove stream: RTCMediaStream) {}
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
            MeowMacSocketService.shared.emitWebRTCIceCandidate(
                targetSocketId: sid,
                candidate: ["candidate": candidate.sdp, "sdpMid": candidate.sdpMid ?? "", "sdpMLineIndex": candidate.sdpMLineIndex]
            )
        }
    }
    nonisolated public func peerConnection(_ peerConnection: RTCPeerConnection, didRemove candidates: [RTCIceCandidate]) {}
    nonisolated public func peerConnection(_ peerConnection: RTCPeerConnection, didOpen dataChannel: RTCDataChannel) {}
}

public final class MeowMacLayerVideoView: NSView, RTCVideoRenderer {
    private static let ciContext = CIContext(options: [.useSoftwareRenderer: false])
    private let renderQueue = DispatchQueue(label: "com.meowmsg.macos.video-render", qos: .userInteractive)

    public override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.contentsGravity = .resizeAspect
        layer?.backgroundColor = NSColor.black.cgColor
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public func setSize(_ size: CGSize) {}

    public func renderFrame(_ frame: RTCVideoFrame?) {
        guard let frame else { return }
        if let cvBuffer = frame.buffer as? RTCCVPixelBuffer {
            let pb = cvBuffer.pixelBuffer
            let ciImage = CIImage(cvPixelBuffer: pb)
            let rect = CGRect(x: 0, y: 0, width: CVPixelBufferGetWidth(pb), height: CVPixelBufferGetHeight(pb))
            guard let cgImage = Self.ciContext.createCGImage(ciImage, from: rect) else { return }
            DispatchQueue.main.async { [weak self] in
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                self?.layer?.contents = cgImage
                CATransaction.commit()
            }
            return
        }

        let i420 = frame.buffer.toI420()
        let width = Int(i420.width)
        let height = Int(i420.height)
        guard width > 0, height > 0 else { return }
        let strideY = Int(i420.strideY)
        let strideU = Int(i420.strideU)
        let strideV = Int(i420.strideV)
        let yData = i420.dataY
        let uData = i420.dataU
        let vData = i420.dataV

        renderQueue.async { [weak self] in
            var rgba = [UInt8](repeating: 255, count: width * height * 4)
            for y in 0..<height {
                let yRow = y * strideY
                let uvRow = (y >> 1)
                for x in 0..<width {
                    let yVal = Int(yData[yRow + x])
                    let uVal = Int(uData[uvRow * strideU + (x >> 1)]) - 128
                    let vVal = Int(vData[uvRow * strideV + (x >> 1)]) - 128
                    let c = yVal - 16
                    let r = max(0, min(255, (298 * c + 409 * vVal + 128) >> 8))
                    let g = max(0, min(255, (298 * c - 100 * uVal - 208 * vVal + 128) >> 8))
                    let b = max(0, min(255, (298 * c + 516 * uVal + 128) >> 8))
                    let idx = (y * width + x) * 4
                    rgba[idx] = UInt8(r)
                    rgba[idx + 1] = UInt8(g)
                    rgba[idx + 2] = UInt8(b)
                    rgba[idx + 3] = 255
                }
            }
            let data = Data(rgba)
            guard let provider = CGDataProvider(data: data as CFData),
                  let cgImage = CGImage(
                    width: width,
                    height: height,
                    bitsPerComponent: 8,
                    bitsPerPixel: 32,
                    bytesPerRow: width * 4,
                    space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                    provider: provider,
                    decode: nil,
                    shouldInterpolate: true,
                    intent: .defaultIntent
                  ) else { return }
            DispatchQueue.main.async {
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                self?.layer?.contents = cgImage
                CATransaction.commit()
            }
        }
    }
}

public struct MeowMacRTCVideoView: NSViewRepresentable {
    public let track: RTCVideoTrack?

    public init(track: RTCVideoTrack?) {
        self.track = track
    }

    public func makeCoordinator() -> Coordinator { Coordinator() }

    public func makeNSView(context: Context) -> MeowMacLayerVideoView {
        MeowMacLayerVideoView(frame: .zero)
    }

    public func updateNSView(_ nsView: MeowMacLayerVideoView, context: Context) {
        if context.coordinator.boundTrack !== track {
            context.coordinator.boundTrack?.remove(nsView)
            track?.add(nsView)
            context.coordinator.boundTrack = track
        }
    }

    public static func dismantleNSView(_ nsView: MeowMacLayerVideoView, coordinator: Coordinator) {
        coordinator.boundTrack?.remove(nsView)
        coordinator.boundTrack = nil
    }

    public final class Coordinator {
        public var boundTrack: RTCVideoTrack?
    }
}
