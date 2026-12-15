package com.meowmsg.lite;

import android.Manifest;
import android.annotation.SuppressLint;
import android.annotation.TargetApi;
import android.app.Activity;
import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.content.Context;
import android.content.Intent;
import android.content.pm.PackageManager;
import android.graphics.Color;
import android.graphics.Typeface;
import android.media.AudioAttributes;
import android.media.AudioDeviceCallback;
import android.media.AudioDeviceInfo;
import android.media.AudioFocusRequest;
import android.media.AudioManager;
import android.net.Uri;
import android.net.http.SslError;
import android.os.Build;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.os.VibrationEffect;
import android.os.Vibrator;
import android.view.Gravity;
import android.view.View;
import android.view.ViewGroup;
import android.view.WindowManager;
import android.webkit.ConsoleMessage;
import android.webkit.CookieManager;
import android.webkit.JavascriptInterface;
import android.webkit.PermissionRequest;
import android.webkit.SslErrorHandler;
import android.webkit.ValueCallback;
import android.webkit.WebChromeClient;
import android.webkit.WebResourceRequest;
import android.webkit.WebSettings;
import android.webkit.WebView;
import android.webkit.WebViewClient;
import android.widget.Button;
import android.widget.FrameLayout;
import android.widget.LinearLayout;
import android.widget.TextView;

import java.util.ArrayList;
import java.util.List;

/**
 * MeowMSG Lite for Android 5.0+ (API 21, Experimental).
 * Pure Android framework Java shell — strictly isolates API 23+/26+ classes so
 * Dalvik/ART on Android 5.0/5.1 never hits VerifyError/NoClassDefFoundError.
 */
public class MainActivity extends Activity {

    private static final String BASE_ORIGIN = "https://meow.tira.cat";
    private static final String START_URL = BASE_ORIGIN + "/?lite=1";
    private static final String APP_VERSION = "1.0.2-android5-lite";
    private static final String CHANNEL_ID = "meowmsg_lite_messages";
    private static final int FILE_CHOOSER_REQ = 5102;
    private static final int PERM_REQ = 5103;
    private static final int WEB_PERM_REQ = 5104;
    private static final int FLAG_IMMUTABLE_COMPAT = 0x04000000;

    private static final int COLOR_BG = Color.parseColor("#181A1F");
    private static final int COLOR_SURFACE = Color.parseColor("#242730");
    private static final int COLOR_ACCENT = Color.parseColor("#FFB067");
    private static final int COLOR_MUTED = Color.parseColor("#A4A8B3");

    private WebView webView;
    private LinearLayout splashView;
    private LinearLayout errorView;
    private TextView splashSubText;
    private TextView errorDetailText;
    private ValueCallback<Uri[]> fileUploadCallback;
    private PermissionRequest pendingWebPermissionRequest;
    private boolean splashHidden = false;
    private volatile boolean inCallAudioMode = false;
    private boolean preferSpeakerphone = true;
    private Object audioFocusRequestObj;
    private Object audioDeviceCallbackObj;
    private boolean pageHadLoadError = false;
    private int notifCounter = 1000;
    private String lastConsoleError = "";
    private String webViewVersionHint = "";

    private final Handler mainHandler = new Handler(Looper.getMainLooper());
    private int bootPollAttempts = 0;

    @SuppressLint({"SetJavaScriptEnabled", "AddJavascriptInterface"})
    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);

        try {
            getWindow().getDecorView().setBackgroundColor(COLOR_BG);
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.LOLLIPOP) {
                getWindow().setStatusBarColor(COLOR_BG);
                getWindow().setNavigationBarColor(COLOR_BG);
            }
        } catch (Throwable ignored) {
        }

        if (Build.VERSION.SDK_INT >= 26) {
            Api26Compat.ensureChannel(this, CHANNEL_ID);
        }
        if (Build.VERSION.SDK_INT >= 23) {
            Api23Compat.requestPermissionsIfNeeded(this, PERM_REQ);
        }

        FrameLayout root = new FrameLayout(this);
        root.setBackgroundColor(COLOR_BG);
        root.setLayoutParams(new ViewGroup.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.MATCH_PARENT
        ));

        // Flat Lollipop splash screen (zero GPU animations)
        splashView = new LinearLayout(this);
        splashView.setOrientation(LinearLayout.VERTICAL);
        splashView.setGravity(Gravity.CENTER);
        splashView.setBackgroundColor(COLOR_BG);

        TextView title = new TextView(this);
        title.setText("MeowMSG Lite");
        title.setTextSize(22f);
        title.setTypeface(Typeface.DEFAULT_BOLD);
        title.setTextColor(COLOR_ACCENT);
        title.setGravity(Gravity.CENTER);

        splashSubText = new TextView(this);
        splashSubText.setText("Android 5+ Performance Edition");
        splashSubText.setTextSize(12.5f);
        splashSubText.setTextColor(COLOR_MUTED);
        splashSubText.setGravity(Gravity.CENTER);
        splashSubText.setPadding(0, 10, 0, 0);

        splashView.addView(title);
        splashView.addView(splashSubText);

        // Flat offline / error / diagnostic fallback screen
        errorView = new LinearLayout(this);
        errorView.setOrientation(LinearLayout.VERTICAL);
        errorView.setGravity(Gravity.CENTER);
        errorView.setBackgroundColor(COLOR_BG);
        errorView.setPadding(48, 48, 48, 48);
        errorView.setVisibility(View.GONE);

        TextView errTitle = new TextView(this);
        errTitle.setText("Unable to load MeowMSG");
        errTitle.setTextSize(18f);
        errTitle.setTypeface(Typeface.DEFAULT_BOLD);
        errTitle.setTextColor(Color.WHITE);
        errTitle.setGravity(Gravity.CENTER);

        errorDetailText = new TextView(this);
        errorDetailText.setText("Check your internet connection and tap Retry.");
        errorDetailText.setTextSize(13f);
        errorDetailText.setTextColor(COLOR_MUTED);
        errorDetailText.setGravity(Gravity.CENTER);
        errorDetailText.setPadding(0, 14, 0, 24);

        LinearLayout errBtns = new LinearLayout(this);
        errBtns.setOrientation(LinearLayout.HORIZONTAL);
        errBtns.setGravity(Gravity.CENTER);

        Button retryBtn = new Button(this);
        retryBtn.setText("Retry");
        retryBtn.setBackgroundColor(COLOR_ACCENT);
        retryBtn.setTextColor(Color.parseColor("#181A1F"));
        retryBtn.setAllCaps(false);
        retryBtn.setPadding(34, 16, 34, 16);
        retryBtn.setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                reloadApp();
            }
        });

        View spacer = new View(this);
        spacer.setLayoutParams(new LinearLayout.LayoutParams(20, 1));

        Button browserBtn = new Button(this);
        browserBtn.setText("Open in Browser");
        browserBtn.setBackgroundColor(COLOR_SURFACE);
        browserBtn.setTextColor(Color.WHITE);
        browserBtn.setAllCaps(false);
        browserBtn.setPadding(30, 16, 30, 16);
        browserBtn.setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                openInExternalBrowser(START_URL);
            }
        });

        errBtns.addView(retryBtn);
        errBtns.addView(spacer);
        errBtns.addView(browserBtn);

        errorView.addView(errTitle);
        errorView.addView(errorDetailText);
        errorView.addView(errBtns);

        FrameLayout.LayoutParams match = new FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.MATCH_PARENT
        );

        try {
            webView = new WebView(this);
            webView.setBackgroundColor(COLOR_BG);
            webView.setOverScrollMode(View.OVER_SCROLL_NEVER);
            webView.setScrollBarStyle(View.SCROLLBARS_INSIDE_OVERLAY);

            WebSettings settings = webView.getSettings();
            settings.setJavaScriptEnabled(true);
            settings.setDomStorageEnabled(true);
            settings.setDatabaseEnabled(true);
            settings.setCacheMode(WebSettings.LOAD_DEFAULT);
            settings.setMediaPlaybackRequiresUserGesture(false);
            settings.setAllowFileAccess(true);
            settings.setAllowContentAccess(true);
            settings.setUseWideViewPort(true);
            settings.setLoadWithOverviewMode(true);
            settings.setSupportZoom(false);
            settings.setBuiltInZoomControls(false);
            settings.setDisplayZoomControls(false);
            settings.setMixedContentMode(WebSettings.MIXED_CONTENT_NEVER_ALLOW);
            String baseUa = settings.getUserAgentString();
            webViewVersionHint = extractChromeVersion(baseUa);
            settings.setUserAgentString(baseUa + " MeowMSGAndroid5Lite/1.0");

            try {
                CookieManager cm = CookieManager.getInstance();
                cm.setAcceptCookie(true);
                cm.setAcceptThirdPartyCookies(webView, true);
            } catch (Throwable ignored) {
            }

            webView.addJavascriptInterface(new MeowLiteBridge(), "MeowNative");

            webView.setWebViewClient(new WebViewClient() {
                @Override
                public boolean shouldOverrideUrlLoading(WebView view, WebResourceRequest request) {
                    if (request == null || request.getUrl() == null) return false;
                    return handleUrlNavigation(request.getUrl());
                }

                @SuppressWarnings("deprecation")
                @Override
                public boolean shouldOverrideUrlLoading(WebView view, String url) {
                    if (url == null) return false;
                    return handleUrlNavigation(Uri.parse(url));
                }

                @Override
                public void onPageFinished(WebView view, String url) {
                    super.onPageFinished(view, url);
                    if (pageHadLoadError) {
                        return;
                    }
                    try {
                        view.evaluateJavascript(
                                "document.documentElement.setAttribute('data-lite-mode','on');",
                                null
                        );
                    } catch (Throwable ignored) {
                    }
                    installAndroidAudioAndIceHelper(view);
                    startBootWatchdog();
                }

                @Override
                public void onReceivedSslError(WebView view, SslErrorHandler handler, SslError error) {
                    pageHadLoadError = true;
                    if (handler != null) {
                        handler.cancel();
                    }
                    String codeMsg = error != null ? ("SSL code " + error.getPrimaryError()) : "SSL certificate error";
                    showOfflineError(
                            "Secure HTTPS handshake failed (" + codeMsg + ").\n"
                                    + "Your phone's Android System WebView or root certificates may be outdated.\n"
                                    + "Update Android System WebView or tap Open in Browser."
                    );
                }

                @SuppressWarnings("deprecation")
                @Override
                public void onReceivedError(WebView view, int errorCode, String description, String failingUrl) {
                    pageHadLoadError = true;
                    String msg = (description != null && !description.isEmpty())
                            ? description
                            : ("Network error (" + errorCode + ")");
                    showOfflineError(msg + "\nCheck your Wi-Fi or mobile data and try again.");
                }
            });

            webView.setWebChromeClient(new WebChromeClient() {
                @Override
                public void onPermissionRequest(final PermissionRequest request) {
                    if (request == null) return;
                    runOnUiThread(new Runnable() {
                        @Override
                        public void run() {
                            handleWebPermissionRequest(request);
                        }
                    });
                }

                @Override
                public void onPermissionRequestCanceled(PermissionRequest request) {
                    if (pendingWebPermissionRequest == request) {
                        pendingWebPermissionRequest = null;
                    }
                    super.onPermissionRequestCanceled(request);
                }

                @Override
                public boolean onConsoleMessage(ConsoleMessage consoleMessage) {
                    if (consoleMessage != null
                            && consoleMessage.messageLevel() == ConsoleMessage.MessageLevel.ERROR
                            && lastConsoleError.isEmpty()) {
                        String msg = consoleMessage.message();
                        if (msg != null && !msg.isEmpty()) {
                            lastConsoleError = msg;
                        }
                    }
                    return super.onConsoleMessage(consoleMessage);
                }

                @Override
                public boolean onShowFileChooser(
                        WebView view,
                        ValueCallback<Uri[]> filePathCallback,
                        FileChooserParams fileChooserParams
                ) {
                    if (fileUploadCallback != null) {
                        fileUploadCallback.onReceiveValue(null);
                    }
                    fileUploadCallback = filePathCallback;
                    try {
                        Intent intent = fileChooserParams != null
                                ? fileChooserParams.createIntent()
                                : createFallbackFileIntent();
                        startActivityForResult(intent, FILE_CHOOSER_REQ);
                        return true;
                    } catch (Throwable ignored) {
                        fileUploadCallback = null;
                        return false;
                    }
                }
            });

            root.addView(webView, match);
        } catch (Throwable t) {
            webView = null;
            pageHadLoadError = true;
            showOfflineError("Android System WebView failed to initialize (" + t.getClass().getSimpleName() + ").\nTap Open in Browser to use MeowMSG.");
        }

        root.addView(splashView, match);
        root.addView(errorView, match);
        setContentView(root);

        if (webView != null) {
            String initialUrl = resolveIncomingUrl(getIntent() != null ? getIntent().getDataString() : null);
            webView.loadUrl(initialUrl != null ? initialUrl : START_URL);
        }
    }

    private void reloadApp() {
        mainHandler.removeCallbacksAndMessages(null);
        pageHadLoadError = false;
        lastConsoleError = "";
        bootPollAttempts = 0;
        splashHidden = false;
        errorView.setVisibility(View.GONE);
        splashView.setVisibility(View.VISIBLE);
        splashSubText.setText("Reconnecting...");
        if (webView != null) {
            webView.loadUrl(START_URL);
        }
    }

    private void startBootWatchdog() {
        mainHandler.removeCallbacksAndMessages(null);
        bootPollAttempts = 0;
        pollBootStatus();
    }

    private void pollBootStatus() {
        if (webView == null || pageHadLoadError || splashHidden) return;
        webView.evaluateJavascript(
                "(function(){try{"
                        + "if(window.__meowBootError){return 'ERR:'+window.__meowBootError;}"
                        + "var r=document.getElementById('root');"
                        + "if(r&&r.children&&r.children.length>0){return 'OK';}"
                        + "return 'WAIT';"
                        + "}catch(e){return 'ERR:'+(e&&e.message?e.message:String(e));}})();",
                new ValueCallback<String>() {
                    @Override
                    public void onReceiveValue(String value) {
                        if (pageHadLoadError || splashHidden) return;
                        String clean = value == null ? "" : value.replace("\"", "").trim();
                        if ("OK".equals(clean)) {
                            hideSplash();
                            errorView.setVisibility(View.GONE);
                            return;
                        }
                        if (clean.startsWith("ERR:")) {
                            String errMsg = clean.substring(4);
                            showOfflineError("Web app error" + webViewSuffix() + ": " + errMsg);
                            return;
                        }
                        bootPollAttempts++;
                        if (bootPollAttempts == 5) {
                            splashSubText.setText("Loading interface...");
                        }
                        if (bootPollAttempts >= 18) {
                            // ~9 seconds elapsed and #root never rendered
                            String extra = lastConsoleError.isEmpty() ? "" : ("\nDetail: " + lastConsoleError);
                            showOfflineError(
                                    "MeowMSG could not finish loading inside WebView" + webViewSuffix() + "."
                                            + extra
                                            + "\nTap Retry, or Open in Browser if WebView is outdated."
                            );
                            return;
                        }
                        mainHandler.postDelayed(new Runnable() {
                            @Override
                            public void run() {
                                pollBootStatus();
                            }
                        }, 500);
                    }
                }
        );
    }

    private String webViewSuffix() {
        return webViewVersionHint.isEmpty() ? "" : (" (WebView " + webViewVersionHint + ")");
    }

    private static String extractChromeVersion(String ua) {
        if (ua == null) return "";
        int idx = ua.indexOf("Chrome/");
        if (idx < 0) return "";
        int start = idx + 7;
        int end = start;
        while (end < ua.length()) {
            char c = ua.charAt(end);
            if ((c >= '0' && c <= '9') || c == '.') {
                end++;
            } else {
                break;
            }
        }
        return end > start ? ua.substring(start, end) : "";
    }

    private Intent createFallbackFileIntent() {
        Intent intent = new Intent(Intent.ACTION_GET_CONTENT);
        intent.addCategory(Intent.CATEGORY_OPENABLE);
        intent.setType("*/*");
        return intent;
    }

    private boolean handleUrlNavigation(Uri uri) {
        if (uri == null) return false;
        String host = uri.getHost();
        if (host != null && (host.equals("meow.tira.cat") || host.endsWith(".meow.tira.cat"))) {
            return false;
        }
        openInExternalBrowser(uri.toString());
        return true;
    }

    private void openInExternalBrowser(String url) {
        try {
            startActivity(new Intent(Intent.ACTION_VIEW, Uri.parse(url)));
        } catch (Throwable ignored) {
        }
    }

    private void hideSplash() {
        if (splashHidden) return;
        splashHidden = true;
        splashView.setVisibility(View.GONE);
    }

    private void showOfflineError(final String detail) {
        runOnUiThread(new Runnable() {
            @Override
            public void run() {
                hideSplash();
                errorDetailText.setText(detail);
                errorView.setVisibility(View.VISIBLE);
            }
        });
    }

    private String resolveIncomingUrl(String raw) {
        if (raw == null) return null;
        String incoming = raw.trim();
        if (incoming.startsWith(BASE_ORIGIN)) {
            return incoming.contains("lite=1")
                    ? incoming
                    : incoming + (incoming.contains("?") ? "&lite=1" : "?lite=1");
        }
        if (incoming.startsWith("meowmsg://")) {
            String rest = incoming.substring("meowmsg://".length());
            while (rest.startsWith("/")) rest = rest.substring(1);
            if (!rest.isEmpty()) {
                return BASE_ORIGIN + "/" + rest + (rest.contains("?") ? "&lite=1" : "?lite=1");
            }
            return START_URL;
        }
        return null;
    }

    @Override
    protected void onNewIntent(Intent intent) {
        super.onNewIntent(intent);
        String url = resolveIncomingUrl(intent != null ? intent.getDataString() : null);
        if (url != null && webView != null) {
            pageHadLoadError = false;
            webView.loadUrl(url);
        }
    }

    @Override
    protected void onActivityResult(int requestCode, int resultCode, Intent data) {
        if (requestCode == FILE_CHOOSER_REQ) {
            Uri[] result = WebChromeClient.FileChooserParams.parseResult(resultCode, data);
            if (fileUploadCallback != null) {
                fileUploadCallback.onReceiveValue(result);
                fileUploadCallback = null;
            }
            return;
        }
        super.onActivityResult(requestCode, resultCode, data);
    }

    @SuppressWarnings("deprecation")
    @Override
    public void onBackPressed() {
        if (webView == null || errorView.getVisibility() == View.VISIBLE) {
            super.onBackPressed();
            return;
        }
        webView.evaluateJavascript(
                "(function(){return !!(window.__meowHandleAndroidBack && window.__meowHandleAndroidBack());})();",
                new ValueCallback<String>() {
                    @Override
                    public void onReceiveValue(String handled) {
                        if ("true".equals(handled)) {
                            return;
                        }
                        if (webView.canGoBack()) {
                            webView.goBack();
                        } else {
                            MainActivity.super.onBackPressed();
                        }
                    }
                }
        );
    }

    @Override
    protected void onResume() {
        super.onResume();
        if (webView != null) {
            webView.onResume();
            webView.resumeTimers();
        }
    }

    @Override
    protected void onPause() {
        try {
            CookieManager.getInstance().flush();
        } catch (Throwable ignored) {
        }
        if (webView != null && !inCallAudioMode) {
            webView.onPause();
        }
        super.onPause();
    }

    @Override
    protected void onDestroy() {
        mainHandler.removeCallbacksAndMessages(null);
        applyCallAudioMode(false, false);
        if (pendingWebPermissionRequest != null) {
            try {
                pendingWebPermissionRequest.deny();
            } catch (Throwable ignored) {
            }
            pendingWebPermissionRequest = null;
        }
        if (webView != null) {
            webView.destroy();
            webView = null;
        }
        super.onDestroy();
    }

    private void handleWebPermissionRequest(PermissionRequest request) {
        if (Build.VERSION.SDK_INT < 23) {
            try {
                request.grant(request.getResources());
            } catch (Throwable ignored) {
            }
            return;
        }
        String[] missing = Api23Compat.missingMediaPermissions(this, request.getResources());
        if (missing.length == 0) {
            Api23Compat.grantFiltered(this, request);
            return;
        }
        if (pendingWebPermissionRequest != null && pendingWebPermissionRequest != request) {
            try {
                pendingWebPermissionRequest.deny();
            } catch (Throwable ignored) {
            }
        }
        pendingWebPermissionRequest = request;
        Api23Compat.requestPermissions(this, missing, WEB_PERM_REQ);
    }

    @Override
    public void onRequestPermissionsResult(int requestCode, String[] permissions, int[] grantResults) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults);
        if (requestCode == WEB_PERM_REQ) {
            PermissionRequest req = pendingWebPermissionRequest;
            pendingWebPermissionRequest = null;
            if (req != null && Build.VERSION.SDK_INT >= 23) {
                Api23Compat.grantFiltered(this, req);
            }
        }
    }

    private void installAndroidAudioAndIceHelper(WebView view) {
        if (view == null) return;
        String script = "(function(){"
                + "if(window.__meowAndroidAudioHelperInstalled)return;"
                + "window.__meowAndroidAudioHelperInstalled=true;"
                + "try{"
                + "var unlockCtx=function(){"
                + "try{var AC=window.AudioContext||window.webkitAudioContext;if(!AC)return;"
                + "if(!window.__meowUnlockAudioCtx){window.__meowUnlockAudioCtx=new AC();}"
                + "if(window.__meowUnlockAudioCtx.state==='suspended'){window.__meowUnlockAudioCtx.resume().catch(function(){});}"
                + "}catch(e){}};"
                + "window.addEventListener('touchstart',unlockCtx,{passive:true});"
                + "window.addEventListener('click',unlockCtx,{passive:true});"
                + "var bindAudioStream=function(el,stream){"
                + "if(!el||!stream||typeof stream.getAudioTracks!=='function')return;"
                + "var tryPlay=function(){try{if(!el.muted&&el.srcObject===stream){var p=el.play();if(p&&typeof p.catch==='function')p.catch(function(){});}}catch(e){}};"
                + "var attachTrack=function(t){if(!t||t.__meowUnmuteBound)return;t.__meowUnmuteBound=true;try{t.addEventListener('unmute',tryPlay);}catch(e){}};"
                + "try{var ts=stream.getAudioTracks();for(var i=0;i<ts.length;i++)attachTrack(ts[i]);"
                + "if(!stream.__meowAddTrackBound){stream.__meowAddTrackBound=true;stream.addEventListener('addtrack',function(ev){if(ev&&ev.track&&ev.track.kind==='audio'){attachTrack(ev.track);tryPlay();}});}"
                + "}catch(e){}"
                + "tryPlay();"
                + "};"
                + "var desc=Object.getOwnPropertyDescriptor(HTMLMediaElement.prototype,'srcObject');"
                + "if(desc&&desc.set&&desc.configurable){"
                + "Object.defineProperty(HTMLMediaElement.prototype,'srcObject',{configurable:true,enumerable:desc.enumerable,get:desc.get,set:function(v){"
                + "desc.set.call(this,v);"
                + "if(this.tagName==='AUDIO'&&v&&typeof v.getAudioTracks==='function'){bindAudioStream(this,v);}"
                + "}});"
                + "}"
                + "window.__meowResyncAudioEls=function(){try{unlockCtx();var els=document.querySelectorAll('audio');for(var i=0;i<els.length;i++){if(els[i]&&els[i].srcObject){bindAudioStream(els[i],els[i].srcObject);}}}catch(e){}};"
                + "window.__meowResyncAudioEls();"
                + "if(window.RTCPeerConnection&&window.RTCPeerConnection.prototype){"
                + "var origAddIce=window.RTCPeerConnection.prototype.addIceCandidate;"
                + "if(typeof origAddIce==='function'){"
                + "window.RTCPeerConnection.prototype.addIceCandidate=function(c){"
                + "if(!c)return Promise.resolve();"
                + "var n=c;try{if(typeof c==='string'){n={candidate:c,sdpMid:'0',sdpMLineIndex:0};}"
                + "else if(typeof c==='object'){if(!c.candidate)return origAddIce.call(this,null).catch(function(){});"
                + "if(c.sdpMid==null&&c.sdpMLineIndex==null){n=Object.assign({},c,{sdpMLineIndex:0});}}}catch(e){}"
                + "return origAddIce.call(this,n);};"
                + "}"
                + "}"
                + "}catch(e){}"
                + "})();";
        try {
            view.evaluateJavascript(script, null);
        } catch (Throwable ignored) {
        }
    }

    @SuppressWarnings("deprecation")
    private void applyCallAudioMode(final boolean active, final boolean speaker) {
        inCallAudioMode = active;
        preferSpeakerphone = speaker;
        runOnUiThread(new Runnable() {
            @Override
            public void run() {
                try {
                    if (active) {
                        getWindow().addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
                    } else {
                        getWindow().clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
                    }
                } catch (Throwable ignored) {
                }

                if (active) {
                    startVoiceCallService();
                } else {
                    stopVoiceCallService();
                }

                try {
                    AudioManager am = (AudioManager) getSystemService(Context.AUDIO_SERVICE);
                    if (am != null) {
                        if (active) {
                            if (Build.VERSION.SDK_INT >= 26) {
                                audioFocusRequestObj = Api26Compat.requestCallAudioFocus(am, audioFocusRequestObj);
                            } else {
                                am.requestAudioFocus(null, AudioManager.STREAM_VOICE_CALL, AudioManager.AUDIOFOCUS_GAIN);
                            }
                            am.setMode(AudioManager.MODE_IN_COMMUNICATION);
                            applyCommunicationAudioRouting(am, speaker);
                            if (Build.VERSION.SDK_INT >= 23) {
                                audioDeviceCallbackObj = Api23Compat.registerAudioDeviceListener(
                                        am,
                                        audioDeviceCallbackObj,
                                        mainHandler,
                                        new Runnable() {
                                            @Override
                                            public void run() {
                                                if (inCallAudioMode) {
                                                    applyCommunicationAudioRouting(am, preferSpeakerphone);
                                                }
                                            }
                                        }
                                );
                            }
                            setVolumeControlStream(AudioManager.STREAM_VOICE_CALL);
                        } else {
                            if (Build.VERSION.SDK_INT >= 23) {
                                Api23Compat.unregisterAudioDeviceListener(am, audioDeviceCallbackObj);
                                audioDeviceCallbackObj = null;
                            }
                            if (Build.VERSION.SDK_INT >= 31) {
                                Api31Compat.clearCommunicationDevice(am);
                            } else {
                                am.setSpeakerphoneOn(false);
                            }
                            am.setMode(AudioManager.MODE_NORMAL);
                            if (Build.VERSION.SDK_INT >= 26) {
                                Api26Compat.abandonCallAudioFocus(am, audioFocusRequestObj);
                                audioFocusRequestObj = null;
                            } else {
                                am.abandonAudioFocus(null);
                            }
                            setVolumeControlStream(AudioManager.USE_DEFAULT_STREAM_TYPE);
                        }
                    }
                } catch (Throwable ignored) {
                }
            }
        });
    }

    @SuppressWarnings("deprecation")
    private void applyCommunicationAudioRouting(AudioManager am, boolean speaker) {
        try {
            if (Build.VERSION.SDK_INT >= 31) {
                if (Api31Compat.applyCommunicationRouting(am, speaker)) {
                    return;
                }
            }
            boolean hasExternal = Build.VERSION.SDK_INT >= 23
                    ? Api23Compat.hasExternalAudioOutput(am)
                    : (am.isWiredHeadsetOn() || am.isBluetoothScoOn() || am.isBluetoothA2dpOn());
            am.setSpeakerphoneOn(speaker && !hasExternal);
        } catch (Throwable ignored) {
        }
    }

    private void startVoiceCallService() {
        try {
            Intent svc = new Intent(this, VoiceCallService.class);
            if (Build.VERSION.SDK_INT >= 26) {
                Api26Compat.startForegroundService(this, svc);
            } else {
                startService(svc);
            }
        } catch (Throwable ignored) {
        }
    }

    private void stopVoiceCallService() {
        try {
            stopService(new Intent(this, VoiceCallService.class));
        } catch (Throwable ignored) {
        }
    }

    @SuppressWarnings("deprecation")
    private void showLocalNotification(String title, String body) {
        try {
            NotificationManager nm = (NotificationManager) getSystemService(Context.NOTIFICATION_SERVICE);
            if (nm == null) return;

            Intent launch = new Intent(this, MainActivity.class);
            launch.addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP | Intent.FLAG_ACTIVITY_CLEAR_TOP);
            int flags = PendingIntent.FLAG_UPDATE_CURRENT;
            if (Build.VERSION.SDK_INT >= 23) {
                flags |= FLAG_IMMUTABLE_COMPAT;
            }
            PendingIntent pi = PendingIntent.getActivity(this, 0, launch, flags);

            Notification.Builder builder = Build.VERSION.SDK_INT >= 26
                    ? Api26Compat.newBuilder(this, CHANNEL_ID)
                    : new Notification.Builder(this);

            builder.setSmallIcon(R.drawable.ic_meow_notif)
                    .setContentTitle(title != null && !title.isEmpty() ? title : "MeowMSG")
                    .setContentText(body != null ? body : "")
                    .setAutoCancel(true)
                    .setContentIntent(pi);

            if (Build.VERSION.SDK_INT < 26) {
                builder.setPriority(Notification.PRIORITY_HIGH);
            }

            nm.notify(++notifCounter, builder.build());
        } catch (Throwable ignored) {
        }
    }

    @SuppressWarnings("deprecation")
    private void triggerHaptic(String kind) {
        try {
            Vibrator v = (Vibrator) getSystemService(Context.VIBRATOR_SERVICE);
            if (v == null || !v.hasVibrator()) return;
            long ms = "medium".equals(kind) ? 28L : 14L;
            if (Build.VERSION.SDK_INT >= 26) {
                Api26Compat.vibrate(v, ms);
            } else {
                v.vibrate(ms);
            }
        } catch (Throwable ignored) {
        }
    }

    @TargetApi(23)
    private static final class Api23Compat {
        static void requestPermissionsIfNeeded(Activity activity, int reqCode) {
            try {
                List<String> needed = new ArrayList<>();
                if (activity.checkSelfPermission(Manifest.permission.RECORD_AUDIO) != PackageManager.PERMISSION_GRANTED) {
                    needed.add(Manifest.permission.RECORD_AUDIO);
                }
                if (activity.checkSelfPermission(Manifest.permission.CAMERA) != PackageManager.PERMISSION_GRANTED) {
                    needed.add(Manifest.permission.CAMERA);
                }
                if (Build.VERSION.SDK_INT >= 33
                        && activity.checkSelfPermission("android.permission.POST_NOTIFICATIONS") != PackageManager.PERMISSION_GRANTED) {
                    needed.add("android.permission.POST_NOTIFICATIONS");
                }
                if (!needed.isEmpty()) {
                    activity.requestPermissions(needed.toArray(new String[0]), reqCode);
                }
            } catch (Throwable ignored) {
            }
        }

        static String[] missingMediaPermissions(Activity activity, String[] resources) {
            List<String> missing = new ArrayList<>();
            if (resources == null) return new String[0];
            for (String res : resources) {
                if (PermissionRequest.RESOURCE_AUDIO_CAPTURE.equals(res)
                        && activity.checkSelfPermission(Manifest.permission.RECORD_AUDIO) != PackageManager.PERMISSION_GRANTED
                        && !missing.contains(Manifest.permission.RECORD_AUDIO)) {
                    missing.add(Manifest.permission.RECORD_AUDIO);
                }
                if (PermissionRequest.RESOURCE_VIDEO_CAPTURE.equals(res)
                        && activity.checkSelfPermission(Manifest.permission.CAMERA) != PackageManager.PERMISSION_GRANTED
                        && !missing.contains(Manifest.permission.CAMERA)) {
                    missing.add(Manifest.permission.CAMERA);
                }
            }
            return missing.toArray(new String[0]);
        }

        static void requestPermissions(Activity activity, String[] perms, int reqCode) {
            try {
                activity.requestPermissions(perms, reqCode);
            } catch (Throwable ignored) {
            }
        }

        static void grantFiltered(Activity activity, PermissionRequest request) {
            try {
                String[] resources = request.getResources();
                if (resources == null) {
                    request.deny();
                    return;
                }
                List<String> allowed = new ArrayList<>();
                for (String res : resources) {
                    if (PermissionRequest.RESOURCE_AUDIO_CAPTURE.equals(res)) {
                        if (activity.checkSelfPermission(Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED) {
                            allowed.add(res);
                        }
                    } else if (PermissionRequest.RESOURCE_VIDEO_CAPTURE.equals(res)) {
                        if (activity.checkSelfPermission(Manifest.permission.CAMERA) == PackageManager.PERMISSION_GRANTED) {
                            allowed.add(res);
                        }
                    } else {
                        allowed.add(res);
                    }
                }
                if (!allowed.isEmpty()) {
                    request.grant(allowed.toArray(new String[0]));
                } else {
                    request.deny();
                }
            } catch (Throwable ignored) {
            }
        }

        static boolean hasExternalAudioOutput(AudioManager am) {
            try {
                AudioDeviceInfo[] outputs = am.getDevices(AudioManager.GET_DEVICES_OUTPUTS);
                for (AudioDeviceInfo dev : outputs) {
                    int t = dev.getType();
                    if (t == AudioDeviceInfo.TYPE_WIRED_HEADSET
                            || t == AudioDeviceInfo.TYPE_WIRED_HEADPHONES
                            || t == AudioDeviceInfo.TYPE_USB_HEADSET
                            || t == AudioDeviceInfo.TYPE_BLUETOOTH_SCO
                            || t == AudioDeviceInfo.TYPE_BLUETOOTH_A2DP) {
                        return true;
                    }
                }
            } catch (Throwable ignored) {
            }
            return false;
        }

        static Object registerAudioDeviceListener(
                AudioManager am,
                Object existingCb,
                Handler handler,
                final Runnable onChanged
        ) {
            if (existingCb != null) return existingCb;
            AudioDeviceCallback cb = new AudioDeviceCallback() {
                @Override
                public void onAudioDevicesAdded(AudioDeviceInfo[] addedDevices) {
                    onChanged.run();
                }

                @Override
                public void onAudioDevicesRemoved(AudioDeviceInfo[] removedDevices) {
                    onChanged.run();
                }
            };
            am.registerAudioDeviceCallback(cb, handler);
            return cb;
        }

        static void unregisterAudioDeviceListener(AudioManager am, Object cbObj) {
            if (cbObj instanceof AudioDeviceCallback) {
                try {
                    am.unregisterAudioDeviceCallback((AudioDeviceCallback) cbObj);
                } catch (Throwable ignored) {
                }
            }
        }

        static String notificationPermissionState(Context ctx) {
            try {
                if (Build.VERSION.SDK_INT >= 33) {
                    return ctx.checkSelfPermission("android.permission.POST_NOTIFICATIONS") == PackageManager.PERMISSION_GRANTED
                            ? "granted"
                            : "denied";
                }
            } catch (Throwable ignored) {
            }
            return "granted";
        }
    }

    @TargetApi(26)
    private static final class Api26Compat {
        static void ensureChannel(Context ctx, String channelId) {
            try {
                NotificationManager nm = (NotificationManager) ctx.getSystemService(Context.NOTIFICATION_SERVICE);
                if (nm == null) return;
                NotificationChannel ch = new NotificationChannel(
                        channelId,
                        "MeowMSG Lite Messages",
                        NotificationManager.IMPORTANCE_HIGH
                );
                ch.setDescription("Direct messages, mentions, and voice calls");
                ch.enableVibration(true);
                nm.createNotificationChannel(ch);
            } catch (Throwable ignored) {
            }
        }

        static Notification.Builder newBuilder(Context ctx, String channelId) {
            return new Notification.Builder(ctx, channelId);
        }

        static void vibrate(Vibrator v, long ms) {
            v.vibrate(VibrationEffect.createOneShot(ms, VibrationEffect.DEFAULT_AMPLITUDE));
        }

        static void startForegroundService(Context ctx, Intent svc) {
            ctx.startForegroundService(svc);
        }

        static Object requestCallAudioFocus(AudioManager am, Object existingReq) {
            AudioFocusRequest req = existingReq instanceof AudioFocusRequest ? (AudioFocusRequest) existingReq : null;
            if (req == null) {
                AudioAttributes attrs = new AudioAttributes.Builder()
                        .setUsage(AudioAttributes.USAGE_VOICE_COMMUNICATION)
                        .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
                        .build();
                req = new AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN)
                        .setAudioAttributes(attrs)
                        .build();
            }
            am.requestAudioFocus(req);
            return req;
        }

        static void abandonCallAudioFocus(AudioManager am, Object reqObj) {
            if (reqObj instanceof AudioFocusRequest) {
                am.abandonAudioFocusRequest((AudioFocusRequest) reqObj);
            }
        }
    }

    @TargetApi(31)
    private static final class Api31Compat {
        static boolean applyCommunicationRouting(AudioManager am, boolean speaker) {
            try {
                List<AudioDeviceInfo> devices = am.getAvailableCommunicationDevices();
                AudioDeviceInfo wired = null;
                AudioDeviceInfo bluetooth = null;
                AudioDeviceInfo builtInSpeaker = null;
                AudioDeviceInfo earpiece = null;
                for (AudioDeviceInfo dev : devices) {
                    int t = dev.getType();
                    if (wired == null && (t == AudioDeviceInfo.TYPE_WIRED_HEADSET
                            || t == AudioDeviceInfo.TYPE_WIRED_HEADPHONES
                            || t == AudioDeviceInfo.TYPE_USB_HEADSET)) {
                        wired = dev;
                    } else if (bluetooth == null && (t == AudioDeviceInfo.TYPE_BLE_HEADSET
                            || t == AudioDeviceInfo.TYPE_BLUETOOTH_SCO
                            || t == AudioDeviceInfo.TYPE_HEARING_AID)) {
                        bluetooth = dev;
                    } else if (builtInSpeaker == null && t == AudioDeviceInfo.TYPE_BUILTIN_SPEAKER) {
                        builtInSpeaker = dev;
                    } else if (earpiece == null && t == AudioDeviceInfo.TYPE_BUILTIN_EARPIECE) {
                        earpiece = dev;
                    }
                }
                AudioDeviceInfo target = wired != null ? wired : (bluetooth != null ? bluetooth : (speaker ? builtInSpeaker : earpiece));
                if (target != null) {
                    am.setCommunicationDevice(target);
                }
                return true;
            } catch (Throwable ignored) {
                return false;
            }
        }

        static void clearCommunicationDevice(AudioManager am) {
            try {
                am.clearCommunicationDevice();
            } catch (Throwable ignored) {
            }
        }
    }

    public final class MeowLiteBridge {
        @JavascriptInterface
        public boolean isNativeApp() {
            return true;
        }

        @JavascriptInterface
        public boolean isLiteMode() {
            return true;
        }

        @JavascriptInterface
        public String getAppVersion() {
            return APP_VERSION;
        }

        @JavascriptInterface
        public String getNotificationPermission() {
            if (Build.VERSION.SDK_INT >= 23) {
                return Api23Compat.notificationPermissionState(MainActivity.this);
            }
            return "granted";
        }

        @JavascriptInterface
        public String requestNotificationPermission() {
            if (Build.VERSION.SDK_INT >= 23) {
                Api23Compat.requestPermissionsIfNeeded(MainActivity.this, PERM_REQ);
            }
            return getNotificationPermission();
        }

        @JavascriptInterface
        public void notify(String title, String body, String tag) {
            showLocalNotification(title, body);
        }

        @JavascriptInterface
        public void haptic(String kind) {
            triggerHaptic(kind);
        }

        @JavascriptInterface
        public void setCallAudioMode(boolean active, boolean speaker) {
            applyCallAudioMode(active, speaker);
            if (active) {
                mainHandler.postDelayed(new Runnable() {
                    @Override
                    public void run() {
                        if (webView != null) {
                            try {
                                webView.evaluateJavascript(
                                        "window.__meowResyncAudioEls && window.__meowResyncAudioEls();",
                                        null
                                );
                            } catch (Throwable ignored) {
                            }
                        }
                    }
                }, 350);
            }
        }

        @JavascriptInterface
        public void shareText(String title, String text) {
            try {
                Intent share = new Intent(Intent.ACTION_SEND);
                share.setType("text/plain");
                share.putExtra(Intent.EXTRA_SUBJECT, title != null ? title : "MeowMSG");
                share.putExtra(Intent.EXTRA_TEXT, text != null ? text : "");
                startActivity(Intent.createChooser(share, "Share via"));
            } catch (Throwable ignored) {
            }
        }
    }
}
