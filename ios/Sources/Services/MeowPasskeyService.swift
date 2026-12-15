import AuthenticationServices
import Foundation
import UIKit

public struct WebAuthnLoginChallengeOptions: Codable, Sendable {
    public let challengeId: String
    public let challenge: String
    public let rpId: String
    public let timeout: Int?
    public let userVerification: String?
    public let allowCredentials: [WebAuthnAllowCredential]?
}

public struct WebAuthnAllowCredential: Codable, Sendable {
    public let id: String
    public let type: String
    public let transports: [String]?
}

public struct WebAuthnAssertionPayload: Sendable {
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
public final class MeowPasskeyService: NSObject, ASAuthorizationControllerDelegate, ASAuthorizationControllerPresentationContextProviding {
    public static let shared = MeowPasskeyService()

    private var continuation: CheckedContinuation<WebAuthnAssertionPayload, Error>?

    private override init() {
        super.init()
    }

    public func performAssertion(options: WebAuthnLoginChallengeOptions) async throws -> WebAuthnAssertionPayload {
        guard let challengeData = Self.base64UrlDecode(options.challenge) else {
            throw NSError(domain: "MeowPasskey", code: 1, userInfo: [NSLocalizedDescriptionKey: "Invalid Passkey challenge from server."])
        }

        let platformProvider = ASAuthorizationPlatformPublicKeyCredentialProvider(relyingPartyIdentifier: options.rpId)
        let platformRequest = platformProvider.createCredentialAssertionRequest(challenge: challengeData)
        if let allowed = options.allowCredentials, !allowed.isEmpty {
            platformRequest.allowedCredentials = allowed.compactMap { cred in
                guard let credData = Self.base64UrlDecode(cred.id) else { return nil }
                return ASAuthorizationPlatformPublicKeyCredentialDescriptor(credentialID: credData)
            }
        }

        let controller = ASAuthorizationController(authorizationRequests: [platformRequest])
        controller.delegate = self
        controller.presentationContextProvider = self

        return try await withCheckedThrowingContinuation { cont in
            self.continuation = cont
            controller.performRequests()
        }
    }

    public nonisolated func presentationAnchor(for controller: ASAuthorizationController) -> ASPresentationAnchor {
        MainActor.assumeIsolated {
            for scene in UIApplication.shared.connectedScenes {
                if let windowScene = scene as? UIWindowScene,
                   let window = windowScene.windows.first(where: { $0.isKeyWindow }) ?? windowScene.windows.first {
                    return window
                }
            }
            return ASPresentationAnchor()
        }
    }

    public nonisolated func authorizationController(
        controller: ASAuthorizationController,
        didCompleteWithAuthorization authorization: ASAuthorization
    ) {
        Task { @MainActor in
            guard let cred = authorization.credential as? ASAuthorizationPlatformPublicKeyCredentialAssertion else {
                self.continuation?.resume(throwing: NSError(
                    domain: "MeowPasskey",
                    code: 2,
                    userInfo: [NSLocalizedDescriptionKey: "Unsupported Passkey credential response."]
                ))
                self.continuation = nil
                return
            }

            let payload = WebAuthnAssertionPayload(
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
            let friendly: String
            if nsErr.domain == ASAuthorizationError.errorDomain && nsErr.code == ASAuthorizationError.canceled.rawValue {
                friendly = "Passkey sign-in cancelled."
            } else if nsErr.domain == ASAuthorizationError.errorDomain {
                friendly = "iOS Passkeys require an Associated Domains (webcredentials:meow.tira.cat) signed build, or sign in via Safari/Password + 2FA."
            } else {
                friendly = error.localizedDescription
            }
            self.continuation?.resume(throwing: NSError(domain: "MeowPasskey", code: nsErr.code, userInfo: [NSLocalizedDescriptionKey: friendly]))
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
