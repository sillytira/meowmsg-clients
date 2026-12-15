package com.meowmsg.app.net

import android.content.Context
import androidx.security.crypto.EncryptedSharedPreferences
import androidx.security.crypto.MasterKey
import com.meowmsg.app.model.AuthUser
import com.meowmsg.app.model.ChannelModel
import com.meowmsg.app.model.DmThreadSummary
import com.meowmsg.app.model.MessageRecord
import com.meowmsg.app.model.ServerSummary
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import org.json.JSONArray
import org.json.JSONObject
import org.webrtc.PeerConnection
import java.util.concurrent.TimeUnit

sealed class LoginOutcome {
    data class Authenticated(val user: AuthUser, val sessionToken: String) : LoginOutcome()
    data class Requires2fa(val message: String) : LoginOutcome()
    data class Error(val message: String) : LoginOutcome()
}

class MeowApiClient(context: Context) {
    companion object {
        const val ORIGIN = "https://meow.tira.cat"
        const val USER_AGENT = "MeowMSGAndroid/2.0.0-compose"
        private val JSON_MEDIA = "application/json; charset=utf-8".toMediaType()
    }

    private val prefs = EncryptedSharedPreferences.create(
        context,
        "meowmsg_session_vault",
        MasterKey.Builder(context).setKeyScheme(MasterKey.KeyScheme.AES256_GCM).build(),
        EncryptedSharedPreferences.PrefKeyEncryptionScheme.AES256_SIV,
        EncryptedSharedPreferences.PrefValueEncryptionScheme.AES256_GCM,
    )

    private val http = OkHttpClient.Builder()
        .connectTimeout(15, TimeUnit.SECONDS)
        .readTimeout(15, TimeUnit.SECONDS)
        .build()

    @Volatile
    var sessionToken: String? = prefs.getString("session_token", null)
        private set

    @Volatile
    var currentUser: AuthUser? = null
        private set

    fun saveSessionToken(token: String?) {
        sessionToken = token
        prefs.edit().putString("session_token", token).apply()
    }

    private fun reqBuilder(path: String): Request.Builder {
        val b = Request.Builder()
            .url("$ORIGIN/api$path")
            .header("User-Agent", USER_AGENT)
            .header("Origin", ORIGIN)
            .header("x-meow-client", "android-compose")
        sessionToken?.let { tok ->
            b.header("Authorization", "Bearer $tok")
            b.header("Cookie", "meowmsg_sid=$tok")
        }
        return b
    }

    fun login(identifier: String, password: String, totpCode: String? = null): LoginOutcome {
        return try {
            val body = JSONObject().apply {
                put("identifier", identifier.trim())
                put("password", password)
                put("returnToken", true)
                if (!totpCode.isNullOrBlank()) put("totpCode", totpCode.trim())
            }
            val req = reqBuilder("/auth/login")
                .post(body.toString().toRequestBody(JSON_MEDIA))
                .build()
            http.newCall(req).execute().use { resp ->
                val raw = resp.body?.string().orEmpty()
                val json = JSONObject(raw.ifEmpty { "{}" })
                if (json.optBoolean("requires2fa") || json.optBoolean("requires3fa")) {
                    return LoginOutcome.Requires2fa("Two-factor authentication code required.")
                }
                if (!resp.isSuccessful) {
                    return LoginOutcome.Error(json.optString("error", "Login failed (${resp.code})"))
                }
                val user = parseUser(json.getJSONObject("user"))
                val tok = json.optString("sessionToken", "")
                if (tok.isNotEmpty()) saveSessionToken(tok)
                currentUser = user
                LoginOutcome.Authenticated(user, tok)
            }
        } catch (e: Exception) {
            LoginOutcome.Error(e.message ?: "Connection failed")
        }
    }

    fun fetchMe(): AuthUser? {
        if (sessionToken.isNullOrEmpty()) return null
        return try {
            val req = reqBuilder("/auth/me").get().build()
            http.newCall(req).execute().use { resp ->
                if (!resp.isSuccessful) return null
                val json = JSONObject(resp.body?.string().orEmpty())
                val u = parseUser(json.getJSONObject("user"))
                currentUser = u
                u
            }
        } catch (_: Exception) {
            null
        }
    }

    fun fetchIceServers(): List<PeerConnection.IceServer> {
        val out = mutableListOf<PeerConnection.IceServer>()
        try {
            val req = reqBuilder("/auth/bootstrap").get().build()
            http.newCall(req).execute().use { resp ->
                if (resp.isSuccessful) {
                    val json = JSONObject(resp.body?.string().orEmpty())
                    val arr = json.optJSONArray("iceServers") ?: JSONArray()
                    for (i in 0 until arr.length()) {
                        val item = arr.getJSONObject(i)
                        val urlsAny = item.opt("urls")
                        val urls = mutableListOf<String>()
                        when (urlsAny) {
                            is String -> urls.add(urlsAny)
                            is JSONArray -> for (j in 0 until urlsAny.length()) urls.add(urlsAny.getString(j))
                        }
                        if (urls.isNotEmpty()) {
                            val b = PeerConnection.IceServer.builder(urls)
                            val u = item.optString("username", "")
                            val c = item.optString("credential", "")
                            if (u.isNotEmpty()) b.setUsername(u)
                            if (c.isNotEmpty()) b.setPassword(c)
                            out.add(b.createIceServer())
                        }
                    }
                }
            }
        } catch (_: Exception) {
        }
        if (out.isEmpty()) {
            out.add(PeerConnection.IceServer.builder("stun:stun.l.google.com:19302").createIceServer())
        }
        return out
    }

    fun publishE2eeKeys(ecdhPubB64: String, ecdsaPubB64: String, fingerprint: String) {
        try {
            val body = JSONObject().apply {
                put("e2eePublicKey", ecdhPubB64)
                put("e2eeSigningPublicKey", ecdsaPubB64)
                put("e2eeKeyFingerprint", fingerprint)
            }
            val req = reqBuilder("/users/me/e2ee-keys")
                .post(body.toString().toRequestBody(JSON_MEDIA))
                .build()
            http.newCall(req).execute().close()
        } catch (_: Exception) {
        }
    }

    fun fetchServers(): List<ServerSummary> {
        return try {
            val req = reqBuilder("/servers").get().build()
            http.newCall(req).execute().use { resp ->
                if (!resp.isSuccessful) return emptyList()
                val arr = JSONObject(resp.body?.string().orEmpty()).optJSONArray("servers") ?: JSONArray()
                (0 until arr.length()).map { i ->
                    val o = arr.getJSONObject(i)
                    ServerSummary(
                        id = o.getString("id"),
                        name = o.getString("name"),
                        memberCount = o.optInt("memberCount", 0),
                    )
                }
            }
        } catch (_: Exception) {
            emptyList()
        }
    }

    fun fetchServerChannels(serverId: String): List<ChannelModel> {
        return try {
            val req = reqBuilder("/servers/$serverId").get().build()
            http.newCall(req).execute().use { resp ->
                if (!resp.isSuccessful) return emptyList()
                val srv = JSONObject(resp.body?.string().orEmpty()).getJSONObject("server")
                val arr = srv.optJSONArray("channels") ?: JSONArray()
                (0 until arr.length()).map { i ->
                    val c = arr.getJSONObject(i)
                    ChannelModel(
                        id = c.getString("id"),
                        serverId = c.optString("serverId", serverId),
                        name = c.getString("name"),
                        topic = c.optString("topic", ""),
                        type = c.optString("type", "text"),
                        isEncrypted = c.optBoolean("isEncrypted", false),
                    )
                }
            }
        } catch (_: Exception) {
            emptyList()
        }
    }

    fun fetchDms(): List<DmThreadSummary> {
        return try {
            val req = reqBuilder("/dms").get().build()
            http.newCall(req).execute().use { resp ->
                if (!resp.isSuccessful) return emptyList()
                val arr = JSONObject(resp.body?.string().orEmpty()).optJSONArray("dms") ?: JSONArray()
                (0 until arr.length()).map { i ->
                    val d = arr.getJSONObject(i)
                    val peerObj = d.optJSONObject("peer")
                    DmThreadSummary(
                        id = d.getString("id"),
                        name = d.optString("name", "Direct Message"),
                        isGroup = d.optBoolean("isGroup", false),
                        peer = peerObj?.let { parseUser(it) },
                        isPeerVerified = d.optBoolean("isPeerVerified", false),
                    )
                }
            }
        } catch (_: Exception) {
            emptyList()
        }
    }

    fun fetchMessages(kind: String, id: String): List<MessageRecord> {
        val path = if (kind == "dm") "/dms/$id/messages?limit=50" else "/channels/$id/messages?limit=50"
        return try {
            val req = reqBuilder(path).get().build()
            http.newCall(req).execute().use { resp ->
                if (!resp.isSuccessful) return emptyList()
                val arr = JSONObject(resp.body?.string().orEmpty()).optJSONArray("messages") ?: JSONArray()
                (0 until arr.length()).map { i -> parseMessage(arr.getJSONObject(i)) }
            }
        } catch (_: Exception) {
            emptyList()
        }
    }

    fun sendChannelMessage(channelId: String, content: String): Boolean {
        return try {
            val body = JSONObject().apply {
                put("content", content)
                put("isEncrypted", false)
            }
            val req = reqBuilder("/channels/$channelId/messages")
                .post(body.toString().toRequestBody(JSON_MEDIA))
                .build()
            http.newCall(req).execute().use { it.isSuccessful }
        } catch (_: Exception) {
            false
        }
    }

    fun sendDmMessage(
        dmId: String,
        content: String,
        isEncrypted: Boolean = false,
        ciphertext: String? = null,
        iv: String? = null,
        signature: String? = null,
        fingerprint: String? = null,
    ): Boolean {
        return try {
            val body = JSONObject().apply {
                put("content", content)
                put("isEncrypted", isEncrypted)
                if (ciphertext != null) put("ciphertext", ciphertext)
                if (iv != null) put("iv", iv)
                if (signature != null) put("signature", signature)
                if (fingerprint != null) put("senderKeyFingerprint", fingerprint)
            }
            val req = reqBuilder("/dms/$dmId/messages")
                .post(body.toString().toRequestBody(JSON_MEDIA))
                .build()
            http.newCall(req).execute().use { it.isSuccessful }
        } catch (_: Exception) {
            false
        }
    }

    private fun parseUser(o: JSONObject): AuthUser = AuthUser(
        id = o.optString("id", ""),
        username = o.optString("username", ""),
        discriminator = o.optString("discriminator", "0000"),
        handle = o.optString("handle", ""),
        displayName = o.optString("displayName", o.optString("username", "User")),
        e2eePublicKey = o.optString("e2eePublicKey", "").ifEmpty { null },
        e2eeSigningPublicKey = o.optString("e2eeSigningPublicKey", "").ifEmpty { null },
        e2eeKeyFingerprint = o.optString("e2eeKeyFingerprint", "").ifEmpty { null },
    )

    fun parseMessage(o: JSONObject): MessageRecord {
        val author = o.optJSONObject("author")
        return MessageRecord(
            id = o.optString("id", ""),
            channelId = o.optString("channelId", "").ifEmpty { null },
            dmThreadId = o.optString("dmThreadId", "").ifEmpty { null },
            authorId = o.optString("authorId", ""),
            authorDisplayName = author?.optString("displayName", "User") ?: "User",
            authorSigningPubKey = author?.optString("e2eeSigningPublicKey", "")?.ifEmpty { null },
            content = o.optString("content", ""),
            isEncrypted = o.optBoolean("isEncrypted", false),
            ciphertext = o.optString("ciphertext", "").ifEmpty { null },
            iv = o.optString("iv", "").ifEmpty { null },
            signature = o.optString("signature", "").ifEmpty { null },
            senderKeyFingerprint = o.optString("senderKeyFingerprint", "").ifEmpty { null },
            createdAt = o.optLong("createdAt", 0L),
        )
    }
}
