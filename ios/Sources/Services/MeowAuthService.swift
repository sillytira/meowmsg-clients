import Foundation
import SwiftUI

@MainActor
public final class MeowAuthService: ObservableObject {
    public static let shared = MeowAuthService()

    private static let tokenKey = "meow_session_token"

    @Published public private(set) var currentUser: AuthUser?
    @Published public private(set) var sessionToken: String?
    @Published public private(set) var identityBundle: StoredIdentityBundle?
    @Published public private(set) var iceServers: [IceServerConfig] = []
    @Published public var isCheckingSession = true
    @Published public var requires2FA = false
    @Published public var pendingWebAuthnOptions: WebAuthnLoginChallengeOptions?
    @Published public var pendingTotpProofToken: String?
    @Published public var authError: String?

    private let api = MeowApiClient.shared

    private init() {
        self.sessionToken = KeychainStore.getString(forKey: Self.tokenKey)
    }

    public func bootstrapAndRestoreSession() async {
        isCheckingSession = true
        defer { isCheckingSession = false }

        if let boot = try? await api.fetchBootstrap(), let ice = boot.iceServers {
            self.iceServers = ice
        }

        guard let token = KeychainStore.getString(forKey: Self.tokenKey), !token.isEmpty else {
            self.currentUser = nil
            self.sessionToken = nil
            return
        }

        do {
            struct MeEnvelope: Decodable { let user: AuthUser }
            let envelope: MeEnvelope = try await api.request("/api/auth/me")
            self.sessionToken = token
            self.currentUser = envelope.user
            await syncE2EEIdentity(for: envelope.user)
        } catch {
            KeychainStore.delete(forKey: Self.tokenKey)
            self.sessionToken = nil
            self.currentUser = nil
        }
    }

    public func login(identifier: String, password: String, totpCode: String = "") async -> Bool {
        authError = nil
        var body: [String: Any] = [
            "identifier": identifier.trimmingCharacters(in: .whitespacesAndNewlines),
            "password": password,
            "returnToken": true,
        ]
        if !totpCode.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            body["totpCode"] = totpCode.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        do {
            let res: LoginResponse = try await api.request(
                "/api/auth/login",
                method: "POST",
                jsonBody: body,
                extraHeaders: ["X-Meow-Native-Auth": "1"]
            )
            if res.requires3fa == true || res.requires2fa == true || res.requiresTotp == true {
                requires2FA = true
                pendingWebAuthnOptions = res.webauthnOptions
                pendingTotpProofToken = res.totpProofToken
                if res.mfaStep == "passkey" || (res.availableMethods?.contains("passkey") == true && res.webauthnOptions != nil) {
                    authError = "Verify with Passkey or your 6-digit authenticator code."
                } else {
                    authError = "Enter your 6-digit authenticator or recovery code."
                }
                return false
            }
            guard let user = res.user, let token = res.sessionToken, !token.isEmpty else {
                authError = res.error ?? "Sign-in did not return a native session token."
                return false
            }
            KeychainStore.setString(token, forKey: Self.tokenKey)
            self.sessionToken = token
            self.currentUser = user
            self.requires2FA = false
            self.pendingWebAuthnOptions = nil
            self.pendingTotpProofToken = nil
            await syncE2EEIdentity(for: user)
            return true
        } catch {
            authError = error.localizedDescription
            return false
        }
    }

    public func loginWithPasskey(identifier: String = "", password: String = "") async -> Bool {
        authError = nil
        do {
            if let opts = pendingWebAuthnOptions {
                let assertion = try await MeowPasskeyService.shared.performAssertion(options: opts)
                var body: [String: Any] = [
                    "identifier": identifier.trimmingCharacters(in: .whitespacesAndNewlines),
                    "password": password,
                    "webauthnChallengeId": opts.challengeId,
                    "webauthnAssertion": assertion.jsonDictionary,
                    "returnToken": true,
                ]
                if let proof = pendingTotpProofToken, !proof.isEmpty {
                    body["totpProofToken"] = proof
                }
                let res: LoginResponse = try await api.request(
                    "/api/auth/login",
                    method: "POST",
                    jsonBody: body,
                    extraHeaders: ["X-Meow-Native-Auth": "1"]
                )
                guard let user = res.user, let token = res.sessionToken, !token.isEmpty else {
                    authError = res.error ?? "Passkey verification incomplete."
                    return false
                }
                KeychainStore.setString(token, forKey: Self.tokenKey)
                self.sessionToken = token
                self.currentUser = user
                self.requires2FA = false
                self.pendingWebAuthnOptions = nil
                self.pendingTotpProofToken = nil
                await syncE2EEIdentity(for: user)
                return true
            }

            struct DiscoverableOptsResponse: Decodable { let webauthnOptions: WebAuthnLoginChallengeOptions }
            let optRes: DiscoverableOptsResponse = try await api.request(
                "/api/auth/webauthn/login/options",
                method: "POST",
                jsonBody: [:]
            )
            let assertion = try await MeowPasskeyService.shared.performAssertion(options: optRes.webauthnOptions)
            let res: LoginResponse = try await api.request(
                "/api/auth/webauthn/login/verify",
                method: "POST",
                jsonBody: [
                    "webauthnChallengeId": optRes.webauthnOptions.challengeId,
                    "webauthnAssertion": assertion.jsonDictionary,
                    "returnToken": true,
                ],
                extraHeaders: ["X-Meow-Native-Auth": "1"]
            )
            guard let user = res.user, let token = res.sessionToken, !token.isEmpty else {
                authError = res.error ?? "Passkey sign-in failed."
                return false
            }
            KeychainStore.setString(token, forKey: Self.tokenKey)
            self.sessionToken = token
            self.currentUser = user
            self.requires2FA = false
            self.pendingWebAuthnOptions = nil
            self.pendingTotpProofToken = nil
            await syncE2EEIdentity(for: user)
            return true
        } catch {
            authError = error.localizedDescription
            return false
        }
    }

    public func register(email: String, username: String, displayName: String, password: String, inviteCode: String = "") async -> Bool {
        authError = nil
        var body: [String: Any] = [
            "email": email.trimmingCharacters(in: .whitespacesAndNewlines),
            "username": username.trimmingCharacters(in: .whitespacesAndNewlines),
            "displayName": displayName.trimmingCharacters(in: .whitespacesAndNewlines),
            "password": password,
            "returnToken": true,
        ]
        let trimmedInvite = inviteCode.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedInvite.isEmpty {
            body["inviteCode"] = trimmedInvite
        }

        do {
            let res: LoginResponse = try await api.request(
                "/api/auth/register",
                method: "POST",
                jsonBody: body,
                extraHeaders: ["X-Meow-Native-Auth": "1"]
            )
            guard let user = res.user, let token = res.sessionToken, !token.isEmpty else {
                authError = res.error ?? "Account created. Please sign in."
                return false
            }
            KeychainStore.setString(token, forKey: Self.tokenKey)
            self.sessionToken = token
            self.currentUser = user
            await syncE2EEIdentity(for: user)
            return true
        } catch {
            authError = error.localizedDescription
            return false
        }
    }

    public func logout() async {
        try? await api.requestVoid("/api/auth/logout", method: "POST", jsonBody: [:])
        KeychainStore.delete(forKey: Self.tokenKey)
        self.sessionToken = nil
        self.currentUser = nil
        self.identityBundle = nil
        self.requires2FA = false
    }

    public func syncE2EEIdentity(for user: AuthUser) async {
        let synced = MeowE2EE.syncOrEnsureIdentity(
            userId: user.id,
            serverAccountVault: user.e2eeAccountVault,
            expectedFingerprint: user.e2eeKeyFingerprint
        )
        self.identityBundle = synced.bundle
        if user.e2eePublicKey != synced.bundle.ecdhPublicSpkiB64 ||
            user.e2eeKeyFingerprint != synced.bundle.fingerprint ||
            synced.accountVaultToUpload != nil {
            if let updated = try? await api.uploadE2EEKeys(
                publicKey: synced.bundle.ecdhPublicSpkiB64,
                signingPublicKey: synced.bundle.ecdsaPublicSpkiB64,
                fingerprint: synced.bundle.fingerprint,
                accountVault: synced.accountVaultToUpload
            ) {
                self.currentUser = updated
            }
        }
    }

    public func updatePresence(_ presence: String, customStatus: String? = nil) async {
        if let updated = try? await api.updatePresence(presence: presence, customStatus: customStatus) {
            self.currentUser = updated
        }
    }
}
