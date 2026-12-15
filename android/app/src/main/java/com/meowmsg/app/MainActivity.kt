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
import androidx.activity.compose.setContent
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
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.core.content.ContextCompat
import com.meowmsg.app.crypto.MeowE2EE
import com.meowmsg.app.crypto.StoredIdentityBundle
import com.meowmsg.app.model.*
import com.meowmsg.app.net.LoginOutcome
import com.meowmsg.app.net.MeowApiClient
import com.meowmsg.app.net.MeowSocketService
import com.meowmsg.app.rtc.MeowScreenShareService
import com.meowmsg.app.rtc.MeowWebRtcManager
import com.meowmsg.app.ui.*
import org.json.JSONObject
import kotlin.concurrent.thread

class MainActivity : ComponentActivity() {

    private lateinit var apiClient: MeowApiClient
    private lateinit var socketService: MeowSocketService
    private lateinit var rtcManager: MeowWebRtcManager

    private val isAuthenticated = mutableStateOf(false)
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
    private val messages = mutableStateOf<List<MessageRecord>>(emptyList())

    private val inVoiceStage = mutableStateOf(false)
    private val voiceLabel = mutableStateOf("")
    private val voicePeerCount = mutableStateOf(0)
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
                    messages.value = messages.value + resolved
                } else if (!resolved.dmThreadId.isNullOrEmpty() && resolved.authorId != apiClient.currentUser?.id) {
                    notchBanner.value = NotchBanner(
                        title = resolved.authorDisplayName,
                        body = resolved.displayText,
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

        apiClient = MeowApiClient(this)
        socketService = MeowSocketService()
        rtcManager = MeowWebRtcManager(this, socketService)
        MeowScreenShareService.activeRtcManager = rtcManager
        socketService.addListener(socketListener)

        rtcManager.onStateChanged = {
            runOnUiThread {
                inVoiceStage.value = rtcManager.activeRoomId != null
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
                            )
                        }
                        inVoiceStage.value -> {
                            VoiceStageScreen(
                                roomLabel = voiceLabel.value,
                                peerCount = voicePeerCount.value,
                                muted = voiceMuted.value,
                                deafened = voiceDeafened.value,
                                screenSharing = voiceScreenSharing.value,
                                inPipMode = inPipMode.value,
                                onToggleMute = { rtcManager.setMuted(!rtcManager.muted) },
                                onToggleDeafen = { rtcManager.setDeafened(!rtcManager.deafened) },
                                onToggleScreenShare = {
                                    if (rtcManager.screenSharing) {
                                        startService(
                                            Intent(this@MainActivity, MeowScreenShareService::class.java).apply {
                                                action = MeowScreenShareService.ACTION_STOP_SHARE
                                            },
                                        )
                                    } else {
                                        launchScreenSharePrompt()
                                    }
                                },
                                onLeave = {
                                    startService(
                                        Intent(this@MainActivity, MeowScreenShareService::class.java).apply {
                                            action = MeowScreenShareService.ACTION_STOP_SHARE
                                        },
                                    )
                                    rtcManager.leaveRoom()
                                },
                            )
                        }
                        activeId.value != null -> {
                            ChatScreen(
                                title = activeTitle.value,
                                isDm = activeKind.value == "dm",
                                messages = messages.value,
                                onBack = {
                                    activeId.value = null
                                    activeKind.value = null
                                },
                                onJoinVoice = {
                                    val k = activeKind.value ?: return@ChatScreen
                                    val id = activeId.value ?: return@ChatScreen
                                    rtcManager.joinRoom("$k:$id", k, id, activeTitle.value)
                                },
                                onSendMessage = { text ->
                                    val k = activeKind.value ?: return@ChatScreen
                                    val id = activeId.value ?: return@ChatScreen
                                    sendChatMessage(k, id, text)
                                },
                            )
                        }
                        else -> {
                            ServerShellScreen(
                                servers = servers.value,
                                selectedServerId = selectedServerId.value,
                                dms = dms.value,
                                channels = channels.value,
                                onSelectDms = { selectedServerId.value = null },
                                onSelectServer = { srv ->
                                    selectedServerId.value = srv.id
                                    thread(start = true) {
                                        val chs = apiClient.fetchServerChannels(srv.id)
                                        runOnUiThread { channels.value = chs }
                                    }
                                },
                                onOpenDm = { dm -> openConversation("dm", dm.id, "@ ${dm.name}") },
                                onOpenChannel = { ch ->
                                    if (ch.type == "voice") {
                                        rtcManager.joinRoom("channel:${ch.id}", "channel", ch.id, ch.name)
                                    } else {
                                        openConversation("channel", ch.id, "# ${ch.name}")
                                    }
                                },
                            )
                        }
                    }

                    // Top Notification Notch Overlay
                    val banner = notchBanner.value
                    AnimatedVisibility(
                        visible = banner != null && !inPipMode.value,
                        enter = expandVertically(spring(dampingRatio = Spring.DampingRatioMediumBouncy)) + fadeIn(),
                        exit = shrinkVertically() + fadeOut(),
                        modifier = Modifier
                            .align(Alignment.TopCenter)
                            .padding(top = 8.dp, start = 16.dp, end = 16.dp),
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
        thread(start = true) {
            val id = MeowE2EE.ensureLocalIdentity(this, user.id)
            identityBundle = id
            apiClient.publishE2eeKeys(id.ecdhPublicSpkiB64, id.ecdsaPublicSpkiB64, id.fingerprint)
            rtcManager.setIceServers(apiClient.fetchIceServers())
            apiClient.sessionToken?.let { socketService.connect(it) }

            val srvs = apiClient.fetchServers()
            val dmList = apiClient.fetchDms()
            runOnUiThread {
                servers.value = srvs
                dms.value = dmList
            }
        }
    }

    private fun openConversation(kind: String, id: String, title: String) {
        activeKind.value = kind
        activeId.value = id
        activeTitle.value = title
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
                if (bundle != null && !dm?.isGroup!! && !peerPub.isNullOrEmpty()) {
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
        val bundle = identityBundle ?: return msg.copy(displayText = "[Encrypted]")
        val dm = dms.value.firstOrNull { it.id == msg.dmThreadId }
        val peerPub = dm?.peer?.e2eePublicKey ?: return msg.copy(displayText = "[Encrypted]")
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
            msg.copy(displayText = pt, e2eeStatus = if (sigOk) "E2EE Verified" else "E2EE")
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
            .background(MeowColors.Surface.copy(alpha = 0.96f), RoundedCornerShape(18.dp))
            .border(1.dp, MeowColors.Accent.copy(alpha = 0.7f), RoundedCornerShape(18.dp))
            .padding(14.dp),
        verticalArrangement = Arrangement.spacedBy(6.dp),
    ) {
        Row(
            modifier = Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.SpaceBetween,
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Text(banner.title, color = MeowColors.TextPrimary, fontWeight = FontWeight.Bold, fontSize = 13.sp)
            Text(banner.badge, color = MeowColors.Accent, fontWeight = FontWeight.Bold, fontSize = 11.sp)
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
