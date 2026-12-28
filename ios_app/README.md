# Ultimate iOS App

SwiftUI + WKWebView 外壳，要求 iOS 26 以上。首页、本地库、预览库、随机流、订阅、「管理」、详情页、漫画阅读器和播放器都是原生界面（`Sources/Native`、`Sources/Player`），首页在 `Native/Home.swift`，全网搜索在 `Native/Search.swift`；网页留在底下，负责路由、字幕和续播。

- **锁屏码**：4 或 6 位数字，可用面容 / 指纹；在「系统设置 › 通用 › 锁屏」里开（`AppLock.swift`）。锁屏是单独的窗口，盖住播放器和弹出的面板，网页不参与。设了锁屏码后，系统锁屏和控制中心的播放卡片默认只显示「Ultimate」，不写片名和封面（可关）。忘了只能删掉 App 重装。
- **连接**：自动查找同一 Wi-Fi 的电脑、扫码或手动输入；自签名证书第一次连接时记下指纹，之后只认它。
- **播放器**：mp4 / mov 用 AVPlayer；mkv / avi 等用 [AetherEngine](https://github.com/superuser404notfound/AetherEngine)（FFmpeg）在手机上直接拆封装；都放不了再由电脑实时换成 HLS。
- **画质增强**：Metal 显示，VideoToolbox 低延迟插帧 / AI 超分、MetalFX 放大、SDR 转 HDR；软件解码的格式（VP9、老 avi 等）用不了。
- **锁屏**：有上一集 / 下一集时显示切集按钮，没有就显示快进快退（系统只放得下一组）。切集由网页换到那一集，后台时 App 多争取几秒给它。
- **特效字幕**：电脑给出 ASS 原文和字体，手机用 [libass](https://github.com/mihai8804858/swift-libass) 画在画面上；系统小窗里只显示纯文字（`Player/PipCaption.swift`）。
- **界面**：Liquid Glass 底部导航和播放器；网页的切页、侧滑返回由 App 来动（`PageStage.swift`）。
- **壁纸**：`Native/Wallpaper.swift`，原生页面用 `.pageBackground()`、列表用 `.pageList()` 透出壁纸；网页打开的页面不透。
- 和网页的通信见 `comic_frontend/src/runtime/iosShell.js`。

## 打包

推送 `ios_app/` 下的改动，或在 GitHub 的 Actions 页手动运行。有两个流程：`ios-xcode-27` 编得更全，优先用它的 `Ultimate-iOS-unsigned-xcode-27`；它的机器经常排不到，失败了不代表代码有问题，这时用 `ios` 的 `Ultimate-iOS-unsigned-macos-26-intel`。下载后自己签名再安装。

在 Mac 上：`brew install xcodegen && xcodegen generate`，再用 Xcode 打开 `Ultimate.xcodeproj`。
