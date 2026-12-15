package com.meowmsg.app.model

data class AuthUser(
    val id: String,
    val username: String,
    val discriminator: String,
    val handle: String,
    val displayName: String,
    val e2eePublicKey: String? = null,
    val e2eeSigningPublicKey: String? = null,
    val e2eeKeyFingerprint: String? = null,
)

data class ServerSummary(
    val id: String,
    val name: String,
    val memberCount: Int = 0,
)

data class ChannelModel(
    val id: String,
    val serverId: String,
    val name: String,
    val topic: String = "",
    val type: String = "text",
    val isEncrypted: Boolean = false,
)

data class DmThreadSummary(
    val id: String,
    val name: String,
    val isGroup: Boolean = false,
    val peer: AuthUser? = null,
    val isPeerVerified: Boolean = false,
)

data class MessageRecord(
    val id: String,
    val channelId: String? = null,
    val dmThreadId: String? = null,
    val authorId: String = "",
    val authorDisplayName: String = "User",
    val authorSigningPubKey: String? = null,
    val content: String = "",
    val isEncrypted: Boolean = false,
    val ciphertext: String? = null,
    val iv: String? = null,
    val signature: String? = null,
    val senderKeyFingerprint: String? = null,
    val createdAt: Long = 0L,
    val displayText: String = content,
    val e2eeStatus: String = "",
)

data class VoiceParticipant(
    val userId: String,
    val socketId: String,
    val username: String,
    val displayName: String,
    val muted: Boolean = false,
    val deafened: Boolean = false,
    val cameraOn: Boolean = false,
    val screenSharing: Boolean = false,
    val speaking: Boolean = false,
)

data class IncomingCallPrompt(
    val dmThreadId: String,
    val callerUserId: String,
    val callerName: String,
    val withVideo: Boolean,
)

data class NotchBanner(
    val title: String,
    val body: String,
    val badge: String,
    val targetKind: String? = null,
    val targetId: String? = null,
    val callerUserId: String? = null,
    val isCall: Boolean = false,
)
