import CoreVideo
import Foundation
import Network

public protocol BroadcastIPCServerDelegate: AnyObject {
    func broadcastIPCServerDidStartStream()
    func broadcastIPCServerDidStopStream()
    func broadcastIPCServer(_ server: BroadcastIPCServer, didReceiveVideoBuffer pixelBuffer: CVPixelBuffer, timestampNs: Int64)
    func broadcastIPCServer(_ server: BroadcastIPCServer, didReceiveAudioPCM data: Data, sampleRate: Int, channels: Int, isMic: Bool)
}

public final class BroadcastIPCServer {
    public weak var delegate: BroadcastIPCServerDelegate?

    private let queue = DispatchQueue(label: "com.meowmsg.ios.broadcast-ipc", qos: .userInteractive)
    private var listener: NWListener?
    private var activeConnections: [ObjectIdentifier: NWConnection] = [:]
    private var receiveBuffers: [ObjectIdentifier: Data] = [:]

    public init() {}

    public func socketURL() -> URL? {
        FileManager.default
            .containerURL(forSecurityApplicationGroupIdentifier: MeowConfig.appGroupIdentifier)?
            .appendingPathComponent(MeowConfig.broadcastSocketFilename)
    }

    public func start() {
        queue.async { [weak self] in
            self?.startOnQueue()
        }
    }

    public func stop() {
        queue.async { [weak self] in
            guard let self else { return }
            self.listener?.cancel()
            self.listener = nil
            for conn in self.activeConnections.values {
                conn.cancel()
            }
            self.activeConnections.removeAll()
            self.receiveBuffers.removeAll()
            if let url = self.socketURL() {
                try? FileManager.default.removeItem(at: url)
            }
        }
    }

    private func startOnQueue() {
        guard listener == nil, let url = socketURL() else { return }
        try? FileManager.default.removeItem(at: url)

        let params = NWParameters.tcp
        params.requiredLocalEndpoint = NWEndpoint.unix(path: url.path)
        params.allowLocalEndpointReuse = true

        do {
            let newListener = try NWListener(using: params)
            newListener.newConnectionHandler = { [weak self] connection in
                self?.accept(connection)
            }
            newListener.stateUpdateHandler = { [weak self] state in
                if case .failed = state {
                    self?.listener = nil
                }
            }
            newListener.start(queue: queue)
            self.listener = newListener
        } catch {
            self.listener = nil
        }
    }

    private func accept(_ connection: NWConnection) {
        let id = ObjectIdentifier(connection)
        activeConnections[id] = connection
        receiveBuffers[id] = Data()
        delegate?.broadcastIPCServerDidStartStream()

        connection.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .failed, .cancelled:
                self.closeConnection(id)
            default:
                break
            }
        }
        connection.start(queue: queue)
        receiveLoop(for: connection, id: id)
    }

    private func closeConnection(_ id: ObjectIdentifier) {
        activeConnections.removeValue(forKey: id)?.cancel()
        receiveBuffers.removeValue(forKey: id)
        if activeConnections.isEmpty {
            delegate?.broadcastIPCServerDidStopStream()
        }
    }

    private func receiveLoop(for connection: NWConnection, id: ObjectIdentifier) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 256 * 1024) { [weak self] content, _, isComplete, error in
            guard let self else { return }
            if let content, !content.isEmpty {
                var buf = self.receiveBuffers[id] ?? Data()
                buf.append(content)
                self.parsePackets(in: &buf, connectionId: id)
                self.receiveBuffers[id] = buf
            }
            if isComplete || error != nil {
                self.closeConnection(id)
                return
            }
            self.receiveLoop(for: connection, id: id)
        }
    }

    private func parsePackets(in buffer: inout Data, connectionId: ObjectIdentifier) {
        while buffer.count >= BroadcastPacketCodec.headerSize {
            guard let header = BroadcastPacketCodec.decodeHeader(from: buffer) else {
                // Re-sync if stream shifted
                buffer.removeFirst()
                continue
            }
            let totalLen = BroadcastPacketCodec.headerSize + Int(header.payloadLength)
            guard buffer.count >= totalLen else { break }

            let payload = buffer.subdata(in: BroadcastPacketCodec.headerSize..<totalLen)
            buffer.removeSubrange(0..<totalLen)

            switch header.type {
            case .videoNV12:
                let width = Int(header.widthOrSampleRate)
                let height = Int(header.heightOrChannels)
                if let pb = makeNV12PixelBuffer(from: payload, width: width, height: height) {
                    delegate?.broadcastIPCServer(self, didReceiveVideoBuffer: pb, timestampNs: header.timestampNs)
                }
            case .audioAppPCM16:
                delegate?.broadcastIPCServer(
                    self,
                    didReceiveAudioPCM: payload,
                    sampleRate: Int(header.widthOrSampleRate),
                    channels: Int(header.heightOrChannels),
                    isMic: false
                )
            case .audioMicPCM16:
                delegate?.broadcastIPCServer(
                    self,
                    didReceiveAudioPCM: payload,
                    sampleRate: Int(header.widthOrSampleRate),
                    channels: Int(header.heightOrChannels),
                    isMic: true
                )
            case .broadcastStopped:
                closeConnection(connectionId)
                return
            }
        }
    }

    private func makeNV12PixelBuffer(from data: Data, width: Int, height: Int) -> CVPixelBuffer? {
        guard width > 0, height > 0 else { return nil }
        let ySize = width * height
        let uvWidth = (width + 1) / 2 * 2
        let uvHeight = (height + 1) / 2
        let uvSize = uvWidth * uvHeight
        guard data.count >= ySize + uvSize else { return nil }

        var pixelBuffer: CVPixelBuffer?
        let attrs: [CFString: Any] = [
            kCVPixelBufferCGImageCompatibilityKey: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey: true,
            kCVPixelBufferIOSurfacePropertiesKey: [:],
        ]
        let status = CVPixelBufferCreate(
            kCFAllocatorDefault,
            width,
            height,
            kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
            attrs as CFDictionary,
            &pixelBuffer
        )
        guard status == kCVReturnSuccess, let pb = pixelBuffer else { return nil }

        CVPixelBufferLockBaseAddress(pb, [])
        defer { CVPixelBufferUnlockBaseAddress(pb, []) }

        data.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return }

            if let yDst = CVPixelBufferGetBaseAddressOfPlane(pb, 0) {
                let yDstStride = CVPixelBufferGetBytesPerRowOfPlane(pb, 0)
                for row in 0..<height {
                    memcpy(yDst.advanced(by: row * yDstStride), base.advanced(by: row * width), width)
                }
            }

            if let uvDst = CVPixelBufferGetBaseAddressOfPlane(pb, 1) {
                let uvDstStride = CVPixelBufferGetBytesPerRowOfPlane(pb, 1)
                let copyWidth = min(uvWidth, uvDstStride)
                for row in 0..<uvHeight {
                    memcpy(uvDst.advanced(by: row * uvDstStride), base.advanced(by: ySize + row * uvWidth), copyWidth)
                }
            }
        }
        return pb
    }
}
