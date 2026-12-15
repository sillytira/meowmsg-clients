import AppKit
import AuthenticationServices
import Foundation

public struct MacWebAuthnLoginChallengeOptions: Codable, Sendable {
    public let challengeId: String
    public let challenge: String
    public let rpId: String
    public let timeout: Int?
    public let userVerification: String?
    public let allowCredentials: [MacWebAuthnAllowCredential]?
}

public struct MacWebAuthnAllowCredential: Codable, Sendable {
    public let id: String
    public let type: String
    public let transports: [String]?
}

public struct MacWebAuthnAssertionPayload: Sendable {
    public let id: String
    public let clientDataJSON: String
    public let authenticatorData: String
    public let signature: String

    public var jsonDictionary: [String: Any] {
        [
            "id": id,
            "clientDataJSON": clientDataJSON,
            "authenticatorData": authenticatorData,
            "signature": signature,
        ]
    }
}

@MainActor
public final class MeowMacPasskeyService: NSObject, ASAuthorizationControllerDelegate, ASAuthorizationControllerPresentationContextProviding {
    public static let shared = MeowMacPasskeyService()

    private var continuation: CheckedContinuation<MacWebAuthnAssertionPayload, Error>?

    private override init() {
        super.init()
    }

    public func performAssertion(options: MacWebAuthnLoginChallengeOptions) async throws -> MacWebAuthnAssertionPayload {
        guard let challengeData = Self.base64UrlDecode(options.challenge) else {
            throw NSError(domain: "MeowMacPasskey", code: 1, userInfo: [NSLocalizedDescriptionKey: "Invalid Passkey challenge."])
        }

        let provider = ASAuthorizationPlatformPublicKeyCredentialProvider(relyingPartyIdentifier: options.rpId)
        let request = provider.createCredentialAssertionRequest(challenge: challengeData)
        if let allowed = options.allowCredentials, !allowed.isEmpty {
            request.allowedCredentials = allowed.compactMap { cred in
                guard let credData = Self.base64UrlDecode(cred.id) else { return nil }
                return ASAuthorizationPlatformPublicKeyCredentialDescriptor(credentialID: credData)
            }
        }

        let controller = ASAuthorizationController(authorizationRequests: [request])
        controller.delegate = self
        controller.presentationContextProvider = self

        return try await withCheckedThrowingContinuation { cont in
            self.continuation = cont
            controller.performRequests()
        }
    }

    public nonisolated func presentationAnchor(for controller: ASAuthorizationController) -> ASPresentationAnchor {
        MainActor.assumeIsolated {
            NSApp.keyWindow ?? NSApp.windows.first ?? ASPresentationAnchor()
        }
    }

    public nonisolated func authorizationController(
        controller: ASAuthorizationController,
        didCompleteWithAuthorization authorization: ASAuthorization
    ) {
        Task { @MainActor in
            guard let cred = authorization.credential as? ASAuthorizationPlatformPublicKeyCredentialAssertion else {
                self.continuation?.resume(throwing: NSError(domain: "MeowMacPasskey", code: 2, userInfo: [NSLocalizedDescriptionKey: "Unsupported Passkey response."]))
                self.continuation = nil
                return
            }
            let payload = MacWebAuthnAssertionPayload(
                id: Self.base64UrlEncode(cred.credentialID),
                clientDataJSON: Self.base64UrlEncode(cred.rawClientDataJSON),
                authenticatorData: Self.base64UrlEncode(cred.rawAuthenticatorData),
                signature: Self.base64UrlEncode(cred.signature)
            )
            self.continuation?.resume(returning: payload)
            self.continuation = nil
        }
    }

    public nonisolated func authorizationController(
        controller: ASAuthorizationController,
        didCompleteWithError error: Error
    ) {
        Task { @MainActor in
            let nsErr = error as NSError
            let msg = nsErr.domain == ASAuthorizationError.errorDomain && nsErr.code == ASAuthorizationError.canceled.rawValue
                ? "Passkey sign-in cancelled."
                : "macOS Passkeys require an Associated Domains signed build (webcredentials:meow.tira.cat), or sign in with password."
            self.continuation?.resume(throwing: NSError(domain: "MeowMacPasskey", code: nsErr.code, userInfo: [NSLocalizedDescriptionKey: msg]))
            self.continuation = nil
        }
    }

    nonisolated static func base64UrlDecode(_ b64u: String) -> Data? {
        var s = b64u.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        let rem = s.count % 4
        if rem > 0 { s += String(repeating: "=", count: 4 - rem) }
        return Data(base64Encoded: s)
    }

    nonisolated static func base64UrlEncode(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}
