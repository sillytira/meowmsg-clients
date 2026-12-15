package com.meowmsg.app

import android.Manifest
import android.annotation.SuppressLint
import android.app.Activity
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.PictureInPictureParams
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Color
import android.graphics.Typeface
import android.media.AudioManager
import android.media.projection.MediaProjectionManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.VibrationEffect
import android.os.Vibrator
import android.util.Rational
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.view.animation.DecelerateInterpolator
import android.view.animation.OvershootInterpolator
import android.webkit.JavascriptInterface
import android.webkit.PermissionRequest
import android.webkit.ValueCallback
import android.webkit.WebChromeClient
import android.webkit.WebResourceRequest
import android.webkit.WebResourceResponse
import android.webkit.WebSettings
import android.webkit.WebView
import android.webkit.WebViewClient
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.TextView
import org.json.JSONObject
import java.io.ByteArrayInputStream
import java.net.HttpURLConnection
import java.net.URL
import kotlin.concurrent.thread

class MainActivity : Activity() {

    companion object {
        private const val FILE_CHOOSER_REQ = 4102
        private const val PERM_REQ = 4103
        private const val SCREEN_CAPTURE_REQ = 4104
        private const val CHANNEL_ID = "meowmsg_messages"

        init {
            System.loadLibrary("meowmsg_core")
        }
    }

    private external fun nativeOrigin(): String
    private external fun nativeManifestUrl(): String
    private external fun nativeUserAgent(): String
    private external fun nativeCoreVersion(): String

    private lateinit var webView: WebView
    private lateinit var splashView: LinearLayout
    private var fileUploadCallback: ValueCallback<Array<Uri>>? = null
    private var splashHidden = false
    private var knownWebBuild: String? = null
    private var pendingScreenShareFps = 24
    @Volatile private var isCallActive = false

    @SuppressLint("SetJavaScriptEnabled")
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)

        window.decorView.setBackgroundColor(Color.parseColor("#111114"))
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            window.decorView.isForceDarkAllowed = false
        }
        window.statusBarColor = Color.parseColor("#111114")
        window.navigationBarColor = Color.parseColor("#111114")

        ensureNotificationChannel()
        requestRuntimePermissions()

        val root = FrameLayout(this).apply {
            setBackgroundColor(Color.parseColor("#111114"))
            layoutParams = ViewGroup.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.MATCH_PARENT
            )
        }

        webView = WebView(this).apply {
            setBackgroundColor(Color.parseColor("#111114"))
            setLayerType(View.LAYER_TYPE_HARDWARE, null)
            alpha = 0f
            scaleX = 0.985f
            scaleY = 0.985f

            settings.apply {
                javaScriptEnabled = true
                domStorageEnabled = true
                databaseEnabled = true
                mediaPlaybackRequiresUserGesture = false
                allowFileAccess = true
                allowContentAccess = true
                useWideViewPort = true
                loadWithOverviewMode = true
                mixedContentMode = WebSettings.MIXED_CONTENT_NEVER_ALLOW
                userAgentString = "${userAgentString} ${nativeUserAgent()}"
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                    isAlgorithmicDarkeningAllowed = false
                } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                    @Suppress("DEPRECATION")
                    forceDark = WebSettings.FORCE_DARK_OFF
                }
            }

            addJavascriptInterface(MeowJsBridge(), "MeowNative")

            webViewClient = object : WebViewClient() {
                override fun shouldInterceptRequest(
                    view: WebView?,
                    request: WebResourceRequest?
                ): WebResourceResponse? {
                    val path = request?.url?.encodedPath
                    if (path == "/__meow_native_screen.jpg") {
                        val bytes = ScreenShareBridgeService.latestJpeg.get() ?: ByteArray(0)
                        val headers = mapOf(
                            "Cache-Control" to "no-store, no-cache, must-revalidate",
                            "Access-Control-Allow-Origin" to "*",
                        )
                        return WebResourceResponse(
                            "image/jpeg",
                            null,
                            if (bytes.isEmpty()) 204 else 200,
                            if (bytes.isEmpty()) "No Content" else "OK",
                            headers,
                            ByteArrayInputStream(bytes),
                        )
                    }
                    return super.shouldInterceptRequest(view, request)
                }

                override fun shouldOverrideUrlLoading(
                    view: WebView?,
                    request: WebResourceRequest?
                ): Boolean {
                    val uri = request?.url ?: return false
                    val host = uri.host ?: return false
                    if (host == "meow.tira.cat" || host.endsWith(".meow.tira.cat")) {
                        return false
                    }
                    return try {
                        startActivity(Intent(Intent.ACTION_VIEW, uri))
                        true
                    } catch (_: Exception) {
                        false
                    }
                }

                override fun onPageFinished(view: WebView?, url: String?) {
                    super.onPageFinished(view, url)
                    revealWebViewSmoothly()
                }
            }

            webChromeClient = object : WebChromeClient() {
                override fun onPermissionRequest(request: PermissionRequest?) {
                    request?.let {
                        runOnUiThread { it.grant(it.resources) }
                    }
                }

                override fun onShowFileChooser(
                    webView: WebView?,
                    filePathCallback: ValueCallback<Array<Uri>>?,
                    fileChooserParams: FileChooserParams?
                ): Boolean {
                    fileUploadCallback?.onReceiveValue(null)
                    fileUploadCallback = filePathCallback
                    return try {
                        val intent = fileChooserParams?.createIntent() ?: Intent(Intent.ACTION_GET_CONTENT).apply {
                            addCategory(Intent.CATEGORY_OPENABLE)
                            type = "*/*"
                        }
                        startActivityForResult(intent, FILE_CHOOSER_REQ)
                        true
                    } catch (_: Exception) {
                        fileUploadCallback = null
                        false
                    }
                }
            }
        }

        splashView = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER
            setBackgroundColor(Color.parseColor("#111114"))

            val brandText = TextView(this@MainActivity).apply {
                text = "MeowMSG"
                textSize = 24f
                setTypeface(typeface, Typeface.BOLD)
                setTextColor(Color.parseColor("#FFB067"))
                gravity = Gravity.CENTER
            }
            val subText = TextView(this@MainActivity).apply {
                text = "Encrypted Space"
                textSize = 13f
                setTextColor(Color.parseColor("#9A9AA6"))
                gravity = Gravity.CENTER
                setPadding(0, 12, 0, 0)
            }
            addView(brandText)
            addView(subText)
            scaleX = 0.94f
            scaleY = 0.94f
            animate()
                .scaleX(1f)
                .scaleY(1f)
                .setDuration(420)
                .setInterpolator(OvershootInterpolator(1.1f))
                .start()
        }

        root.addView(
            webView,
            FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.MATCH_PARENT
            )
        )
        root.addView(
            splashView,
            FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.MATCH_PARENT
            )
        )

        setContentView(root)

        val initialUrl = resolveIncomingUrl(intent?.dataString) ?: nativeOrigin()
        webView.loadUrl(initialUrl)

        ScreenShareBridgeService.onProjectionEnded = {
            runOnUiThread {
                webView.evaluateJavascript(
                    "window.__meowOnNativeScreenEnded && window.__meowOnNativeScreenEnded();",
                    null
                )
            }
        }

        startOtaManifestCheck()
    }

    override fun onPause() {
        super.onPause()
        // Never pause Chromium WebView timers while in a voice call or screen share
        if (!isCallActive && !ScreenShareBridgeService.isRunning.get()) {
            webView.onPause()
        }
    }

    override fun onResume() {
        super.onResume()
        webView.onResume()
    }

    override fun onUserLeaveHint() {
        super.onUserLeaveHint()
        if ((isCallActive || ScreenShareBridgeService.isRunning.get()) && Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            try {
                val params = PictureInPictureParams.Builder()
                    .setAspectRatio(Rational(16, 9))
                    .build()
                enterPictureInPictureMode(params)
            } catch (_: Throwable) {
            }
        }
    }

    override fun onNewIntent(intent: Intent?) {
        super.onNewIntent(intent)
        val url = resolveIncomingUrl(intent?.dataString) ?: return
        webView.loadUrl(url)
    }

    private fun resolveIncomingUrl(raw: String?): String? {
        val incoming = raw?.trim() ?: return null
        if (incoming.startsWith("https://meow.tira.cat")) return incoming
        if (incoming.startsWith("meowmsg://")) {
            val rest = incoming.removePrefix("meowmsg://").trimStart('/')
            if (rest.startsWith("invite/")) {
                return "https://meow.tira.cat/$rest"
            }
            if (rest.isNotEmpty()) {
                return "https://meow.tira.cat/$rest"
            }
            return nativeOrigin()
        }
        return null
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode == FILE_CHOOSER_REQ) {
            val res = WebChromeClient.FileChooserParams.parseResult(resultCode, data)
            fileUploadCallback?.onReceiveValue(res)
            fileUploadCallback = null
            return
        }
        if (requestCode == SCREEN_CAPTURE_REQ) {
            if (resultCode == RESULT_OK && data != null) {
                val svcIntent = Intent(this, ScreenShareBridgeService::class.java).apply {
                    action = ScreenShareBridgeService.ACTION_START
                    putExtra(ScreenShareBridgeService.EXTRA_RESULT_CODE, resultCode)
                    putExtra(ScreenShareBridgeService.EXTRA_RESULT_DATA, data)
                    putExtra(ScreenShareBridgeService.EXTRA_FPS, pendingScreenShareFps)
                }
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    startForegroundService(svcIntent)
                } else {
                    startService(svcIntent)
                }
                webView.evaluateJavascript(
                    "window.__resolveMeowScreenShare && window.__resolveMeowScreenShare(true, '');",
                    null
                )
            } else {
                webView.evaluateJavascript(
                    "window.__resolveMeowScreenShare && window.__resolveMeowScreenShare(false, 'Screen capture cancelled');",
                    null
                )
            }
            return
        }
        super.onActivityResult(requestCode, resultCode, data)
    }

    @Deprecated("Deprecated in Android 13; kept for Android 7.0+ compatibility")
    override fun onBackPressed() {
        webView.evaluateJavascript(
            "(function(){return !!(window.__meowHandleAndroidBack && window.__meowHandleAndroidBack());})();"
        ) { handled ->
            if (handled == "true") {
                return@evaluateJavascript
            }
            if (webView.canGoBack()) {
                webView.goBack()
            } else {
                @Suppress("DEPRECATION")
                super.onBackPressed()
            }
        }
    }

    private fun revealWebViewSmoothly() {
        if (splashHidden) return
        splashHidden = true

        webView.animate()
            .alpha(1f)
            .scaleX(1f)
            .scaleY(1f)
            .setDuration(320)
            .setInterpolator(DecelerateInterpolator())
            .start()

        splashView.animate()
            .alpha(0f)
            .scaleX(1.04f)
            .scaleY(1.04f)
            .setDuration(260)
            .withEndAction {
                splashView.visibility = View.GONE
            }
            .start()
    }

    private fun ensureNotificationChannel() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val nm = getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager ?: return
            val channel = NotificationChannel(
                CHANNEL_ID,
                "MeowMSG Messages",
                NotificationManager.IMPORTANCE_HIGH
            ).apply {
                description = "Direct messages, mentions, and calls"
                enableVibration(true)
            }
            nm.createNotificationChannel(channel)
        }
    }

    private fun requestRuntimePermissions() {
        val needed = mutableListOf<String>()
        if (checkSelfPermission(Manifest.permission.CAMERA) != PackageManager.PERMISSION_GRANTED) {
            needed.add(Manifest.permission.CAMERA)
        }
        if (checkSelfPermission(Manifest.permission.RECORD_AUDIO) != PackageManager.PERMISSION_GRANTED) {
            needed.add(Manifest.permission.RECORD_AUDIO)
        }
        if (Build.VERSION.SDK_INT >= 33 &&
            checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED
        ) {
            needed.add(Manifest.permission.POST_NOTIFICATIONS)
        }
        if (needed.isNotEmpty()) {
            requestPermissions(needed.toTypedArray(), PERM_REQ)
        }
    }

    private fun startOtaManifestCheck() {
        thread(start = true) {
            try {
                Thread.sleep(2500)
                val conn = (URL(nativeManifestUrl()).openConnection() as HttpURLConnection).apply {
                    connectTimeout = 8000
                    readTimeout = 8000
                }
                if (conn.responseCode == 200) {
                    val body = conn.inputStream.bufferedReader().use { it.readText() }
                    val json = JSONObject(body)
                    val remoteBuild = json.optString("webBuild", "")
                    if (remoteBuild.isNotEmpty()) {
                        if (knownWebBuild == null) {
                            knownWebBuild = remoteBuild
                        } else if (knownWebBuild != remoteBuild) {
                            knownWebBuild = remoteBuild
                            runOnUiThread { webView.reload() }
                        }
                    }
                }
                conn.disconnect()
            } catch (_: Exception) {
            }
        }
    }

    inner class MeowJsBridge {
        @JavascriptInterface
        fun isNativeApp(): Boolean = true

        @JavascriptInterface
        fun getAppVersion(): String = nativeCoreVersion()

        @JavascriptInterface
        fun hasScreenShareBridge(): Boolean = true

        @JavascriptInterface
        fun startScreenShare(fps: Int) {
            pendingScreenShareFps = fps.coerceIn(10, 30)
            runOnUiThread {
                try {
                    val mpm = getSystemService(Context.MEDIA_PROJECTION_SERVICE) as MediaProjectionManager
                    @Suppress("DEPRECATION")
                    startActivityForResult(mpm.createScreenCaptureIntent(), SCREEN_CAPTURE_REQ)
                } catch (e: Exception) {
                    val safe = (e.message ?: "Unable to open screen capture").replace("'", "")
                    webView.evaluateJavascript(
                        "window.__resolveMeowScreenShare && window.__resolveMeowScreenShare(false, '$safe');",
                        null
                    )
                }
            }
        }

        @JavascriptInterface
        fun stopScreenShare() {
            val svcIntent = Intent(this@MainActivity, ScreenShareBridgeService::class.java).apply {
                action = ScreenShareBridgeService.ACTION_STOP
            }
            startService(svcIntent)
        }

        @JavascriptInterface
        fun getScreenFrameSize(): String =
            "${ScreenShareBridgeService.frameWidth}x${ScreenShareBridgeService.frameHeight}"

        @JavascriptInterface
        fun setCallActive(active: Boolean) {
            setCallAudioMode(active, true)
        }

        @JavascriptInterface
        fun setCallAudioMode(active: Boolean) {
            setCallAudioMode(active, true)
        }

        @JavascriptInterface
        fun setCallAudioMode(active: Boolean, speaker: Boolean) {
            isCallActive = active
            try {
                val am = getSystemService(Context.AUDIO_SERVICE) as? AudioManager
                if (active) {
                    am?.mode = AudioManager.MODE_IN_COMMUNICATION
                    @Suppress("DEPRECATION")
                    am?.isSpeakerphoneOn = speaker
                    val callSvc = Intent(this@MainActivity, VoiceCallService::class.java)
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                        startForegroundService(callSvc)
                    } else {
                        startService(callSvc)
                    }
                } else {
                    am?.mode = AudioManager.MODE_NORMAL
                    @Suppress("DEPRECATION")
                    am?.isSpeakerphoneOn = false
                    stopService(Intent(this@MainActivity, VoiceCallService::class.java))
                }
            } catch (_: Throwable) {
            }
        }

        @JavascriptInterface
        fun getNotificationPermission(): String {
            return if (Build.VERSION.SDK_INT >= 33) {
                if (checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED) {
                    "granted"
                } else {
                    "default"
                }
            } else {
                "granted"
            }
        }

        @JavascriptInterface
        fun requestNotificationPermission(): String {
            ensureNotificationChannel()
            if (Build.VERSION.SDK_INT >= 33 &&
                checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED
            ) {
                runOnUiThread {
                    requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), PERM_REQ)
                }
            }
            return getNotificationPermission()
        }

        @JavascriptInterface
        fun haptic(kind: String?) {
            val ms = when (kind) {
                "medium" -> 18L
                "success" -> 22L
                "error" -> 35L
                else -> 10L
            }
            @Suppress("DEPRECATION")
            val vibrator = getSystemService(Context.VIBRATOR_SERVICE) as? Vibrator ?: return
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                vibrator.vibrate(VibrationEffect.createOneShot(ms, VibrationEffect.DEFAULT_AMPLITUDE))
            } else {
                @Suppress("DEPRECATION")
                vibrator.vibrate(ms)
            }
        }

        @JavascriptInterface
        fun notify(title: String?, body: String?, tag: String?) {
            val nm = getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager ?: return
            val openIntent = Intent(this@MainActivity, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
            }
            val flags = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            } else {
                PendingIntent.FLAG_UPDATE_CURRENT
            }
            val pi = PendingIntent.getActivity(this@MainActivity, 0, openIntent, flags)

            val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                Notification.Builder(this@MainActivity, CHANNEL_ID)
            } else {
                @Suppress("DEPRECATION")
                Notification.Builder(this@MainActivity)
            }
            val notif = builder
                .setSmallIcon(R.drawable.ic_meow_notif)
                .setContentTitle(title?.ifBlank { "MeowMSG" } ?: "MeowMSG")
                .setContentText(body ?: "")
                .setAutoCancel(true)
                .setContentIntent(pi)
                .build()

            val id = (tag ?: "meow").hashCode()
            nm.notify(id, notif)
        }

        @JavascriptInterface
        fun shareText(title: String?, text: String?) {
            val payload = text?.takeIf { it.isNotBlank() } ?: return
            val shareIntent = Intent(Intent.ACTION_SEND).apply {
                type = "text/plain"
                putExtra(Intent.EXTRA_SUBJECT, title ?: "MeowMSG")
                putExtra(Intent.EXTRA_TEXT, payload)
            }
            startActivity(Intent.createChooser(shareIntent, title ?: "Share via MeowMSG"))
        }
    }
}
