# Ultimate iOS App

SwiftUI + WKWebView 外壳，要求 iOS 26 以上。界面用电脑上的网页，视频用原生播放器。

- **连接**：自动查找同一 Wi-Fi 的电脑、扫码或手动输入；自签名证书第一次连接时记下指纹，之后只认它。
- **播放器**：AVPlayer，放不了的格式（mkv / avi 等）由电脑实时换成 HLS；开了画质增强后改由 Metal 显示：VideoToolbox 低延迟插帧 / AI 超分、MetalFX 放大、SDR 转 HDR。
- **界面**：Liquid Glass 底部导航和播放器控制栏。
- 和网页的通信见 `comic_frontend/src/runtime/iosShell.js`。

## 打包

推送 `ios_app/` 下的改动，或在 GitHub 的 Actions 页手动运行 `ios`，完成后下载 `Ultimate-iOS-unsigned-xcode-27`（没有就用 `macos-26-intel` 那份），自己签名后安装。

在 Mac 上：`brew install xcodegen && xcodegen generate`，再用 Xcode 打开 `Ultimate.xcodeproj`。
