import ActivityKit
import AppIntents
import SwiftUI
import UIKit
import WidgetKit

private let meowAmber = Color(red: 1.0, green: 176.0 / 255.0, blue: 103.0 / 255.0)
private let meowCharcoal = Color(red: 17.0 / 255.0, green: 17.0 / 255.0, blue: 20.0 / 255.0)
private let meowSurface = Color(red: 28.0 / 255.0, green: 28.0 / 255.0, blue: 34.0 / 255.0)
private let meowDanger = Color(red: 239.0 / 255.0, green: 68.0 / 255.0, blue: 68.0 / 255.0)

@main
struct MeowMSGWidgetBundle: WidgetBundle {
    var body: some Widget {
        if #available(iOS 16.2, *) {
            MeowVoiceLiveActivityWidget()
        }
    }
}

@available(iOS 16.2, *)
struct MeowVoiceLiveActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: MeowVoiceCallAttributes.self) { context in
            MeowLockScreenCallView(state: context.state)
                .activityBackgroundTint(meowCharcoal)
                .activitySystemActionForegroundColor(meowAmber)
                .widgetURL(URL(string: "meowmsg://voice-call"))
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    HStack(spacing: 8) {
                        MeowAvatarCircle(
                            data: context.state.avatarThumbData,
                            name: context.state.displayName,
                            size: 38
                        )
                        VStack(alignment: .leading, spacing: 2) {
                            Text(context.state.displayName)
                                .font(.system(size: 14, weight: .bold))
                                .foregroundColor(.white)
                                .lineLimit(1)
                            Text(context.state.subtitle)
                                .font(.system(size: 11, weight: .medium))
                                .foregroundColor(Color.white.opacity(0.68))
                                .lineLimit(1)
                        }
                    }
                    .padding(.leading, 4)
                }

                DynamicIslandExpandedRegion(.trailing) {
                    HStack(spacing: 5) {
                        Circle()
                            .fill(Color.green)
                            .frame(width: 7, height: 7)
                        Text(context.state.callStartDate, style: .timer)
                            .font(.system(size: 13, weight: .semibold).monospacedDigit())
                            .foregroundColor(meowAmber)
                            .multilineTextAlignment(.trailing)
                    }
                    .padding(.trailing, 4)
                }

                DynamicIslandExpandedRegion(.bottom) {
                    MeowCallControlsBar(muted: context.state.muted, deafened: context.state.deafened)
                        .padding(.top, 6)
                }
            } compactLeading: {
                MeowAvatarCircle(
                    data: context.state.avatarThumbData,
                    name: context.state.displayName,
                    size: 22
                )
            } compactTrailing: {
                Text(context.state.callStartDate, style: .timer)
                    .font(.system(size: 11, weight: .semibold).monospacedDigit())
                    .foregroundColor(meowAmber)
                    .frame(minWidth: 36)
            } minimal: {
                MeowAvatarCircle(
                    data: context.state.avatarThumbData,
                    name: context.state.displayName,
                    size: 20
                )
            }
            .widgetURL(URL(string: "meowmsg://voice-call"))
            .keylineTint(meowAmber)
        }
    }
}

@available(iOS 16.2, *)
private struct MeowLockScreenCallView: View {
    let state: MeowVoiceCallAttributes.ContentState

    var body: some View {
        VStack(spacing: 12) {
            HStack(spacing: 10) {
                MeowAvatarCircle(data: state.avatarThumbData, name: state.displayName, size: 42)
                VStack(alignment: .leading, spacing: 2) {
                    Text(state.displayName)
                        .font(.system(size: 15, weight: .bold))
                        .foregroundColor(.white)
                        .lineLimit(1)
                    Text(state.subtitle)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(Color.white.opacity(0.68))
                        .lineLimit(1)
                }
                Spacer(minLength: 6)
                HStack(spacing: 5) {
                    Circle()
                        .fill(Color.green)
                        .frame(width: 7, height: 7)
                    Text(state.callStartDate, style: .timer)
                        .font(.system(size: 14, weight: .semibold).monospacedDigit())
                        .foregroundColor(meowAmber)
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(meowSurface)
                .clipShape(Capsule())
            }

            MeowCallControlsBar(muted: state.muted, deafened: state.deafened)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
    }
}

private struct MeowCallControlsBar: View {
    let muted: Bool
    let deafened: Bool

    var body: some View {
        HStack(spacing: 10) {
            if #available(iOS 17.0, *) {
                Button(intent: MeowVoiceActionIntent(action: "mute")) {
                    Label(muted ? "Unmute" : "Mute", systemImage: muted ? "mic.slash.fill" : "mic.fill")
                        .font(.system(size: 12, weight: .semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                }
                .buttonStyle(.plain)
                .foregroundColor(muted ? .black : .white)
                .background(muted ? meowAmber : meowSurface)
                .clipShape(Capsule())

                Button(intent: MeowVoiceActionIntent(action: "deafen")) {
                    Label(deafened ? "Undeafen" : "Deafen", systemImage: deafened ? "speaker.slash.fill" : "headphones")
                        .font(.system(size: 12, weight: .semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                }
                .buttonStyle(.plain)
                .foregroundColor(deafened ? .black : .white)
                .background(deafened ? meowAmber : meowSurface)
                .clipShape(Capsule())

                Button(intent: MeowVoiceActionIntent(action: "disconnect")) {
                    Image(systemName: "phone.down.fill")
                        .font(.system(size: 13, weight: .bold))
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                }
                .buttonStyle(.plain)
                .foregroundColor(.white)
                .background(meowDanger)
                .clipShape(Capsule())
            } else {
                HStack(spacing: 8) {
                    Image(systemName: muted ? "mic.slash.fill" : "mic.fill")
                        .foregroundColor(muted ? meowAmber : .white)
                    Text(muted ? "Muted" : "Live")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(.white)
                    Spacer()
                    Image(systemName: deafened ? "speaker.slash.fill" : "headphones")
                        .foregroundColor(deafened ? meowAmber : .white)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(meowSurface)
                .clipShape(Capsule())
            }
        }
    }
}

private struct MeowAvatarCircle: View {
    let data: Data?
    let name: String
    let size: CGFloat

    var body: some View {
        Group {
            if let data, let uiImg = UIImage(data: data) {
                Image(uiImage: uiImg)
                    .resizable()
                    .scaledToFill()
            } else {
                ZStack {
                    LinearGradient(
                        colors: [meowAmber, Color(red: 217.0 / 255.0, green: 119.0 / 255.0, blue: 6.0 / 255.0)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                    Text(String(name.prefix(1)).uppercased())
                        .font(.system(size: size * 0.44, weight: .bold))
                        .foregroundColor(.black)
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
    }
}
