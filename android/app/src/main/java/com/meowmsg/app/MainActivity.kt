package com.meowmsg.app

import android.Manifest
import android.app.PictureInPictureParams
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.media.projection.MediaProjectionManager
import android.os.Build
import android.os.Bundle
import android.util.Rational
import androidx.activity.ComponentActivity
import androidx.activity.SystemBarStyle
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.core.Spring
import androidx.compose.animation.core.spring
import androidx.compose.animation.expandVertically
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.shrinkVertically
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.core.content.ContextCompat
import androidx.credentials.CredentialManager
import androidx.credentials.GetCredentialRequest
import androidx.credentials.GetPublicKeyCredentialOption
import androidx.credentials.PublicKeyCredential
import androidx.lifecycle.lifecycleScope
import com.meowmsg.app.crypto.MeowE2EE
import com.meowmsg.app.crypto.StoredIdentityBundle
import com.meowmsg.app.model.*
import com.meowmsg.app.net.LoginOutcome
import com.meowmsg.app.net.MeowApiClient
import com.meowmsg.app.net.MeowSocketService
import com.meowmsg.app.rtc.MeowScreenShareService
import com.meowmsg.app.rtc.MeowWebRtcManager
import com.meowmsg.app.ui.*
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import org.json.JSONObject
import kotlin.concurrent.thread

class MainActivity : ComponentActivity() {

    private lateinit var apiClient: MeowApiClient
    private lateinit var socketService: MeowSocketService
    private lateinit var rtcManager: MeowWebRtcManager

    private val isAuthenticated = mutableStateOf(false)
    private val currentUserState = mutableStateOf<AuthUser?>(null)
    private val identityFingerprintState = mutableStateOf<String?>(null)
    private val isAuthLoading = mutableStateOf(false)
    private val requires2fa = mutableStateOf(false)
    private val authError = mutableStateOf<String?>(null)

    private val servers = mutableStateOf<List<ServerSummary>>(emptyList())
    private val selectedServerId = mutableStateOf<String?>(null)
    private val channels = mutableStateOf<List<ChannelModel>>(emptyList())
    private val dms = mutableStateOf<List<DmThreadSummary>>(emptyList())

    private val activeKind = mutableStateOf<String?>(null)
    private val activeId = mutableStateOf<String?>(null)
    private val activeTitle = mutableStateOf("")
    private val activeSubtitle = mutableStateOf("")
    private val activePeerAvatarUrl = mutableStateOf<String?>(null)
    private val messages = mutableStateOf<List<MessageRecord>>(emptyList())

    private val inVoiceStage = mutableStateOf(false)
    private val voiceStageExpanded = mutableStateOf(false)
    private val voiceLabel = mutableStateOf("")
    private val voicePeerCount = mutableStateOf(0)
    private val voiceParticipants = mutableStateOf<List<VoiceParticipant>>(emptyList())
    private val voiceMuted = mutableStateOf(false)
    private val voiceDeafened = mutableStateOf(false)
    private val voiceScreenSharing = mutableStateOf(false)
    private val inPipMode = mutableStateOf(false)
    private val notchBanner = mutableStateOf<NotchBanner?>(null)

    private var identityBundle: StoredIdentityBundle? = null

    private val mediaProjectionLauncher = registerForActivityResult(
        ActivityResultContracts.StartActivityForResult(),
    ) { result ->
        if (result.resultCode == RESULT_OK && result.data != null) {
            val svcIntent = Intent(this, MeowScreenShareService::class.java).apply {
                action = MeowScreenShareService.ACTION_START_SHARE
                putExtra(MeowScreenShareService.EXTRA_RESULT_CODE, result.resultCode)
                putExtra(MeowScreenShareService.EXTRA_RESULT_DATA, result.data)
            }
            ContextCompat.startForegroundService(this, svcIntent)
        }
    }

    private val socketListener = object : MeowSocketService.Listener {
        override fun onMessageNew(raw: JSONObject) {
            val parsed = apiClient.parseMessage(raw)
            val resolved = decryptIfDm(parsed)
            runOnUiThread {
                val matches = (activeKind.value == "dm" && resolved.dmThreadId == activeId.value) ||
                    (activeKind.value == "channel" && resolved.channelId == activeId.value)
                if (matches) {
                    if (messages.value.none { it.id == resolved.id }) {
                        messages.value = messages.value + resolved
                    }
                } else if (!resolved.dmThreadId.isNullOrEmpty() && resolved.authorId != apiClient.currentUser?.id) {
                    notchBanner.value = NotchBanner(
                        title = resolved.authorDisplayName,
                        body = resolved.displayText.ifBlank { "Sent an attachment" },
                        badge = "DM • E2EE",
                        targetKind = "dm",
                        targetId = resolved.dmThreadId,
                    )
                }
            }
        }

        override fun onMentionNew(title: String, body: String, channelId: String) {
            runOnUiThread {
                notchBanner.value = NotchBanner(
                    title = "$title mentioned you",
                    body = body,
                    badge = "@MENTION",
                    targetKind = "channel",
                    targetId = channelId,
                )
            }
        }

        override fun onVoiceRoster(roomId: String, participants: List<VoiceParticipant>) {
            runOnUiThread {
                if (roomId == rtcManager.activeRoomId || activeId.value?.let { roomId.endsWith(it) } == true) {
                    voiceParticipants.value = participants
                }
            }
        }

        override fun onVoicePeerJoined(roomId: String, participant: VoiceParticipant) {
            runOnUiThread {
                if (roomId == rtcManager.activeRoomId) {
                    val next = voiceParticipants.value.filterNot { it.socketId == participant.socketId } + participant
                    voiceParticipants.value = next
                }
            }
        }

        override fun onVoicePeerLeft(roomId: String, socketId: String) {
            runOnUiThread {
                if (roomId == rtcManager.activeRoomId) {
                    voiceParticipants.value = voiceParticipants.value.filterNot { it.socketId == socketId }
                }
            }
        }

        override fun onIncomingCall(call: IncomingCallPrompt) {
            runOnUiThread {
                notchBanner.value = NotchBanner(
                    title = "Incoming Call • ${call.callerName}",
                    body = "Encrypted WebRTC Voice/Video Stage",
                    badge = "CALL",
                    targetKind = "dm",
                    targetId = call.dmThreadId,
                    callerUserId = call.callerUserId,
                    isCall = true,
                )
            }
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge(
            statusBarStyle = SystemBarStyle.dark(android.graphics.Color.TRANSPARENT),
            navigationBarStyle = SystemBarStyle.dark(android.graphics.Color.TRANSPARENT),
        )

        apiClient = MeowApiClient(this)
        socketService = MeowSocketService()
        rtcManager = MeowWebRtcManager(this, socketService)
        MeowScreenShareService.activeRtcManager = rtcManager
        socketService.addListener(socketListener)

        rtcManager.onStateChanged = {
            runOnUiThread {
                val active = rtcManager.activeRoomId != null
                inVoiceStage.value = active
                if (!active) {
                    voiceStageExpanded.value = false
                    voiceParticipants.value = emptyList()
                }
                voiceLabel.value = rtcManager.activeRoomLabel
                voicePeerCount.value = rtcManager.peerCount()
                voiceMuted.value = rtcManager.muted
                voiceDeafened.value = rtcManager.deafened
                voiceScreenSharing.value = rtcManager.screenSharing
            }
        }

        requestPermissionsIfNeeded()
        tryRestoreSession()

        setContent {
            MeowTheme {
                Box(
                    modifier = Modifier
                        .fillMaxSize()
                        .background(MeowColors.Void),
                ) {
                    when {
                        !isAuthenticated.value -> {
                            AuthScreen(
                                isLoading = isAuthLoading.value,
                                requires2fa = requires2fa.value,
                                errorMessage = authError.value,
                                onLogin = ::performLogin,
                                onPasskeyLogin = ::performPasskeyLogin,
                            )
                        }
                        inVoiceStage.value && (voiceStageExpanded.value || inPipMode.value) -> {
                            val renderedParticipants = buildStageParticipants()
                            VoiceStageScreen(
                                roomLabel = voiceLabel.value,
                                participants = renderedParticipants,
                                peerCount = voicePeerCount.value,
                                muted = voiceMuted.value,
                                deafened = voiceDeafened.value,
                                screenSharing = voiceScreenSharing.value,
                                inPipMode = inPipMode.value,
                                onMinimizeToChat = { voiceStageExpanded.value = false },
                                onToggleMute = { rtcManager.setMuted(!rtcManager.muted) },
                                onToggleDeafen = { rtcManager.setDeafened(!rtcManager.deafened) },
                                onToggleScreenShare = ::toggleScreenShare,
                                onLeave = {
                                    stopScreenShareService()
                                    rtcManager.leaveRoom()
                                },
                            )
                        }
                        activeId.value != null -> {
                            val renderedParticipants = if (inVoiceStage.value) buildStageParticipants() else voiceParticipants.value
                            ChatScreen(
                                title = activeTitle.value,
                                subtitle = activeSubtitle.value,
                                peerAvatarUrl = activePeerAvatarUrl.value,
                                isDm = activeKind.value == "dm",
                                messages = messages.value,
                                inVoice = inVoiceStage.value,
                                voiceLabel = voiceLabel.value,
                                voiceParticipants = renderedParticipants,
                                muted = voiceMuted.value,
                                screenSharing = voiceScreenSharing.value,
                                onBack = {
                                    activeId.value = null
                                    activeKind.value = null
                                },
                                onJoinOrToggleMic = {
                                    if (inVoiceStage.value) {
                                        rtcManager.setMuted(!rtcManager.muted)
                                    } else {
                                        val k = activeKind.value ?: return@ChatScreen
                                        val id = activeId.value ?: return@ChatScreen
                                        rtcManager.joinRoom("$k:$id", k, id, activeTitle.value)
                                    }
                                },
                                onToggleScreenShare = {
                                    if (!inVoiceStage.value) {
                                        val k = activeKind.value
                                        val id = activeId.value
                                        if (k != null && id != null) {
                                            rtcManager.joinRoom("$k:$id", k, id, activeTitle.value)
                                        }
                                    }
                                    toggleScreenShare()
                                },
                                onOpenVoiceStage = { voiceStageExpanded.value = true },
                                onSendMessage = { text ->
                                    val k = activeKind.value ?: return@ChatScreen
                                    val id = activeId.value ?: return@ChatScreen
                                    sendChatMessage(k, id, text)
                                },
                            )
                        }
                        else -> {
                            ServerShellScreen(
                                currentUser = currentUserState.value,
                                e2eeFingerprint = identityFingerprintState.value,
                                servers = servers.value,
                                selectedServerId = selectedServerId.value,
                                dms = dms.value,
                                channels = channels.value,
                                inVoice = inVoiceStage.value,
                                voiceLabel = voiceLabel.value,
                                voiceParticipants = if (inVoiceStage.value) buildStageParticipants() else emptyList(),
                                screenSharing = voiceScreenSharing.value,
                                onSelectDms = { selectedServerId.value = null },
                                onSelectServer = { srv ->
                                    selectedServerId.value = srv.id
                                    thread(start = true) {
                                        val chs = apiClient.fetchServerChannels(srv.id)
                                        runOnUiThread { channels.value = chs }
                                    }
                                },
                                onOpenDm = { dm ->
                                    openConversation(
                                        kind = "dm",
                                        id = dm.id,
                                        title = dm.name,
                                        subtitle = dm.peer?.handle ?: "Encrypted DM",
                                        avatarUrl = dm.iconUrl ?: dm.peer?.avatarUrl,
                                    )
                                },
                                onOpenChannel = { ch ->
                                    val srvName = servers.value.firstOrNull { it.id == ch.serverId }?.name ?: "MeowMSG"
                                    if (ch.type == "voice") {
                                        rtcManager.joinRoom("channel:${ch.id}", "channel", ch.id, "#${ch.name}")
                                        voiceStageExpanded.value = true
                                    } else {
                                        openConversation(
                                            kind = "channel",
                                            id = ch.id,
                                            title = "#${ch.name}",
                                            subtitle = srvName,
                                            avatarUrl = null,
                                        )
                                    }
                                },
                                onOpenVoiceStage = { voiceStageExpanded.value = true },
                                onLogout = ::performLogout,
                            )
                        }
                    }

                    // Top Notification Notch Overlay (respecting status bar)
                    val banner = notchBanner.value
                    AnimatedVisibility(
                        visible = banner != null && !inPipMode.value,
                        enter = expandVertically(spring(dampingRatio = Spring.DampingRatioMediumBouncy)) + fadeIn(),
                        exit = shrinkVertically() + fadeOut(),
                        modifier = Modifier
                            .align(Alignment.TopCenter)
                            .statusBarsPadding()
                            .padding(top = 6.dp, start = 16.dp, end = 16.dp),
                    ) {
                        if (banner != null) {
                            NotchBannerCard(
                                banner = banner,
                                onJoin = {
                                    val caller = banner.callerUserId
                                    val dmId = banner.targetId
                                    if (!caller.isNullOrEmpty() && !dmId.isNullOrEmpty()) {
                                        socketService.acceptCall(caller, dmId)
                                        rtcManager.joinRoom("dm:$dmId", "dm", dmId, banner.title)
                                        voiceStageExpanded.value = true
                                    }
                                    notchBanner.value = null
                                },
                                onDismiss = { notchBanner.value = null },
                            )
                        }
                    }
                }
            }
        }
    }

    private fun buildStageParticipants(): List<VoiceParticipant> {
        val current = voiceParticipants.value
        val me = currentUserState.value ?: return current
        if (current.any { it.userId == me.id }) return current
        val self = VoiceParticipant(
            userId = me.id,
            socketId = "self",
            username = me.username,
            displayName = me.displayName,
            avatarUrl = me.avatarUrl,
            muted = voiceMuted.value,
            deafened = voiceDeafened.value,
            screenSharing = voiceScreenSharing.value,
            speaking = !voiceMuted.value,
        )
        return listOf(self) + current
    }

    private fun toggleScreenShare() {
        if (rtcManager.screenSharing) {
            stopScreenShareService()
        } else {
            launchScreenSharePrompt()
        }
    }

    private fun stopScreenShareService() {
        startService(
            Intent(this, MeowScreenShareService::class.java).apply {
                action = MeowScreenShareService.ACTION_STOP_SHARE
            },
        )
    }

    override fun onUserLeaveHint() {
        super.onUserLeaveHint()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && rtcManager.isInCallOrSharing()) {
            val params = PictureInPictureParams.Builder()
                .setAspectRatio(Rational(16, 9))
                .build()
            enterPictureInPictureMode(params)
        }
    }

    override fun onPictureInPictureModeChanged(isInPictureInPictureMode: Boolean, newConfig: Configuration) {
        super.onPictureInPictureModeChanged(isInPictureInPictureMode, newConfig)
        inPipMode.value = isInPictureInPictureMode
    }

    private fun launchScreenSharePrompt() {
        val mpm = getSystemService(Context.MEDIA_PROJECTION_SERVICE) as MediaProjectionManager
        mediaProjectionLauncher.launch(mpm.createScreenCaptureIntent())
    }

    private fun performLogin(identifier: String, password: String, totp: String?) {
        isAuthLoading.value = true
        authError.value = null
        thread(start = true) {
            val outcome = apiClient.login(identifier, password, totp)
            runOnUiThread {
                isAuthLoading.value = false
                when (outcome) {
                    is LoginOutcome.Authenticated -> onAuthenticated(outcome.user)
                    is LoginOutcome.Requires2fa -> {
                        requires2fa.value = true
                        authError.value = outcome.message
                    }
                    is LoginOutcome.Error -> authError.value = outcome.message
                }
            }
        }
    }

    private fun performPasskeyLogin() {
        isAuthLoading.value = true
        authError.value = null
        lifecycleScope.launch {
            try {
                val optsPayload = withContext(Dispatchers.IO) { apiClient.requestPasskeyLoginOptions() }
                if (optsPayload == null) {
                    isAuthLoading.value = false
                    authError.value = "Passkey challenge unavailable from server."
                    return@launch
                }
                val challengeId = optsPayload.optString("challengeId", "")
                val reqJson = optsPayload.optJSONObject("options")?.toString() ?: optsPayload.toString()

                val credentialManager = CredentialManager.create(this@MainActivity)
                val option = GetPublicKeyCredentialOption(requestJson = reqJson)
                val request = GetCredentialRequest(listOf(option))
                val result = credentialManager.getCredential(this@MainActivity, request)
                val pkCred = result.credential as? PublicKeyCredential
                if (pkCred == null) {
                    isAuthLoading.value = false
                    authError.value = "Unsupported credential returned."
                    return@launch
                }

                val outcome = withContext(Dispatchers.IO) {
                    apiClient.verifyPasskeyLogin(challengeId, pkCred.authenticationResponseJson)
                }
                isAuthLoading.value = false
                when (outcome) {
                    is LoginOutcome.Authenticated -> onAuthenticated(outcome.user)
                    is LoginOutcome.Requires2fa -> {
                        requires2fa.value = true
                        authError.value = outcome.message
                    }
                    is LoginOutcome.Error -> authError.value = outcome.message
                }
            } catch (e: Exception) {
                isAuthLoading.value = false
                authError.value = e.message ?: "Passkey sign-in cancelled."
            }
        }
    }

    private fun performLogout() {
        stopScreenShareService()
        rtcManager.leaveRoom()
        socketService.disconnect()
        thread(start = true) {
            apiClient.clearSession()
            runOnUiThread {
                isAuthenticated.value = false
                currentUserState.value = null
                identityBundle = null
                identityFingerprintState.value = null
                servers.value = emptyList()
                dms.value = emptyList()
                channels.value = emptyList()
                messages.value = emptyList()
                activeId.value = null
                activeKind.value = null
            }
        }
    }

    private fun tryRestoreSession() {
        if (apiClient.sessionToken.isNullOrEmpty()) return
        thread(start = true) {
            val me = apiClient.fetchMe()
            if (me != null) {
                runOnUiThread { onAuthenticated(me) }
            }
        }
    }

    private fun onAuthenticated(user: AuthUser) {
        isAuthenticated.value = true
        currentUserState.value = user
        thread(start = true) {
            // Sync exact WebCrypto Account E2EE Vault BEFORE touching server keys!
            val serverVault = user.e2eeAccountVault ?: apiClient.fetchE2eeBackup()
            val synced = MeowE2EE.syncOrEnsureIdentity(
                context = this,
                userId = user.id,
                serverAccountVault = serverVault,
                expectedFingerprint = user.e2eeKeyFingerprint,
            )
            identityBundle = synced.bundle
            runOnUiThread {
                identityFingerprintState.value = synced.bundle.fingerprint
            }
            if (synced.accountVaultToUpload != null || user.e2eeKeyFingerprint != synced.bundle.fingerprint) {
                apiClient.publishE2eeKeys(
                    ecdhPubB64 = synced.bundle.ecdhPublicSpkiB64,
                    ecdsaPubB64 = synced.bundle.ecdsaPublicSpkiB64,
                    fingerprint = synced.bundle.fingerprint,
                    accountVault = synced.accountVaultToUpload,
                )
            }

            rtcManager.setIceServers(apiClient.fetchIceServers())
            apiClient.sessionToken?.let { socketService.connect(it) }

            val srvs = apiClient.fetchServers()
            val dmList = apiClient.fetchDms()
            runOnUiThread {
                servers.value = srvs
                dms.value = dmList
                // Re-decrypt currently open DM if user entered quickly before vault finished syncing
                if (activeKind.value == "dm" && messages.value.isNotEmpty()) {
                    messages.value = messages.value.map { decryptIfDm(it) }
                }
            }
        }
    }

    private fun openConversation(
        kind: String,
        id: String,
        title: String,
        subtitle: String,
        avatarUrl: String?,
    ) {
        activeKind.value = kind
        activeId.value = id
        activeTitle.value = title
        activeSubtitle.value = subtitle
        activePeerAvatarUrl.value = avatarUrl
        messages.value = emptyList()
        socketService.joinRoom(kind, id)
        thread(start = true) {
            val rawMsgs = apiClient.fetchMessages(kind, id)
            val resolved = rawMsgs.map { decryptIfDm(it) }
            runOnUiThread { messages.value = resolved }
        }
    }

    private fun sendChatMessage(kind: String, id: String, plaintext: String) {
        thread(start = true) {
            if (kind == "dm") {
                val bundle = identityBundle
                val dm = dms.value.firstOrNull { it.id == id }
                val peerPub = dm?.peer?.e2eePublicKey
                if (bundle != null && dm != null && !dm.isGroup && !peerPub.isNullOrEmpty()) {
                    val env = MeowE2EE.encryptDirectMessage(bundle, peerPub, id, plaintext)
                    apiClient.sendDmMessage(
                        dmId = id,
                        content = "",
                        isEncrypted = true,
                        ciphertext = env.ciphertext,
                        iv = env.iv,
                        signature = env.signature,
                        fingerprint = env.senderKeyFingerprint,
                    )
                    return@thread
                }
                apiClient.sendDmMessage(id, plaintext)
            } else {
                apiClient.sendChannelMessage(id, plaintext)
            }
        }
    }

    private fun decryptIfDm(msg: MessageRecord): MessageRecord {
        if (!msg.isEncrypted || msg.ciphertext.isNullOrEmpty() || msg.iv.isNullOrEmpty() || msg.dmThreadId.isNullOrEmpty()) {
            return msg.copy(displayText = msg.content)
        }
        val bundle = identityBundle ?: return msg.copy(displayText = "[Syncing E2EE key vault...]", e2eeStatus = "E2EE")
        val dm = dms.value.firstOrNull { it.id == msg.dmThreadId }
        val peerPub = dm?.peer?.e2eePublicKey
            ?: return msg.copy(displayText = msg.content.ifBlank { "[Encrypted DM]" }, e2eeStatus = "E2EE")
        return try {
            val (pt, sigOk) = MeowE2EE.decryptDirectMessage(
                identity = bundle,
                peerPubSpkiB64 = peerPub,
                dmThreadId = msg.dmThreadId,
                ciphertextB64 = msg.ciphertext,
                ivB64 = msg.iv,
                signatureB64 = msg.signature,
                authorSigningPubKey = msg.authorSigningPubKey ?: dm.peer.e2eeSigningPublicKey,
            )
            msg.copy(displayText = pt, e2eeStatus = if (sigOk) "E2EE ✓" else "E2EE")
        } catch (_: Exception) {
            msg.copy(displayText = "[Encrypted message — key mismatch]", e2eeStatus = "E2EE Locked")
        }
    }

    private fun requestPermissionsIfNeeded() {
        val needed = mutableListOf<String>()
        if (checkSelfPermission(Manifest.permission.RECORD_AUDIO) != PackageManager.PERMISSION_GRANTED) {
            needed.add(Manifest.permission.RECORD_AUDIO)
        }
        if (checkSelfPermission(Manifest.permission.CAMERA) != PackageManager.PERMISSION_GRANTED) {
            needed.add(Manifest.permission.CAMERA)
        }
        if (Build.VERSION.SDK_INT >= 33 &&
            checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED
        ) {
            needed.add(Manifest.permission.POST_NOTIFICATIONS)
        }
        if (needed.isNotEmpty()) {
            requestPermissions(needed.toTypedArray(), 4103)
        }
    }

    override fun onDestroy() {
        socketService.removeListener(socketListener)
        super.onDestroy()
    }
}

@Composable
private fun NotchBannerCard(
    banner: NotchBanner,
    onJoin: () -> Unit,
    onDismiss: () -> Unit,
) {
    Column(
        modifier = Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(20.dp))
            .background(MeowColors.Surface.copy(alpha = 0.97f))
            .border(1.dp, MeowColors.Accent.copy(alpha = 0.7f), RoundedCornerShape(20.dp))
            .padding(14.dp),
        verticalArrangement = Arrangement.spacedBy(6.dp),
    ) {
        Row(
            modifier = Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.SpaceBetween,
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Text(banner.title, color = MeowColors.TextPrimary, fontWeight = FontWeight.Bold, fontSize = 13.5.sp)
            Text(banner.badge, color = MeowColors.Accent, fontWeight = FontWeight.ExtraBold, fontSize = 11.sp)
        }
        Text(banner.body, color = MeowColors.TextSecondary, fontSize = 12.sp, maxLines = 2)
        Row(
            modifier = Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.End,
            verticalAlignment = Alignment.CenterVertically,
        ) {
            if (banner.isCall) {
                Button(
                    onClick = onJoin,
                    colors = ButtonDefaults.buttonColors(containerColor = MeowColors.Success, contentColor = MeowColors.Void),
                    shape = RoundedCornerShape(10.dp),
                    contentPadding = PaddingValues(horizontal = 14.dp, vertical = 4.dp),
                ) {
                    Text("Join", fontSize = 12.sp, fontWeight = FontWeight.Bold)
                }
                Spacer(modifier = Modifier.width(8.dp))
            }
            TextButton(onClick = onDismiss) {
                Text("Dismiss", color = MeowColors.TextSecondary, fontSize = 12.sp)
            }
        }
    }
}
