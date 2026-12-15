import SwiftUI

public enum MeowTheme {
    /// Matte obsidian canvas `#0E0F13`
    public static let canvas = Color(red: 14.0 / 255.0, green: 15.0 / 255.0, blue: 19.0 / 255.0)
    /// Surface `#16171D`
    public static let surface = Color(red: 22.0 / 255.0, green: 23.0 / 255.0, blue: 29.0 / 255.0)
    /// Elevated surface `#1E2028`
    public static let elevated = Color(red: 30.0 / 255.0, green: 32.0 / 255.0, blue: 40.0 / 255.0)
    /// Warm light-orange accent `#FFB067`
    public static let accent = Color(red: 1.0, green: 176.0 / 255.0, blue: 103.0 / 255.0)
    /// Accent ink `#0B0B0D`
    public static let accentInk = Color(red: 11.0 / 255.0, green: 11.0 / 255.0, blue: 13.0 / 255.0)

    public static let border = Color.white.opacity(0.08)
    public static let textPrimary = Color.white
    public static let textSecondary = Color.white.opacity(0.68)
    public static let textMuted = Color.white.opacity(0.44)
    public static let danger = Color(red: 239.0 / 255.0, green: 68.0 / 255.0, blue: 68.0 / 255.0)
    public static let online = Color(red: 34.0 / 255.0, green: 197.0 / 255.0, blue: 94.0 / 255.0)
    public static let idle = Color(red: 245.0 / 255.0, green: 158.0 / 255.0, blue: 11.0 / 255.0)
}

public struct MeowAvatarView: View {
    public let urlString: String?
    public let name: String
    public let size: CGFloat
    public var presence: String? = nil

    public init(urlString: String?, name: String, size: CGFloat, presence: String? = nil) {
        self.urlString = urlString
        self.name = name
        self.size = size
        self.presence = presence
    }

    private var resolvedURL: URL? {
        guard let urlString, !urlString.isEmpty else { return nil }
        if urlString.hasPrefix("http") { return URL(string: urlString) }
        return URL(string: "\(MeowConfig.appOrigin)\(urlString.hasPrefix("/") ? "" : "/")\(urlString)")
    }

    private var presenceColor: Color {
        switch presence {
        case "online": return MeowTheme.online
        case "idle": return MeowTheme.idle
        case "dnd": return MeowTheme.danger
        default: return Color.gray
        }
    }

    public var body: some View {
        ZStack(alignment: .bottomTrailing) {
            Group {
                if let url = resolvedURL {
                    AsyncImage(url: url) { phase in
                        if case .success(let image) = phase {
                            image.resizable().scaledToFill()
                        } else {
                            fallbackBadge
                        }
                    }
                } else {
                    fallbackBadge
                }
            }
            .frame(width: size, height: size)
            .clipShape(Circle())
            .overlay(Circle().stroke(MeowTheme.border, lineWidth: 1))

            if let presence, presence != "offline" {
                Circle()
                    .fill(presenceColor)
                    .frame(width: max(8, size * 0.28), height: max(8, size * 0.28))
                    .overlay(Circle().stroke(MeowTheme.canvas, lineWidth: 2))
            }
        }
    }

    private var fallbackBadge: some View {
        ZStack {
            LinearGradient(
                colors: [MeowTheme.accent, Color(red: 224.0 / 255.0, green: 122.0 / 255.0, blue: 54.0 / 255.0)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            Text(String(name.prefix(1)).uppercased())
                .font(.system(size: size * 0.42, weight: .bold))
                .foregroundColor(MeowTheme.accentInk)
        }
    }
}
