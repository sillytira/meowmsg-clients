import Foundation

public enum MeowMacApiError: Error, LocalizedError {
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

public final class MeowMacApiClient: @unchecked Sendable {
    public static let shared = MeowMacApiClient()

    private let session: URLSession
    private let baseUrl = URL(string: MeowMacConfig.appOrigin)!
    private let decoder = JSONDecoder()

    private init() {
        let config = URLSessionConfiguration.default
        config.httpCookieAcceptPolicy = .always
        config.httpShouldSetCookies = true
        config.timeoutIntervalForRequest = 20
        self.session = URLSession(configuration: config)
    }

    public func currentToken() -> String? {
        MacKeychainStore.getString(forKey: "meow_session_token")
    }

    private func buildRequest(
        path: String,
        method: String = "GET",
        jsonBody: Any? = nil,
        extraHeaders: [String: String] = [:]
    ) throws -> URLRequest {
        guard let url = URL(string: path, relativeTo: baseUrl) else {
            throw MeowMacApiError.invalidUrl
        }
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue("1", forHTTPHeaderField: "X-Meow-Native-Auth")
        req.setValue("macos-native", forHTTPHeaderField: "X-Meow-Client")
        req.setValue(MeowMacConfig.appOrigin, forHTTPHeaderField: "Origin")

        if let token = currentToken(), !token.isEmpty {
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            req.setValue("\(MeowMacConfig.sessionCookieName)=\(token)", forHTTPHeaderField: "Cookie")
        }
        for (k, v) in extraHeaders { req.setValue(v, forHTTPHeaderField: k) }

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
            throw MeowMacApiError.httpError(
                statusCode: statusCode,
                message: apiErr?.error ?? HTTPURLResponse.localizedString(forStatusCode: statusCode)
            )
        }
        do {
            return try decoder.decode(T.self, from: data)
        } catch {
            throw MeowMacApiError.decodingError(error)
        }
    }

    public func requestVoid(_ path: String, method: String = "POST", jsonBody: Any? = nil) async throws {
        let req = try buildRequest(path: path, method: method, jsonBody: jsonBody)
        let (data, response) = try await session.data(for: req)
        let statusCode = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200...299).contains(statusCode) else {
            let apiErr = try? decoder.decode(ApiErrorPayload.self, from: data)
            throw MeowMacApiError.httpError(
                statusCode: statusCode,
                message: apiErr?.error ?? HTTPURLResponse.localizedString(forStatusCode: statusCode)
            )
        }
    }

    public func fetchBootstrap() async throws -> BootstrapResponse { try await request("/api/auth/bootstrap") }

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

    private struct ServersEnvelope: Decodable { let servers: [ServerSummary] }
    private struct ServerDetailEnvelope: Decodable { let server: ServerDetail }
    private struct DmsEnvelope: Decodable { let dms: [DmThreadSummary] }
    private struct MessagesEnvelope: Decodable { let messages: [MessageRecord] }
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

    public func fetchDms() async throws -> [DmThreadSummary] {
        let res: DmsEnvelope = try await request("/api/dms")
        return res.dms
    }

    public func fetchChannelMessages(channelId: String, limit: Int = 50) async throws -> [MessageRecord] {
        let res: MessagesEnvelope = try await request("/api/channels/\(channelId)/messages?limit=\(limit)")
        return res.messages
    }

    public func sendChannelMessage(channelId: String, content: String) async throws -> MessageRecord {
        let res: SingleMessageEnvelope = try await request("/api/channels/\(channelId)/messages", method: "POST", jsonBody: ["content": content])
        return res.message
    }

    public func fetchDmMessages(dmId: String, limit: Int = 50) async throws -> [MessageRecord] {
        let res: MessagesEnvelope = try await request("/api/dms/\(dmId)/messages?limit=\(limit)")
        return res.messages
    }

    public func sendDmMessage(
        dmId: String,
        content: String,
        encryptedPayload: (ciphertext: String, iv: String, signature: String, senderKeyFingerprint: String)? = nil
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
        let res: SingleMessageEnvelope = try await request("/api/dms/\(dmId)/messages", method: "POST", jsonBody: body)
        return res.message
    }

    public func uploadE2EEKeys(publicKey: String, signingPublicKey: String, fingerprint: String, accountVault: String?) async throws -> AuthUser {
        var body: [String: Any] = ["publicKey": publicKey, "signingPublicKey": signingPublicKey, "fingerprint": fingerprint]
        if let accountVault { body["accountVault"] = accountVault }
        let res: UserEnvelope = try await request("/api/users/me/e2ee-keys", method: "POST", jsonBody: body)
        return res.user
    }
}
