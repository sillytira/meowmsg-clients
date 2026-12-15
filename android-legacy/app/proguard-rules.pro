-keep class com.meowmsg.lite.MainActivity { *; }
-keep class com.meowmsg.lite.VoiceCallService { *; }
-keep class com.meowmsg.lite.MainActivity$MeowLiteBridge { *; }
-keepclassmembers class com.meowmsg.lite.MainActivity$MeowLiteBridge {
    @android.webkit.JavascriptInterface <methods>;
}
