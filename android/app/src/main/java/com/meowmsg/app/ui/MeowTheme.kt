package com.meowmsg.app.ui

import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.darkColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.ui.graphics.Color

object MeowColors {
    val Void = Color(0xFF0E0F13)
    val Surface = Color(0xFF16171D)
    val Elevated = Color(0xFF1E2028)
    val Border = Color(0xFF272935)
    val Accent = Color(0xFFFFB067)
    val TextPrimary = Color(0xFFF4F4F6)
    val TextSecondary = Color(0xFF9A9AA6)
    val Success = Color(0xFF34D399)
    val Danger = Color(0xFFF87171)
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
