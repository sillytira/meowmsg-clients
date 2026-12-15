package com.meowmsg.app.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.*
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp

@Composable
fun VoiceStageScreen(
    roomLabel: String,
    peerCount: Int,
    muted: Boolean,
    deafened: Boolean,
    screenSharing: Boolean,
    inPipMode: Boolean,
    onToggleMute: () -> Unit,
    onToggleDeafen: () -> Unit,
    onToggleScreenShare: () -> Unit,
    onLeave: () -> Unit,
) {
    Column(
        modifier = Modifier
            .fillMaxSize()
            .background(MeowColors.Void)
            .padding(if (inPipMode) 10.dp else 18.dp),
        verticalArrangement = Arrangement.SpaceBetween,
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .background(MeowColors.Surface, RoundedCornerShape(16.dp))
                .border(
                    1.dp,
                    if (screenSharing) MeowColors.Accent else MeowColors.Border,
                    RoundedCornerShape(16.dp),
                )
                .padding(if (inPipMode) 12.dp else 20.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
        ) {
            Text(
                text = if (screenSharing) "LIVE SCREEN SHARE" else "VOICE STAGE",
                color = if (screenSharing) MeowColors.Accent else MeowColors.Success,
                fontSize = 11.sp,
                fontWeight = FontWeight.Bold,
            )
            Text(
                text = roomLabel.ifEmpty { "MeowMSG Stage" },
                color = MeowColors.TextPrimary,
                fontSize = if (inPipMode) 14.sp else 20.sp,
                fontWeight = FontWeight.Bold,
            )
            Text(
                text = "$peerCount connected peer(s) • WebRTC P2P",
                color = MeowColors.TextSecondary,
                fontSize = 12.sp,
            )
            if (screenSharing && !inPipMode) {
                Text(
                    text = "MediaProjection + AudioPlaybackCapture ForegroundService active (safe to minimize)",
                    color = MeowColors.Accent,
                    fontSize = 11.sp,
                )
            }
        }

        if (!inPipMode) {
            Column(
                modifier = Modifier.fillMaxWidth(),
                verticalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                ) {
                    Button(
                        onClick = onToggleMute,
                        colors = ButtonDefaults.buttonColors(
                            containerColor = if (muted) MeowColors.Danger else MeowColors.Elevated,
                            contentColor = if (muted) MeowColors.Void else MeowColors.TextPrimary,
                        ),
                        shape = RoundedCornerShape(12.dp),
                        modifier = Modifier.weight(1f).height(48.dp),
                    ) {
                        Text(if (muted) "Unmute" else "Mute Mic", fontWeight = FontWeight.Bold)
                    }

                    Button(
                        onClick = onToggleDeafen,
                        colors = ButtonDefaults.buttonColors(
                            containerColor = if (deafened) MeowColors.Danger else MeowColors.Elevated,
                            contentColor = if (deafened) MeowColors.Void else MeowColors.TextPrimary,
                        ),
                        shape = RoundedCornerShape(12.dp),
                        modifier = Modifier.weight(1f).height(48.dp),
                    ) {
                        Text(if (deafened) "Undeafen" else "Deafen", fontWeight = FontWeight.Bold)
                    }
                }

                Button(
                    onClick = onToggleScreenShare,
                    colors = ButtonDefaults.buttonColors(
                        containerColor = if (screenSharing) MeowColors.Danger else MeowColors.Accent,
                        contentColor = MeowColors.Void,
                    ),
                    shape = RoundedCornerShape(12.dp),
                    modifier = Modifier.fillMaxWidth().height(50.dp),
                ) {
                    Text(
                        if (screenSharing) "Stop Screen Share" else "Share Screen + Internal Audio",
                        fontWeight = FontWeight.Bold,
                    )
                }

                OutlinedButton(
                    onClick = onLeave,
                    shape = RoundedCornerShape(12.dp),
                    modifier = Modifier.fillMaxWidth().height(46.dp),
                ) {
                    Text("Disconnect Stage", color = MeowColors.Danger, fontWeight = FontWeight.Bold)
                }
            }
        }
    }
}
