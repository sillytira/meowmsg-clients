-keep class com.meowmsg.app.MainActivity { *; }
-keep class com.meowmsg.app.MainActivity$MeowJsBridge { *; }
-keep class com.meowmsg.app.VoiceCallService { *; }
-keep class com.meowmsg.app.ScreenShareBridgeService { *; }
-keepclassmembers class com.meowmsg.app.MainActivity {
    native <methods>;
}
-keepclassmembers class com.meowmsg.app.MainActivity$MeowJsBridge {
    @android.webkit.JavascriptInterface <methods>;
}
