package com.meowmsg.app.net

import com.meowmsg.app.model.IncomingCallPrompt
import com.meowmsg.app.model.VoiceParticipant
import io.socket.client.Ack
import io.socket.client.IO
import io.socket.client.Socket
import org.json.JSONObject

class MeowSocketService {
    interface Listener {
        fun onSocketConnected() {}
        fun onMessageNew(raw: JSONObject) {}
        fun onMentionNew(title: String, body: String, channelId: String) {}
        fun onIncomingCall(call: IncomingCallPrompt) {}
        fun onVoiceRoster(roomId: String, participants: List<VoiceParticipant>) {}
        fun onVoicePeerJoined(roomId: String, participant: VoiceParticipant) {}
        fun onVoicePeerLeft(roomId: String, socketId: String) {}
        fun onWebRtcOffer(fromSocketId: String, fromUserId: String, sdp: String, streamMeta: Map<String, String>) {}
        fun onWebRtcAnswer(fromSocketId: String, sdp: String, streamMeta: Map<String, String>) {}
        fun onWebRtcIceCandidate(fromSocketId: String, candidate: String, sdpMid: String?, sdpMLineIndex: Int) {}
        fun onForceMuted() {}
        fun onForceDisconnected() {}
    }

    private var socket: Socket? = null
    private val listeners = mutableSetOf<Listener>()

    val socketId: String?
        get() = socket?.id()

    val isConnected: Boolean
        get() = socket?.connected() == true

    fun addListener(l: Listener) {
        synchronized(listeners) { listeners.add(l) }
    }

    fun removeListener(l: Listener) {
        synchronized(listeners) { listeners.remove(l) }
    }

    private fun dispatch(block: (Listener) -> Unit) {
        val copy = synchronized(listeners) { listeners.toList() }
        copy.forEach(block)
    }

    fun connect(sessionToken: String) {
        disconnect()
        val opts = IO.Options().apply {
            transports = arrayOf("websocket", "polling")
            reconnection = true
            auth = mapOf("token" to sessionToken)
            extraHeaders = mapOf(
                "Cookie" to listOf("meowmsg_sid=$sessionToken"),
                "Authorization" to listOf("Bearer $sessionToken"),
                "Origin" to listOf(MeowApiClient.ORIGIN),
                "User-Agent" to listOf(MeowApiClient.USER_AGENT),
            )
        }

        val sock = IO.socket(MeowApiClient.ORIGIN, opts)
        sock.on(Socket.EVENT_CONNECT) { dispatch { it.onSocketConnected() } }

        sock.on("message:new") { args ->
            val obj = args.firstOrNull() as? JSONObject ?: return@on
            dispatch { it.onMessageNew(obj) }
        }

        sock.on("mention:new") { args ->
            val obj = args.firstOrNull() as? JSONObject ?: return@on
            val title = obj.optString("authorDisplayName", "Mention")
            val body = obj.optString("excerpt", "Mentioned you")
            val chId = obj.optString("channelId", "")
            dispatch { it.onMentionNew(title, body, chId) }
        }

        sock.on("call:incoming") { args ->
            val obj = args.firstOrNull() as? JSONObject ?: return@on
            val dmId = obj.optString("dmThreadId", "")
            val withVideo = obj.optBoolean("withVideo", false)
            val caller = obj.optJSONObject("caller") ?: return@on
            val prompt = IncomingCallPrompt(
                dmThreadId = dmId,
                callerUserId = caller.optString("id", ""),
                callerName = caller.optString("displayName", "Caller"),
                withVideo = withVideo,
            )
            dispatch { it.onIncomingCall(prompt) }
        }

        sock.on("voice:roster") { args ->
            val obj = args.firstOrNull() as? JSONObject ?: return@on
            val roomId = obj.optString("roomId", "")
            val arr = obj.optJSONArray("participants") ?: return@on
            val list = (0 until arr.length()).map { parseParticipant(arr.getJSONObject(it)) }
            dispatch { it.onVoiceRoster(roomId, list) }
        }

        sock.on("voice:peerJoined") { args ->
            val obj = args.firstOrNull() as? JSONObject ?: return@on
            val roomId = obj.optString("roomId", "")
            val pObj = obj.optJSONObject("participant") ?: return@on
            dispatch { it.onVoicePeerJoined(roomId, parseParticipant(pObj)) }
        }

        sock.on("voice:peerLeft") { args ->
            val obj = args.firstOrNull() as? JSONObject ?: return@on
            val roomId = obj.optString("roomId", "")
            val sid = obj.optString("socketId", "")
            dispatch { it.onVoicePeerLeft(roomId, sid) }
        }

        sock.on("webrtc:offer") { args ->
            val obj = args.firstOrNull() as? JSONObject ?: return@on
            val fromSid = obj.optString("fromSocketId", "")
            val fromUid = obj.optString("fromUserId", "")
            val sdp = obj.optJSONObject("sdp")?.optString("sdp", "") ?: ""
            val meta = parseStreamMeta(obj.optJSONObject("streamMeta"))
            if (fromSid.isNotEmpty() && sdp.isNotEmpty()) {
                dispatch { it.onWebRtcOffer(fromSid, fromUid, sdp, meta) }
            }
        }

        sock.on("webrtc:answer") { args ->
            val obj = args.firstOrNull() as? JSONObject ?: return@on
            val fromSid = obj.optString("fromSocketId", "")
            val sdp = obj.optJSONObject("sdp")?.optString("sdp", "") ?: ""
            val meta = parseStreamMeta(obj.optJSONObject("streamMeta"))
            if (fromSid.isNotEmpty() && sdp.isNotEmpty()) {
                dispatch { it.onWebRtcAnswer(fromSid, sdp, meta) }
            }
        }

        sock.on("webrtc:ice-candidate") { args ->
            val obj = args.firstOrNull() as? JSONObject ?: return@on
            val fromSid = obj.optString("fromSocketId", "")
            val candObj = obj.optJSONObject("candidate") ?: return@on
            val cand = candObj.optString("candidate", "")
            val mid = candObj.optString("sdpMid", "").ifEmpty { null }
            val mline = candObj.optInt("sdpMLineIndex", 0)
            if (fromSid.isNotEmpty() && cand.isNotEmpty()) {
                dispatch { it.onWebRtcIceCandidate(fromSid, cand, mid, mline) }
            }
        }

        sock.on("voice:forceMuted") { dispatch { it.onForceMuted() } }
        sock.on("voice:forceDisconnected") { dispatch { it.onForceDisconnected() } }

        sock.connect()
        socket = sock
    }

    fun disconnect() {
        socket?.disconnect()
        socket?.off()
        socket = null
    }

    fun joinRoom(kind: String, id: String) {
        socket?.emit("room:join", JSONObject().put("kind", kind).put("id", id))
    }

    fun joinVoice(
        roomId: String,
        kind: String,
        targetId: String,
        muted: Boolean,
        deafened: Boolean,
        onAck: (Boolean, String?, List<VoiceParticipant>) -> Unit,
    ) {
        val payload = JSONObject().apply {
            put("roomId", roomId)
            put("kind", kind)
            put("targetId", targetId)
            put("muted", muted)
            put("deafened", deafened)
            put("cameraOn", false)
        }
        socket?.emit("voice:join", arrayOf<Any>(payload), Ack { args ->
            val resp = args.firstOrNull() as? JSONObject
            val ok = resp?.optBoolean("ok", false) == true
            val err = resp?.optString("error", "")?.ifEmpty { null }
            val arr = resp?.optJSONArray("participants")
            val list = if (arr != null) (0 until arr.length()).map { parseParticipant(arr.getJSONObject(it)) } else emptyList()
            onAck(ok, err, list)
        })
    }

    fun leaveVoice() {
        socket?.emit("voice:leave")
    }

    fun emitVoiceState(muted: Boolean? = null, deafened: Boolean? = null, screenSharing: Boolean? = null) {
        val obj = JSONObject()
        if (muted != null) obj.put("muted", muted)
        if (deafened != null) obj.put("deafened", deafened)
        if (screenSharing != null) obj.put("screenSharing", screenSharing)
        socket?.emit("voice:state", obj)
    }

    fun emitOffer(targetSocketId: String, sdp: String, streamMeta: Map<String, String>) {
        val obj = JSONObject().apply {
            put("targetSocketId", targetSocketId)
            put("sdp", JSONObject().put("type", "offer").put("sdp", sdp))
            put("streamMeta", JSONObject(streamMeta))
        }
        socket?.emit("webrtc:offer", obj)
    }

    fun emitAnswer(targetSocketId: String, sdp: String, streamMeta: Map<String, String>) {
        val obj = JSONObject().apply {
            put("targetSocketId", targetSocketId)
            put("sdp", JSONObject().put("type", "answer").put("sdp", sdp))
            put("streamMeta", JSONObject(streamMeta))
        }
        socket?.emit("webrtc:answer", obj)
    }

    fun emitIceCandidate(targetSocketId: String, candidate: String, sdpMid: String?, sdpMLineIndex: Int) {
        val obj = JSONObject().apply {
            put("targetSocketId", targetSocketId)
            put(
                "candidate",
                JSONObject().apply {
                    put("candidate", candidate)
                    if (sdpMid != null) put("sdpMid", sdpMid)
                    put("sdpMLineIndex", sdpMLineIndex)
                },
            )
        }
        socket?.emit("webrtc:ice-candidate", obj)
    }

    fun acceptCall(callerUserId: String, dmThreadId: String) {
        socket?.emit(
            "call:accept",
            JSONObject().put("callerUserId", callerUserId).put("dmThreadId", dmThreadId),
        )
    }

    private fun parseParticipant(o: JSONObject) = VoiceParticipant(
        userId = o.optString("userId", ""),
        socketId = o.optString("socketId", ""),
        username = o.optString("username", ""),
        displayName = o.optString("displayName", o.optString("username", "User")),
        avatarUrl = MeowApiClient.resolveUrl(o.optString("avatarUrl", "").ifEmpty { null }),
        muted = o.optBoolean("muted", false),
        deafened = o.optBoolean("deafened", false),
        cameraOn = o.optBoolean("cameraOn", false),
        screenSharing = o.optBoolean("screenSharing", false),
        speaking = o.optBoolean("speaking", false),
    )

    private fun parseStreamMeta(o: JSONObject?): Map<String, String> {
        if (o == null) return emptyMap()
        val out = mutableMapOf<String, String>()
        val keys = o.keys()
        while (keys.hasNext()) {
            val k = keys.next()
            out[k] = o.optString(k, "")
        }
        return out
    }
}
