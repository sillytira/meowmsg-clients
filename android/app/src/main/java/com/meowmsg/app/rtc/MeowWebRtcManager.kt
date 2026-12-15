package com.meowmsg.app.rtc

import android.content.Context
import android.hardware.display.DisplayManager
import android.hardware.display.VirtualDisplay
import android.media.projection.MediaProjection
import android.view.Surface
import com.meowmsg.app.model.VoiceParticipant
import com.meowmsg.app.net.MeowSocketService
import org.webrtc.AudioSource
import org.webrtc.AudioTrack
import org.webrtc.DataChannel
import org.webrtc.DefaultVideoDecoderFactory
import org.webrtc.DefaultVideoEncoderFactory
import org.webrtc.EglBase
import org.webrtc.IceCandidate
import org.webrtc.MediaConstraints
import org.webrtc.MediaStream
import org.webrtc.PeerConnection
import org.webrtc.PeerConnectionFactory
import org.webrtc.RtpReceiver
import org.webrtc.SdpObserver
import org.webrtc.SessionDescription
import org.webrtc.SurfaceTextureHelper
import org.webrtc.VideoSource
import org.webrtc.VideoTrack
import java.util.concurrent.ConcurrentHashMap

class MeowWebRtcManager(
    context: Context,
    private val socketService: MeowSocketService,
) : MeowSocketService.Listener {

    private val appContext = context.applicationContext
    private val eglBase: EglBase = EglBase.create()
    private val factory: PeerConnectionFactory
    private var iceServers: List<PeerConnection.IceServer> = listOf(
        PeerConnection.IceServer.builder("stun:stun.l.google.com:19302").createIceServer(),
    )

    private val peers = ConcurrentHashMap<String, PeerConnection>()
    private val pendingIce = ConcurrentHashMap<String, MutableList<IceCandidate>>()
    private val makingOffer = ConcurrentHashMap<String, Boolean>()
    private val peerStreamMeta = ConcurrentHashMap<String, Map<String, String>>()

    private var localAudioSource: AudioSource? = null
    private var localAudioTrack: AudioTrack? = null
    private var localScreenSource: VideoSource? = null
    private var localScreenTrack: VideoTrack? = null
    private var surfaceTextureHelper: SurfaceTextureHelper? = null
    private var virtualDisplay: VirtualDisplay? = null

    @Volatile
    var activeRoomId: String? = null
        private set

    @Volatile
    var activeRoomLabel: String = ""
        private set

    @Volatile
    var muted: Boolean = false
        private set

    @Volatile
    var deafened: Boolean = false
        private set

    @Volatile
    var screenSharing: Boolean = false
        private set

    var onStateChanged: (() -> Unit)? = null

    init {
        PeerConnectionFactory.initialize(
            PeerConnectionFactory.InitializationOptions.builder(appContext).createInitializationOptions(),
        )
        factory = PeerConnectionFactory.builder()
            .setVideoEncoderFactory(DefaultVideoEncoderFactory(eglBase.eglBaseContext, true, true))
            .setVideoDecoderFactory(DefaultVideoDecoderFactory(eglBase.eglBaseContext))
            .createPeerConnectionFactory()
        socketService.addListener(this)
    }

    fun setIceServers(servers: List<PeerConnection.IceServer>) {
        if (servers.isNotEmpty()) iceServers = servers
    }

    fun isInCallOrSharing(): Boolean = activeRoomId != null || screenSharing

    fun peerCount(): Int = peers.size

    fun joinRoom(roomId: String, kind: String, targetId: String, label: String) {
        if (activeRoomId == roomId) return
        if (activeRoomId != null) leaveRoom()

        ensureLocalAudioTrack()
        socketService.joinVoice(roomId, kind, targetId, muted, deafened) { ok, _, participants ->
            if (ok) {
                activeRoomId = roomId
                activeRoomLabel = label
                for (p in participants) {
                    if (p.socketId != socketService.socketId) {
                        connectToPeer(p.socketId, initiateOffer = false)
                    }
                }
                onStateChanged?.invoke()
            }
        }
    }

    fun leaveRoom() {
        stopScreenShareInternal()
        socketService.leaveVoice()
        for (sid in peers.keys.toList()) cleanupPeer(sid)
        localAudioTrack?.dispose()
        localAudioSource?.dispose()
        localAudioTrack = null
        localAudioSource = null
        activeRoomId = null
        activeRoomLabel = ""
        onStateChanged?.invoke()
    }

    fun setMuted(value: Boolean) {
        muted = value
        localAudioTrack?.setEnabled(!muted && !deafened)
        socketService.emitVoiceState(muted = muted)
        onStateChanged?.invoke()
    }

    fun setDeafened(value: Boolean) {
        deafened = value
        if (deafened) muted = true
        localAudioTrack?.setEnabled(!muted && !deafened)
        socketService.emitVoiceState(muted = muted, deafened = deafened)
        onStateChanged?.invoke()
    }

    fun attachMediaProjection(projection: MediaProjection, width: Int, height: Int, dpi: Int) {
        stopScreenShareInternal()
        val helper = SurfaceTextureHelper.create("MeowScreenCapture", eglBase.eglBaseContext)
        val source = factory.createVideoSource(true)
        helper.setTextureSize(width, height)
        val surface = Surface(helper.surfaceTexture)
        val vd = projection.createVirtualDisplay(
            "MeowMSGScreen",
            width,
            height,
            dpi,
            DisplayManager.VIRTUAL_DISPLAY_FLAG_AUTO_MIRROR,
            surface,
            null,
            null,
        )
        helper.startListening { frame ->
            source.capturerObserver.onFrameCaptured(frame)
        }

        val track = factory.createVideoTrack("meow-android-screen", source)
        track.setEnabled(true)

        surfaceTextureHelper = helper
        localScreenSource = source
        localScreenTrack = track
        virtualDisplay = vd
        screenSharing = true

        for ((sid, pc) in peers) {
            pc.addTrack(track, listOf("meow-android-screen"))
            renegotiatePeer(sid, pc)
        }
        socketService.emitVoiceState(screenSharing = true)
        onStateChanged?.invoke()
    }

    fun stopScreenShareInternal() {
        if (!screenSharing && localScreenTrack == null) return
        screenSharing = false
        try {
            virtualDisplay?.release()
        } catch (_: Exception) {
        }
        try {
            surfaceTextureHelper?.stopListening()
            surfaceTextureHelper?.dispose()
        } catch (_: Exception) {
        }
        localScreenTrack?.dispose()
        localScreenSource?.dispose()
        virtualDisplay = null
        surfaceTextureHelper = null
        localScreenTrack = null
        localScreenSource = null
        socketService.emitVoiceState(screenSharing = false)
        for ((sid, pc) in peers) {
            renegotiatePeer(sid, pc)
        }
        onStateChanged?.invoke()
    }

    private fun ensureLocalAudioTrack() {
        if (localAudioTrack != null) return
        val source = factory.createAudioSource(MediaConstraints())
        val track = factory.createAudioTrack("meow-android-audio", source)
        track.setEnabled(!muted && !deafened)
        localAudioSource = source
        localAudioTrack = track
    }

    private fun connectToPeer(targetSocketId: String, initiateOffer: Boolean): PeerConnection {
        peers[targetSocketId]?.let { existing ->
            if (initiateOffer) renegotiatePeer(targetSocketId, existing)
            return existing
        }

        val config = PeerConnection.RTCConfiguration(iceServers).apply {
            sdpSemantics = PeerConnection.SdpSemantics.UNIFIED_PLAN
        }

        val pc = factory.createPeerConnection(
            config,
            object : PeerConnection.Observer {
                override fun onIceCandidate(candidate: IceCandidate?) {
                    if (candidate != null) {
                        socketService.emitIceCandidate(
                            targetSocketId,
                            candidate.sdp,
                            candidate.sdpMid,
                            candidate.sdpMLineIndex,
                        )
                    }
                }

                override fun onConnectionChange(newState: PeerConnection.PeerConnectionState?) {
                    if (newState == PeerConnection.PeerConnectionState.FAILED) {
                        cleanupPeer(targetSocketId)
                    }
                    onStateChanged?.invoke()
                }

                override fun onSignalingChange(p0: PeerConnection.SignalingState?) {}
                override fun onIceConnectionChange(p0: PeerConnection.IceConnectionState?) {}
                override fun onIceConnectionReceivingChange(p0: Boolean) {}
                override fun onIceGatheringChange(p0: PeerConnection.IceGatheringState?) {}
                override fun onIceCandidatesRemoved(p0: Array<out IceCandidate>?) {}
                override fun onAddStream(p0: MediaStream?) {}
                override fun onRemoveStream(p0: MediaStream?) {}
                override fun onDataChannel(p0: DataChannel?) {}
                override fun onRenegotiationNeeded() {}
                override fun onAddTrack(p0: RtpReceiver?, p1: Array<out MediaStream>?) {}
            },
        )!!

        localAudioTrack?.let { pc.addTrack(it, listOf("meow-android-audio")) }
        localScreenTrack?.let { pc.addTrack(it, listOf("meow-android-screen")) }
        peers[targetSocketId] = pc

        if (initiateOffer) {
            renegotiatePeer(targetSocketId, pc)
        }
        onStateChanged?.invoke()
        return pc
    }

    private fun renegotiatePeer(targetSocketId: String, pc: PeerConnection) {
        if (makingOffer[targetSocketId] == true) return
        makingOffer[targetSocketId] = true
        pc.createOffer(
            object : SimpleSdpObserver() {
                override fun onCreateSuccess(sdp: SessionDescription?) {
                    if (sdp == null) {
                        makingOffer[targetSocketId] = false
                        return
                    }
                    pc.setLocalDescription(
                        object : SimpleSdpObserver() {
                            override fun onSetSuccess() {
                                makingOffer[targetSocketId] = false
                                socketService.emitOffer(targetSocketId, sdp.description, buildLocalStreamMeta())
                            }

                            override fun onSetFailure(p0: String?) {
                                makingOffer[targetSocketId] = false
                            }
                        },
                        sdp,
                    )
                }

                override fun onCreateFailure(p0: String?) {
                    makingOffer[targetSocketId] = false
                }
            },
            MediaConstraints(),
        )
    }

    private fun buildLocalStreamMeta(): Map<String, String> = buildMap {
        put("meow-android-audio", "audio")
        if (screenSharing) put("meow-android-screen", "screen")
    }

    private fun flushPendingIce(socketId: String, pc: PeerConnection) {
        val list = pendingIce.remove(socketId) ?: return
        list.forEach { pc.addIceCandidate(it) }
    }

    private fun cleanupPeer(socketId: String) {
        peers.remove(socketId)?.close()
        pendingIce.remove(socketId)
        makingOffer.remove(socketId)
        peerStreamMeta.remove(socketId)
        onStateChanged?.invoke()
    }

    override fun onVoicePeerJoined(roomId: String, participant: VoiceParticipant) {
        if (roomId != activeRoomId) return
        if (participant.socketId == socketService.socketId) return
        connectToPeer(participant.socketId, initiateOffer = true)
    }

    override fun onVoicePeerLeft(roomId: String, socketId: String) {
        if (roomId != activeRoomId) return
        cleanupPeer(socketId)
    }

    override fun onWebRtcOffer(
        fromSocketId: String,
        fromUserId: String,
        sdp: String,
        streamMeta: Map<String, String>,
    ) {
        if (activeRoomId == null) return
        peerStreamMeta[fromSocketId] = streamMeta
        val pc = connectToPeer(fromSocketId, initiateOffer = false)
        val offerCollision = makingOffer[fromSocketId] == true || pc.signalingState() != PeerConnection.SignalingState.STABLE
        val isPolite = (socketService.socketId ?: "") < fromSocketId
        if (offerCollision && !isPolite) return

        pc.setRemoteDescription(
            object : SimpleSdpObserver() {
                override fun onSetSuccess() {
                    flushPendingIce(fromSocketId, pc)
                    pc.createAnswer(
                        object : SimpleSdpObserver() {
                            override fun onCreateSuccess(ans: SessionDescription?) {
                                if (ans == null) return
                                pc.setLocalDescription(
                                    object : SimpleSdpObserver() {
                                        override fun onSetSuccess() {
                                            socketService.emitAnswer(fromSocketId, ans.description, buildLocalStreamMeta())
                                        }
                                    },
                                    ans,
                                )
                            }
                        },
                        MediaConstraints(),
                    )
                }
            },
            SessionDescription(SessionDescription.Type.OFFER, sdp),
        )
    }

    override fun onWebRtcAnswer(fromSocketId: String, sdp: String, streamMeta: Map<String, String>) {
        peerStreamMeta[fromSocketId] = streamMeta
        val pc = peers[fromSocketId] ?: return
        if (pc.signalingState() == PeerConnection.SignalingState.HAVE_LOCAL_OFFER) {
            pc.setRemoteDescription(
                object : SimpleSdpObserver() {
                    override fun onSetSuccess() {
                        flushPendingIce(fromSocketId, pc)
                    }
                },
                SessionDescription(SessionDescription.Type.ANSWER, sdp),
            )
        }
    }

    override fun onWebRtcIceCandidate(fromSocketId: String, candidate: String, sdpMid: String?, sdpMLineIndex: Int) {
        val ice = IceCandidate(sdpMid ?: "0", sdpMLineIndex, candidate)
        val pc = peers[fromSocketId]
        if (pc != null && pc.remoteDescription != null) {
            pc.addIceCandidate(ice)
        } else {
            pendingIce.getOrPut(fromSocketId) { mutableListOf() }.add(ice)
        }
    }

    override fun onForceMuted() {
        setMuted(true)
    }

    override fun onForceDisconnected() {
        leaveRoom()
    }

    private open class SimpleSdpObserver : SdpObserver {
        override fun onCreateSuccess(p0: SessionDescription?) {}
        override fun onSetSuccess() {}
        override fun onCreateFailure(p0: String?) {}
        override fun onSetFailure(p0: String?) {}
    }
}
