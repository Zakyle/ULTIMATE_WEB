# Ultimate iOS App

SwiftUI + WKWebView 外壳，要求 iOS 26 以上。视频本地库（筛选、多选管理、导入、失效清理）、视频详情（编辑信息、封面、预览图、分P）、漫画阅读器和播放器是原生界面（`Sources/Native`、`Sources/Player`），不再跳网页版；其余页面（我的、设置、同步、预览库等）仍用电脑上的网页。

- **连接**：自动查找同一 Wi-Fi 的电脑、扫码或手动输入；自签名证书第一次连接时记下指纹，之后只认它。
- **播放器**：mp4 / mov 用 AVPlayer；mkv / avi 等用 [AetherEngine](https://github.com/superuser404notfound/AetherEngine)（FFmpeg）在手机上直接拆封装；都放不了再由电脑实时换成 HLS。
- **画质增强**：Metal 显示，VideoToolbox 低延迟插帧 / AI 超分、MetalFX 放大、SDR 转 HDR；软件解码的格式（VP9、老 avi 等）用不了。
- **特效字幕**：电脑给出 ASS 原文和字体，手机用 [libass](https://github.com/mihai8804858/swift-libass) 画在画面上；系统小窗里看不到。
- **界面**：Liquid Glass 底部导航和播放器；网页的切页、侧滑返回由 App 来动（`PageStage.swift`）。
- 和网页的通信见 `comic_frontend/src/runtime/iosShell.js`。

## 打包

推送 `ios_app/` 下的改动，或在 GitHub 的 Actions 页手动运行 `ios`，完成后下载 `Ultimate-iOS-unsigned-xcode-27`（没有就用 `macos-26-intel` 那份），自己签名后安装。

在 Mac 上：`brew install xcodegen && xcodegen generate`，再用 Xcode 打开 `Ultimate.xcodeproj`。
