package com.meowmsg.app.model

data class AuthUser(
    val id: String,
    val username: String,
    val discriminator: String,
    val handle: String,
    val displayName: String,
    val avatarUrl: String? = null,
    val presence: String = "online",
    val customStatus: String = "",
    val e2eePublicKey: String? = null,
    val e2eeSigningPublicKey: String? = null,
    val e2eeKeyFingerprint: String? = null,
    val e2eeAccountVault: String? = null,
)

data class ServerSummary(
    val id: String,
    val name: String,
    val iconUrl: String? = null,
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
    val iconUrl: String? = null,
    val peer: AuthUser? = null,
    val isPeerVerified: Boolean = false,
    val lastMessageAt: Long = 0L,
    val unreadCount: Int = 0,
)

data class MessageAttachment(
    val id: String,
    val filename: String,
    val mimeType: String,
    val sizeBytes: Long,
    val url: String,
) {
    val isImage: Boolean get() = mimeType.startsWith("image/", ignoreCase = true)
}

data class MessageRecord(
    val id: String,
    val channelId: String? = null,
    val dmThreadId: String? = null,
    val authorId: String = "",
    val authorDisplayName: String = "User",
    val authorUsername: String = "",
    val authorAvatarUrl: String? = null,
    val authorSigningPubKey: String? = null,
    val content: String = "",
    val isEncrypted: Boolean = false,
    val ciphertext: String? = null,
    val iv: String? = null,
    val signature: String? = null,
    val senderKeyFingerprint: String? = null,
    val createdAt: Long = 0L,
    val attachments: List<MessageAttachment> = emptyList(),
    val replyPreviewAuthor: String? = null,
    val replyPreviewContent: String? = null,
    val displayText: String = content,
    val e2eeStatus: String = "",
)

data class VoiceParticipant(
    val userId: String,
    val socketId: String,
    val username: String,
    val displayName: String,
    val avatarUrl: String? = null,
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
