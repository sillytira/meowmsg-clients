package com.meowmsg.app.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.ChatBubble
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material.icons.rounded.GraphicEq
import androidx.compose.material.icons.rounded.GridView
import androidx.compose.material.icons.rounded.Lock
import androidx.compose.material.icons.rounded.Logout
import androidx.compose.material.icons.rounded.Person
import androidx.compose.material.icons.rounded.Search
import androidx.compose.material.icons.rounded.Settings
import androidx.compose.material.icons.rounded.Tag
import androidx.compose.material.icons.rounded.VerifiedUser
import androidx.compose.material.icons.rounded.VolumeUp
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.meowmsg.app.model.AuthUser
import com.meowmsg.app.model.ChannelModel
import com.meowmsg.app.model.DmThreadSummary
import com.meowmsg.app.model.ServerSummary
import com.meowmsg.app.model.VoiceParticipant

enum class HomeTab { DMS, SERVERS, VOICE, PROFILE }

@Composable
fun ServerShellScreen(
    currentUser: AuthUser?,
    e2eeFingerprint: String?,
    servers: List<ServerSummary>,
    selectedServerId: String?,
    dms: List<DmThreadSummary>,
    channels: List<ChannelModel>,
    inVoice: Boolean,
    voiceLabel: String,
    voiceParticipants: List<VoiceParticipant>,
    screenSharing: Boolean,
    onSelectDms: () -> Unit,
    onSelectServer: (ServerSummary) -> Unit,
    onOpenDm: (DmThreadSummary) -> Unit,
    onOpenChannel: (ChannelModel) -> Unit,
    onOpenVoiceStage: () -> Unit,
    onLogout: () -> Unit,
) {
    var activeTab by remember { mutableStateOf(if (selectedServerId == null) HomeTab.DMS else HomeTab.SERVERS) }
    var searchOpen by remember { mutableStateOf(false) }
    var searchQuery by remember { mutableStateOf("") }

    val selectedServer = servers.firstOrNull { it.id == selectedServerId }

    Column(
        modifier = Modifier
            .fillMaxSize()
            .background(MeowColors.Void)
            .statusBarsPadding()
            .navigationBarsPadding(),
    ) {
        // Showcase Top Header Bar
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .background(MeowColors.Void)
                .padding(horizontal = 16.dp, vertical = 12.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            MeowCatBadge(size = 38.dp)
            Column(modifier = Modifier.weight(1f)) {
                Text(
                    text = "MeowMSG",
                    color = MeowColors.TextPrimary,
                    fontWeight = FontWeight.ExtraBold,
                    fontSize = 18.sp,
                )
                Text(
                    text = when (activeTab) {
                        HomeTab.DMS -> "Encrypted Direct Messages"
                        HomeTab.SERVERS -> selectedServer?.name ?: "Servers"
                        HomeTab.VOICE -> if (inVoice) voiceLabel else "Voice & Broadcast Stage"
                        HomeTab.PROFILE -> currentUser?.handle ?: "Account & E2EE"
                    },
                    color = MeowColors.TextSecondary,
                    fontSize = 12.sp,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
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
            IconButton(onClick = { activeTab = HomeTab.PROFILE }) {
                Icon(
                    imageVector = Icons.Rounded.Settings,
                    contentDescription = "Profile & Settings",
                    tint = if (activeTab == HomeTab.PROFILE) MeowColors.Accent else MeowColors.TextPrimary,
                )
            }
        }

        if (screenSharing) {
            BroadcastStripBanner(modifier = Modifier.clickable { onOpenVoiceStage() })
        }

        if (searchOpen) {
            OutlinedTextField(
                value = searchQuery,
                onValueChange = { searchQuery = it },
                placeholder = { Text("Search people, servers, or channels...") },
                singleLine = true,
                shape = RoundedCornerShape(14.dp),
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(horizontal = 16.dp, vertical = 6.dp),
            )
        }

        // Main Content Body
        Box(modifier = Modifier.weight(1f).fillMaxWidth()) {
            when (activeTab) {
                HomeTab.DMS -> {
                    val filtered = dms.filter {
                        searchQuery.isBlank() ||
                            it.name.contains(searchQuery, ignoreCase = true) ||
                            (it.peer?.handle?.contains(searchQuery, ignoreCase = true) == true)
                    }
                    LazyColumn(
                        modifier = Modifier
                            .fillMaxSize()
                            .padding(horizontal = 14.dp),
                        contentPadding = PaddingValues(top = 6.dp, bottom = 16.dp),
                        verticalArrangement = Arrangement.spacedBy(8.dp),
                    ) {
                        if (inVoice) {
                            item {
                                VoiceStageInlineCard(
                                    roomLabel = voiceLabel,
                                    participants = voiceParticipants,
                                    isConnected = true,
                                    isScreenSharing = screenSharing,
                                    onOpenStage = onOpenVoiceStage,
                                    modifier = Modifier.clickable { onOpenVoiceStage() },
                                )
                            }
                        }

                        item {
                            Text(
                                text = "DIRECT MESSAGES",
                                color = MeowColors.Accent,
                                fontSize = 11.sp,
                                fontWeight = FontWeight.ExtraBold,
                                letterSpacing = 0.8.sp,
                                modifier = Modifier.padding(horizontal = 4.dp, vertical = 4.dp),
                            )
                        }

                        items(filtered, key = { it.id }) { dm ->
                            Row(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .clip(RoundedCornerShape(16.dp))
                                    .background(MeowColors.Surface)
                                    .border(1.dp, MeowColors.BorderSubtle, RoundedCornerShape(16.dp))
                                    .clickable { onOpenDm(dm) }
                                    .padding(horizontal = 12.dp, vertical = 12.dp),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(12.dp),
                            ) {
                                MeowAvatar(
                                    name = dm.name,
                                    avatarUrl = dm.iconUrl ?: dm.peer?.avatarUrl,
                                    size = 46.dp,
                                    presence = dm.peer?.presence,
                                )
                                Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                                    Row(
                                        verticalAlignment = Alignment.CenterVertically,
                                        horizontalArrangement = Arrangement.spacedBy(6.dp),
                                    ) {
                                        Text(
                                            text = dm.name,
                                            color = MeowColors.TextPrimary,
                                            fontWeight = FontWeight.Bold,
                                            fontSize = 15.sp,
                                            maxLines = 1,
                                            overflow = TextOverflow.Ellipsis,
                                        )
                                        if (dm.isPeerVerified) {
                                            Icon(
                                                imageVector = Icons.Rounded.VerifiedUser,
                                                contentDescription = "Verified",
                                                tint = MeowColors.Success,
                                                modifier = Modifier.size(14.dp),
                                            )
                                        }
                                    }
                                    Text(
                                        text = dm.peer?.customStatus?.ifBlank { null }
                                            ?: dm.peer?.handle?.ifBlank { null }
                                            ?: "End-to-End Encrypted DM",
                                        color = MeowColors.TextSecondary,
                                        fontSize = 12.sp,
                                        maxLines = 1,
                                        overflow = TextOverflow.Ellipsis,
                                    )
                                }

                                Column(
                                    horizontalAlignment = Alignment.End,
                                    verticalArrangement = Arrangement.spacedBy(5.dp),
                                ) {
                                    Row(
                                        modifier = Modifier
                                            .clip(RoundedCornerShape(999.dp))
                                            .background(MeowColors.SuccessSoft)
                                            .padding(horizontal = 8.dp, vertical = 3.dp),
                                        verticalAlignment = Alignment.CenterVertically,
                                        horizontalArrangement = Arrangement.spacedBy(4.dp),
                                    ) {
                                        Icon(
                                            imageVector = Icons.Rounded.Lock,
                                            contentDescription = null,
                                            tint = MeowColors.Success,
                                            modifier = Modifier.size(11.dp),
                                        )
                                        Text(
                                            text = "E2EE",
                                            color = MeowColors.Success,
                                            fontSize = 10.sp,
                                            fontWeight = FontWeight.Bold,
                                        )
                                    }
                                    if (dm.unreadCount > 0) {
                                        Box(
                                            modifier = Modifier
                                                .clip(CircleShape)
                                                .background(MeowColors.Accent)
                                                .padding(horizontal = 7.dp, vertical = 2.dp),
                                        ) {
                                            Text(
                                                text = dm.unreadCount.toString(),
                                                color = MeowColors.Void,
                                                fontSize = 10.sp,
                                                fontWeight = FontWeight.ExtraBold,
                                            )
                                        }
                                    }
                                }
                            }
                        }
                    }
                }

                HomeTab.SERVERS -> {
                    Row(modifier = Modifier.fillMaxSize()) {
                        // Server Icon Rail
                        LazyColumn(
                            modifier = Modifier
                                .width(74.dp)
                                .fillMaxHeight()
                                .background(MeowColors.Void)
                                .padding(vertical = 8.dp),
                            verticalArrangement = Arrangement.spacedBy(10.dp),
                            horizontalAlignment = Alignment.CenterHorizontally,
                        ) {
                            items(servers, key = { it.id }) { srv ->
                                val active = srv.id == selectedServerId
                                Row(
                                    verticalAlignment = Alignment.CenterVertically,
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .clickable { onSelectServer(srv) },
                                ) {
                                    Box(
                                        modifier = Modifier
                                            .width(4.dp)
                                            .height(if (active) 32.dp else 0.dp)
                                            .clip(RoundedCornerShape(topEnd = 4.dp, bottomEnd = 4.dp))
                                            .background(MeowColors.Accent),
                                    )
                                    Spacer(modifier = Modifier.width(8.dp))
                                    MeowAvatar(
                                        name = srv.name,
                                        avatarUrl = srv.iconUrl,
                                        size = 48.dp,
                                        speaking = active,
                                        cornerRadius = if (active) 16.dp else 24.dp,
                                    )
                                }
                            }
                        }

                        // Channels List
                        val filteredChannels = channels.filter {
                            searchQuery.isBlank() || it.name.contains(searchQuery, ignoreCase = true)
                        }
                        LazyColumn(
                            modifier = Modifier
                                .weight(1f)
                                .fillMaxHeight()
                                .clip(RoundedCornerShape(topStart = 22.dp))
                                .background(MeowColors.Surface)
                                .border(1.dp, MeowColors.BorderSubtle, RoundedCornerShape(topStart = 22.dp))
                                .padding(14.dp),
                            verticalArrangement = Arrangement.spacedBy(8.dp),
                        ) {
                            item {
                                Text(
                                    text = selectedServer?.name?.uppercase() ?: "SELECT A SERVER",
                                    color = MeowColors.Accent,
                                    fontSize = 11.sp,
                                    fontWeight = FontWeight.ExtraBold,
                                    letterSpacing = 0.8.sp,
                                    modifier = Modifier.padding(bottom = 4.dp),
                                )
                            }
                            if (selectedServer == null && servers.isNotEmpty()) {
                                item {
                                    Text(
                                        text = "Tap a server icon on the left to view text and voice channels.",
                                        color = MeowColors.TextSecondary,
                                        fontSize = 13.sp,
                                    )
                                }
                            }
                            items(filteredChannels, key = { it.id }) { ch ->
                                val isVoice = ch.type == "voice"
                                Row(
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .clip(RoundedCornerShape(14.dp))
                                        .background(MeowColors.Elevated)
                                        .border(1.dp, MeowColors.BorderSubtle, RoundedCornerShape(14.dp))
                                        .clickable { onOpenChannel(ch) }
                                        .padding(horizontal = 14.dp, vertical = 12.dp),
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                                ) {
                                    Icon(
                                        imageVector = if (isVoice) Icons.Rounded.VolumeUp else Icons.Rounded.Tag,
                                        contentDescription = null,
                                        tint = if (isVoice) MeowColors.Accent else MeowColors.TextSecondary,
                                        modifier = Modifier.size(18.dp),
                                    )
                                    Column(modifier = Modifier.weight(1f)) {
                                        Text(
                                            text = ch.name,
                                            color = MeowColors.TextPrimary,
                                            fontWeight = FontWeight.SemiBold,
                                            fontSize = 14.sp,
                                            maxLines = 1,
                                            overflow = TextOverflow.Ellipsis,
                                        )
                                        if (ch.topic.isNotBlank()) {
                                            Text(
                                                text = ch.topic,
                                                color = MeowColors.TextMuted,
                                                fontSize = 11.sp,
                                                maxLines = 1,
                                                overflow = TextOverflow.Ellipsis,
                                            )
                                        }
                                    }
                                    if (isVoice) {
                                        Text(
                                            text = "Join",
                                            color = MeowColors.Void,
                                            fontSize = 11.sp,
                                            fontWeight = FontWeight.Bold,
                                            modifier = Modifier
                                                .clip(RoundedCornerShape(999.dp))
                                                .background(MeowColors.Accent)
                                                .padding(horizontal = 10.dp, vertical = 4.dp),
                                        )
                                    }
                                }
                            }
                        }
                    }
                }

                HomeTab.VOICE -> {
                    Column(
                        modifier = Modifier
                            .fillMaxSize()
                            .padding(16.dp),
                        verticalArrangement = Arrangement.spacedBy(14.dp),
                    ) {
                        VoiceStageInlineCard(
                            roomLabel = voiceLabel.ifBlank { "No Active Call" },
                            participants = voiceParticipants,
                            isConnected = inVoice,
                            isScreenSharing = screenSharing,
                            onOpenStage = onOpenVoiceStage,
                            modifier = Modifier.clickable { if (inVoice) onOpenVoiceStage() },
                        )
                        if (inVoice) {
                            Button(
                                onClick = onOpenVoiceStage,
                                colors = ButtonDefaults.buttonColors(
                                    containerColor = MeowColors.Accent,
                                    contentColor = MeowColors.Void,
                                ),
                                shape = RoundedCornerShape(14.dp),
                                modifier = Modifier.fillMaxWidth().height(48.dp),
                            ) {
                                Text("Open Full Voice & Broadcast Stage", fontWeight = FontWeight.Bold)
                            }
                        } else {
                            Text(
                                text = "Join any voice channel from Servers or start a call inside any encrypted DM to activate WebRTC P2P voice & background screen sharing.",
                                color = MeowColors.TextSecondary,
                                fontSize = 13.sp,
                            )
                        }
                    }
                }

                HomeTab.PROFILE -> {
                    Column(
                        modifier = Modifier
                            .fillMaxSize()
                            .padding(16.dp),
                        verticalArrangement = Arrangement.spacedBy(14.dp),
                    ) {
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .clip(RoundedCornerShape(20.dp))
                                .background(MeowColors.Surface)
                                .border(1.dp, MeowColors.Border, RoundedCornerShape(20.dp))
                                .padding(16.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(14.dp),
                        ) {
                            MeowAvatar(
                                name = currentUser?.displayName ?: "User",
                                avatarUrl = currentUser?.avatarUrl,
                                size = 58.dp,
                                presence = currentUser?.presence ?: "online",
                            )
                            Column(verticalArrangement = Arrangement.spacedBy(3.dp)) {
                                Text(
                                    text = currentUser?.displayName ?: "MeowMSG User",
                                    color = MeowColors.TextPrimary,
                                    fontWeight = FontWeight.ExtraBold,
                                    fontSize = 18.sp,
                                )
                                Text(
                                    text = currentUser?.handle ?: "",
                                    color = MeowColors.Accent,
                                    fontSize = 13.sp,
                                    fontWeight = FontWeight.SemiBold,
                                )
                            }
                        }

                        Column(
                            modifier = Modifier
                                .fillMaxWidth()
                                .clip(RoundedCornerShape(18.dp))
                                .background(MeowColors.Surface)
                                .border(1.dp, MeowColors.Border, RoundedCornerShape(18.dp))
                                .padding(16.dp),
                            verticalArrangement = Arrangement.spacedBy(6.dp),
                        ) {
                            Row(
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(6.dp),
                            ) {
                                Icon(
                                    imageVector = Icons.Rounded.VerifiedUser,
                                    contentDescription = null,
                                    tint = MeowColors.Success,
                                    modifier = Modifier.size(16.dp),
                                )
                                Text(
                                    text = "Account-Synced E2EE Identity (ECDH P-256)",
                                    color = MeowColors.TextPrimary,
                                    fontWeight = FontWeight.Bold,
                                    fontSize = 13.sp,
                                )
                            }
                            Text(
                                text = e2eeFingerprint ?: "Syncing key vault...",
                                color = MeowColors.TextSecondary,
                                fontSize = 11.sp,
                            )
                        }

                        Button(
                            onClick = onLogout,
                            colors = ButtonDefaults.buttonColors(
                                containerColor = MeowColors.DangerSoft,
                                contentColor = MeowColors.Danger,
                            ),
                            shape = RoundedCornerShape(14.dp),
                            modifier = Modifier.fillMaxWidth().height(48.dp),
                        ) {
                            Icon(Icons.Rounded.Logout, contentDescription = null, modifier = Modifier.size(18.dp))
                            Spacer(modifier = Modifier.width(8.dp))
                            Text("Sign Out", fontWeight = FontWeight.Bold)
                        }
                    }
                }
            }
        }

        // Floating-style Bottom Navigation Dock
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 14.dp, vertical = 10.dp)
                .clip(RoundedCornerShape(24.dp))
                .background(MeowColors.Surface)
                .border(1.dp, MeowColors.Border, RoundedCornerShape(24.dp))
                .padding(horizontal = 8.dp, vertical = 6.dp),
            horizontalArrangement = Arrangement.SpaceEvenly,
            verticalAlignment = Alignment.CenterVertically,
        ) {
            NavDockItem(
                label = "DMs",
                icon = Icons.Rounded.ChatBubble,
                selected = activeTab == HomeTab.DMS,
                onClick = {
                    activeTab = HomeTab.DMS
                    onSelectDms()
                },
            )
            NavDockItem(
                label = "Servers",
                icon = Icons.Rounded.GridView,
                selected = activeTab == HomeTab.SERVERS,
                onClick = {
                    activeTab = HomeTab.SERVERS
                    if (selectedServerId == null && servers.isNotEmpty()) {
                        onSelectServer(servers.first())
                    }
                },
            )
            NavDockItem(
                label = "Voice",
                icon = Icons.Rounded.GraphicEq,
                selected = activeTab == HomeTab.VOICE,
                badgeActive = inVoice,
                onClick = { activeTab = HomeTab.VOICE },
            )
            NavDockItem(
                label = "Profile",
                icon = Icons.Rounded.Person,
                selected = activeTab == HomeTab.PROFILE,
                onClick = { activeTab = HomeTab.PROFILE },
            )
        }
    }
}

@Composable
private fun NavDockItem(
    label: String,
    icon: androidx.compose.ui.graphics.vector.ImageVector,
    selected: Boolean,
    badgeActive: Boolean = false,
    onClick: () -> Unit,
) {
    Column(
        modifier = Modifier
            .clip(RoundedCornerShape(16.dp))
            .background(if (selected) MeowColors.AccentSoft else Color.Transparent)
            .clickable(onClick = onClick)
            .padding(horizontal = 16.dp, vertical = 7.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(2.dp),
    ) {
        Box {
            Icon(
                imageVector = icon,
                contentDescription = label,
                tint = if (selected) MeowColors.Accent else MeowColors.TextSecondary,
                modifier = Modifier.size(21.dp),
            )
            if (badgeActive) {
                Box(
                    modifier = Modifier
                        .align(Alignment.TopEnd)
                        .size(7.dp)
                        .clip(CircleShape)
                        .background(MeowColors.Success),
                )
            }
        }
        Text(
            text = label,
            color = if (selected) MeowColors.Accent else MeowColors.TextSecondary,
            fontSize = 10.5.sp,
            fontWeight = if (selected) FontWeight.Bold else FontWeight.Medium,
        )
    }
}
