import SwiftUI

public enum MacNotchKind: Sendable {
    case dm
    case mention
    case call
}

public struct MacNotchPayload: Identifiable, Equatable, Sendable {
    public let id = UUID()
    public let kind: MacNotchKind
    public let senderName: String
    public let avatarUrl: String?
    public let previewText: String
    public let channelId: String?
    public let dmThreadId: String?
    public let serverId: String?
    public let callerUserId: String?
    public let withVideo: Bool

    public static func == (lhs: MacNotchPayload, rhs: MacNotchPayload) -> Bool {
        lhs.id == rhs.id
    }
}

@MainActor
public final class MacNotchCenter: ObservableObject {
    public static let shared = MacNotchCenter()

    @Published public private(set) var current: MacNotchPayload?
    @Published public var isExpanded = false

    private var dismissTask: Task<Void, Never>?

    private init() {}

    public func present(_ payload: MacNotchPayload) {
        dismissTask?.cancel()
        withAnimation(.spring(response: 0.36, dampingFraction: 0.8)) {
            self.current = payload
            self.isExpanded = true
        }
        let holdNs: UInt64 = payload.kind == .call ? 16_000_000_000 : 6_000_000_000
        dismissTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: holdNs)
            guard !Task.isCancelled else { return }
            self?.dismiss()
        }
    }

    public func dismiss() {
        dismissTask?.cancel()
        withAnimation(.spring(response: 0.34, dampingFraction: 0.82)) {
            self.isExpanded = false
            self.current = nil
        }
    }
}

public struct MacNotificationNotchView: View {
    @ObservedObject private var center = MacNotchCenter.shared
    @ObservedObject private var sck = ScreenCaptureKitManager.shared
    @ObservedObject private var webrtc = MeowMacWebRTCManager.shared

    @State private var showReply = false
    @State private var replyText = ""

    public let onView: (MacNotchPayload) -> Void
    public let onReply: (MacNotchPayload, String) -> Void
    public let onAcceptCall: (MacNotchPayload) -> Void
    public let onDeclineCall: (MacNotchPayload) -> Void

    public init(
        onView: @escaping (MacNotchPayload) -> Void,
        onReply: @escaping (MacNotchPayload, String) -> Void,
        onAcceptCall: @escaping (MacNotchPayload) -> Void,
        onDeclineCall: @escaping (MacNotchPayload) -> Void
    ) {
        self.onView = onView
        self.onReply = onReply
        self.onAcceptCall = onAcceptCall
        self.onDeclineCall = onDeclineCall
    }

    public var body: some View {
        VStack(spacing: 0) {
            if let item = center.current, center.isExpanded {
                expandedNotch(item)
                    .padding(.top, 10)
                    .transition(.scale(scale: 0.85, anchor: .top).combined(with: .opacity))
            } else if sck.isCapturing || webrtc.activeRoomId != nil {
                compactStatusNotch
                    .padding(.top, 8)
                    .transition(.opacity)
            }
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .allowsHitTesting(center.isExpanded || sck.isCapturing || webrtc.activeRoomId != nil)
    }

    private var compactStatusNotch: some View {
        MacGlassContainer(spacing: 8) {
            HStack(spacing: 10) {
                Circle()
                    .fill(sck.isCapturing ? MeowMacTheme.accent : MeowMacTheme.online)
                    .frame(width: 8, height: 8)

                if sck.isCapturing {
                    Text("ScreenCaptureKit • \(sck.activePresetLabel)")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundColor(MeowMacTheme.accent)
                } else {
                    Text(webrtc.activeRoomLabel)
                        .font(.system(size: 11, weight: .bold))
                        .foregroundColor(.white)
                }

                if webrtc.activeRoomId != nil {
                    Text("\(webrtc.rttMs)ms")
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .foregroundColor(MeowMacTheme.textSecondary)
                }

                if sck.isCapturing {
                    Button("Switch") {
                        sck.presentPicker()
                    }
                    .font(.system(size: 10, weight: .bold))
                    .foregroundColor(MeowMacTheme.accentInk)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(MeowMacTheme.accent)
                    .clipShape(Capsule())
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            .background(MeowMacTheme.surface.opacity(0.9))
            .macGlassCapsule(interactive: true)
            .shadow(color: .black.opacity(0.45), radius: 14, y: 6)
        }
    }

    private func expandedNotch(_ item: MacNotchPayload) -> some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                MeowMacAvatarView(urlString: item.avatarUrl, name: item.senderName, size: 34)

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(item.senderName)
                            .font(.system(size: 13, weight: .bold))
                            .foregroundColor(.white)
                        Text(item.kind == .call ? "CALL" : (item.kind == .mention ? "@MENTION" : "DM"))
                            .font(.system(size: 9, weight: .heavy))
                            .foregroundColor(MeowMacTheme.accentInk)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(MeowMacTheme.accent)
                            .clipShape(Capsule())
                        if sck.isCapturing {
                            Text("ScreenCaptureKit • \(sck.activePresetLabel)")
                                .font(.system(size: 9, weight: .bold))
                                .foregroundColor(MeowMacTheme.accent)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(MeowMacTheme.accent.opacity(0.16))
                                .clipShape(Capsule())
                        }
                    }
                    Text(item.previewText)
                        .font(.system(size: 12))
                        .foregroundColor(MeowMacTheme.textSecondary)
                        .lineLimit(2)
                }

                Spacer(minLength: 10)

                if item.kind == .call {
                    Button("Decline") {
                        onDeclineCall(item)
                        center.dismiss()
                    }
                    .font(.system(size: 11, weight: .bold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(MeowMacTheme.danger)
                    .clipShape(Capsule())
                    .buttonStyle(.plain)

                    Button("Accept") {
                        onAcceptCall(item)
                        center.dismiss()
                    }
                    .font(.system(size: 11, weight: .bold))
                    .foregroundColor(MeowMacTheme.accentInk)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(MeowMacTheme.online)
                    .clipShape(Capsule())
                    .buttonStyle(.plain)
                } else {
                    Button("Reply") {
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                            showReply.toggle()
                        }
                    }
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Color.white.opacity(0.12))
                    .clipShape(Capsule())
                    .buttonStyle(.plain)

                    Button("View") {
                        onView(item)
                        showReply = false
                        center.dismiss()
                    }
                    .font(.system(size: 11, weight: .bold))
                    .foregroundColor(MeowMacTheme.accentInk)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(MeowMacTheme.accent)
                    .clipShape(Capsule())
                    .buttonStyle(.plain)
                }
            }

            if showReply && item.kind != .call {
                HStack(spacing: 8) {
                    TextField("Inline reply...", text: $replyText)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12))
                        .foregroundColor(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(Color.white.opacity(0.08))
                        .clipShape(Capsule())
                        .onSubmit { sendInlineReply(item) }

                    Button("Send") { sendInlineReply(item) }
                        .font(.system(size: 11, weight: .bold))
                        .foregroundColor(MeowMacTheme.accentInk)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(MeowMacTheme.accent)
                        .clipShape(Capsule())
                        .buttonStyle(.plain)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .frame(maxWidth: 520)
        .background(MeowMacTheme.surface.opacity(0.92))
        .macGlassCard(cornerRadius: 22, interactive: true)
        .shadow(color: .black.opacity(0.55), radius: 22, y: 10)
    }

    private func sendInlineReply(_ item: MacNotchPayload) {
        let trimmed = replyText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        onReply(item, trimmed)
        replyText = ""
        showReply = false
        center.dismiss()
    }
}
