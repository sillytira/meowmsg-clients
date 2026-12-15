import SwiftUI
import WebRTC

public struct VoiceStageView: View {
    @ObservedObject private var webrtc = MeowWebRTCManager.shared
    @ObservedObject private var store = MeowAppStore.shared

    public init() {}

    public var body: some View {
        ZStack {
            MeowTheme.canvas.ignoresSafeArea()

            RadialGradient(
                colors: [MeowTheme.accent.opacity(0.12), Color.clear],
                center: .topLeading,
                startRadius: 20,
                endRadius: 360
            )
            .ignoresSafeArea()

            if webrtc.activeRoomId == nil {
                idleVoiceLobby
            } else {
                activeStageView
            }
        }
    }

    private var idleVoiceLobby: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("Voice & Broadcast Stage")
                    .font(.system(size: 22, weight: .bold))
                    .foregroundColor(.white)
                    .padding(.top, 16)

                Text("CallKit + ReplayKit background broadcast keeps your voice and screen share alive even when you exit MeowMSG for Safari, games, or the Home Screen.")
                    .font(.system(size: 13))
                    .foregroundColor(MeowTheme.textSecondary)

                let voiceChannels = (store.selectedServerDetail?.channels ?? []).filter { $0.isVoice }
                if voiceChannels.isEmpty {
                    Text("Select a server with voice channels to join a stage, or start a DM call from the DMs tab.")
                        .font(.system(size: 13))
                        .foregroundColor(MeowTheme.textMuted)
                        .padding(16)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(MeowTheme.surface)
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                } else {
                    ForEach(voiceChannels) { ch in
                        Button {
                            Task {
                                _ = await webrtc.joinRoom(
                                    roomId: "channel:\(ch.id)",
                                    kind: "channel",
                                    targetId: ch.id,
                                    label: "#\(ch.name)"
                                )
                            }
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "waveform.circle.fill")
                                    .font(.system(size: 24))
                                    .foregroundColor(MeowTheme.accent)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(ch.name)
                                        .font(.system(size: 15, weight: .bold))
                                        .foregroundColor(.white)
                                    Text("Tap to connect native WebRTC + CallKit")
                                        .font(.system(size: 11))
                                        .foregroundColor(MeowTheme.textSecondary)
                                }
                                Spacer()
                                Text("Join")
                                    .font(.system(size: 12, weight: .bold))
                                    .foregroundColor(MeowTheme.accentInk)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 6)
                                    .background(MeowTheme.accent)
                                    .clipShape(Capsule())
                            }
                            .padding(14)
                            .background(MeowTheme.surface)
                            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(MeowTheme.border, lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                    }
                }
                Color.clear.frame(height: 110)
            }
            .padding(.horizontal, 16)
        }
    }

    private var activeStageView: some View {
        ZStack {
            ScrollView {
                VStack(spacing: 14) {
                    // Floating Liquid Glass Header Telemetry Pill
                    HStack(spacing: 10) {
                        Circle()
                            .fill(webrtc.screenSharing ? MeowTheme.accent : MeowTheme.online)
                            .frame(width: 8, height: 8)
                        Text(webrtc.activeRoomLabel)
                            .font(.system(size: 15, weight: .bold))
                            .foregroundColor(.white)
                        Spacer()
                        Text("\(webrtc.rttMs) ms • \(webrtc.bitrateKbps) kbps")
                            .font(.system(size: 11, weight: .semibold, design: .monospaced))
                            .foregroundColor(MeowTheme.accent)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .meowGlassCapsule(interactive: false)
                    .padding(.top, 10)

                    // Primary video / screen share stage
                    if let remoteScreen = webrtc.remotePeers.first(where: { $0.screenTrack != nil })?.screenTrack {
                        stageVideoCard(track: remoteScreen, label: "Remote Screen Share", badge: "LIVE • 1080p60")
                    } else if let localScreen = webrtc.localScreenTrack, webrtc.screenSharing {
                        stageVideoCard(track: localScreen, label: "Your Screen Broadcast (Background Safe)", badge: "LIVE • \(webrtc.resolutionLabel)")
                    } else if let remoteCam = webrtc.remotePeers.first(where: { $0.cameraTrack != nil })?.cameraTrack {
                        stageVideoCard(track: remoteCam, label: "Remote Video", badge: "HD")
                    } else if let localCam = webrtc.localCameraTrack, webrtc.cameraOn {
                        stageVideoCard(track: localCam, label: "Local Camera", badge: "720p")
                    }

                    // Showcase Voice & Broadcast Stage Participant Cards
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                        ForEach(webrtc.participants) { p in
                            participantTile(p)
                        }
                    }

                    Color.clear.frame(height: 185)
                }
                .padding(.horizontal, 14)
            }

            // Floating Liquid Glass Stage Control Dock
            VStack {
                Spacer()
                MeowGlassContainer(spacing: 12) {
                    HStack(spacing: 12) {
                        stageControlButton(
                            icon: webrtc.muted ? "mic.slash.fill" : "mic.fill",
                            active: webrtc.muted,
                            danger: webrtc.muted
                        ) {
                            webrtc.setMuted(!webrtc.muted)
                        }

                        stageControlButton(
                            icon: webrtc.deafened ? "speaker.slash.fill" : "headphones",
                            active: webrtc.deafened,
                            danger: webrtc.deafened
                        ) {
                            webrtc.setDeafened(!webrtc.deafened)
                        }

                        stageControlButton(
                            icon: webrtc.cameraOn ? "video.fill" : "video.slash.fill",
                            active: webrtc.cameraOn,
                            danger: false
                        ) {
                            Task { await webrtc.toggleCamera() }
                        }

                        ZStack {
                            Circle()
                                .fill(webrtc.screenSharing ? MeowTheme.accent : Color.white.opacity(0.12))
                                .frame(width: 44, height: 44)
                            MeowBroadcastPickerButton()
                                .frame(width: 44, height: 44)
                        }

                        Button {
                            webrtc.leaveRoom()
                        } label: {
                            Image(systemName: "phone.down.fill")
                                .font(.system(size: 16, weight: .bold))
                                .foregroundColor(.white)
                                .frame(width: 50, height: 44)
                                .background(MeowTheme.danger)
                                .clipShape(Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .meowGlassCapsule(interactive: true)
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 86)
            }
        }
    }

    private func stageVideoCard(track: RTCVideoTrack, label: String, badge: String) -> some View {
        ZStack(alignment: .topLeading) {
            MeowRTCVideoView(track: track, contentMode: .scaleAspectFit)
                .frame(height: 230)
                .frame(maxWidth: .infinity)
                .background(Color.black)
                .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .stroke(MeowTheme.accent.opacity(0.45), lineWidth: 1)
                )

            HStack(spacing: 6) {
                Text(badge)
                    .font(.system(size: 10, weight: .heavy))
                    .foregroundColor(MeowTheme.accentInk)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(MeowTheme.accent)
                    .clipShape(Capsule())
                Text(label)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.black.opacity(0.65))
                    .clipShape(Capsule())
            }
            .padding(10)
        }
    }

    private func participantTile(_ p: VoiceParticipant) -> some View {
        VStack(spacing: 8) {
            MeowAvatarView(urlString: p.avatarUrl, name: p.displayName, size: 54)
                .padding(3)
                .overlay(
                    Circle()
                        .stroke(p.speaking ? MeowTheme.accent : MeowTheme.accent.opacity(0.28), lineWidth: p.speaking ? 2.5 : 1)
                )

            // Live audio waveform bars matching showcase
            HStack(spacing: 2.5) {
                ForEach(0..<5, id: \.self) { idx in
                    let heights: [CGFloat] = [5, 11, 8, 12, 6]
                    Capsule()
                        .fill(p.speaking && !p.muted ? MeowTheme.accent : Color.white.opacity(0.2))
                        .frame(width: 2.5, height: p.speaking && !p.muted ? heights[idx] : 3)
                }
            }
            .frame(height: 12)

            Text(p.displayName)
                .font(.system(size: 13, weight: .bold))
                .foregroundColor(.white)
                .lineLimit(1)

            HStack(spacing: 6) {
                if p.muted {
                    Image(systemName: "mic.slash.fill")
                        .font(.system(size: 11))
                        .foregroundColor(MeowTheme.danger)
                }
                if p.screenSharing {
                    Image(systemName: "rectangle.inset.filled.and.person.filled")
                        .font(.system(size: 11))
                        .foregroundColor(MeowTheme.accent)
                }
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 14)
        .background(MeowTheme.surface)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(p.speaking ? MeowTheme.accent : MeowTheme.border, lineWidth: p.speaking ? 1.5 : 1)
        )
    }

    private func stageControlButton(icon: String, active: Bool, danger: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 16, weight: .semibold))
                .foregroundColor(danger ? .white : (active ? MeowTheme.accentInk : .white))
                .frame(width: 44, height: 44)
                .background(danger ? MeowTheme.danger : (active ? MeowTheme.accent : Color.white.opacity(0.12)))
                .clipShape(Circle())
        }
        .buttonStyle(.plain)
    }
}
