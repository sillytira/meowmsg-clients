import Accelerate
import CoreMedia
import CoreVideo
import Foundation
import Network
import ReplayKit

final class SampleHandler: RPBroadcastSampleHandler {
    private let appGroupId = "group.com.meowmsg.ios"
    private let socketFilename = "screen.sock"
    private let sendQueue = DispatchQueue(label: "com.meowmsg.ios.broadcast-send", qos: .userInteractive)

    private var connection: NWConnection?
    private var isConnected = false
    private var isSendingVideo = false

    private var yPlaneScratch = Data()
    private var uvPlaneScratch = Data()
    private var packetScratch = Data()

    override func broadcastStarted(withSetupInfo setupInfo: [String: NSObject]?) {
        connectToHostApp()
    }

    override func broadcastPaused() {
        // Keep Unix socket open while ReplayKit is paused
    }

    override func broadcastResumed() {
        if !isConnected {
            connectToHostApp()
        }
    }

    override func broadcastFinished() {
        sendQueue.sync {
            if let conn = connection, isConnected {
                let stopHeader = BroadcastPacketCodec.encodeHeader(
                    type: .broadcastStopped,
                    widthOrSampleRate: 0,
                    heightOrChannels: 0,
                    timestampNs: 0,
                    payloadLength: 0
                )
                conn.send(content: stopHeader, completion: .contentProcessed { _ in })
            }
            connection?.cancel()
            connection = nil
            isConnected = false
            yPlaneScratch.removeAll(keepingCapacity: false)
            uvPlaneScratch.removeAll(keepingCapacity: false)
            packetScratch.removeAll(keepingCapacity: false)
        }
    }

    override func processSampleBuffer(_ sampleBuffer: CMSampleBuffer, with sampleBufferType: RPSampleBufferType) {
        switch sampleBufferType {
        case .video:
            processVideoSample(sampleBuffer)
        case .audioApp:
            processAudioSample(sampleBuffer, type: .audioAppPCM16)
        case .audioMic:
            processAudioSample(sampleBuffer, type: .audioMicPCM16)
        @unknown default:
            break
        }
    }

    private func connectToHostApp() {
        // Prefer App Group UNIX socket when signed with a matching App Group entitlement;
        // automatically fall back to localhost TCP (works even on free sideloaded teams).
        if let url = FileManager.default
            .containerURL(forSecurityApplicationGroupIdentifier: appGroupId)?
            .appendingPathComponent(socketFilename) {
            let conn = NWConnection(to: .unix(path: url.path), using: .tcp)
            conn.stateUpdateHandler = { [weak self] state in
                guard let self else { return }
                switch state {
                case .ready:
                    self.isConnected = true
                case .failed:
                    self.connectLoopbackFallback()
                case .cancelled:
                    self.isConnected = false
                default:
                    break
                }
            }
            conn.start(queue: sendQueue)
            self.connection = conn
            sendQueue.asyncAfter(deadline: .now() + 0.65) { [weak self] in
                guard let self, !self.isConnected else { return }
                self.connectLoopbackFallback()
            }
            return
        }
        connectLoopbackFallback()
    }

    private func connectLoopbackFallback() {
        connection?.cancel()
        let host = NWEndpoint.Host("127.0.0.1")
        guard let port = NWEndpoint.Port(rawValue: 48921) else { return }
        let conn = NWConnection(host: host, port: port, using: .tcp)
        conn.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .ready:
                self.isConnected = true
            case .failed, .cancelled:
                self.isConnected = false
            default:
                break
            }
        }
        conn.start(queue: sendQueue)
        self.connection = conn
    }

    private func processVideoSample(_ sampleBuffer: CMSampleBuffer) {
        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        let timestampNs = Int64(CMTimeGetSeconds(pts) * 1_000_000_000.0)

        sendQueue.async { [weak self] in
            guard let self, self.isConnected, let conn = self.connection, !self.isSendingVideo else {
                return
            }
            self.isSendingVideo = true
            guard let (w, h, payloadCount) = self.encodeNV12Scaled(pixelBuffer: pixelBuffer) else {
                self.isSendingVideo = false
                return
            }

            let header = BroadcastPacketCodec.encodeHeader(
                type: .videoNV12,
                widthOrSampleRate: UInt32(w),
                heightOrChannels: UInt32(h),
                timestampNs: timestampNs,
                payloadLength: UInt32(payloadCount)
            )
            var frameData = Data(capacity: BroadcastPacketCodec.headerSize + payloadCount)
            frameData.append(header)
            frameData.append(self.packetScratch.prefix(payloadCount))

            conn.send(content: frameData, completion: .contentProcessed { [weak self] _ in
                self?.isSendingVideo = false
            })
        }
    }

    /// Packs and optionally downscales an NV12 `CVPixelBuffer` to max 1280x720 using Accelerate
    /// so ReplayKit stays well below its 50 MB memory cap.
    private func encodeNV12Scaled(pixelBuffer: CVPixelBuffer) -> (width: Int, height: Int, byteCount: Int)? {
        CVPixelBufferLockBaseAddress(pixelBuffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, .readOnly) }

        let srcW = CVPixelBufferGetWidth(pixelBuffer)
        let srcH = CVPixelBufferGetHeight(pixelBuffer)
        guard srcW > 0, srcH > 0, CVPixelBufferGetPlaneCount(pixelBuffer) >= 2 else { return nil }

        let maxDim = 1280.0
        let scale = min(1.0, maxDim / Double(max(srcW, srcH)))
        let dstW = max(2, (Int((Double(srcW) * scale).rounded()) / 2) * 2)
        let dstH = max(2, (Int((Double(srcH) * scale).rounded()) / 2) * 2)

        guard let srcYBase = CVPixelBufferGetBaseAddressOfPlane(pixelBuffer, 0),
              let srcUVBase = CVPixelBufferGetBaseAddressOfPlane(pixelBuffer, 1) else {
            return nil
        }

        let srcYStride = CVPixelBufferGetBytesPerRowOfPlane(pixelBuffer, 0)
        let srcUVStride = CVPixelBufferGetBytesPerRowOfPlane(pixelBuffer, 1)

        let yBytes = dstW * dstH
        let uvW = dstW / 2
        let uvH = dstH / 2
        let uvBytes = dstW * uvH
        let totalBytes = yBytes + uvBytes

        if packetScratch.count < totalBytes {
            packetScratch = Data(count: totalBytes)
        }

        if dstW == srcW && dstH == srcH {
            packetScratch.withUnsafeMutableBytes { dstRaw in
                guard let dstBase = dstRaw.baseAddress else { return }
                for row in 0..<dstH {
                    memcpy(dstBase.advanced(by: row * dstW), srcYBase.advanced(by: row * srcYStride), dstW)
                }
                let uvDstBase = dstBase.advanced(by: yBytes)
                for row in 0..<uvH {
                    memcpy(uvDstBase.advanced(by: row * dstW), srcUVBase.advanced(by: row * srcUVStride), dstW)
                }
            }
            return (dstW, dstH, totalBytes)
        }

        if yPlaneScratch.count < yBytes { yPlaneScratch = Data(count: yBytes) }
        if uvPlaneScratch.count < uvBytes { uvPlaneScratch = Data(count: uvBytes) }

        var srcY = vImage_Buffer(
            data: srcYBase,
            height: vImagePixelCount(srcH),
            width: vImagePixelCount(srcW),
            rowBytes: srcYStride
        )
        var srcUV = vImage_Buffer(
            data: srcUVBase,
            height: vImagePixelCount((srcH + 1) / 2),
            width: vImagePixelCount((srcW + 1) / 2),
            rowBytes: srcUVStride
        )

        let ok = yPlaneScratch.withUnsafeMutableBytes { yRaw -> Bool in
            uvPlaneScratch.withUnsafeMutableBytes { uvRaw -> Bool in
                guard let yPtr = yRaw.baseAddress, let uvPtr = uvRaw.baseAddress else { return false }
                var dstY = vImage_Buffer(
                    data: yPtr,
                    height: vImagePixelCount(dstH),
                    width: vImagePixelCount(dstW),
                    rowBytes: dstW
                )
                var dstUV = vImage_Buffer(
                    data: uvPtr,
                    height: vImagePixelCount(uvH),
                    width: vImagePixelCount(uvW),
                    rowBytes: dstW
                )
                let errY = vImageScale_Planar8(&srcY, &dstY, nil, vImage_Flags(kvImageNoFlags))
                let errUV = vImageScale_CbCr8(&srcUV, &dstUV, nil, vImage_Flags(kvImageNoFlags))
                return errY == kvImageNoError && errUV == kvImageNoError
            }
        }
        guard ok else { return nil }

        packetScratch.withUnsafeMutableBytes { dstRaw in
            guard let dstBase = dstRaw.baseAddress else { return }
            yPlaneScratch.withUnsafeBytes { yRaw in
                if let src = yRaw.baseAddress {
                    memcpy(dstBase, src, yBytes)
                }
            }
            uvPlaneScratch.withUnsafeBytes { uvRaw in
                if let src = uvRaw.baseAddress {
                    memcpy(dstBase.advanced(by: yBytes), src, uvBytes)
                }
            }
        }
        return (dstW, dstH, totalBytes)
    }

    private func processAudioSample(_ sampleBuffer: CMSampleBuffer, type: BroadcastPacketType) {
        guard let formatDesc = CMSampleBufferGetFormatDescription(sampleBuffer),
              let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(formatDesc)?.pointee else {
            return
        }

        var blockBuffer: CMBlockBuffer?
        var audioBufferList = AudioBufferList(
            mNumberBuffers: 1,
            mBuffers: AudioBuffer(mNumberChannels: 1, mDataByteSize: 0, mData: nil)
        )
        let status = CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(
            sampleBuffer,
            bufferListSizeNeededOut: nil,
            bufferListOut: &audioBufferList,
            bufferListSize: MemoryLayout<AudioBufferList>.size,
            blockBufferAllocator: kCFAllocatorDefault,
            blockBufferMemoryAllocator: kCFAllocatorDefault,
            flags: 0,
            blockBufferOut: &blockBuffer
        )
        guard status == noErr,
              let dataPtr = audioBufferList.mBuffers.mData,
              audioBufferList.mBuffers.mDataByteSize > 0 else {
            return
        }

        let pcmData = Data(bytes: dataPtr, count: Int(audioBufferList.mBuffers.mDataByteSize))
        let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        let timestampNs = Int64(CMTimeGetSeconds(pts) * 1_000_000_000.0)
        let sampleRate = UInt32(max(8000, Int(asbd.mSampleRate)))
        let channels = UInt32(max(1, Int(asbd.mChannelsPerFrame)))

        sendQueue.async { [weak self] in
            guard let self, self.isConnected, let conn = self.connection else { return }
            let header = BroadcastPacketCodec.encodeHeader(
                type: type,
                widthOrSampleRate: sampleRate,
                heightOrChannels: channels,
                timestampNs: timestampNs,
                payloadLength: UInt32(pcmData.count)
            )
            var packet = Data(capacity: BroadcastPacketCodec.headerSize + pcmData.count)
            packet.append(header)
            packet.append(pcmData)
            conn.send(content: packet, completion: .contentProcessed { _ in })
        }
    }
}
