package com.meowmsg.app.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.ArrowBack
import androidx.compose.material.icons.rounded.CallEnd
import androidx.compose.material.icons.rounded.Headset
import androidx.compose.material.icons.rounded.HeadsetOff
import androidx.compose.material.icons.rounded.Mic
import androidx.compose.material.icons.rounded.MicOff
import androidx.compose.material.icons.rounded.ScreenShare
import androidx.compose.material.icons.rounded.StopScreenShare
import androidx.compose.material3.*
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.meowmsg.app.model.VoiceParticipant

@Composable
fun VoiceStageScreen(
    roomLabel: String,
    participants: List<VoiceParticipant>,
    peerCount: Int,
    muted: Boolean,
    deafened: Boolean,
    screenSharing: Boolean,
    inPipMode: Boolean,
    onMinimizeToChat: () -> Unit,
    onToggleMute: () -> Unit,
    onToggleDeafen: () -> Unit,
    onToggleScreenShare: () -> Unit,
    onLeave: () -> Unit,
) {
    if (inPipMode) {
        Column(
            modifier = Modifier
                .fillMaxSize()
                .background(MeowColors.Void)
                .padding(10.dp),
            verticalArrangement = Arrangement.Center,
            horizontalAlignment = Alignment.CenterHorizontally,
        ) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                Box(
                    modifier = Modifier
                        .size(8.dp)
                        .clip(CircleShape)
                        .background(if (screenSharing) MeowColors.Accent else MeowColors.Success),
                )
                Text(
                    text = if (screenSharing) "MeowMSG Live" else roomLabel.ifEmpty { "Voice" },
                    color = MeowColors.TextPrimary,
                    fontSize = 13.sp,
                    fontWeight = FontWeight.Bold,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }
            Spacer(modifier = Modifier.height(6.dp))
            VoiceWaveformBars(active = !muted)
        }
        return
    }

    Column(
        modifier = Modifier
            .fillMaxSize()
            .background(
                Brush.verticalGradient(
                    colors = listOf(Color(0xFF17131B), MeowColors.Void, MeowColors.Void),
                ),
            )
            .statusBarsPadding()
            .navigationBarsPadding(),
        verticalArrangement = Arrangement.SpaceBetween,
    ) {
        Column {
            // Top Bar
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(horizontal = 12.dp, vertical = 10.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                IconButton(onClick = onMinimizeToChat) {
                    Icon(
                        imageVector = Icons.AutoMirrored.Rounded.ArrowBack,
                        contentDescription = "Back to Chat",
                        tint = MeowColors.TextPrimary,
                    )
                }
                Column(modifier = Modifier.weight(1f)) {
                    Text(
                        text = roomLabel.ifEmpty { "Voice & Broadcast Stage" },
                        color = MeowColors.TextPrimary,
                        fontWeight = FontWeight.ExtraBold,
                        fontSize = 17.sp,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                    Text(
                        text = "${participants.size.coerceAtLeast(peerCount + 1)} connected • WebRTC P2P",
                        color = MeowColors.Success,
                        fontSize = 11.5.sp,
                        fontWeight = FontWeight.SemiBold,
                    )
                }
                Box(
                    modifier = Modifier
                        .clip(RoundedCornerShape(999.dp))
                        .background(if (screenSharing) MeowColors.AccentSoft else MeowColors.SuccessSoft)
                        .padding(horizontal = 10.dp, vertical = 5.dp),
                ) {
                    Text(
                        text = if (screenSharing) "LIVE 1080p" else "VOICE",
                        color = if (screenSharing) MeowColors.Accent else MeowColors.Success,
                        fontSize = 11.sp,
                        fontWeight = FontWeight.ExtraBold,
                    )
                }
            }

            if (screenSharing) {
                BroadcastStripBanner()
            }
        }

        // Participant Grid with Glowing Speaking Rings & Waveforms
        LazyVerticalGrid(
            columns = GridCells.Fixed(2),
            modifier = Modifier
                .weight(1f)
                .fillMaxWidth()
                .padding(16.dp),
            horizontalArrangement = Arrangement.spacedBy(12.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            items(participants, key = { it.socketId.ifEmpty { it.userId } }) { p ->
                Column(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clip(RoundedCornerShape(20.dp))
                        .background(MeowColors.Surface)
                        .border(
                            1.dp,
                            if (p.speaking || p.screenSharing) MeowColors.Accent.copy(alpha = 0.7f) else MeowColors.Border,
                            RoundedCornerShape(20.dp),
                        )
                        .padding(16.dp),
                    horizontalAlignment = Alignment.CenterHorizontally,
                    verticalArrangement = Arrangement.spacedBy(10.dp),
                ) {
                    MeowAvatar(
                        name = p.displayName,
                        avatarUrl = p.avatarUrl,
                        size = 64.dp,
                        speaking = p.speaking || p.screenSharing,
                    )
                    Text(
                        text = p.displayName,
                        color = MeowColors.TextPrimary,
                        fontWeight = FontWeight.Bold,
                        fontSize = 14.sp,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                    VoiceWaveformBars(active = !p.muted)
                    if (p.screenSharing) {
                        Text(
                            text = "SHARING SCREEN",
                            color = MeowColors.Void,
                            fontSize = 10.sp,
                            fontWeight = FontWeight.ExtraBold,
                            modifier = Modifier
                                .clip(RoundedCornerShape(999.dp))
                                .background(MeowColors.Accent)
                                .padding(horizontal = 8.dp, vertical = 2.dp),
                        )
                    }
                }
            }
        }

        // Bottom Floating Pill Control Capsule
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 18.dp, vertical = 16.dp)
                .clip(RoundedCornerShape(28.dp))
                .background(MeowColors.Surface)
                .border(1.dp, MeowColors.Border, RoundedCornerShape(28.dp))
                .padding(horizontal = 14.dp, vertical = 12.dp),
            horizontalArrangement = Arrangement.SpaceEvenly,
            verticalAlignment = Alignment.CenterVertically,
        ) {
            StageCircleButton(
                icon = if (muted) Icons.Rounded.MicOff else Icons.Rounded.Mic,
                label = if (muted) "Unmute" else "Mic",
                container = if (muted) MeowColors.Danger else MeowColors.Elevated,
                tint = if (muted) MeowColors.Void else MeowColors.TextPrimary,
                onClick = onToggleMute,
            )
            StageCircleButton(
                icon = if (deafened) Icons.Rounded.HeadsetOff else Icons.Rounded.Headset,
                label = if (deafened) "Undeaf" else "Deafen",
                container = if (deafened) MeowColors.Danger else MeowColors.Elevated,
                tint = if (deafened) MeowColors.Void else MeowColors.TextPrimary,
                onClick = onToggleDeafen,
            )
            StageCircleButton(
                icon = if (screenSharing) Icons.Rounded.StopScreenShare else Icons.Rounded.ScreenShare,
                label = if (screenSharing) "Stop" else "Share",
                container = if (screenSharing) MeowColors.Accent else MeowColors.AccentSoft,
                tint = if (screenSharing) MeowColors.Void else MeowColors.Accent,
                onClick = onToggleScreenShare,
            )
            StageCircleButton(
                icon = Icons.Rounded.CallEnd,
                label = "Leave",
                container = MeowColors.Danger,
                tint = MeowColors.Void,
                onClick = onLeave,
            )
        }
    }
}

@Composable
private fun StageCircleButton(
    icon: ImageVector,
    label: String,
    container: Color,
    tint: Color,
    onClick: () -> Unit,
) {
    Column(
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(4.dp),
    ) {
        Box(
            modifier = Modifier
                .size(52.dp)
                .clip(CircleShape)
                .background(container)
                .clickable(onClick = onClick),
            contentAlignment = Alignment.Center,
        ) {
            Icon(icon, contentDescription = label, tint = tint, modifier = Modifier.size(23.dp))
        }
        Text(
            text = label,
            color = MeowColors.TextSecondary,
            fontSize = 11.sp,
            fontWeight = FontWeight.SemiBold,
        )
    }
}
