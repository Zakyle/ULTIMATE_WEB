# 网页通过 addJavascriptInterface 调用的方法不能被混淆 / 删掉
-keepclassmembers class com.ultimate.remote.** {
    @android.webkit.JavascriptInterface <methods>;
}
-keepattributes JavascriptInterface
