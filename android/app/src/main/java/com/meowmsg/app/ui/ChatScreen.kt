package com.meowmsg.app.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.ArrowBack
import androidx.compose.material.icons.automirrored.rounded.Send
import androidx.compose.material.icons.rounded.AttachFile
import androidx.compose.material.icons.rounded.Call
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material.icons.rounded.Lock
import androidx.compose.material.icons.rounded.Mic
import androidx.compose.material.icons.rounded.MicOff
import androidx.compose.material.icons.rounded.ScreenShare
import androidx.compose.material.icons.rounded.Search
import androidx.compose.material.icons.rounded.StopScreenShare
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import coil.compose.AsyncImage
import com.meowmsg.app.model.MessageRecord
import com.meowmsg.app.model.VoiceParticipant

@Composable
fun ChatScreen(
    title: String,
    subtitle: String,
    peerAvatarUrl: String?,
    isDm: Boolean,
    messages: List<MessageRecord>,
    inVoice: Boolean,
    voiceLabel: String,
    voiceParticipants: List<VoiceParticipant>,
    muted: Boolean,
    screenSharing: Boolean,
    onBack: () -> Unit,
    onJoinOrToggleMic: () -> Unit,
    onToggleScreenShare: () -> Unit,
    onOpenVoiceStage: () -> Unit,
    onSendMessage: (String) -> Unit,
) {
    var draft by remember { mutableStateOf("") }
    var searchOpen by remember { mutableStateOf(false) }
    var searchQuery by remember { mutableStateOf("") }
    var lightboxUrl by remember { mutableStateOf<String?>(null) }

    val listState = rememberLazyListState()
    val filteredMessages = remember(messages, searchQuery) {
        if (searchQuery.isBlank()) messages
        else messages.filter {
            it.displayText.contains(searchQuery, ignoreCase = true) ||
                it.authorDisplayName.contains(searchQuery, ignoreCase = true)
        }
    }

    LaunchedEffect(filteredMessages.size) {
        if (filteredMessages.isNotEmpty()) {
            listState.animateScrollToItem(filteredMessages.lastIndex)
        }
    }

    Box(
        modifier = Modifier
            .fillMaxSize()
            .background(MeowColors.Void)
            .statusBarsPadding()
            .navigationBarsPadding()
            .imePadding(),
    ) {
        Column(modifier = Modifier.fillMaxSize()) {
            // Showcase Top App Bar
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .background(MeowColors.Void)
                    .padding(horizontal = 10.dp, vertical = 10.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                IconButton(onClick = onBack) {
                    Icon(
                        imageVector = Icons.AutoMirrored.Rounded.ArrowBack,
                        contentDescription = "Back",
                        tint = MeowColors.TextPrimary,
                    )
                }

                if (isDm) {
                    MeowAvatar(
                        name = title.removePrefix("@ ").trim(),
                        avatarUrl = peerAvatarUrl,
                        size = 38.dp,
                    )
                } else {
                    MeowCatBadge(size = 36.dp)
                }

                Column(modifier = Modifier.weight(1f)) {
                    Text(
                        text = title,
                        color = MeowColors.TextPrimary,
                        fontWeight = FontWeight.ExtraBold,
                        fontSize = 16.sp,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(4.dp),
                    ) {
                        if (isDm) {
                            Icon(
                                imageVector = Icons.Rounded.Lock,
                                contentDescription = null,
                                tint = MeowColors.Success,
                                modifier = Modifier.size(11.dp),
                            )
                        }
                        Text(
                            text = if (isDm) "E2EE Verified • P-256" else subtitle.ifBlank { "MeowMSG" },
                            color = if (isDm) MeowColors.Success else MeowColors.TextSecondary,
                            fontSize = 11.sp,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                    }
                }

                IconButton(onClick = {
                    searchOpen = !searchOpen
                    if (!searchOpen) searchQuery = ""
                }) {
                    Icon(
                        imageVector = if (searchOpen) Icons.Rounded.Close else Icons.Rounded.Search,
                        contentDescription = "Search",
                        tint = MeowColors.TextPrimary,
                    )
                }

                IconButton(
                    onClick = {
                        if (inVoice) onOpenVoiceStage() else onJoinOrToggleMic()
                    },
                ) {
                    Icon(
                        imageVector = Icons.Rounded.Call,
                        contentDescription = "Voice Call",
                        tint = if (inVoice) MeowColors.Success else MeowColors.Accent,
                    )
                }
            }

            // Warm Amber Broadcast Strip (exact showcase style)
            if (screenSharing) {
                BroadcastStripBanner(modifier = Modifier.clickable { onOpenVoiceStage() })
            }

            if (searchOpen) {
                OutlinedTextField(
                    value = searchQuery,
                    onValueChange = { searchQuery = it },
                    placeholder = { Text("Filter messages...") },
                    singleLine = true,
                    shape = RoundedCornerShape(14.dp),
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(horizontal = 14.dp, vertical = 6.dp),
                )
            }

            // Messages + Inline Voice & Broadcast Stage Card
            Box(modifier = Modifier.weight(1f).fillMaxWidth()) {
                LazyColumn(
                    state = listState,
                    modifier = Modifier
                        .fillMaxSize()
                        .padding(horizontal = 14.dp),
                    contentPadding = PaddingValues(top = 10.dp, bottom = 120.dp),
                    verticalArrangement = Arrangement.spacedBy(12.dp),
                ) {
                    if (inVoice || voiceParticipants.isNotEmpty()) {
                        item(key = "inline_voice_stage") {
                            VoiceStageInlineCard(
                                roomLabel = voiceLabel.ifBlank { title },
                                participants = voiceParticipants,
                                isConnected = inVoice,
                                isScreenSharing = screenSharing,
                                onOpenStage = onOpenVoiceStage,
                                modifier = Modifier.clickable { onOpenVoiceStage() },
                            )
                        }
                    }

                    items(filteredMessages, key = { it.id }) { msg ->
                        ChatMessageRow(
                            msg = msg,
                            onImageClick = { url -> lightboxUrl = url },
                        )
                    }
                }

                // Showcase Floating Warm Amber Action Buttons (Mic + Screen Share)
                Column(
                    modifier = Modifier
                        .align(Alignment.BottomEnd)
                        .padding(end = 14.dp, bottom = 14.dp),
                    verticalArrangement = Arrangement.spacedBy(10.dp),
                ) {
                    Box(
                        modifier = Modifier
                            .size(50.dp)
                            .shadow(10.dp, RoundedCornerShape(16.dp), ambientColor = MeowColors.Accent, spotColor = MeowColors.Accent)
                            .clip(RoundedCornerShape(16.dp))
                            .background(if (inVoice && muted) MeowColors.Danger else MeowColors.Accent)
                            .clickable { onJoinOrToggleMic() },
                        contentAlignment = Alignment.Center,
                    ) {
                        Icon(
                            imageVector = if (inVoice && muted) Icons.Rounded.MicOff else Icons.Rounded.Mic,
                            contentDescription = "Voice Mic",
                            tint = MeowColors.Void,
                            modifier = Modifier.size(24.dp),
                        )
                    }

                    Box(
                        modifier = Modifier
                            .size(50.dp)
                            .shadow(10.dp, RoundedCornerShape(16.dp), ambientColor = MeowColors.Accent, spotColor = MeowColors.Accent)
                            .clip(RoundedCornerShape(16.dp))
                            .background(if (screenSharing) MeowColors.Danger else MeowColors.Accent)
                            .clickable { onToggleScreenShare() },
                        contentAlignment = Alignment.Center,
                    ) {
                        Icon(
                            imageVector = if (screenSharing) Icons.Rounded.StopScreenShare else Icons.Rounded.ScreenShare,
                            contentDescription = "Share Screen",
                            tint = MeowColors.Void,
                            modifier = Modifier.size(24.dp),
                        )
                    }
                }
            }

            // Showcase Pill Composer Bar
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .background(MeowColors.Void)
                    .padding(horizontal = 12.dp, vertical = 10.dp)
                    .clip(RoundedCornerShape(26.dp))
                    .background(MeowColors.Surface)
                    .border(1.dp, MeowColors.Border, RoundedCornerShape(26.dp))
                    .padding(horizontal = 8.dp, vertical = 4.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(4.dp),
            ) {
                Icon(
                    imageVector = Icons.Rounded.AttachFile,
                    contentDescription = "Attachments",
                    tint = MeowColors.TextSecondary,
                    modifier = Modifier.padding(start = 8.dp).size(20.dp),
                )
                TextField(
                    value = draft,
                    onValueChange = { draft = it },
                    placeholder = {
                        Text(
                            text = if (isDm) "Message $title..." else "Message $title",
                            color = MeowColors.TextMuted,
                            fontSize = 14.sp,
                        )
                    },
                    singleLine = true,
                    colors = TextFieldDefaults.colors(
                        focusedContainerColor = Color.Transparent,
                        unfocusedContainerColor = Color.Transparent,
                        focusedIndicatorColor = Color.Transparent,
                        unfocusedIndicatorColor = Color.Transparent,
                        focusedTextColor = MeowColors.TextPrimary,
                        unfocusedTextColor = MeowColors.TextPrimary,
                        cursorColor = MeowColors.Accent,
                    ),
                    modifier = Modifier.weight(1f),
                )
                IconButton(
                    onClick = {
                        val clean = draft.trim()
                        if (clean.isNotEmpty()) {
                            draft = ""
                            onSendMessage(clean)
                        }
                    },
                    modifier = Modifier
                        .size(40.dp)
                        .clip(CircleShape)
                        .background(if (draft.isNotBlank()) MeowColors.Accent else MeowColors.Elevated),
                ) {
                    Icon(
                        imageVector = Icons.AutoMirrored.Rounded.Send,
                        contentDescription = "Send",
                        tint = if (draft.isNotBlank()) MeowColors.Void else MeowColors.TextMuted,
                        modifier = Modifier.size(18.dp),
                    )
                }
            }
        }

        // Image Attachment Fullscreen Lightbox
        if (lightboxUrl != null) {
            Box(
                modifier = Modifier
                    .fillMaxSize()
                    .background(Color.Black.copy(alpha = 0.92f))
                    .clickable { lightboxUrl = null }
                    .padding(16.dp),
                contentAlignment = Alignment.Center,
            ) {
                AsyncImage(
                    model = lightboxUrl,
                    contentDescription = "Image Preview",
                    contentScale = ContentScale.Fit,
                    modifier = Modifier.fillMaxWidth().clip(RoundedCornerShape(14.dp)),
                )
                IconButton(
                    onClick = { lightboxUrl = null },
                    modifier = Modifier
                        .align(Alignment.TopEnd)
                        .clip(CircleShape)
                        .background(MeowColors.Surface),
                ) {
                    Icon(Icons.Rounded.Close, contentDescription = "Close", tint = MeowColors.TextPrimary)
                }
            }
        }
    }
}

@Composable
private fun ChatMessageRow(
    msg: MessageRecord,
    onImageClick: (String) -> Unit,
) {
    Row(
        modifier = Modifier.fillMaxWidth(),
        horizontalArrangement = Arrangement.spacedBy(10.dp),
        verticalAlignment = Alignment.Top,
    ) {
        MeowAvatar(
            name = msg.authorDisplayName,
            avatarUrl = msg.authorAvatarUrl,
            size = 38.dp,
        )

        Column(
            modifier = Modifier.weight(1f),
            verticalArrangement = Arrangement.spacedBy(4.dp),
        ) {
            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(6.dp),
            ) {
                Text(
                    text = msg.authorDisplayName,
                    color = MeowColors.TextPrimary,
                    fontWeight = FontWeight.Bold,
                    fontSize = 13.5.sp,
                )
                if (msg.e2eeStatus.isNotEmpty()) {
                    val locked = msg.e2eeStatus.contains("Locked", ignoreCase = true)
                    Text(
                        text = msg.e2eeStatus,
                        color = if (locked) MeowColors.Danger else MeowColors.Success,
                        fontSize = 10.sp,
                        fontWeight = FontWeight.SemiBold,
                    )
                }
                val ts = formatShortTime(msg.createdAt)
                if (ts.isNotEmpty()) {
                    Text(
                        text = ts,
                        color = MeowColors.TextMuted,
                        fontSize = 10.5.sp,
                    )
                }
            }

            if (!msg.replyPreviewAuthor.isNullOrBlank()) {
                Text(
                    text = "↳ ${msg.replyPreviewAuthor}: ${msg.replyPreviewContent ?: "Message"}",
                    color = MeowColors.TextSecondary,
                    fontSize = 11.sp,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier
                        .clip(RoundedCornerShape(8.dp))
                        .background(MeowColors.Elevated)
                        .padding(horizontal = 8.dp, vertical = 3.dp),
                )
            }

            if (msg.displayText.isNotBlank()) {
                Box(
                    modifier = Modifier
                        .clip(RoundedCornerShape(14.dp))
                        .background(MeowColors.Bubble)
                        .border(1.dp, MeowColors.BorderSubtle, RoundedCornerShape(14.dp))
                        .padding(horizontal = 12.dp, vertical = 9.dp),
                ) {
                    Text(
                        text = msg.displayText,
                        color = MeowColors.TextPrimary,
                        fontSize = 14.sp,
                        lineHeight = 19.sp,
                    )
                }
            }

            if (msg.attachments.isNotEmpty()) {
                Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                    msg.attachments.forEach { att ->
                        if (att.isImage) {
                            AsyncImage(
                                model = att.url,
                                contentDescription = att.filename,
                                contentScale = ContentScale.Crop,
                                modifier = Modifier
                                    .fillMaxWidth(0.82f)
                                    .heightIn(min = 120.dp, max = 230.dp)
                                    .clip(RoundedCornerShape(14.dp))
                                    .border(1.dp, MeowColors.Border, RoundedCornerShape(14.dp))
                                    .clickable { onImageClick(att.url) },
                            )
                        } else {
                            Row(
                                modifier = Modifier
                                    .clip(RoundedCornerShape(12.dp))
                                    .background(MeowColors.Elevated)
                                    .border(1.dp, MeowColors.Border, RoundedCornerShape(12.dp))
                                    .padding(horizontal = 10.dp, vertical = 8.dp),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(8.dp),
                            ) {
                                Icon(
                                    imageVector = Icons.Rounded.AttachFile,
                                    contentDescription = null,
                                    tint = MeowColors.Accent,
                                    modifier = Modifier.size(16.dp),
                                )
                                Text(
                                    text = att.filename,
                                    color = MeowColors.TextPrimary,
                                    fontSize = 12.5.sp,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                )
                            }
                        }
                    }
                }
            } else if (msg.displayText.isBlank()) {
                Text(
                    text = "[Media / System event]",
                    color = MeowColors.TextMuted,
                    fontSize = 12.sp,
                )
            }
        }
    }
}
