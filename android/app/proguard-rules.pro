-keep class com.meowmsg.app.MainActivity { *; }
-keep class com.meowmsg.app.VoiceCallService { *; }
-keep class com.meowmsg.app.MainActivity$MeowJsBridge { *; }
-keepclassmembers class com.meowmsg.app.MainActivity$MeowJsBridge {
    @android.webkit.JavascriptInterface <methods>;
}
-dontwarn com.google.errorprone.annotations.**
-dontwarn javax.annotation.**
-keep class org.webrtc.** { *; }
