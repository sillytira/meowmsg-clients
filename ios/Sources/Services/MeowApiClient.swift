import Foundation

public enum MeowApiError: Error, LocalizedError {
    case invalidUrl
    case httpError(statusCode: Int, message: String)
    case decodingError(Error)

    public var errorDescription: String? {
        switch self {
        case .invalidUrl: return "Invalid API URL."
        case .httpError(let code, let message): return message.isEmpty ? "HTTP \(code)" : message
        case .decodingError(let err): return "Response decode failed: \(err.localizedDescription)"
        }
    }
}

public final class MeowApiClient: @unchecked Sendable {
    public static let shared = MeowApiClient()

    private let session: URLSession
    private let baseUrl = URL(string: MeowConfig.appOrigin)!
    private let decoder = JSONDecoder()

    private init() {
        let config = URLSessionConfiguration.default
        config.httpCookieAcceptPolicy = .always
        config.httpShouldSetCookies = true
        config.timeoutIntervalForRequest = 20
        self.session = URLSession(configuration: config)
    }

    public func currentToken() -> String? {
        KeychainStore.getString(forKey: "meow_session_token")
    }

    private func buildRequest(
        path: String,
        method: String = "GET",
        jsonBody: Any? = nil,
        extraHeaders: [String: String] = [:]
    ) throws -> URLRequest {
        guard let url = URL(string: path, relativeTo: baseUrl) else {
            throw MeowApiError.invalidUrl
        }
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue("1", forHTTPHeaderField: "X-Meow-Native-Auth")
        req.setValue("ios-native", forHTTPHeaderField: "X-Meow-Client")
        req.setValue(MeowConfig.appOrigin, forHTTPHeaderField: "Origin")

        if let token = currentToken(), !token.isEmpty {
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            req.setValue("\(MeowConfig.sessionCookieName)=\(token)", forHTTPHeaderField: "Cookie")
        }

        for (k, v) in extraHeaders {
            req.setValue(v, forHTTPHeaderField: k)
        }

        if let jsonBody {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try JSONSerialization.data(withJSONObject: jsonBody, options: [])
        }
        return req
    }

    public func request<T: Decodable>(
        _ path: String,
        method: String = "GET",
        jsonBody: Any? = nil,
        extraHeaders: [String: String] = [:]
    ) async throws -> T {
        let req = try buildRequest(path: path, method: method, jsonBody: jsonBody, extraHeaders: extraHeaders)
        let (data, response) = try await session.data(for: req)
        let statusCode = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200...299).contains(statusCode) else {
            let apiErr = try? decoder.decode(ApiErrorPayload.self, from: data)
            throw MeowApiError.httpError(
                statusCode: statusCode,
                message: apiErr?.error ?? HTTPURLResponse.localizedString(forStatusCode: statusCode)
            )
        }
        do {
            return try decoder.decode(T.self, from: data)
        } catch {
            throw MeowApiError.decodingError(error)
        }
    }

    public func requestVoid(
        _ path: String,
        method: String = "POST",
        jsonBody: Any? = nil
    ) async throws {
        let req = try buildRequest(path: path, method: method, jsonBody: jsonBody)
        let (data, response) = try await session.data(for: req)
        let statusCode = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200...299).contains(statusCode) else {
            let apiErr = try? decoder.decode(ApiErrorPayload.self, from: data)
            throw MeowApiError.httpError(
                statusCode: statusCode,
                message: apiErr?.error ?? HTTPURLResponse.localizedString(forStatusCode: statusCode)
            )
        }
    }

    // MARK: - Bootstrap & Health

    public func fetchBootstrap() async throws -> BootstrapResponse {
        try await request("/api/auth/bootstrap")
    }

    public func measureHealthRttMs() async -> Int {
        let start = CFAbsoluteTimeGetCurrent()
        guard let req = try? buildRequest(path: "/api/health") else { return 0 }
        do {
            let (_, resp) = try await session.data(for: req)
            guard (resp as? HTTPURLResponse)?.statusCode == 200 else { return 0 }
            return max(1, Int(((CFAbsoluteTimeGetCurrent() - start) * 1000.0).rounded()))
        } catch {
            return 0
        }
    }

    // MARK: - Servers & Channels

    private struct ServersEnvelope: Decodable { let servers: [ServerSummary] }
    private struct ServerDetailEnvelope: Decodable { let server: ServerDetail }
    private struct DmsEnvelope: Decodable { let dms: [DmThreadSummary] }
    private struct MessagesEnvelope: Decodable { let messages: [MessageRecord]; let hasMore: Bool? }
    private struct SingleMessageEnvelope: Decodable { let message: MessageRecord }
    private struct UserEnvelope: Decodable { let user: AuthUser }

    public func fetchServers() async throws -> [ServerSummary] {
        let res: ServersEnvelope = try await request("/api/servers")
        return res.servers
    }

    public func fetchServerDetail(serverId: String) async throws -> ServerDetail {
        let res: ServerDetailEnvelope = try await request("/api/servers/\(serverId)")
        return res.server
    }

    public func joinServerByInvite(code: String) async throws {
        try await requestVoid("/api/servers/join/\(code)", method: "POST", jsonBody: [:])
    }

    // MARK: - DMs & Messages

    public func fetchDms() async throws -> [DmThreadSummary] {
        let res: DmsEnvelope = try await request("/api/dms")
        return res.dms
    }

    public func openOrCreateDm(peerUserId: String) async throws -> DmThreadSummary {
        struct OpenDmEnvelope: Decodable { let dm: DmThreadSummary }
        let res: OpenDmEnvelope = try await request("/api/dms", method: "POST", jsonBody: ["peerUserId": peerUserId])
        return res.dm
    }

    public func fetchChannelMessages(channelId: String, limit: Int = 50) async throws -> [MessageRecord] {
        let res: MessagesEnvelope = try await request("/api/channels/\(channelId)/messages?limit=\(limit)")
        return res.messages
    }

    public func sendChannelMessage(channelId: String, content: String, replyToId: String? = nil) async throws -> MessageRecord {
        var body: [String: Any] = ["content": content]
        if let replyToId { body["replyToId"] = replyToId }
        let res: SingleMessageEnvelope = try await request("/api/channels/\(channelId)/messages", method: "POST", jsonBody: body)
        return res.message
    }

    public func fetchDmMessages(dmId: String, limit: Int = 50) async throws -> [MessageRecord] {
        let res: MessagesEnvelope = try await request("/api/dms/\(dmId)/messages?limit=\(limit)")
        return res.messages
    }

    public func sendDmMessage(
        dmId: String,
        content: String,
        encryptedPayload: (ciphertext: String, iv: String, signature: String, senderKeyFingerprint: String)? = nil,
        replyToId: String? = nil
    ) async throws -> MessageRecord {
        var body: [String: Any] = [:]
        if let enc = encryptedPayload {
            body["content"] = ""
            body["isEncrypted"] = true
            body["ciphertext"] = enc.ciphertext
            body["iv"] = enc.iv
            body["signature"] = enc.signature
            body["senderKeyFingerprint"] = enc.senderKeyFingerprint
        } else {
            body["content"] = content
            body["isEncrypted"] = false
        }
        if let replyToId { body["replyToId"] = replyToId }
        let res: SingleMessageEnvelope = try await request("/api/dms/\(dmId)/messages", method: "POST", jsonBody: body)
        return res.message
    }

    public func toggleReaction(messageId: String, emoji: String) async throws {
        try await requestVoid("/api/messages/\(messageId)/reactions", method: "POST", jsonBody: ["emoji": emoji])
    }

    // MARK: - Profile & E2EE Keys

    public func uploadE2EEKeys(
        publicKey: String,
        signingPublicKey: String,
        fingerprint: String,
        accountVault: String?
    ) async throws -> AuthUser {
        var body: [String: Any] = [
            "publicKey": publicKey,
            "signingPublicKey": signingPublicKey,
            "fingerprint": fingerprint,
        ]
        if let accountVault {
            body["accountVault"] = accountVault
        }
        let res: UserEnvelope = try await request("/api/users/me/e2ee-keys", method: "POST", jsonBody: body)
        return res.user
    }

    public func updatePresence(presence: String, customStatus: String? = nil) async throws -> AuthUser {
        var body: [String: Any] = ["presence": presence]
        if let customStatus { body["customStatus"] = customStatus }
        let res: UserEnvelope = try await request("/api/users/me", method: "PATCH", jsonBody: body)
        return res.user
    }

    public func verifyPeerTrust(userId: String) async throws {
        try await requestVoid("/api/users/\(userId)/verify-trust", method: "POST", jsonBody: [:])
    }
}
