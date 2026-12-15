import AVFoundation
import CoreImage
import CoreVideo
import Foundation
import Network
import ReplayKit
import UIKit

/// Hosts both the App Group UNIX domain socket and a localhost TCP fallback (`127.0.0.1:48921`)
/// so the `MeowMSGBroadcast` ReplayKit extension streams frames to WKWebView even when
/// sideloaded without paid App Group entitlements or while backgrounded.
final class BroadcastBridgeServer {
    static let shared = BroadcastBridgeServer()

    private let appGroupId = "group.com.meowmsg.ios"
    private let socketFilename = "screen.sock"
    private let listenQueue = DispatchQueue(label: "com.meowmsg.ios.broadcast-bridge", qos: .userInteractive)
    private let ciContext = CIContext(options: [.useSoftwareRenderer: false])
    private let lock = NSLock()

    private var unixListener: NWListener?
    private var tcpListener: NWListener?
    private var buffers: [ObjectIdentifier: Data] = [:]

    private var seq: Int = 0
    private var width: Int = 0
    private var height: Int = 0
    private var latestJpegB64: String = ""
    private var isBroadcasting = false
    private var silentPlayer: AVAudioPlayer?

    var onFirstFrame: (() -> Void)?
    var onBroadcastEnded: (() -> Void)?

    private init() {}

    func ensureStarted() {
        listenQueue.async { [weak self] in
            guard let self else { return }
            self.startUnixListenerIfNeeded()
            self.startTcpListenerIfNeeded()
        }
    }

    func setBackgroundAudioKeepalive(_ active: Bool) {
        DispatchQueue.main.async {
            if active {
                do {
                    let session = AVAudioSession.sharedInstance()
                    try session.setCategory(.playAndRecord, mode: .voiceChat, options: [.allowBluetooth, .defaultToSpeaker, .mixWithOthers])
                    try session.setActive(true)
                } catch {}
                if self.silentPlayer == nil, let wav = Self.makeSilentWavData() {
                    if let player = try? AVAudioPlayer(data: wav) {
                        player.numberOfLoops = -1
                        player.volume = 0.001
                        player.play()
                        self.silentPlayer = player
                    }
                }
            } else if !self.isBroadcasting {
                self.silentPlayer?.stop()
                self.silentPlayer = nil
            }
        }
    }

    func stopAll() {
        lock.lock()
        isBroadcasting = false
        latestJpegB64 = ""
        lock.unlock()
        setBackgroundAudioKeepalive(false)
    }

    func popLatestFrameIfNewer(than clientSeq: Int) -> [Any]? {
        lock.lock()
        defer { lock.unlock() }
        guard !latestJpegB64.isEmpty else { return nil }
        if seq == clientSeq {
            return nil
        }
        return [seq, width, height, latestJpegB64]
    }

    @MainActor
    func presentSystemBroadcastPicker(in view: UIView) {
        let picker = RPSystemBroadcastPickerView(frame: CGRect(x: 0, y: 0, width: 44, height: 44))
        picker.preferredExtension = "com.meowmsg.ios.broadcast"
        picker.showsMicrophoneButton = true
        picker.isHidden = true
        view.addSubview(picker)
        for sub in picker.subviews {
            if let btn = sub as? UIButton {
                btn.sendActions(for: .allTouchEvents)
                break
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            picker.removeFromSuperview()
        }
    }

    private func startUnixListenerIfNeeded() {
        guard unixListener == nil,
              let url = FileManager.default
                  .containerURL(forSecurityApplicationGroupIdentifier: appGroupId)?
                  .appendingPathComponent(socketFilename) else {
            return
        }
        try? FileManager.default.removeItem(at: url)
        let params = NWParameters.tcp
        params.requiredLocalEndpoint = NWEndpoint.unix(path: url.path)
        if let listener = try? NWListener(using: params) {
            listener.newConnectionHandler = { [weak self] conn in
                self?.acceptConnection(conn)
            }
            listener.start(queue: listenQueue)
            unixListener = listener
        }
    }

    private func startTcpListenerIfNeeded() {
        guard tcpListener == nil,
              let port = NWEndpoint.Port(rawValue: 48921) else {
            return
        }
        let params = NWParameters.tcp
        params.allowLocalEndpointReuse = true
        params.requiredLocalEndpoint = NWEndpoint.hostPort(host: .ipv4(.loopback), port: port)
        if let listener = try? NWListener(using: params) {
            listener.newConnectionHandler = { [weak self] conn in
                self?.acceptConnection(conn)
            }
            listener.start(queue: listenQueue)
            tcpListener = listener
        }
    }

    private func acceptConnection(_ conn: NWConnection) {
        let id = ObjectIdentifier(conn)
        buffers[id] = Data()
        conn.stateUpdateHandler = { [weak self] state in
            if case .failed = state { self?.handleDisconnect(id) }
            if case .cancelled = state { self?.handleDisconnect(id) }
        }
        conn.start(queue: listenQueue)
        receiveLoop(conn, id: id)
    }

    private func handleDisconnect(_ id: ObjectIdentifier) {
        buffers.removeValue(forKey: id)
    }

    private func receiveLoop(_ conn: NWConnection, id: ObjectIdentifier) {
        conn.receive(minimumIncompleteLength: 1, maximumLength: 512 * 1024) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            if let data, !data.isEmpty {
                var buf = self.buffers[id] ?? Data()
                buf.append(data)
                self.drainBuffer(&buf)
                self.buffers[id] = buf
            }
            if isComplete || error != nil {
                conn.cancel()
                self.handleDisconnect(id)
                return
            }
            self.receiveLoop(conn, id: id)
        }
    }

    private func drainBuffer(_ buf: inout Data) {
        while buf.count >= BroadcastPacketCodec.headerSize {
            guard let hdr = BroadcastPacketCodec.decodeHeader(from: buf) else {
                buf.removeFirst()
                continue
            }
            let totalLen = BroadcastPacketCodec.headerSize + Int(hdr.payloadLength)
            guard buf.count >= totalLen else { break }

            let payload = buf.subdata(in: BroadcastPacketCodec.headerSize..<totalLen)
            buf.removeSubrange(0..<totalLen)

            switch hdr.type {
            case .videoNV12:
                handleNV12Frame(w: Int(hdr.widthOrSampleRate), h: Int(hdr.heightOrChannels), payload: payload)
            case .broadcastStopped:
                lock.lock()
                let wasLive = isBroadcasting
                isBroadcasting = false
                latestJpegB64 = ""
                lock.unlock()
                if wasLive {
                    setBackgroundAudioKeepalive(false)
                    DispatchQueue.main.async { self.onBroadcastEnded?() }
                }
            case .audioAppPCM16, .audioMicPCM16:
                break
            }
        }
    }

    private func handleNV12Frame(w: Int, h: Int, payload: Data) {
        guard w > 1, h > 1, payload.count >= w * h + (w * (h / 2)) else { return }
        var pbOut: CVPixelBuffer?
        let attrs: [String: Any] = [
            kCVPixelBufferIOSurfacePropertiesKey as String: [:],
        ]
        guard CVPixelBufferCreate(
            kCFAllocatorDefault,
            w,
            h,
            kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
            attrs as CFDictionary,
            &pbOut
        ) == kCVReturnSuccess, let pb = pbOut else { return }

        CVPixelBufferLockBaseAddress(pb, [])
        let yPlaneSize = w * h
        if let yDst = CVPixelBufferGetBaseAddressOfPlane(pb, 0) {
            let dstStride = CVPixelBufferGetBytesPerRowOfPlane(pb, 0)
            payload.withUnsafeBytes { raw in
                guard let base = raw.baseAddress else { return }
                for row in 0..<h {
                    memcpy(yDst.advanced(by: row * dstStride), base.advanced(by: row * w), w)
                }
            }
        }
        if let uvDst = CVPixelBufferGetBaseAddressOfPlane(pb, 1) {
            let dstStride = CVPixelBufferGetBytesPerRowOfPlane(pb, 1)
            let uvH = h / 2
            payload.withUnsafeBytes { raw in
                guard let base = raw.baseAddress?.advanced(by: yPlaneSize) else { return }
                for row in 0..<uvH {
                    memcpy(uvDst.advanced(by: row * dstStride), base.advanced(by: row * w), w)
                }
            }
        }
        CVPixelBufferUnlockBaseAddress(pb, [])

        let ciImage = CIImage(cvPixelBuffer: pb)
        guard let cgImage = ciContext.createCGImage(ciImage, from: CGRect(x: 0, y: 0, width: w, height: h)),
              let jpeg = UIImage(cgImage: cgImage).jpegData(compressionQuality: 0.62) else {
            return
        }

        let b64 = jpeg.base64EncodedString()
        lock.lock()
        let first = !isBroadcasting
        isBroadcasting = true
        seq &+= 1
        width = w
        height = h
        latestJpegB64 = b64
        lock.unlock()

        if first {
            setBackgroundAudioKeepalive(true)
            DispatchQueue.main.async { self.onFirstFrame?() }
        }
    }

    private static func makeSilentWavData() -> Data? {
        let sampleRate: UInt32 = 8000
        let numSamples: UInt32 = 8000
        let dataBytes = numSamples * 2
        var d = Data()
        d.append("RIFF".data(using: .ascii)!)
        d.append(contentsOf: withUnsafeBytes(of: (36 + dataBytes).littleEndian) { Array($0) })
        d.append("WAVEfmt ".data(using: .ascii)!)
        d.append(contentsOf: withUnsafeBytes(of: UInt32(16).littleEndian) { Array($0) })
        d.append(contentsOf: withUnsafeBytes(of: UInt16(1).littleEndian) { Array($0) })
        d.append(contentsOf: withUnsafeBytes(of: UInt16(1).littleEndian) { Array($0) })
        d.append(contentsOf: withUnsafeBytes(of: sampleRate.littleEndian) { Array($0) })
        d.append(contentsOf: withUnsafeBytes(of: (sampleRate * 2).littleEndian) { Array($0) })
        d.append(contentsOf: withUnsafeBytes(of: UInt16(2).littleEndian) { Array($0) })
        d.append(contentsOf: withUnsafeBytes(of: UInt16(16).littleEndian) { Array($0) })
        d.append("data".data(using: .ascii)!)
        d.append(contentsOf: withUnsafeBytes(of: dataBytes.littleEndian) { Array($0) })
        d.append(Data(count: Int(dataBytes)))
        return d
    }
}
