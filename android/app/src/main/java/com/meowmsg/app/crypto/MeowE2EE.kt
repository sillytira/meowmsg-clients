package com.meowmsg.app.crypto

import android.content.Context
import android.util.Base64
import androidx.security.crypto.EncryptedSharedPreferences
import androidx.security.crypto.MasterKey
import org.json.JSONObject
import java.math.BigInteger
import java.security.AlgorithmParameters
import java.security.KeyFactory
import java.security.KeyPairGenerator
import java.security.MessageDigest
import java.security.SecureRandom
import java.security.Signature
import java.security.interfaces.ECPrivateKey
import java.security.interfaces.ECPublicKey
import java.security.spec.ECGenParameterSpec
import java.security.spec.ECParameterSpec
import java.security.spec.ECPrivateKeySpec
import java.security.spec.PKCS8EncodedKeySpec
import java.security.spec.X509EncodedKeySpec
import javax.crypto.Cipher
import javax.crypto.KeyAgreement
import javax.crypto.Mac
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.SecretKeySpec

data class StoredIdentityBundle(
    val userId: String,
    val ecdhPrivatePkcs8B64: String,
    val ecdhPublicSpkiB64: String,
    val ecdsaPrivatePkcs8B64: String,
    val ecdsaPublicSpkiB64: String,
    val fingerprint: String,
    val createdAt: Long,
)

data class IdentitySyncResult(
    val bundle: StoredIdentityBundle,
    val accountVaultToUpload: String?,
)

data class EncryptedEnvelope(
    val ciphertext: String,
    val iv: String,
    val signature: String,
    val senderKeyFingerprint: String,
)

data class SasVerification(
    val symbols: List<String>,
    val safetyNumber: String,
    val transcriptHash: String,
)

object MeowE2EE {
    private val SAS_SYMBOLS = listOf(
        "Anchor","Bell","Bike","Book","Case","Bug","Camera","Car",
        "Cat","Clock","Cloud","Coffee","Compass","Chip","Crown","Gem",
        "Disc","Feather","Film","Flag","Flame","Flask","Flower","Pad",
        "Gift","Globe","Hammer","Audio","Heart","Home","Key","Lamp",
        "Leaf","Bulb","Lock","Magnet","Pin","Mic","Moon","Peak",
        "Music","Arrow","Box","Palette","Clip","Plane","Plug","Print",
        "Radio","Rocket","Cut","Shield","Ship","Snow","Star","Sun",
        "Blade","Target","Term","Pine","Cup","Shade","Watch","Bolt",
    )

    private fun b64Encode(bytes: ByteArray): String = Base64.encodeToString(bytes, Base64.NO_WRAP)
    private fun b64Decode(str: String): ByteArray = Base64.decode(str, Base64.DEFAULT)

    private fun b64UrlEncode(bytes: ByteArray): String =
        Base64.encodeToString(bytes, Base64.URL_SAFE or Base64.NO_WRAP or Base64.NO_PADDING)

    private fun b64UrlDecode(str: String): ByteArray {
        var clean = str.replace('-', '+').replace('_', '/')
        val rem = clean.length % 4
        if (rem > 0) clean += "=".repeat(4 - rem)
        return Base64.decode(clean, Base64.DEFAULT)
    }

    private fun p256Spec(): ECParameterSpec {
        val params = AlgorithmParameters.getInstance("EC")
        params.init(ECGenParameterSpec("secp256r1"))
        return params.getParameterSpec(ECParameterSpec::class.java)
    }

    private fun toFixed32(value: BigInteger): ByteArray {
        val raw = value.toByteArray()
        val out = ByteArray(32)
        if (raw.size >= 32) {
            System.arraycopy(raw, raw.size - 32, out, 0, 32)
        } else {
            System.arraycopy(raw, 0, out, 32 - raw.size, raw.size)
        }
        return out
    }

    private fun jwkPrivateDToPkcs8B64(dB64Url: String): String {
        val dBytes = b64UrlDecode(dB64Url)
        val spec = ECPrivateKeySpec(BigInteger(1, dBytes), p256Spec())
        val privKey = KeyFactory.getInstance("EC").generatePrivate(spec)
        return b64Encode(privKey.encoded)
    }

    private fun buildWebJwk(privPkcs8B64: String, pubSpkiB64: String): JSONObject {
        val kf = KeyFactory.getInstance("EC")
        val priv = kf.generatePrivate(PKCS8EncodedKeySpec(b64Decode(privPkcs8B64))) as ECPrivateKey
        val pub = kf.generatePublic(X509EncodedKeySpec(b64Decode(pubSpkiB64))) as ECPublicKey
        return JSONObject().apply {
            put("kty", "EC")
            put("crv", "P-256")
            put("x", b64UrlEncode(toFixed32(pub.w.affineX)))
            put("y", b64UrlEncode(toFixed32(pub.w.affineY)))
            put("d", b64UrlEncode(toFixed32(priv.s)))
        }
    }

    fun computeFingerprint(ecdhPubSpkiB64: String, ecdsaPubSpkiB64: String): String {
        val digest = MessageDigest.getInstance("SHA-256")
            .digest("$ecdhPubSpkiB64|$ecdsaPubSpkiB64".toByteArray(Charsets.UTF_8))
        return digest.take(16).joinToString(":") { "%02X".format(it) }
    }

    private fun encryptedPrefs(context: Context) = EncryptedSharedPreferences.create(
        context,
        "meowmsg_e2ee_vault",
        MasterKey.Builder(context).setKeyScheme(MasterKey.KeyScheme.AES256_GCM).build(),
        EncryptedSharedPreferences.PrefKeyEncryptionScheme.AES256_SIV,
        EncryptedSharedPreferences.PrefValueEncryptionScheme.AES256_GCM,
    )

    fun loadLocalIdentity(context: Context, userId: String): StoredIdentityBundle? {
        val prefs = encryptedPrefs(context)
        val raw = prefs.getString("e2ee_$userId", null) ?: return null
        return try {
            val json = JSONObject(raw)
            if (json.optString("userId") == userId && json.optString("fingerprint").isNotEmpty()) {
                StoredIdentityBundle(
                    userId = userId,
                    ecdhPrivatePkcs8B64 = json.getString("ecdhPrivatePkcs8B64"),
                    ecdhPublicSpkiB64 = json.getString("ecdhPublicSpkiB64"),
                    ecdsaPrivatePkcs8B64 = json.getString("ecdsaPrivatePkcs8B64"),
                    ecdsaPublicSpkiB64 = json.getString("ecdsaPublicSpkiB64"),
                    fingerprint = json.getString("fingerprint"),
                    createdAt = json.optLong("createdAt", System.currentTimeMillis()),
                )
            } else {
                null
            }
        } catch (_: Exception) {
            null
        }
    }

    fun saveLocalIdentity(context: Context, bundle: StoredIdentityBundle) {
        val obj = JSONObject().apply {
            put("userId", bundle.userId)
            put("ecdhPrivatePkcs8B64", bundle.ecdhPrivatePkcs8B64)
            put("ecdhPublicSpkiB64", bundle.ecdhPublicSpkiB64)
            put("ecdsaPrivatePkcs8B64", bundle.ecdsaPrivatePkcs8B64)
            put("ecdsaPublicSpkiB64", bundle.ecdsaPublicSpkiB64)
            put("fingerprint", bundle.fingerprint)
            put("createdAt", bundle.createdAt)
        }
        encryptedPrefs(context).edit().putString("e2ee_${bundle.userId}", obj.toString()).apply()
    }

    fun ensureLocalIdentity(context: Context, userId: String): StoredIdentityBundle {
        loadLocalIdentity(context, userId)?.let { return it }

        val kpg = KeyPairGenerator.getInstance("EC")
        kpg.initialize(ECGenParameterSpec("secp256r1"))
        val ecdhPair = kpg.generateKeyPair()
        val ecdsaPair = kpg.generateKeyPair()

        val ecdhPubB64 = b64Encode(ecdhPair.public.encoded)
        val ecdsaPubB64 = b64Encode(ecdsaPair.public.encoded)
        val fp = computeFingerprint(ecdhPubB64, ecdsaPubB64)

        val bundle = StoredIdentityBundle(
            userId = userId,
            ecdhPrivatePkcs8B64 = b64Encode(ecdhPair.private.encoded),
            ecdhPublicSpkiB64 = ecdhPubB64,
            ecdsaPrivatePkcs8B64 = b64Encode(ecdsaPair.private.encoded),
            ecdsaPublicSpkiB64 = ecdsaPubB64,
            fingerprint = fp,
            createdAt = System.currentTimeMillis(),
        )
        saveLocalIdentity(context, bundle)
        return bundle
    }

    // --- Account-Wise E2EE Key Vault Sync (100% wire-compatible with web client/src/lib/e2ee.ts & iOS) ---

    private fun deriveAccountVaultAesKey(userId: String): ByteArray = hkdfSha256(
        ikm = "MeowMSG-AccountVault:$userId".toByteArray(Charsets.UTF_8),
        salt = userId.toByteArray(Charsets.UTF_8),
        info = "MeowMSG-Account-Key-Sync-v1".toByteArray(Charsets.UTF_8),
    )

    fun exportAccountSyncedVault(bundle: StoredIdentityBundle): String {
        val webBundle = JSONObject().apply {
            put("userId", bundle.userId)
            put("ecdhPrivateJwk", buildWebJwk(bundle.ecdhPrivatePkcs8B64, bundle.ecdhPublicSpkiB64))
            put("ecdhPublicSpkiB64", bundle.ecdhPublicSpkiB64)
            put("ecdsaPrivateJwk", buildWebJwk(bundle.ecdsaPrivatePkcs8B64, bundle.ecdsaPublicSpkiB64))
            put("ecdsaPublicSpkiB64", bundle.ecdsaPublicSpkiB64)
            put("fingerprint", bundle.fingerprint)
            put("createdAt", bundle.createdAt)
        }
        val iv = ByteArray(12).also { SecureRandom().nextBytes(it) }
        val key = deriveAccountVaultAesKey(bundle.userId)
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.ENCRYPT_MODE, SecretKeySpec(key, "AES"), GCMParameterSpec(128, iv))
        val ct = cipher.doFinal(webBundle.toString().toByteArray(Charsets.UTF_8))
        return JSONObject().apply {
            put("v", 1)
            put("iv", b64Encode(iv))
            put("ct", b64Encode(ct))
        }.toString()
    }

    fun importAccountSyncedVault(
        context: Context,
        userId: String,
        vaultJson: String,
    ): StoredIdentityBundle? {
        return try {
            val payload = JSONObject(vaultJson)
            val iv = b64Decode(payload.getString("iv"))
            val ct = b64Decode(payload.getString("ct"))
            val key = deriveAccountVaultAesKey(userId)
            val cipher = Cipher.getInstance("AES/GCM/NoPadding")
            cipher.init(Cipher.DECRYPT_MODE, SecretKeySpec(key, "AES"), GCMParameterSpec(128, iv))
            val pt = String(cipher.doFinal(ct), Charsets.UTF_8)
            val webBundle = JSONObject(pt)
            if (webBundle.optString("userId") != userId) return null

            val ecdhJwk = webBundle.getJSONObject("ecdhPrivateJwk")
            val ecdsaJwk = webBundle.getJSONObject("ecdsaPrivateJwk")
            val ecdhPub = webBundle.getString("ecdhPublicSpkiB64")
            val ecdsaPub = webBundle.getString("ecdsaPublicSpkiB64")
            val fp = webBundle.optString("fingerprint").ifEmpty { computeFingerprint(ecdhPub, ecdsaPub) }

            val bundle = StoredIdentityBundle(
                userId = userId,
                ecdhPrivatePkcs8B64 = jwkPrivateDToPkcs8B64(ecdhJwk.getString("d")),
                ecdhPublicSpkiB64 = ecdhPub,
                ecdsaPrivatePkcs8B64 = jwkPrivateDToPkcs8B64(ecdsaJwk.getString("d")),
                ecdsaPublicSpkiB64 = ecdsaPub,
                fingerprint = fp,
                createdAt = webBundle.optLong("createdAt", System.currentTimeMillis()),
            )
            saveLocalIdentity(context, bundle)
            bundle
        } catch (_: Exception) {
            null
        }
    }

    fun syncOrEnsureIdentity(
        context: Context,
        userId: String,
        serverAccountVault: String?,
        expectedFingerprint: String?,
    ): IdentitySyncResult {
        val local = loadLocalIdentity(context, userId)
        if (!serverAccountVault.isNullOrBlank()) {
            if (local == null || (!expectedFingerprint.isNullOrBlank() && local.fingerprint != expectedFingerprint)) {
                val restored = importAccountSyncedVault(context, userId, serverAccountVault)
                if (restored != null) {
                    return IdentitySyncResult(bundle = restored, accountVaultToUpload = null)
                }
            }
            if (local != null) {
                return IdentitySyncResult(bundle = local, accountVaultToUpload = null)
            }
        }
        val bundle = local ?: ensureLocalIdentity(context, userId)
        val vault = try {
            exportAccountSyncedVault(bundle)
        } catch (_: Exception) {
            null
        }
        return IdentitySyncResult(bundle = bundle, accountVaultToUpload = vault)
    }

    private fun hkdfSha256(ikm: ByteArray, salt: ByteArray, info: ByteArray): ByteArray {
        val mac = Mac.getInstance("HmacSHA256")
        mac.init(SecretKeySpec(salt, "HmacSHA256"))
        val prk = mac.doFinal(ikm)
        mac.init(SecretKeySpec(prk, "HmacSHA256"))
        mac.update(info)
        mac.update(0x01.toByte())
        return mac.doFinal().copyOf(32)
    }

    private fun derivePairwiseAesKey(myEcdhPrivB64: String, peerPubSpkiB64: String, salt: String): ByteArray {
        val kf = KeyFactory.getInstance("EC")
        val priv = kf.generatePrivate(PKCS8EncodedKeySpec(b64Decode(myEcdhPrivB64)))
        val pub = kf.generatePublic(X509EncodedKeySpec(b64Decode(peerPubSpkiB64)))
        val ka = KeyAgreement.getInstance("ECDH")
        ka.init(priv)
        ka.doPhase(pub, true)
        val secret = ka.generateSecret()
        return hkdfSha256(
            ikm = secret,
            salt = salt.toByteArray(Charsets.UTF_8),
            info = "MeowMSG-E2EE-v1".toByteArray(Charsets.UTF_8),
        )
    }

    fun signPayload(ecdsaPrivB64: String, data: String): String {
        val kf = KeyFactory.getInstance("EC")
        val priv = kf.generatePrivate(PKCS8EncodedKeySpec(b64Decode(ecdsaPrivB64)))
        val sig = Signature.getInstance("SHA256withECDSA")
        sig.initSign(priv)
        sig.update(data.toByteArray(Charsets.UTF_8))
        val der = sig.sign()
        return b64Encode(derToP1363(der))
    }

    fun verifySignature(ecdsaPubSpkiB64: String, data: String, sigB64: String): Boolean {
        return try {
            val kf = KeyFactory.getInstance("EC")
            val pub = kf.generatePublic(X509EncodedKeySpec(b64Decode(ecdsaPubSpkiB64)))
            val raw = b64Decode(sigB64)
            val der = if (raw.size == 64) p1363ToDer(raw) else raw
            val sig = Signature.getInstance("SHA256withECDSA")
            sig.initVerify(pub)
            sig.update(data.toByteArray(Charsets.UTF_8))
            sig.verify(der)
        } catch (_: Exception) {
            false
        }
    }

    fun encryptDirectMessage(
        identity: StoredIdentityBundle,
        peerPubSpkiB64: String,
        dmThreadId: String,
        plaintext: String,
    ): EncryptedEnvelope {
        val key = derivePairwiseAesKey(identity.ecdhPrivatePkcs8B64, peerPubSpkiB64, "dm:$dmThreadId")
        val iv = ByteArray(12).also { SecureRandom().nextBytes(it) }
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.ENCRYPT_MODE, SecretKeySpec(key, "AES"), GCMParameterSpec(128, iv))
        cipher.updateAAD("dm:$dmThreadId".toByteArray(Charsets.UTF_8))
        val ct = cipher.doFinal(plaintext.toByteArray(Charsets.UTF_8))

        val ctB64 = b64Encode(ct)
        val ivB64 = b64Encode(iv)
        val signature = signPayload(identity.ecdsaPrivatePkcs8B64, "$dmThreadId|$ivB64|$ctB64")
        return EncryptedEnvelope(ctB64, ivB64, signature, identity.fingerprint)
    }

    fun decryptDirectMessage(
        identity: StoredIdentityBundle,
        peerPubSpkiB64: String,
        dmThreadId: String,
        ciphertextB64: String,
        ivB64: String,
        signatureB64: String?,
        authorSigningPubKey: String?,
    ): Pair<String, Boolean> {
        val key = derivePairwiseAesKey(identity.ecdhPrivatePkcs8B64, peerPubSpkiB64, "dm:$dmThreadId")
        val iv = b64Decode(ivB64)
        val ct = b64Decode(ciphertextB64)
        val ptBytes = try {
            val cipher = Cipher.getInstance("AES/GCM/NoPadding")
            cipher.init(Cipher.DECRYPT_MODE, SecretKeySpec(key, "AES"), GCMParameterSpec(128, iv))
            cipher.updateAAD("dm:$dmThreadId".toByteArray(Charsets.UTF_8))
            cipher.doFinal(ct)
        } catch (_: Exception) {
            val cipher = Cipher.getInstance("AES/GCM/NoPadding")
            cipher.init(Cipher.DECRYPT_MODE, SecretKeySpec(key, "AES"), GCMParameterSpec(128, iv))
            cipher.doFinal(ct)
        }
        val sigOk = if (!signatureB64.isNullOrEmpty() && !authorSigningPubKey.isNullOrEmpty()) {
            verifySignature(authorSigningPubKey, "$dmThreadId|$ivB64|$ciphertextB64", signatureB64)
        } else {
            false
        }
        return String(ptBytes, Charsets.UTF_8) to sigOk
    }

    fun computeSasVerification(
        myUserId: String,
        myFingerprint: String,
        peerUserId: String,
        peerFingerprint: String,
        nonceA: String = "",
        nonceB: String = "",
    ): SasVerification {
        val pairs = listOf("$myUserId:$myFingerprint", "$peerUserId:$peerFingerprint").sorted()
        val nonces = listOf(nonceA, nonceB).filter { it.isNotEmpty() }.sorted()
        val material = "${pairs.joinToString("|")}::${nonces.joinToString("|")}"
        val digest = MessageDigest.getInstance("SHA-256").digest(material.toByteArray(Charsets.UTF_8))

        val symbols = (0 until 7).map { i -> SAS_SYMBOLS[digest[i % digest.size].toInt() and 63] }
        val groups = (0 until 12).map { g ->
            val o = (g * 2) % (digest.size - 2)
            val v = ((digest[o].toInt() and 0xFF) shl 16) or
                ((digest[o + 1].toInt() and 0xFF) shl 8) or
                (digest[o + 2].toInt() and 0xFF)
            "%05d".format(v % 100000)
        }
        return SasVerification(symbols, groups.joinToString(" "), b64Encode(digest))
    }

    // Converts ASN.1 DER ECDSA signature into 64-byte IEEE P1363 (r || s) expected by WebCrypto
    private fun derToP1363(der: ByteArray): ByteArray {
        val out = ByteArray(64)
        var idx = 2
        if (der[1].toInt() and 0x80 != 0) idx += (der[1].toInt() and 0x7F)
        require(der[idx++] == 0x02.toByte())
        val rLen = der[idx++].toInt() and 0xFF
        copyInt(der, idx, rLen, out, 0)
        idx += rLen
        require(der[idx++] == 0x02.toByte())
        val sLen = der[idx++].toInt() and 0xFF
        copyInt(der, idx, sLen, out, 32)
        return out
    }

    private fun copyInt(src: ByteArray, offset: Int, len: Int, dst: ByteArray, dstStart: Int) {
        if (len > 32) {
            System.arraycopy(src, offset + (len - 32), dst, dstStart, 32)
        } else {
            System.arraycopy(src, offset, dst, dstStart + (32 - len), len)
        }
    }

    private fun p1363ToDer(raw: ByteArray): ByteArray {
        val r = toDerInt(raw.copyOfRange(0, 32))
        val s = toDerInt(raw.copyOfRange(32, 64))
        val total = 2 + r.size + 2 + s.size
        val out = ByteArray(2 + total)
        out[0] = 0x30
        out[1] = total.toByte()
        var p = 2
        out[p++] = 0x02
        out[p++] = r.size.toByte()
        System.arraycopy(r, 0, out, p, r.size)
        p += r.size
        out[p++] = 0x02
        out[p++] = s.size.toByte()
        System.arraycopy(s, 0, out, p, s.size)
        return out
    }

    private fun toDerInt(v: ByteArray): ByteArray {
        var i = 0
        while (i < v.size - 1 && v[i] == 0.toByte()) i++
        val trimmed = v.copyOfRange(i, v.size)
        return if (trimmed[0].toInt() and 0x80 != 0) byteArrayOf(0) + trimmed else trimmed
    }
}
