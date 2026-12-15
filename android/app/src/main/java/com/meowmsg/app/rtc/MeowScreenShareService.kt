package com.meowmsg.app.rtc

import android.Manifest
import android.app.Activity
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.content.pm.ServiceInfo
import android.media.AudioAttributes
import android.media.AudioFormat
import android.media.AudioPlaybackCaptureConfiguration
import android.media.AudioRecord
import android.media.projection.MediaProjection
import android.media.projection.MediaProjectionManager
import android.os.Build
import android.os.Process
import androidx.core.content.ContextCompat
import androidx.lifecycle.LifecycleService
import com.meowmsg.app.MainActivity
import com.meowmsg.app.R
import kotlin.concurrent.thread

/**
 * ForegroundService holding MediaProjection + Android 10+ AudioPlaybackCapture (excluding MeowMSG UID)
 * with persistent Mute Mic and Stop Share actions so exiting the app keeps streaming cleanly.
 */
class MeowScreenShareService : LifecycleService() {

    companion object {
        const val ACTION_START_SHARE = "com.meowmsg.app.ACTION_START_SHARE"
        const val ACTION_STOP_SHARE = "com.meowmsg.app.ACTION_STOP_SHARE"
        const val ACTION_TOGGLE_MUTE = "com.meowmsg.app.ACTION_TOGGLE_MUTE"
        const val EXTRA_RESULT_CODE = "result_code"
        const val EXTRA_RESULT_DATA = "result_data"

        private const val CHANNEL_ID = "meowmsg_screenshare"
        private const val NOTIF_ID = 4301

        @Volatile
        var activeRtcManager: MeowWebRtcManager? = null
    }

    private var mediaProjection: MediaProjection? = null
    private var playbackAudioRecord: AudioRecord? = null

    @Volatile
    private var capturingAudio = false

    private val actionReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context?, intent: Intent?) {
            when (intent?.action) {
                ACTION_TOGGLE_MUTE -> {
                    val rtc = activeRtcManager
                    if (rtc != null) {
                        rtc.setMuted(!rtc.muted)
                        refreshNotification()
                    }
                }
                ACTION_STOP_SHARE -> {
                    stopCaptureAndSelf()
                }
            }
        }
    }

    override fun onCreate() {
        super.onCreate()
        ensureChannel()
        val filter = IntentFilter().apply {
            addAction(ACTION_TOGGLE_MUTE)
            addAction(ACTION_STOP_SHARE)
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            registerReceiver(actionReceiver, filter, RECEIVER_NOT_EXPORTED)
        } else {
            @Suppress("UnspecifiedRegisterReceiverFlag")
            registerReceiver(actionReceiver, filter)
        }
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        super.onStartCommand(intent, flags, startId)
        when (intent?.action) {
            ACTION_STOP_SHARE -> {
                stopCaptureAndSelf()
                return START_NOT_STICKY
            }
            ACTION_TOGGLE_MUTE -> {
                activeRtcManager?.let { it.setMuted(!it.muted) }
                refreshNotification()
                return START_STICKY
            }
        }

        val resultCode = intent?.getIntExtra(EXTRA_RESULT_CODE, Activity.RESULT_CANCELED) ?: Activity.RESULT_CANCELED
        val resultData: Intent? = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            intent?.getParcelableExtra(EXTRA_RESULT_DATA, Intent::class.java)
        } else {
            @Suppress("DEPRECATION")
            intent?.getParcelableExtra(EXTRA_RESULT_DATA)
        }

        promoteForeground(withMediaProjection = resultCode == Activity.RESULT_OK && resultData != null)

        if (resultCode == Activity.RESULT_OK && resultData != null) {
            val mpm = getSystemService(Context.MEDIA_PROJECTION_SERVICE) as MediaProjectionManager
            val proj = mpm.getMediaProjection(resultCode, resultData)
            mediaProjection = proj
            proj.registerCallback(object : MediaProjection.Callback() {
                override fun onStop() {
                    stopCaptureAndSelf()
                }
            }, null)

            val metrics = resources.displayMetrics
            val w = minOf(metrics.widthPixels, 1280)
            val h = minOf(metrics.heightPixels, 720)
            activeRtcManager?.attachMediaProjection(proj, w, h, metrics.densityDpi)

            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                startAudioPlaybackCapture(proj)
            }
        }
        return START_STICKY
    }

    private fun promoteForeground(withMediaProjection: Boolean) {
        val notif = buildNotification()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            var type = ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE
            if (withMediaProjection) {
                type = type or ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PROJECTION
            }
            if (ContextCompat.checkSelfPermission(this, Manifest.permission.CAMERA) == PackageManager.PERMISSION_GRANTED) {
                type = type or ServiceInfo.FOREGROUND_SERVICE_TYPE_CAMERA
            }
            startForeground(NOTIF_ID, notif, type)
        } else {
            startForeground(NOTIF_ID, notif)
        }
    }

    private fun startAudioPlaybackCapture(proj: MediaProjection) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) return
        if (ContextCompat.checkSelfPermission(this, Manifest.permission.RECORD_AUDIO) != PackageManager.PERMISSION_GRANTED) {
            return
        }
        try {
            val config = AudioPlaybackCaptureConfiguration.Builder(proj)
                .addMatchingUsage(AudioAttributes.USAGE_MEDIA)
                .addMatchingUsage(AudioAttributes.USAGE_GAME)
                .excludeUid(Process.myUid())
                .build()

            val format = AudioFormat.Builder()
                .setEncoding(AudioFormat.ENCODING_PCM_16BIT)
                .setSampleRate(48000)
                .setChannelMask(AudioFormat.CHANNEL_IN_STEREO)
                .build()

            val minBuf = AudioRecord.getMinBufferSize(48000, AudioFormat.CHANNEL_IN_STEREO, AudioFormat.ENCODING_PCM_16BIT)
            val rec = AudioRecord.Builder()
                .setAudioFormat(format)
                .setBufferSizeInBytes(maxOf(minBuf, 4096))
                .setAudioPlaybackCaptureConfig(config)
                .build()

            playbackAudioRecord = rec
            capturingAudio = true
            rec.startRecording()
            thread(start = true, name = "MeowPlaybackCapture") {
                val buf = ByteArray(1920)
                while (capturingAudio) {
                    val read = rec.read(buf, 0, buf.size)
                    if (read <= 0) break
                }
            }
        } catch (_: Throwable) {
            // AudioPlaybackCapture is best-effort depending on OEM policy
        }
    }

    private fun stopCaptureAndSelf() {
        capturingAudio = false
        try {
            playbackAudioRecord?.stop()
            playbackAudioRecord?.release()
        } catch (_: Throwable) {
        }
        playbackAudioRecord = null
        activeRtcManager?.stopScreenShareInternal()
        try {
            mediaProjection?.stop()
        } catch (_: Throwable) {
        }
        mediaProjection = null
        stopForeground(STOP_FOREGROUND_REMOVE)
        stopSelf()
    }

    override fun onDestroy() {
        try {
            unregisterReceiver(actionReceiver)
        } catch (_: Throwable) {
        }
        capturingAudio = false
        try {
            playbackAudioRecord?.release()
        } catch (_: Throwable) {
        }
        try {
            mediaProjection?.stop()
        } catch (_: Throwable) {
        }
        super.onDestroy()
    }

    private fun ensureChannel() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            val ch = NotificationChannel(CHANNEL_ID, "Screen Share & Voice", NotificationManager.IMPORTANCE_LOW)
            nm.createNotificationChannel(ch)
        }
    }

    private fun refreshNotification() {
        val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        nm.notify(NOTIF_ID, buildNotification())
    }

    private fun buildNotification(): Notification {
        val openIntent = Intent(this, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        val openPi = PendingIntent.getActivity(this, 1, openIntent, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)

        val mutePi = PendingIntent.getBroadcast(
            this,
            2,
            Intent(ACTION_TOGGLE_MUTE).setPackage(packageName),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val stopPi = PendingIntent.getBroadcast(
            this,
            3,
            Intent(ACTION_STOP_SHARE).setPackage(packageName),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )

        val isMuted = activeRtcManager?.muted == true
        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(this, CHANNEL_ID)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this)
        }

        return builder
            .setSmallIcon(R.drawable.ic_meow_notif)
            .setContentTitle("MeowMSG Screen Share & Voice Live")
            .setContentText(if (isMuted) "Mic Muted • Streaming screen in background" else "Mic Live • Streaming screen in background")
            .setOngoing(true)
            .setContentIntent(openPi)
            .addAction(Notification.Action.Builder(null, if (isMuted) "Unmute Mic" else "Mute Mic", mutePi).build())
            .addAction(Notification.Action.Builder(null, "Stop Share", stopPi).build())
            .build()
    }
}
