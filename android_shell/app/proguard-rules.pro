# 网页通过 addJavascriptInterface 调用的方法不能被混淆 / 删掉
-keepclassmembers class com.ultimate.remote.** {
    @android.webkit.JavascriptInterface <methods>;
}
-keepattributes JavascriptInterface

# mpv 的原生代码按名字回调 MPVLib 的静态方法（eventProperty / event / logMessage），整个类都要留着
-keep class dev.jdtech.mpv.** { *; }
