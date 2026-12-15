import Foundation

public enum MeowMacConfig {
    public static let appOrigin = "https://meow.tira.cat"
    public static let sessionCookieName = "meowmsg_sid"
}

public struct IceServerConfig: Codable, Hashable, Sendable {
    public let urls: IceUrls
    public let username: String?
    public let credential: String?

    public enum IceUrls: Codable, Hashable, Sendable {
        case single(String)
        case multiple([String])

        public init(from decoder: Decoder) throws {
            let container = try decoder.singleValueContainer()
            if let str = try? container.decode(String.self) {
                self = .single(str)
            } else {
                self = .multiple(try container.decode([String].self))
            }
        }

        public func encode(to encoder: Encoder) throws {
            var container = encoder.singleValueContainer()
            switch self {
            case .single(let str): try container.encode(str)
            case .multiple(let list): try container.encode(list)
            }
        }

        public var allStrings: [String] {
            switch self {
            case .single(let str): return [str]
            case .multiple(let list): return list
            }
        }
    }
}

public struct BootstrapResponse: Codable, Sendable {
    public let ownerHandle: String?
    public let registrationOpen: Bool?
    public let iceServers: [IceServerConfig]?
}

public struct PublicUser: Codable, Identifiable, Hashable, Sendable {
    public let id: String
    public let username: String
    public let discriminator: String?
    public let handle: String?
    public let displayName: String
    public let avatarUrl: String?
    public let bannerUrl: String?
    public let profileAccent: String?
    public let pronouns: String?
    public let bio: String?
    public let presence: String?
    public let customStatus: String?
    public let isPlatformOwner: Bool?
    public let isBot: Bool?
    public let isVerifiedBadge: Bool?
    public let e2eePublicKey: String?
    public let e2eeSigningPublicKey: String?
    public let e2eeKeyFingerprint: String?

    public var resolvedHandle: String {
        handle ?? "\(username)#\(discriminator ?? "0001")"
    }

    public var resolvedPresence: String {
        presence ?? "offline"
    }
}

public struct AuthUser: Codable, Identifiable, Hashable, Sendable {
    public let id: String
    public let username: String
    public let discriminator: String?
    public let handle: String?
    public let displayName: String
    public let avatarUrl: String?
    public let bio: String?
    public let presence: String?
    public let customStatus: String?
    public let email: String?
    public let totpEnabled: Bool?
    public let e2eePublicKey: String?
    public let e2eeSigningPublicKey: String?
    public let e2eeKeyFingerprint: String?
    public let e2eeAccountVault: String?

    public var resolvedHandle: String {
        handle ?? "\(username)#\(discriminator ?? "0001")"
    }
}

public struct LoginResponse: Codable, Sendable {
    public let user: AuthUser?
    public let sessionToken: String?
    public let requires2fa: Bool?
    public let requiresTotp: Bool?
    public let requires3fa: Bool?
    public let mfaStep: String?
    public let totpProofToken: String?
    public let availableMethods: [String]?
    public let webauthnOptions: MacWebAuthnLoginChallengeOptions?
    public let error: String?
}

public struct ServerSummary: Codable, Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let description: String?
    public let iconUrl: String?
    public let ownerId: String
    public let memberCount: Int?
}

public struct CategorySummary: Codable, Identifiable, Hashable, Sendable {
    public let id: String
    public let serverId: String
    public let name: String
    public let position: Int
}

public struct ChannelSummary: Codable, Identifiable, Hashable, Sendable {
    public let id: String
    public let serverId: String
    public let categoryId: String?
    public let name: String
    public let topic: String?
    public let type: String
    public let position: Int

    public var isVoice: Bool { type == "voice" }
}

public struct ServerRole: Codable, Identifiable, Hashable, Sendable {
    public let id: String
    public let serverId: String
    public let name: String
    public let color: String
    public let permissions: Int
    public let position: Int
    public let hoist: Bool?
}

public struct ServerMember: Codable, Identifiable, Hashable, Sendable {
    public let userId: String
    public let serverId: String
    public let nickname: String?
    public let roleIds: [String]?
    public let user: PublicUser

    public var id: String { userId }
    public var effectiveName: String { nickname?.isEmpty == false ? nickname! : user.displayName }
}

public struct ServerDetail: Codable, Identifiable, Sendable {
    public let id: String
    public let name: String
    public let description: String?
    public let iconUrl: String?
    public let ownerId: String
    public let categories: [CategorySummary]
    public let channels: [ChannelSummary]
    public let roles: [ServerRole]
    public let members: [ServerMember]
}

public struct MessageReaction: Codable, Identifiable, Hashable, Sendable {
    public let emoji: String
    public let count: Int
    public let reactedByMe: Bool?

    public var id: String { emoji }
}

public struct ReplyPreview: Codable, Hashable, Sendable {
    public let id: String
    public let authorName: String
    public let content: String
    public let isEncrypted: Bool?
}

public struct MessageRecord: Codable, Identifiable, Hashable, Sendable {
    public let id: String
    public let channelId: String?
    public let dmThreadId: String?
    public let authorId: String
    public let author: PublicUser
    public var content: String
    public let isEncrypted: Bool
    public let ciphertext: String?
    public let iv: String?
    public let signature: String?
    public let senderKeyFingerprint: String?
    public let replyToId: String?
    public let replyPreview: ReplyPreview?
    public let createdAt: Double
    public let reactions: [MessageReaction]?

    public var decryptedContent: String?
    public var signatureVerified: Bool?
}

public struct DmThreadSummary: Codable, Identifiable, Hashable, Sendable {
    public let id: String
    public let isGroup: Bool?
    public let name: String?
    public let iconUrl: String?
    public let peer: PublicUser
    public let isPeerVerified: Bool?

    public var displayTitle: String {
        if isGroup == true, let name, !name.isEmpty {
            return name
        }
        return peer.displayName
    }
}

public struct VoiceParticipant: Codable, Identifiable, Hashable, Sendable {
    public let userId: String
    public let socketId: String
    public let username: String
    public let displayName: String
    public let avatarUrl: String?
    public let muted: Bool
    public let deafened: Bool
    public let cameraOn: Bool
    public let screenSharing: Bool
    public let speaking: Bool

    public var id: String { socketId }
}

public struct MentionRecord: Codable, Identifiable, Hashable, Sendable {
    public let id: String
    public let authorDisplayName: String
    public let authorHandle: String?
    public let authorAvatarUrl: String?
    public let channelId: String?
    public let serverId: String?
    public let dmThreadId: String?
    public let excerpt: String
}

public struct IncomingCallPayload: Hashable, Sendable {
    public let dmThreadId: String
    public let withVideo: Bool
    public let callerId: String
    public let callerUsername: String
    public let callerDisplayName: String
    public let callerAvatarUrl: String?
}

public struct ApiErrorPayload: Codable, Sendable {
    public let error: String?
    public let code: String?
}
