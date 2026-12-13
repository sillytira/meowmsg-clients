-keep class com.meowmsg.app.MainActivity { *; }
-keep class com.meowmsg.app.MainActivity$MeowJsBridge { *; }
-keepclassmembers class com.meowmsg.app.MainActivity$MeowJsBridge {
    @android.webkit.JavascriptInterface <methods>;
}
