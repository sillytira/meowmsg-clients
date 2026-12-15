package com.meowmsg.app.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.*
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.meowmsg.app.model.ChannelModel
import com.meowmsg.app.model.DmThreadSummary
import com.meowmsg.app.model.ServerSummary

@Composable
fun ServerShellScreen(
    servers: List<ServerSummary>,
    selectedServerId: String?,
    dms: List<DmThreadSummary>,
    channels: List<ChannelModel>,
    onSelectDms: () -> Unit,
    onSelectServer: (ServerSummary) -> Unit,
    onOpenDm: (DmThreadSummary) -> Unit,
    onOpenChannel: (ChannelModel) -> Unit,
) {
    Row(
        modifier = Modifier
            .fillMaxSize()
            .background(MeowColors.Void),
    ) {
        // Server Rail
        LazyColumn(
            modifier = Modifier
                .width(72.dp)
                .fillMaxHeight()
                .background(MeowColors.Void)
                .border(1.dp, MeowColors.Border)
                .padding(vertical = 10.dp, horizontal = 8.dp),
            verticalArrangement = Arrangement.spacedBy(10.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
        ) {
            item {
                Box(
                    modifier = Modifier
                        .size(48.dp)
                        .background(
                            if (selectedServerId == null) MeowColors.Accent else MeowColors.Elevated,
                            RoundedCornerShape(16.dp),
                        )
                        .clickable { onSelectDms() },
                    contentAlignment = Alignment.Center,
                ) {
                    Text(
                        text = "DM",
                        color = if (selectedServerId == null) MeowColors.Void else MeowColors.Accent,
                        fontWeight = FontWeight.Bold,
                        fontSize = 13.sp,
                    )
                }
            }
            items(servers, key = { it.id }) { srv ->
                val active = srv.id == selectedServerId
                Box(
                    modifier = Modifier
                        .size(48.dp)
                        .background(
                            if (active) MeowColors.Accent else MeowColors.Surface,
                            RoundedCornerShape(16.dp),
                        )
                        .border(1.dp, MeowColors.Border, RoundedCornerShape(16.dp))
                        .clickable { onSelectServer(srv) },
                    contentAlignment = Alignment.Center,
                ) {
                    Text(
                        text = srv.name.take(3).uppercase(),
                        color = if (active) MeowColors.Void else MeowColors.TextPrimary,
                        fontWeight = FontWeight.Bold,
                        fontSize = 12.sp,
                        maxLines = 1,
                    )
                }
            }
        }

        // Channel / DM List
        LazyColumn(
            modifier = Modifier
                .weight(1f)
                .fillMaxHeight()
                .background(MeowColors.Surface)
                .padding(12.dp),
            verticalArrangement = Arrangement.spacedBy(6.dp),
        ) {
            item {
                Text(
                    text = if (selectedServerId == null) "DIRECT MESSAGES" else "CHANNELS",
                    color = MeowColors.Accent,
                    fontSize = 11.sp,
                    fontWeight = FontWeight.Bold,
                    modifier = Modifier.padding(bottom = 6.dp),
                )
            }
            if (selectedServerId == null) {
                items(dms, key = { it.id }) { dm ->
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .background(MeowColors.Elevated, RoundedCornerShape(10.dp))
                            .border(1.dp, MeowColors.Border, RoundedCornerShape(10.dp))
                            .clickable { onOpenDm(dm) }
                            .padding(horizontal = 14.dp, vertical = 12.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.SpaceBetween,
                    ) {
                        Text(
                            text = "@ ${dm.name}",
                            color = MeowColors.TextPrimary,
                            fontWeight = FontWeight.SemiBold,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                            modifier = Modifier.weight(1f),
                        )
                        Text(
                            text = if (dm.isPeerVerified) "E2EE ✓" else "E2EE",
                            color = MeowColors.Success,
                            fontSize = 11.sp,
                            fontWeight = FontWeight.Bold,
                        )
                    }
                }
            } else {
                items(channels, key = { it.id }) { ch ->
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .background(MeowColors.Elevated, RoundedCornerShape(10.dp))
                            .border(1.dp, MeowColors.Border, RoundedCornerShape(10.dp))
                            .clickable { onOpenChannel(ch) }
                            .padding(horizontal = 14.dp, vertical = 12.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Text(
                            text = if (ch.type == "voice") "🔊 ${ch.name}" else "# ${ch.name}",
                            color = MeowColors.TextPrimary,
                            fontWeight = FontWeight.Medium,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                    }
                }
            }
        }
    }
}
