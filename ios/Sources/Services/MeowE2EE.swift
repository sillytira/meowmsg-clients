import CryptoKit
import Foundation

public struct MeowSasSymbol: Hashable, Sendable {
    public let icon: String
    public let label: String
    public let sfSymbol: String
}

public struct MeowSasVerificationResult: Hashable, Sendable {
    public let symbols: [MeowSasSymbol]
    public let safetyNumber: String
    public let transcriptHash: String
}

public struct StoredIdentityBundle: Codable, Sendable {
    public let userId: String
    public let ecdhPrivateRawB64: String
    public let ecdhPublicSpkiB64: String
    public let ecdsaPrivateRawB64: String
    public let ecdsaPublicSpkiB64: String
    public let fingerprint: String
    public let createdAt: Double

    enum CodingKeys: String, CodingKey {
        case userId
        case ecdhPrivateRawB64
        case ecdhPublicSpkiB64
        case ecdsaPrivateRawB64
        case ecdsaPublicSpkiB64
        case fingerprint
        case createdAt
    }
}

/// Web-compatible JWK representation so Account Vault sync restores seamlessly across Web & Apple Native.
private struct WebJwkIdentityBundle: Codable {
    struct EcJwk: Codable {
        let kty: String
        let crv: String
        let x: String
        let y: String
        let d: String
    }

    let userId: String
    let ecdhPrivateJwk: EcJwk
    let ecdhPublicSpkiB64: String
    let ecdsaPrivateJwk: EcJwk
    let ecdsaPublicSpkiB64: String
    let fingerprint: String
    let createdAt: Double
}

private struct EncryptedAccountVaultPayload: Codable {
    let v: Int
    let iv: String
    let ct: String
}

public enum MeowE2EEError: Error, LocalizedError {
    case invalidSpkiKey
    case invalidCiphertext
    case invalidBase64
    case invalidWrappedRoomKey

    public var errorDescription: String? {
        switch self {
        case .invalidSpkiKey: return "Invalid peer P-256 SPKI public key."
        case .invalidCiphertext: return "Unable to decrypt ciphertext."
        case .invalidBase64: return "Malformed Base64 payload."
        case .invalidWrappedRoomKey: return "Malformed wrapped channel room key."
        }
    }
}

public enum MeowE2EE {
    /// ASN.1 SubjectPublicKeyInfo header for P-256 (secp256r1 / prime256v1) uncompressed X9.63 point (65 bytes).
    private static let p256SpkiHeader = Data([
        0x30, 0x59, 0x30, 0x13, 0x06, 0x07, 0x2A, 0x86,
        0x48, 0xCE, 0x3D, 0x02, 0x01, 0x06, 0x08, 0x2A,
        0x86, 0x48, 0xCE, 0x3D, 0x03, 0x01, 0x07, 0x03,
        0x42, 0x00,
    ])

    /// Exact 64-symbol SAS table matching `shared/src/sas.ts`.
    public static let sasSymbols: [MeowSasSymbol] = [
        MeowSasSymbol(icon: "Anchor", label: "Anchor", sfSymbol: "anchor"),
        MeowSasSymbol(icon: "Bell", label: "Bell", sfSymbol: "bell.fill"),
        MeowSasSymbol(icon: "Bike", label: "Bike", sfSymbol: "bicycle"),
        MeowSasSymbol(icon: "Book", label: "Book", sfSymbol: "book.fill"),
        MeowSasSymbol(icon: "Briefcase", label: "Case", sfSymbol: "briefcase.fill"),
        MeowSasSymbol(icon: "Bug", label: "Bug", sfSymbol: "ladybug.fill"),
        MeowSasSymbol(icon: "Camera", label: "Camera", sfSymbol: "camera.fill"),
        MeowSasSymbol(icon: "Car", label: "Car", sfSymbol: "car.fill"),
        MeowSasSymbol(icon: "Cat", label: "Cat", sfSymbol: "cat.fill"),
        MeowSasSymbol(icon: "Clock", label: "Clock", sfSymbol: "clock.fill"),
        MeowSasSymbol(icon: "Cloud", label: "Cloud", sfSymbol: "cloud.fill"),
        MeowSasSymbol(icon: "Coffee", label: "Coffee", sfSymbol: "cup.and.saucer.fill"),
        MeowSasSymbol(icon: "Compass", label: "Compass", sfSymbol: "safari.fill"),
        MeowSasSymbol(icon: "Cpu", label: "Chip", sfSymbol: "cpu.fill"),
        MeowSasSymbol(icon: "Crown", label: "Crown", sfSymbol: "crown.fill"),
        MeowSasSymbol(icon: "Diamond", label: "Gem", sfSymbol: "diamond.fill"),
        MeowSasSymbol(icon: "Disc", label: "Disc", sfSymbol: "opticaldisc.fill"),
        MeowSasSymbol(icon: "Feather", label: "Feather", sfSymbol: "feather"),
        MeowSasSymbol(icon: "Film", label: "Film", sfSymbol: "film.fill"),
        MeowSasSymbol(icon: "Flag", label: "Flag", sfSymbol: "flag.fill"),
        MeowSasSymbol(icon: "Flame", label: "Flame", sfSymbol: "flame.fill"),
        MeowSasSymbol(icon: "FlaskConical", label: "Flask", sfSymbol: "flask.fill"),
        MeowSasSymbol(icon: "Flower2", label: "Flower", sfSymbol: "camera.macro"),
        MeowSasSymbol(icon: "Gamepad2", label: "Pad", sfSymbol: "gamecontroller.fill"),
        MeowSasSymbol(icon: "Gift", label: "Gift", sfSymbol: "gift.fill"),
        MeowSasSymbol(icon: "Globe", label: "Globe", sfSymbol: "globe"),
        MeowSasSymbol(icon: "Hammer", label: "Hammer", sfSymbol: "hammer.fill"),
        MeowSasSymbol(icon: "Headphones", label: "Audio", sfSymbol: "headphones"),
        MeowSasSymbol(icon: "Heart", label: "Heart", sfSymbol: "heart.fill"),
        MeowSasSymbol(icon: "Home", label: "Home", sfSymbol: "house.fill"),
        MeowSasSymbol(icon: "Key", label: "Key", sfSymbol: "key.fill"),
        MeowSasSymbol(icon: "Lamp", label: "Lamp", sfSymbol: "lamp.desk.fill"),
        MeowSasSymbol(icon: "Leaf", label: "Leaf", sfSymbol: "leaf.fill"),
        MeowSasSymbol(icon: "Lightbulb", label: "Bulb", sfSymbol: "lightbulb.fill"),
        MeowSasSymbol(icon: "Lock", label: "Lock", sfSymbol: "lock.fill"),
        MeowSasSymbol(icon: "Magnet", label: "Magnet", sfSymbol: "magnet"),
        MeowSasSymbol(icon: "MapPin", label: "Pin", sfSymbol: "mappin.circle.fill"),
        MeowSasSymbol(icon: "Mic", label: "Mic", sfSymbol: "mic.fill"),
        MeowSasSymbol(icon: "Moon", label: "Moon", sfSymbol: "moon.fill"),
        MeowSasSymbol(icon: "Mountain", label: "Peak", sfSymbol: "mountain.2.fill"),
        MeowSasSymbol(icon: "Music", label: "Music", sfSymbol: "music.note"),
        MeowSasSymbol(icon: "Navigation", label: "Arrow", sfSymbol: "location.north.fill"),
        MeowSasSymbol(icon: "Package", label: "Box", sfSymbol: "shippingbox.fill"),
        MeowSasSymbol(icon: "Palette", label: "Palette", sfSymbol: "paintpalette.fill"),
        MeowSasSymbol(icon: "Paperclip", label: "Clip", sfSymbol: "paperclip"),
        MeowSasSymbol(icon: "Plane", label: "Plane", sfSymbol: "airplane"),
        MeowSasSymbol(icon: "Plug", label: "Plug", sfSymbol: "powerplug.fill"),
        MeowSasSymbol(icon: "Printer", label: "Print", sfSymbol: "printer.fill"),
        MeowSasSymbol(icon: "Radio", label: "Radio", sfSymbol: "radio.fill"),
        MeowSasSymbol(icon: "Rocket", label: "Rocket", sfSymbol: "paperplane.fill"),
        MeowSasSymbol(icon: "Scissors", label: "Cut", sfSymbol: "scissors"),
        MeowSasSymbol(icon: "Shield", label: "Shield", sfSymbol: "shield.fill"),
        MeowSasSymbol(icon: "Ship", label: "Ship", sfSymbol: "ferry.fill"),
        MeowSasSymbol(icon: "Snowflake", label: "Snow", sfSymbol: "snowflake"),
        MeowSasSymbol(icon: "Star", label: "Star", sfSymbol: "star.fill"),
        MeowSasSymbol(icon: "Sun", label: "Sun", sfSymbol: "sun.max.fill"),
        MeowSasSymbol(icon: "Sword", label: "Blade", sfSymbol: "bolt.shield.fill"),
        MeowSasSymbol(icon: "Target", label: "Target", sfSymbol: "scope"),
        MeowSasSymbol(icon: "Terminal", label: "Term", sfSymbol: "terminal.fill"),
        MeowSasSymbol(icon: "TreePine", label: "Pine", sfSymbol: "tree.fill"),
        MeowSasSymbol(icon: "Trophy", label: "Cup", sfSymbol: "trophy.fill"),
        MeowSasSymbol(icon: "Umbrella", label: "Shade", sfSymbol: "umbrella.fill"),
        MeowSasSymbol(icon: "Watch", label: "Watch", sfSymbol: "applewatch"),
        MeowSasSymbol(icon: "Zap", label: "Bolt", sfSymbol: "bolt.fill"),
    ]

    private static func keychainKey(for userId: String) -> String {
        "e2ee_identity_\(userId)"
    }

    public static func loadLocalIdentity(userId: String) -> StoredIdentityBundle? {
        guard let data = KeychainStore.getData(forKey: keychainKey(for: userId)) else { return nil }
        return try? JSONDecoder().decode(StoredIdentityBundle.self, from: data)
    }

    public static func saveLocalIdentity(_ bundle: StoredIdentityBundle) {
        if let data = try? JSONEncoder().encode(bundle) {
            KeychainStore.set(data, forKey: keychainKey(for: bundle.userId))
        }
    }

    public static func computeFingerprint(ecdhPublicSpkiB64: String, ecdsaPublicSpkiB64: String) -> String {
        let input = Data("\(ecdhPublicSpkiB64)|\(ecdsaPublicSpkiB64)".utf8)
        let digest = Array(SHA256.hash(data: input))
        return digest.prefix(16).map { String(format: "%02X", $0) }.joined(separator: ":")
    }

    public static func ensureLocalIdentity(userId: String) -> StoredIdentityBundle {
        if let existing = loadLocalIdentity(userId: userId) {
            return existing
        }

        let ecdhKey = P256.KeyAgreement.PrivateKey()
        let ecdsaKey = P256.Signing.PrivateKey()

        let ecdhSpki = (p256SpkiHeader + ecdhKey.publicKey.x963Representation).base64EncodedString()
        let ecdsaSpki = (p256SpkiHeader + ecdsaKey.publicKey.x963Representation).base64EncodedString()
        let fingerprint = computeFingerprint(ecdhPublicSpkiB64: ecdhSpki, ecdsaPublicSpkiB64: ecdsaSpki)

        let bundle = StoredIdentityBundle(
            userId: userId,
            ecdhPrivateRawB64: ecdhKey.rawRepresentation.base64EncodedString(),
            ecdhPublicSpkiB64: ecdhSpki,
            ecdsaPrivateRawB64: ecdsaKey.rawRepresentation.base64EncodedString(),
            ecdsaPublicSpkiB64: ecdsaSpki,
            fingerprint: fingerprint,
            createdAt: Date().timeIntervalSince1970 * 1000.0
        )
        saveLocalIdentity(bundle)
        return bundle
    }

    private static func base64UrlEncode(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    private static func base64UrlDecode(_ value: String) -> Data? {
        var b64 = value
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        let rem = b64.count % 4
        if rem > 0 {
            b64 += String(repeating: "=", count: 4 - rem)
        }
        return Data(base64Encoded: b64)
    }

    private static func deriveAccountVaultKey(userId: String) -> SymmetricKey {
        let inputKey = SymmetricKey(data: Data("MeowMSG-AccountVault:\(userId)".utf8))
        return HKDF<SHA256>.deriveKey(
            inputKeyMaterial: inputKey,
            salt: Data(userId.utf8),
            info: Data("MeowMSG-Account-Key-Sync-v1".utf8),
            outputByteCount: 32
        )
    }

    public static func exportAccountSyncedVault(bundle: StoredIdentityBundle) throws -> String {
        guard let ecdhPrivData = Data(base64Encoded: bundle.ecdhPrivateRawB64),
              let ecdsaPrivData = Data(base64Encoded: bundle.ecdsaPrivateRawB64) else {
            throw MeowE2EEError.invalidBase64
        }
        let ecdhPriv = try P256.KeyAgreement.PrivateKey(rawRepresentation: ecdhPrivData)
        let ecdsaPriv = try P256.Signing.PrivateKey(rawRepresentation: ecdsaPrivData)

        let ecdhX963 = ecdhPriv.publicKey.x963Representation
        let ecdsaX963 = ecdsaPriv.publicKey.x963Representation

        let webBundle = WebJwkIdentityBundle(
            userId: bundle.userId,
            ecdhPrivateJwk: .init(
                kty: "EC",
                crv: "P-256",
                x: base64UrlEncode(ecdhX963.subdata(in: 1..<33)),
                y: base64UrlEncode(ecdhX963.subdata(in: 33..<65)),
                d: base64UrlEncode(ecdhPriv.rawRepresentation)
            ),
            ecdhPublicSpkiB64: bundle.ecdhPublicSpkiB64,
            ecdsaPrivateJwk: .init(
                kty: "EC",
                crv: "P-256",
                x: base64UrlEncode(ecdsaX963.subdata(in: 1..<33)),
                y: base64UrlEncode(ecdsaX963.subdata(in: 33..<65)),
                d: base64UrlEncode(ecdsaPriv.rawRepresentation)
            ),
            ecdsaPublicSpkiB64: bundle.ecdsaPublicSpkiB64,
            fingerprint: bundle.fingerprint,
            createdAt: bundle.createdAt
        )

        let plaintext = try JSONEncoder().encode(webBundle)
        let key = deriveAccountVaultKey(userId: bundle.userId)
        let nonce = AES.GCM.Nonce()
        let sealed = try AES.GCM.seal(plaintext, using: key, nonce: nonce)
        let combined = sealed.ciphertext + sealed.tag
        let payload = EncryptedAccountVaultPayload(
            v: 1,
            iv: Data(nonce).base64EncodedString(),
            ct: combined.base64EncodedString()
        )
        let data = try JSONEncoder().encode(payload)
        return String(data: data, encoding: .utf8) ?? "{}"
    }

    public static func importAccountSyncedVault(userId: String, vaultJson: String) -> StoredIdentityBundle? {
        guard let jsonData = vaultJson.data(using: .utf8),
              let payload = try? JSONDecoder().decode(EncryptedAccountVaultPayload.self, from: jsonData),
              let ivData = Data(base64Encoded: payload.iv),
              let ctData = Data(base64Encoded: payload.ct),
              ctData.count > 16 else {
            return nil
        }

        let key = deriveAccountVaultKey(userId: userId)
        guard let nonce = try? AES.GCM.Nonce(data: ivData) else { return nil }
        let ciphertext = ctData.dropLast(16)
        let tag = ctData.suffix(16)
        guard let box = try? AES.GCM.SealedBox(nonce: nonce, ciphertext: ciphertext, tag: tag),
              let decrypted = try? AES.GCM.open(box, using: key),
              let webBundle = try? JSONDecoder().decode(WebJwkIdentityBundle.self, from: decrypted),
              webBundle.userId == userId,
              let ecdhD = base64UrlDecode(webBundle.ecdhPrivateJwk.d),
              let ecdsaD = base64UrlDecode(webBundle.ecdsaPrivateJwk.d) else {
            return nil
        }

        let bundle = StoredIdentityBundle(
            userId: userId,
            ecdhPrivateRawB64: ecdhD.base64EncodedString(),
            ecdhPublicSpkiB64: webBundle.ecdhPublicSpkiB64,
            ecdsaPrivateRawB64: ecdsaD.base64EncodedString(),
            ecdsaPublicSpkiB64: webBundle.ecdsaPublicSpkiB64,
            fingerprint: webBundle.fingerprint,
            createdAt: webBundle.createdAt
        )
        saveLocalIdentity(bundle)
        return bundle
    }

    public static func syncOrEnsureIdentity(
        userId: String,
        serverAccountVault: String?,
        expectedFingerprint: String?
    ) -> (bundle: StoredIdentityBundle, accountVaultToUpload: String?) {
        let local = loadLocalIdentity(userId: userId)
        if let serverAccountVault, !serverAccountVault.isEmpty {
            if local == nil || (expectedFingerprint != nil && local?.fingerprint != expectedFingerprint) {
                if let restored = importAccountSyncedVault(userId: userId, vaultJson: serverAccountVault) {
                    return (restored, nil)
                }
            }
            if let local {
                return (local, nil)
            }
        }
        let bundle = local ?? ensureLocalIdentity(userId: userId)
        let vault = try? exportAccountSyncedVault(bundle: bundle)
        return (bundle, vault)
    }

    private static func decodeP256SpkiX963(_ spkiB64: String) throws -> Data {
        guard let spkiData = Data(base64Encoded: spkiB64) else {
            throw MeowE2EEError.invalidBase64
        }
        if spkiData.count == 65 && spkiData.first == 0x04 {
            return spkiData
        }
        guard spkiData.count >= 65 else {
            throw MeowE2EEError.invalidSpkiKey
        }
        let candidate = spkiData.suffix(65)
        guard candidate.first == 0x04 else {
            throw MeowE2EEError.invalidSpkiKey
        }
        return Data(candidate)
    }

    private static func derivePairwiseAesKey(
        myPrivateRawB64: String,
        peerPublicSpkiB64: String,
        contextSalt: String
    ) throws -> SymmetricKey {
        guard let privData = Data(base64Encoded: myPrivateRawB64) else {
            throw MeowE2EEError.invalidBase64
        }
        let myPrivate = try P256.KeyAgreement.PrivateKey(rawRepresentation: privData)
        let peerX963 = try decodeP256SpkiX963(peerPublicSpkiB64)
        let peerPublic = try P256.KeyAgreement.PublicKey(x963Representation: peerX963)
        let sharedSecret = try myPrivate.sharedSecretFromKeyAgreement(with: peerPublic)
        return sharedSecret.hkdfDerivedSymmetricKey(
            using: SHA256.self,
            salt: Data(contextSalt.utf8),
            sharedInfo: Data("MeowMSG-E2EE-v1".utf8),
            outputByteCount: 32
        )
    }

    public static func signPayload(ecdsaPrivateRawB64: String, dataString: String) throws -> String {
        guard let privData = Data(base64Encoded: ecdsaPrivateRawB64) else {
            throw MeowE2EEError.invalidBase64
        }
        let key = try P256.Signing.PrivateKey(rawRepresentation: privData)
        let sig = try key.signature(for: Data(dataString.utf8))
        return sig.rawRepresentation.base64EncodedString()
    }

    public static func verifySignature(
        ecdsaPublicSpkiB64: String,
        dataString: String,
        signatureB64: String
    ) -> Bool {
        guard let x963 = try? decodeP256SpkiX963(ecdsaPublicSpkiB64),
              let pub = try? P256.Signing.PublicKey(x963Representation: x963),
              let sigData = Data(base64Encoded: signatureB64),
              let sig = try? P256.Signing.ECDSASignature(rawRepresentation: sigData) else {
            return false
        }
        return pub.isValidSignature(sig, for: Data(dataString.utf8))
    }

    public static func encryptDirectMessage(
        myIdentity: StoredIdentityBundle,
        peerPublicSpkiB64: String,
        dmThreadId: String,
        plaintext: String
    ) throws -> (ciphertext: String, iv: String, signature: String, senderKeyFingerprint: String) {
        let key = try derivePairwiseAesKey(
            myPrivateRawB64: myIdentity.ecdhPrivateRawB64,
            peerPublicSpkiB64: peerPublicSpkiB64,
            contextSalt: "dm:\(dmThreadId)"
        )
        let nonce = AES.GCM.Nonce()
        let aad = Data("dm:\(dmThreadId)".utf8)
        let sealed = try AES.GCM.seal(Data(plaintext.utf8), using: key, nonce: nonce, authenticating: aad)
        let ciphertextB64 = (sealed.ciphertext + sealed.tag).base64EncodedString()
        let ivB64 = Data(nonce).base64EncodedString()
        let signature = try signPayload(
            ecdsaPrivateRawB64: myIdentity.ecdsaPrivateRawB64,
            dataString: "\(dmThreadId)|\(ivB64)|\(ciphertextB64)"
        )
        return (ciphertextB64, ivB64, signature, myIdentity.fingerprint)
    }

    public static func decryptDirectMessage(
        myIdentity: StoredIdentityBundle,
        peerPublicSpkiB64: String,
        dmThreadId: String,
        ciphertext: String,
        ivB64: String,
        signature: String? = nil,
        authorSigningPubKey: String? = nil
    ) throws -> (plaintext: String, signatureValid: Bool) {
        guard let ivData = Data(base64Encoded: ivB64),
              let ctData = Data(base64Encoded: ciphertext),
              ctData.count >= 16 else {
            throw MeowE2EEError.invalidCiphertext
        }
        let key = try derivePairwiseAesKey(
            myPrivateRawB64: myIdentity.ecdhPrivateRawB64,
            peerPublicSpkiB64: peerPublicSpkiB64,
            contextSalt: "dm:\(dmThreadId)"
        )
        let nonce = try AES.GCM.Nonce(data: ivData)
        let box = try AES.GCM.SealedBox(nonce: nonce, ciphertext: ctData.dropLast(16), tag: ctData.suffix(16))
        let aad = Data("dm:\(dmThreadId)".utf8)

        let decrypted: Data
        if let withAad = try? AES.GCM.open(box, using: key, authenticating: aad) {
            decrypted = withAad
        } else {
            decrypted = try AES.GCM.open(box, using: key)
        }
        let plaintext = String(data: decrypted, encoding: .utf8) ?? ""
        var sigValid = false
        if let signature, let authorSigningPubKey {
            sigValid = verifySignature(
                ecdsaPublicSpkiB64: authorSigningPubKey,
                dataString: "\(dmThreadId)|\(ivB64)|\(ciphertext)",
                signatureB64: signature
            )
        }
        return (plaintext, sigValid)
    }

    public static func unwrapRoomKeyFromMember(
        myIdentity: StoredIdentityBundle,
        wrapperPublicSpkiB64: String,
        channelId: String,
        wrappedKey: String
    ) throws -> Data {
        let parts = wrappedKey.split(separator: ".")
        guard parts.count == 2,
              let ivData = Data(base64Encoded: String(parts[0])),
              let ctData = Data(base64Encoded: String(parts[1])),
              ctData.count >= 16 else {
            throw MeowE2EEError.invalidWrappedRoomKey
        }
        let wrapKey = try derivePairwiseAesKey(
            myPrivateRawB64: myIdentity.ecdhPrivateRawB64,
            peerPublicSpkiB64: wrapperPublicSpkiB64,
            contextSalt: "roomwrap:\(channelId)"
        )
        let nonce = try AES.GCM.Nonce(data: ivData)
        let box = try AES.GCM.SealedBox(nonce: nonce, ciphertext: ctData.dropLast(16), tag: ctData.suffix(16))
        let aad = Data("roomwrap:\(channelId)".utf8)
        if let withAad = try? AES.GCM.open(box, using: wrapKey, authenticating: aad) {
            return withAad
        }
        return try AES.GCM.open(box, using: wrapKey)
    }

    public static func decryptChannelMessage(
        rawRoomKey: Data,
        channelId: String,
        ciphertext: String,
        ivB64: String,
        signature: String? = nil,
        authorSigningPubKey: String? = nil
    ) throws -> (plaintext: String, signatureValid: Bool) {
        guard let ivData = Data(base64Encoded: ivB64),
              let ctData = Data(base64Encoded: ciphertext),
              ctData.count >= 16 else {
            throw MeowE2EEError.invalidCiphertext
        }
        let key = SymmetricKey(data: rawRoomKey)
        let nonce = try AES.GCM.Nonce(data: ivData)
        let box = try AES.GCM.SealedBox(nonce: nonce, ciphertext: ctData.dropLast(16), tag: ctData.suffix(16))
        let aad = Data("channel:\(channelId)".utf8)
        let decrypted: Data
        if let withAad = try? AES.GCM.open(box, using: key, authenticating: aad) {
            decrypted = withAad
        } else {
            decrypted = try AES.GCM.open(box, using: key)
        }
        let plaintext = String(data: decrypted, encoding: .utf8) ?? ""
        var sigValid = false
        if let signature, let authorSigningPubKey {
            sigValid = verifySignature(
                ecdsaPublicSpkiB64: authorSigningPubKey,
                dataString: "\(channelId)|\(ivB64)|\(ciphertext)",
                signatureB64: signature
            )
        }
        return (plaintext, sigValid)
    }

    public static func computeSasVerification(
        myUserId: String,
        myFingerprint: String,
        peerUserId: String,
        peerFingerprint: String,
        nonceA: String = "",
        nonceB: String = ""
    ) -> MeowSasVerificationResult {
        let pairs = ["\(myUserId):\(myFingerprint)", "\(peerUserId):\(peerFingerprint)"].sorted()
        let nonces = [nonceA, nonceB].filter { !$0.isEmpty }.sorted()
        let material = "\(pairs.joined(separator: "|"))::\(nonces.joined(separator: "|"))"
        let digest = Array(SHA256.hash(data: Data(material.utf8)))

        var symbols: [MeowSasSymbol] = []
        for i in 0..<7 {
            let b = digest[i % digest.count]
            symbols.append(sasSymbols[Int(b & 63)])
        }

        var groups: [String] = []
        for g in 0..<12 {
            let o = (g * 2) % (digest.count - 2)
            let val = ((Int(digest[o]) << 16) | (Int(digest[o + 1]) << 8) | Int(digest[o + 2])) % 100000
            groups.append(String(format: "%05d", val))
        }

        return MeowSasVerificationResult(
            symbols: symbols,
            safetyNumber: groups.joined(separator: " "),
            transcriptHash: Data(digest).base64EncodedString()
        )
    }
}
