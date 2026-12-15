import SwiftUI

public struct ProfileView: View {
    @ObservedObject private var auth = MeowAuthService.shared
    @ObservedObject private var socket = MeowSocketService.shared
    @ObservedObject private var store = MeowAppStore.shared

    public init() {}

    public var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                if let user = auth.currentUser {
                    VStack(spacing: 12) {
                        MeowAvatarView(
                            urlString: user.avatarUrl,
                            name: user.displayName,
                            size: 76,
                            presence: user.presence
                        )
                        Text(user.displayName)
                            .font(.system(size: 20, weight: .bold))
                            .foregroundColor(.white)
                        Text(user.resolvedHandle)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundColor(MeowTheme.accent)
                        if let bio = user.bio, !bio.isEmpty {
                            Text(bio)
                                .font(.system(size: 13))
                                .foregroundColor(MeowTheme.textSecondary)
                                .multilineTextAlignment(.center)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(20)
                    .meowGlassCard(cornerRadius: 24, interactive: false)

                    VStack(alignment: .leading, spacing: 10) {
                        Text("Presence")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundColor(MeowTheme.textSecondary)
                        HStack(spacing: 8) {
                            presenceButton("online", label: "Online", color: MeowTheme.online)
                            presenceButton("idle", label: "Idle", color: MeowTheme.idle)
                            presenceButton("dnd", label: "DND", color: MeowTheme.danger)
                        }
                    }
                    .padding(16)
                    .background(MeowTheme.surface)
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))

                    VStack(alignment: .leading, spacing: 8) {
                        Label("P-256 E2EE Identity", systemImage: "lock.shield.fill")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundColor(MeowTheme.accent)
                        Text(auth.identityBundle?.fingerprint ?? "Generating...")
                            .font(.system(size: 12, weight: .medium, design: .monospaced))
                            .foregroundColor(.white)
                        Text("Realtime Socket: \(socket.isConnected ? "Connected" : "Reconnecting") • CallKit + ReplayKit App Group Ready")
                            .font(.system(size: 11))
                            .foregroundColor(MeowTheme.textSecondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(16)
                    .background(MeowTheme.surface)
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))

                    Button {
                        Task {
                            store.stopSession()
                            await auth.logout()
                        }
                    } label: {
                        Text("Sign Out")
                            .font(.system(size: 15, weight: .bold))
                            .foregroundColor(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                            .background(MeowTheme.danger)
                            .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }

                Color.clear.frame(height: 110)
            }
            .padding(.horizontal, 16)
            .padding(.top, 16)
        }
        .background(MeowTheme.canvas.ignoresSafeArea())
    }

    private func presenceButton(_ value: String, label: String, color: Color) -> some View {
        let active = auth.currentUser?.presence == value
        return Button {
            Task { await auth.updatePresence(value) }
        } label: {
            HStack(spacing: 6) {
                Circle().fill(color).frame(width: 8, height: 8)
                Text(label)
                    .font(.system(size: 12, weight: .bold))
                    .foregroundColor(active ? MeowTheme.accentInk : .white)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 9)
            .background(active ? MeowTheme.accent : MeowTheme.elevated)
            .clipShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}
