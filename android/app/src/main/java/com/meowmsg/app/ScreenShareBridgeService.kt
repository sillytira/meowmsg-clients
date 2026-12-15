package com.meowmsg.app

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.graphics.Bitmap
import android.graphics.PixelFormat
import android.hardware.display.DisplayManager
import android.hardware.display.VirtualDisplay
import android.media.ImageReader
import android.media.projection.MediaProjection
import android.media.projection.MediaProjectionManager
import android.os.Build
import android.os.Handler
import android.os.HandlerThread
import android.os.IBinder
import android.os.PowerManager
import android.util.DisplayMetrics
import android.view.WindowManager
import java.io.ByteArrayOutputStream
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicReference
import kotlin.math.max
import kotlin.math.roundToInt

/**
 * Foreground MediaProjection service for MeowMSG's Android WebView client.
 * Captures system screen frames continuously across apps and exposes the latest
 * JPEG frame directly to MainActivity's same-origin WebResourceResponse endpoint.
 */
class ScreenShareBridgeService : Service() {

    companion object {
        const val ACTION_START = "com.meowmsg.app.action.START_SCREEN_BRIDGE"
        const val ACTION_STOP = "com.meowmsg.app.action.STOP_SCREEN_BRIDGE"
        const val EXTRA_RESULT_CODE = "result_code"
        const val EXTRA_RESULT_DATA = "result_data"
        const val EXTRA_FPS = "target_fps"

        private const val CHANNEL_ID = "meowmsg_screen_bridge"
        private const val NOTIF_ID = 4202

        val isRunning = AtomicBoolean(false)
        val latestJpeg = AtomicReference<ByteArray?>(null)
        val frameSeq = AtomicInteger(0)
        @Volatile var frameWidth: Int = 720
        @Volatile var frameHeight: Int = 1280
        @Volatile var onProjectionEnded: (() -> Unit)? = null
    }

    private var mediaProjection: MediaProjection? = null
    private var virtualDisplay: VirtualDisplay? = null
    private var imageReader: ImageReader? = null
    private var handlerThread: HandlerThread? = null
    private var captureHandler: Handler? = null
    private var wakeLock: PowerManager.WakeLock? = null
    private var lastFrameMs: Long = 0L
    private var minFrameIntervalMs: Long = 40L

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        ensureChannel()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == ACTION_STOP) {
            teardownCapture()
            stopSelf()
            return START_NOT_STICKY
        }

        val resultCode = intent?.getIntExtra(EXTRA_RESULT_CODE, -1) ?: -1
        @Suppress("DEPRECATION")
        val resultData: Intent? = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            intent?.getParcelableExtra(EXTRA_RESULT_DATA, Intent::class.java)
        } else {
            intent?.getParcelableExtra(EXTRA_RESULT_DATA)
        }
        val fps = (intent?.getIntExtra(EXTRA_FPS, 24) ?: 24).coerceIn(10, 30)
        minFrameIntervalMs = (1000L / fps).coerceAtLeast(28L)

        if (resultData == null) {
            stopSelf()
            return START_NOT_STICKY
        }

        val notif = buildNotification()
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                val fgsType = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                    ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PROJECTION or
                        ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE or
                        ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PLAYBACK
                } else {
                    ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PROJECTION
                }
                startForeground(NOTIF_ID, notif, fgsType)
            } else {
                startForeground(NOTIF_ID, notif)
            }
        } catch (_: Throwable) {
            stopSelf()
            return START_NOT_STICKY
        }

        startProjectionCapture(resultCode, resultData)
        return START_STICKY
    }

    private fun startProjectionCapture(resultCode: Int, resultData: Intent) {
        teardownCapture()
        acquireWakeLock()

        val wm = getSystemService(Context.WINDOW_SERVICE) as WindowManager
        val dm = DisplayMetrics()
        @Suppress("DEPRECATION")
        wm.defaultDisplay.getRealMetrics(dm)
        val rawW = max(1, dm.widthPixels)
        val rawH = max(1, dm.heightPixels)
        val longEdge = max(rawW, rawH).toFloat()
        val scale = if (longEdge > 1280f) 1280f / longEdge else 1f
        val capW = ((rawW * scale) / 2f).roundToInt().coerceAtLeast(240) * 2
        val capH = ((rawH * scale) / 2f).roundToInt().coerceAtLeast(240) * 2
        frameWidth = capW
        frameHeight = capH

        val mpm = getSystemService(Context.MEDIA_PROJECTION_SERVICE) as MediaProjectionManager
        val proj = mpm.getMediaProjection(resultCode, resultData)
        if (proj == null) {
            stopSelf()
            return
        }

        val ht = HandlerThread("MeowScreenCaptureThread").apply { start() }
        val handler = Handler(ht.looper)
        handlerThread = ht
        captureHandler = handler

        proj.registerCallback(
            object : MediaProjection.Callback() {
                override fun onStop() {
                    teardownCapture()
                    stopSelf()
                    onProjectionEnded?.invoke()
                }
            },
            handler,
        )

        val reader = ImageReader.newInstance(capW, capH, PixelFormat.RGBA_8888, 2)
        val jpegStream = ByteArrayOutputStream(96 * 1024)
        var reusableBitmap: Bitmap? = null

        reader.setOnImageAvailableListener(
            { r ->
                val img = try {
                    r.acquireLatestImage()
                } catch (_: Throwable) {
                    null
                } ?: return@setOnImageAvailableListener

                try {
                    val now = System.currentTimeMillis()
                    if (now - lastFrameMs < minFrameIntervalMs) {
                        return@setOnImageAvailableListener
                    }
                    lastFrameMs = now

                    val plane = img.planes.firstOrNull() ?: return@setOnImageAvailableListener
                    val pixelStride = plane.pixelStride
                    val rowStride = plane.rowStride
                    val rowPadding = rowStride - pixelStride * capW
                    val bmpW = capW + (if (pixelStride > 0) rowPadding / pixelStride else 0)
                    var bmp = reusableBitmap
                    if (bmp == null || bmp.width != bmpW || bmp.height != capH) {
                        bmp?.recycle()
                        bmp = Bitmap.createBitmap(bmpW, capH, Bitmap.Config.ARGB_8888)
                        reusableBitmap = bmp
                    }
                    bmp.copyPixelsFromBuffer(plane.buffer)

                    val cropped = if (bmpW == capW) {
                        bmp
                    } else {
                        Bitmap.createBitmap(bmp, 0, 0, capW, capH)
                    }
                    jpegStream.reset()
                    cropped.compress(Bitmap.CompressFormat.JPEG, 66, jpegStream)
                    if (cropped !== bmp) {
                        cropped.recycle()
                    }
                    latestJpeg.set(jpegStream.toByteArray())
                    frameSeq.incrementAndGet()
                } catch (_: Throwable) {
                } finally {
                    try {
                        img.close()
                    } catch (_: Throwable) {
                    }
                }
            },
            handler,
        )

        virtualDisplay = proj.createVirtualDisplay(
            "MeowMSG-ScreenBridge",
            capW,
            capH,
            dm.densityDpi.coerceAtLeast(160),
            DisplayManager.VIRTUAL_DISPLAY_FLAG_AUTO_MIRROR,
            reader.surface,
            null,
            handler,
        )

        mediaProjection = proj
        imageReader = reader
        isRunning.set(true)
    }

    private fun teardownCapture() {
        isRunning.set(false)
        latestJpeg.set(null)
        try {
            virtualDisplay?.release()
        } catch (_: Throwable) {
        }
        virtualDisplay = null
        try {
            imageReader?.close()
        } catch (_: Throwable) {
        }
        imageReader = null
        try {
            mediaProjection?.stop()
        } catch (_: Throwable) {
        }
        mediaProjection = null
        try {
            handlerThread?.quitSafely()
        } catch (_: Throwable) {
        }
        handlerThread = null
        captureHandler = null
        releaseWakeLock()
    }

    override fun onDestroy() {
        teardownCapture()
        try {
            stopForeground(STOP_FOREGROUND_REMOVE)
        } catch (_: Throwable) {
        }
        super.onDestroy()
    }

    private fun ensureChannel() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val nm = getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager ?: return
            val ch = NotificationChannel(
                CHANNEL_ID,
                "MeowMSG Screen Share",
                NotificationManager.IMPORTANCE_LOW,
            ).apply {
                description = "Background MediaProjection bridge while sharing screen"
                setShowBadge(false)
            }
            nm.createNotificationChannel(ch)
        }
    }

    private fun buildNotification(): Notification {
        val openIntent = Intent(this, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        val pi = PendingIntent.getActivity(
            this,
            0,
            openIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val stopIntent = Intent(this, ScreenShareBridgeService::class.java).apply {
            action = ACTION_STOP
        }
        val stopPi = PendingIntent.getService(
            this,
            1,
            stopIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )

        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(this, CHANNEL_ID)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this)
        }

        return builder
            .setSmallIcon(R.drawable.ic_meow_notif)
            .setContentTitle("MeowMSG Screen Share Live")
            .setContentText("Broadcasting screen across apps • Tap to return")
            .setOngoing(true)
            .setContentIntent(pi)
            .addAction(Notification.Action.Builder(null, "Stop Share", stopPi).build())
            .build()
    }

    private fun acquireWakeLock() {
        try {
            if (wakeLock == null) {
                val pm = getSystemService(Context.POWER_SERVICE) as? PowerManager ?: return
                wakeLock = pm.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "MeowMSG:ScreenBridgeWakeLock").apply {
                    setReferenceCounted(false)
                    acquire(6 * 60 * 60 * 1000L)
                }
            }
        } catch (_: Throwable) {
        }
    }

    private fun releaseWakeLock() {
        try {
            wakeLock?.let { if (it.isHeld) it.release() }
        } catch (_: Throwable) {
        }
        wakeLock = null
    }
}
