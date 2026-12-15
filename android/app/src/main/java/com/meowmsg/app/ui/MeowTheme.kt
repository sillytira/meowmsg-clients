package com.meowmsg.app.ui

import androidx.compose.animation.core.FastOutSlowInEasing
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.GraphicEq
import androidx.compose.material.icons.rounded.Pets
import androidx.compose.material.icons.rounded.Sensors
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.darkColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import coil.compose.AsyncImage
import com.meowmsg.app.model.VoiceParticipant
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import kotlin.math.abs

object MeowColors {
    val Void = Color(0xFF0B0C10)
    val Surface = Color(0xFF14151B)
    val Elevated = Color(0xFF1D1F28)
    val Bubble = Color(0xFF1A1C24)
    val Border = Color(0xFF282B37)
    val BorderSubtle = Color(0xFF1F222C)
    val Accent = Color(0xFFFFB067)
    val AccentDeep = Color(0xFFE99345)
    val AccentSoft = Color(0x28FFB067)
    val TextPrimary = Color(0xFFF5F5F7)
    val TextSecondary = Color(0xFF9C9DA9)
    val TextMuted = Color(0xFF6B6D7A)
    val Success = Color(0xFF34D399)
    val SuccessSoft = Color(0x2234D399)
    val Danger = Color(0xFFF87171)
    val DangerSoft = Color(0x26F87171)
}

private val MeowDarkScheme = darkColorScheme(
    primary = MeowColors.Accent,
    onPrimary = MeowColors.Void,
    secondary = MeowColors.Success,
    onSecondary = MeowColors.Void,
    background = MeowColors.Void,
    onBackground = MeowColors.TextPrimary,
    surface = MeowColors.Surface,
    onSurface = MeowColors.TextPrimary,
    surfaceVariant = MeowColors.Elevated,
    onSurfaceVariant = MeowColors.TextSecondary,
    outline = MeowColors.Border,
    error = MeowColors.Danger,
)

@Composable
fun MeowTheme(content: @Composable () -> Unit) {
    MaterialTheme(
        colorScheme = MeowDarkScheme,
        content = content,
    )
}

private val AvatarGradients = listOf(
    listOf(Color(0xFFFFB067), Color(0xFFD97736)),
    listOf(Color(0xFF60A5FA), Color(0xFF2563EB)),
    listOf(Color(0xFFA78BFA), Color(0xFF7C3AED)),
    listOf(Color(0xFF34D399), Color(0xFF059669)),
    listOf(Color(0xFFF472B6), Color(0xFFDB2777)),
)

@Composable
fun MeowCatBadge(size: Dp = 36.dp) {
    Box(
        modifier = Modifier
            .size(size)
            .clip(RoundedCornerShape(size * 0.32f))
            .background(
                Brush.linearGradient(
                    colors = listOf(MeowColors.Accent, MeowColors.AccentDeep),
                ),
            ),
        contentAlignment = Alignment.Center,
    ) {
        Icon(
            imageVector = Icons.Rounded.Pets,
            contentDescription = "MeowMSG",
            tint = MeowColors.Void,
            modifier = Modifier.size(size * 0.56f),
        )
    }
}

@Composable
fun MeowAvatar(
    name: String,
    avatarUrl: String?,
    size: Dp = 40.dp,
    presence: String? = null,
    speaking: Boolean = false,
    cornerRadius: Dp? = null,
) {
    val shape = if (cornerRadius != null) RoundedCornerShape(cornerRadius) else CircleShape
    val palette = AvatarGradients[abs(name.hashCode()) % AvatarGradients.size]
    val initials = name
        .trim()
        .split(" ")
        .filter { it.isNotEmpty() }
        .take(2)
        .joinToString("") { it.first().uppercase() }
        .ifEmpty { "?" }

    Box(modifier = Modifier.size(size + if (speaking) 6.dp else 0.dp), contentAlignment = Alignment.Center) {
        Box(
            modifier = Modifier
                .size(size)
                .then(
                    if (speaking) {
                        Modifier
                            .shadow(10.dp, shape, ambientColor = MeowColors.Accent, spotColor = MeowColors.Accent)
                            .border(2.5.dp, MeowColors.Accent, shape)
                    } else {
                        Modifier.border(1.dp, Color.White.copy(alpha = 0.08f), shape)
                    },
                )
                .clip(shape)
                .background(Brush.linearGradient(palette)),
            contentAlignment = Alignment.Center,
        ) {
            Text(
                text = initials,
                color = Color.White,
                fontWeight = FontWeight.Bold,
                fontSize = (size.value * 0.34f).sp,
            )
            if (!avatarUrl.isNullOrBlank()) {
                AsyncImage(
                    model = avatarUrl,
                    contentDescription = name,
                    contentScale = ContentScale.Crop,
                    modifier = Modifier.fillMaxSize(),
                )
            }
        }

        if (!presence.isNullOrBlank()) {
            val dotColor = when (presence.lowercase()) {
                "online" -> MeowColors.Success
                "idle" -> MeowColors.Accent
                "dnd" -> MeowColors.Danger
                else -> MeowColors.TextMuted
            }
            Box(
                modifier = Modifier
                    .align(Alignment.BottomEnd)
                    .size(12.dp)
                    .clip(CircleShape)
                    .background(MeowColors.Surface)
                    .padding(2.dp)
                    .clip(CircleShape)
                    .background(dotColor),
            )
        }
    }
}

@Composable
fun VoiceWaveformBars(
    active: Boolean,
    barColor: Color = MeowColors.Accent,
    modifier: Modifier = Modifier,
) {
    val transition = rememberInfiniteTransition(label = "waveform")
    val p1 by transition.animateFloat(
        initialValue = 0.25f,
        targetValue = 1f,
        animationSpec = infiniteRepeatable(tween(420, easing = FastOutSlowInEasing), RepeatMode.Reverse),
        label = "b1",
    )
    val p2 by transition.animateFloat(
        initialValue = 0.9f,
        targetValue = 0.2f,
        animationSpec = infiniteRepeatable(tween(520, easing = FastOutSlowInEasing), RepeatMode.Reverse),
        label = "b2",
    )
    val p3 by transition.animateFloat(
        initialValue = 0.35f,
        targetValue = 0.95f,
        animationSpec = infiniteRepeatable(tween(360, easing = FastOutSlowInEasing), RepeatMode.Reverse),
        label = "b3",
    )
    val heights = if (active) {
        listOf(p1 * 0.6f, p2, p3, p1, p2 * 0.7f, p3 * 0.85f, p1 * 0.5f)
    } else {
        listOf(0.22f, 0.32f, 0.26f, 0.4f, 0.26f, 0.32f, 0.22f)
    }

    Row(
        modifier = modifier.height(14.dp),
        horizontalArrangement = Arrangement.spacedBy(2.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        heights.forEach { frac ->
            Box(
                modifier = Modifier
                    .width(2.5.dp)
                    .fillMaxHeight(frac.coerceIn(0.18f, 1f))
                    .clip(RoundedCornerShape(2.dp))
                    .background(if (active) barColor else MeowColors.TextMuted.copy(alpha = 0.5f)),
            )
        }
    }
}

@Composable
fun BroadcastStripBanner(
    text: String = "Broadcasting Full Device Screen • Background Safe",
    modifier: Modifier = Modifier,
) {
    Row(
        modifier = modifier
            .fillMaxWidth()
            .background(
                Brush.horizontalGradient(
                    colors = listOf(MeowColors.Accent, Color(0xFFFFC182)),
                ),
            )
            .padding(horizontal = 14.dp, vertical = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.Center,
    ) {
        Icon(
            imageVector = Icons.Rounded.Sensors,
            contentDescription = null,
            tint = MeowColors.Void,
            modifier = Modifier.size(16.dp),
        )
        Spacer(modifier = Modifier.width(8.dp))
        Text(
            text = text,
            color = MeowColors.Void,
            fontWeight = FontWeight.Bold,
            fontSize = 12.sp,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
        )
    }
}

@Composable
fun VoiceStageInlineCard(
    roomLabel: String,
    participants: List<VoiceParticipant>,
    isConnected: Boolean,
    isScreenSharing: Boolean,
    onOpenStage: () -> Unit,
    modifier: Modifier = Modifier,
) {
    Column(
        modifier = modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(18.dp))
            .background(MeowColors.Surface)
            .border(
                width = 1.dp,
                color = if (isScreenSharing) MeowColors.Accent.copy(alpha = 0.55f) else MeowColors.Border,
                shape = RoundedCornerShape(18.dp),
            )
            .padding(14.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        Row(
            modifier = Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.SpaceBetween,
        ) {
            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                Icon(
                    imageVector = Icons.Rounded.GraphicEq,
                    contentDescription = null,
                    tint = MeowColors.Accent,
                    modifier = Modifier.size(17.dp),
                )
                Text(
                    text = "Voice & Broadcast Stage",
                    color = MeowColors.TextPrimary,
                    fontWeight = FontWeight.Bold,
                    fontSize = 13.5.sp,
                )
            }
            Box(
                modifier = Modifier
                    .clip(RoundedCornerShape(999.dp))
                    .background(if (isConnected) MeowColors.SuccessSoft else MeowColors.AccentSoft)
                    .padding(horizontal = 10.dp, vertical = 4.dp),
            ) {
                Text(
                    text = if (isConnected) "LIVE • ${participants.size.coerceAtLeast(1)}" else "Tap to Join",
                    color = if (isConnected) MeowColors.Success else MeowColors.Accent,
                    fontSize = 11.sp,
                    fontWeight = FontWeight.Bold,
                )
            }
        }

        if (participants.isNotEmpty()) {
            LazyRow(
                horizontalArrangement = Arrangement.spacedBy(10.dp),
                modifier = Modifier.fillMaxWidth(),
            ) {
                items(participants, key = { it.socketId.ifEmpty { it.userId } }) { p ->
                    Column(
                        modifier = Modifier
                            .width(78.dp)
                            .clip(RoundedCornerShape(14.dp))
                            .background(MeowColors.Elevated)
                            .border(
                                1.dp,
                                if (p.speaking || p.screenSharing) MeowColors.Accent.copy(alpha = 0.65f) else MeowColors.BorderSubtle,
                                RoundedCornerShape(14.dp),
                            )
                            .padding(vertical = 10.dp, horizontal = 6.dp),
                        horizontalAlignment = Alignment.CenterHorizontally,
                        verticalArrangement = Arrangement.spacedBy(6.dp),
                    ) {
                        MeowAvatar(
                            name = p.displayName,
                            avatarUrl = p.avatarUrl,
                            size = 44.dp,
                            speaking = p.speaking || p.screenSharing,
                        )
                        Text(
                            text = p.displayName,
                            color = MeowColors.TextPrimary,
                            fontSize = 11.sp,
                            fontWeight = FontWeight.SemiBold,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                        VoiceWaveformBars(active = (p.speaking || isConnected) && !p.muted)
                    }
                }
            }
        } else {
            Text(
                text = if (isConnected) "Connected to $roomLabel • WebRTC P2P active" else "Start a voice call or full-screen background broadcast",
                color = MeowColors.TextSecondary,
                fontSize = 12.sp,
            )
        }
    }
}

fun formatShortTime(epochMs: Long): String {
    if (epochMs <= 0L) return ""
    return SimpleDateFormat("h:mm a", Locale.getDefault()).format(Date(epochMs))
}
