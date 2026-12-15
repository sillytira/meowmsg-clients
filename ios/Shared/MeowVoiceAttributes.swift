import ActivityKit
import AppIntents
import Foundation

@available(iOS 16.2, *)
public struct MeowVoiceCallAttributes: ActivityAttributes {
    public struct ContentState: Codable, Hashable {
        public var displayName: String
        public var subtitle: String
        public var avatarThumbData: Data?
        public var callStartDate: Date
        public var muted: Bool
        public var deafened: Bool
        public var isScreenSharing: Bool
        public var resolutionLabel: String

        public init(
            displayName: String,
            subtitle: String,
            avatarThumbData: Data? = nil,
            callStartDate: Date,
            muted: Bool,
            deafened: Bool,
            isScreenSharing: Bool = false,
            resolutionLabel: String = "720p60"
        ) {
            self.displayName = displayName
            self.subtitle = subtitle
            self.avatarThumbData = avatarThumbData
            self.callStartDate = callStartDate
            self.muted = muted
            self.deafened = deafened
            self.isScreenSharing = isScreenSharing
            self.resolutionLabel = resolutionLabel
        }
    }

    public var roomId: String

    public init(roomId: String) {
        self.roomId = roomId
    }
}

public extension Notification.Name {
    static let meowVoiceAction = Notification.Name("MeowMSGVoiceActionNotification")
}

@available(iOS 17.0, *)
public struct MeowVoiceActionIntent: LiveActivityIntent {
    public static var title: LocalizedStringResource = "MeowMSG Voice Control"
    public static var openAppWhenRun: Bool = false

    @Parameter(title: "Action")
    public var action: String

    public init() {
        self.action = "mute"
    }

    public init(action: String) {
        self.action = action
    }

    public func perform() async throws -> some IntentResult {
        let act = action
        await MainActor.run {
            NotificationCenter.default.post(name: .meowVoiceAction, object: act)
        }
        return .result()
    }
}
