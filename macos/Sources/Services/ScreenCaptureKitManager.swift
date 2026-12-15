import AppKit
import CoreMedia
import CoreVideo
import Foundation
import ScreenCaptureKit
import VideoToolbox

private struct CaptureSampleBox<T>: @unchecked Sendable {
    let value: T
}

@MainActor
public final class ScreenCaptureKitManager: NSObject, ObservableObject {
    public static let shared = ScreenCaptureKitManager()

    @Published public private(set) var isCapturing = false
    @Published public private(set) var activePresetLabel = "1440p60"
    @Published public private(set) var lastError: String?

    public var onVideoFrame: ((CVPixelBuffer, Int64) -> Void)?
    public var onAudioSampleBuffer: ((CMSampleBuffer) -> Void)?
    public var onCaptureStopped: (() -> Void)?

    private var stream: SCStream?
    private var compressionSession: VTCompressionSession?
    private let videoOutputQueue = DispatchQueue(label: "com.meowmsg.macos.sck-video", qos: .userInteractive)
    private let audioOutputQueue = DispatchQueue(label: "com.meowmsg.macos.sck-audio", qos: .userInteractive)

    private override init() {
        super.init()
        let picker = SCContentSharingPicker.shared
        picker.isActive = true
        picker.add(self)
    }

    public func presentPicker() {
        lastError = nil
        let picker = SCContentSharingPicker.shared
        picker.isActive = true
        var config = SCContentSharingPickerConfiguration()
        config.allowedPickerModes = [.singleWindow, .singleDisplay, .singleApplication]
        config.allowsChangingSelectedContent = true
        picker.defaultConfiguration = config

        if let currentStream = stream {
            picker.present(for: currentStream)
        } else {
            picker.present()
        }
    }

    public func stopCapture() async {
        if let active = stream {
            try? await active.stopCapture()
        }
        stream = nil
        teardownVideoToolbox()
        isCapturing = false
        onCaptureStopped?()
    }

    private func makeStreamConfiguration() -> SCStreamConfiguration {
        let cfg = SCStreamConfiguration()
        cfg.width = 2560
        cfg.height = 1440
        cfg.minimumFrameInterval = CMTime(value: 1, timescale: 60)
        cfg.pixelFormat = kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
        cfg.showsCursor = true
        cfg.capturesAudio = true
        // Excludes MeowMSG's own PID audio so remote voice participants never echo back
        cfg.excludesCurrentProcessAudio = true
        cfg.queueDepth = 5
        return cfg
    }

    private func setupVideoToolbox(width: Int32, height: Int32) {
        teardownVideoToolbox()
        var session: VTCompressionSession?
        let status = VTCompressionSessionCreate(
            allocator: kCFAllocatorDefault,
            width: width,
            height: height,
            codecType: kCMVideoCodecType_H264,
            encoderSpecification: nil,
            imageBufferAttributes: nil,
            compressedDataAllocator: nil,
            outputCallback: nil,
            refcon: nil,
            compressionSessionOut: &session
        )
        guard status == noErr, let session else { return }
        VTSessionSetProperty(session, key: kVTCompressionPropertyKey_RealTime, value: kCFBooleanTrue)
        VTSessionSetProperty(session, key: kVTCompressionPropertyKey_AllowFrameReordering, value: kCFBooleanFalse)
        VTSessionSetProperty(session, key: kVTCompressionPropertyKey_ExpectedFrameRate, value: 60 as CFNumber)
        VTSessionSetProperty(session, key: kVTCompressionPropertyKey_AverageBitRate, value: 8_000_000 as CFNumber)
        VTCompressionSessionPrepareToEncodeFrames(session)
        self.compressionSession = session
    }

    private func teardownVideoToolbox() {
        if let session = compressionSession {
            VTCompressionSessionCompleteFrames(session, untilPresentationTimeStamp: .invalid)
            VTCompressionSessionInvalidate(session)
        }
        compressionSession = nil
    }

    private func startOrUpdateStream(with filter: SCContentFilter) async {
        let cfg = makeStreamConfiguration()
        setupVideoToolbox(width: Int32(cfg.width), height: Int32(cfg.height))

        if let existing = stream {
            do {
                try await existing.updateContentFilter(filter)
                try await existing.updateConfiguration(cfg)
                isCapturing = true
                return
            } catch {
                try? await existing.stopCapture()
                stream = nil
            }
        }

        let newStream = SCStream(filter: filter, configuration: cfg, delegate: self)
        do {
            try newStream.addStreamOutput(self, type: .screen, sampleHandlerQueue: videoOutputQueue)
            try newStream.addStreamOutput(self, type: .audio, sampleHandlerQueue: audioOutputQueue)
            try await newStream.startCapture()
            self.stream = newStream
            self.isCapturing = true
            self.activePresetLabel = "1440p60"
        } catch {
            self.lastError = error.localizedDescription
            self.isCapturing = false
        }
    }
}

// MARK: - SCContentSharingPickerObserver

extension ScreenCaptureKitManager: SCContentSharingPickerObserver {
    nonisolated public func contentSharingPicker(
        _ picker: SCContentSharingPicker,
        didUpdateWith filter: SCContentFilter,
        for stream: SCStream?
    ) {
        Task { @MainActor [weak self] in
            await self?.startOrUpdateStream(with: filter)
        }
    }

    nonisolated public func contentSharingPicker(_ picker: SCContentSharingPicker, didCancelFor stream: SCStream?) {
        // User cancelled picker; keep existing stream if active
    }

    nonisolated public func contentSharingPickerStartDidFailWithError(_ error: Error) {
        Task { @MainActor [weak self] in
            self?.lastError = error.localizedDescription
        }
    }
}

// MARK: - SCStreamOutput & SCStreamDelegate

extension ScreenCaptureKitManager: SCStreamOutput, SCStreamDelegate {
    nonisolated public func stream(
        _ stream: SCStream,
        didOutputSampleBuffer sampleBuffer: CMSampleBuffer,
        of type: SCStreamOutputType
    ) {
        guard CMSampleBufferIsValid(sampleBuffer) else { return }
        switch type {
        case .screen:
            guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
            let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
            let tsNs = Int64(CMTimeGetSeconds(pts) * 1_000_000_000.0)
            let box = CaptureSampleBox(value: pixelBuffer)
            Task { @MainActor [weak self] in
                self?.onVideoFrame?(box.value, tsNs)
            }
        case .audio:
            let box = CaptureSampleBox(value: sampleBuffer)
            Task { @MainActor [weak self] in
                self?.onAudioSampleBuffer?(box.value)
            }
        case .microphone:
            break
        @unknown default:
            break
        }
    }

    nonisolated public func stream(_ stream: SCStream, didStopWithError error: Error) {
        Task { @MainActor [weak self] in
            self?.isCapturing = false
            self?.stream = nil
            self?.teardownVideoToolbox()
            self?.onCaptureStopped?()
        }
    }
}
