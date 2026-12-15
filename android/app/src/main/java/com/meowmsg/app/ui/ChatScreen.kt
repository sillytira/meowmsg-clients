package com.meowmsg.app.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.meowmsg.app.model.MessageRecord

@Composable
fun ChatScreen(
    title: String,
    isDm: Boolean,
    messages: List<MessageRecord>,
    onBack: () -> Unit,
    onJoinVoice: () -> Unit,
    onSendMessage: (String) -> Unit,
) {
    var draft by remember { mutableStateOf("") }

    Column(
        modifier = Modifier
            .fillMaxSize()
            .background(MeowColors.Void),
    ) {
        // Header
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .background(MeowColors.Surface)
                .border(1.dp, MeowColors.Border)
                .padding(horizontal = 12.dp, vertical = 10.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            TextButton(onClick = onBack) {
                Text("← Back", color = MeowColors.Accent)
            }
            Column(modifier = Modifier.weight(1f)) {
                Text(
                    text = title,
                    color = MeowColors.TextPrimary,
                    fontWeight = FontWeight.Bold,
                    fontSize = 15.sp,
                )
                if (isDm) {
                    Text(
                        text = "ECDH P-256 + AES-256-GCM",
                        color = MeowColors.Success,
                        fontSize = 10.sp,
                    )
                }
            }
            Button(
                onClick = onJoinVoice,
                colors = ButtonDefaults.buttonColors(
                    containerColor = MeowColors.Elevated,
                    contentColor = MeowColors.Accent,
                ),
                shape = RoundedCornerShape(10.dp),
                contentPadding = PaddingValues(horizontal = 12.dp, vertical = 6.dp),
            ) {
                Text("Call / Voice", fontSize = 12.sp, fontWeight = FontWeight.Bold)
            }
        }

        // Messages
        LazyColumn(
            modifier = Modifier
                .weight(1f)
                .fillMaxWidth()
                .padding(horizontal = 12.dp, vertical = 8.dp),
            verticalArrangement = Arrangement.spacedBy(6.dp),
        ) {
            items(messages, key = { it.id }) { msg ->
                Column(
                    modifier = Modifier
                        .fillMaxWidth()
                        .background(MeowColors.Surface, RoundedCornerShape(10.dp))
                        .padding(10.dp),
                    verticalArrangement = Arrangement.spacedBy(3.dp),
                ) {
                    Row(
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Text(
                            text = msg.authorDisplayName,
                            color = MeowColors.Accent,
                            fontWeight = FontWeight.Bold,
                            fontSize = 13.sp,
                        )
                        if (msg.e2eeStatus.isNotEmpty()) {
                            Text(
                                text = msg.e2eeStatus,
                                color = MeowColors.Success,
                                fontSize = 10.sp,
                            )
                        }
                    }
                    Text(
                        text = msg.displayText,
                        color = MeowColors.TextPrimary,
                        fontSize = 14.sp,
                    )
                }
            }
        }

        // Composer
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .background(MeowColors.Surface)
                .border(1.dp, MeowColors.Border)
                .padding(10.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            OutlinedTextField(
                value = draft,
                onValueChange = { draft = it },
                placeholder = { Text(if (isDm) "Encrypted DM..." else "Message...") },
                modifier = Modifier.weight(1f),
                singleLine = true,
            )
            Button(
                onClick = {
                    val clean = draft.trim()
                    if (clean.isNotEmpty()) {
                        draft = ""
                        onSendMessage(clean)
                    }
                },
                colors = ButtonDefaults.buttonColors(
                    containerColor = MeowColors.Accent,
                    contentColor = MeowColors.Void,
                ),
                shape = RoundedCornerShape(10.dp),
            ) {
                Text("Send", fontWeight = FontWeight.Bold)
            }
        }
    }
}
