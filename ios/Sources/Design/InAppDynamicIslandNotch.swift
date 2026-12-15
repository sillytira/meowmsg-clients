import SwiftUI
import UIKit

public enum InAppNotchKind: Sendable {
    case dm
    case mention
    case call
}

public struct InAppNotchPayload: Identifiable, Equatable, Sendable {
    public let id = UUID()
    public let kind: InAppNotchKind
    public let senderName: String
    public let senderHandle: String
    public let avatarUrl: String?
    public let previewText: String
    public let channelId: String?
    public let dmThreadId: String?
    public let serverId: String?
    public let callerUserId: String?
    public let withVideo: Bool

    public static func == (lhs: InAppNotchPayload, rhs: InAppNotchPayload) -> Bool {
        lhs.id == rhs.id
    }
}

@MainActor
public final class InAppNotchCenter: ObservableObject {
    public static let shared = InAppNotchCenter()

    @Published public private(set) var current: InAppNotchPayload?
    @Published public var isExpanded = false

    private var dismissTask: Task<Void, Never>?

    private init() {}

    public func present(_ payload: InAppNotchPayload) {
        dismissTask?.cancel()
        switch payload.kind {
        case .call:
            UINotificationFeedbackGenerator().notificationOccurred(.warning)
        case .mention, .dm:
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        }

        withAnimation(.spring(response: 0.38, dampingFraction: 0.78)) {
            self.current = payload
            self.isExpanded = true
        }

        let holdNs: UInt64 = payload.kind == .call ? 15_000_000_000 : 5_500_000_000
        dismissTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: holdNs)
            guard !Task.isCancelled else { return }
            self?.dismiss()
        }
    }

    public func dismiss() {
        dismissTask?.cancel()
        withAnimation(.spring(response: 0.38, dampingFraction: 0.78)) {
            self.isExpanded = false
            self.current = nil
        }
    }
}

public struct InAppDynamicIslandNotch: View {
    @ObservedObject private var center = InAppNotchCenter.shared
    @State private var quickReplyText = ""
    @State private var showReplyField = false

    public let onJump: (InAppNotchPayload) -> Void
    public let onReply: (InAppNotchPayload, String) -> Void
    public let onAcceptCall: (InAppNotchPayload) -> Void
    public let onDeclineCall: (InAppNotchPayload) -> Void

    public init(
        onJump: @escaping (InAppNotchPayload) -> Void,
        onReply: @escaping (InAppNotchPayload, String) -> Void,
        onAcceptCall: @escaping (InAppNotchPayload) -> Void,
        onDeclineCall: @escaping (InAppNotchPayload) -> Void
    ) {
        self.onJump = onJump
        self.onReply = onReply
        self.onAcceptCall = onAcceptCall
        self.onDeclineCall = onDeclineCall
    }

    public var body: some View {
        GeometryReader { geometry in
            let safeTop = geometry.safeAreaInsets.top
            VStack(spacing: 0) {
                if let item = center.current, center.isExpanded {
                    notchCard(for: item, safeTop: safeTop)
                        .padding(.horizontal, 12)
                        .padding(.top, max(8, safeTop - 4))
                        .transition(
                            .asymmetric(
                                insertion: .scale(scale: 0.55, anchor: .top).combined(with: .opacity),
                                removal: .scale(scale: 0.75, anchor: .top).combined(with: .opacity)
                            )
                        )
                        .gesture(
                            DragGesture(minimumDistance: 12)
                                .onEnded { value in
                                    if value.translation.height < -16 {
                                        showReplyField = false
                                        center.dismiss()
                                    }
                                }
                        )
                }
                Spacer()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .ignoresSafeArea(edges: .top)
        }
        .allowsHitTesting(center.current != nil && center.isExpanded)
    }

    @ViewBuilder
    private func notchCard(for item: InAppNotchPayload, safeTop: CGFloat) -> some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                MeowAvatarView(urlString: item.avatarUrl, name: item.senderName, size: 38)

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(item.senderName)
                            .font(.system(size: 14, weight: .bold))
                            .foregroundColor(.white)
                            .lineLimit(1)
                        Text(badgeLabel(for: item.kind))
                            .font(.system(size: 10, weight: .bold))
                            .foregroundColor(MeowTheme.accentInk)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(MeowTheme.accent)
                            .clipShape(Capsule())
                    }
                    Text(item.previewText)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(MeowTheme.textSecondary)
                        .lineLimit(2)
                }

                Spacer(minLength: 4)

                if item.kind == .call {
                    HStack(spacing: 6) {
                        Button {
                            onDeclineCall(item)
                            center.dismiss()
                        } label: {
                            Image(systemName: "phone.down.fill")
                                .font(.system(size: 13, weight: .bold))
                                .foregroundColor(.white)
                                .frame(width: 34, height: 34)
                                .background(MeowTheme.danger)
                                .clipShape(Circle())
                        }
                        Button {
                            onAcceptCall(item)
                            center.dismiss()
                        } label: {
                            Image(systemName: item.withVideo ? "video.fill" : "phone.fill")
                                .font(.system(size: 13, weight: .bold))
                                .foregroundColor(MeowTheme.accentInk)
                                .frame(width: 34, height: 34)
                                .background(MeowTheme.online)
                                .clipShape(Circle())
                        }
                    }
                } else {
                    HStack(spacing: 6) {
                        Button {
                            withAnimation(.spring(response: 0.32, dampingFraction: 0.8)) {
                                showReplyField.toggle()
                            }
                        } label: {
                            Text("Reply")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundColor(.white)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(Color.white.opacity(0.12))
                                .clipShape(Capsule())
                        }
                        Button {
                            onJump(item)
                            showReplyField = false
                            center.dismiss()
                        } label: {
                            Text("Jump")
                                .font(.system(size: 12, weight: .bold))
                                .foregroundColor(MeowTheme.accentInk)
                                .padding(.horizontal, 11)
                                .padding(.vertical, 6)
                                .background(MeowTheme.accent)
                                .clipShape(Capsule())
                        }
                    }
                }
            }

            if showReplyField && item.kind != .call {
                HStack(spacing: 8) {
                    TextField("Quick reply...", text: $quickReplyText)
                        .textFieldStyle(.plain)
                        .font(.system(size: 13))
                        .foregroundColor(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(Color.white.opacity(0.08))
                        .clipShape(Capsule())

                    Button {
                        let msg = quickReplyText.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !msg.isEmpty else { return }
                        onReply(item, msg)
                        quickReplyText = ""
                        showReplyField = false
                        center.dismiss()
                    } label: {
                        Image(systemName: "arrow.up.circle.fill")
                            .font(.system(size: 26))
                            .foregroundColor(MeowTheme.accent)
                    }
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .meowGlassCard(cornerRadius: safeTop > 40 ? 32 : 24, interactive: true)
        .shadow(color: Color.black.opacity(0.55), radius: 20, x: 0, y: 10)
    }

    private func badgeLabel(for kind: InAppNotchKind) -> String {
        switch kind {
        case .dm: return "DM"
        case .mention: return "@MENTION"
        case .call: return "CALL"
        }
    }
}
