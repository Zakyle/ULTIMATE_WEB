# Ultimate 安卓版（连接电脑）

原生 WebView 外壳，本身不带后端：打开后连到局域网里电脑上运行的 Ultimate，界面就是电脑那边的网页。

## 功能

- 第一次打开自动在同一 Wi-Fi 的 /24 网段里找电脑（按端口探测 `/health`），也可以扫电脑托盘「手机 / 平板访问」里的二维码，或手动输入地址；连过的电脑会记住，下次直接打开。
- 电脑端开了 HTTPS（自签名证书）时，第一次连接记下证书 SHA-256 指纹，之后只放行这个指纹；证书变了会提示「重新信任」。
- 状态栏 / 导航栏颜色跟随网页主题，内容按系统栏、刘海、键盘留边。
- 网页全屏（视频、阅读器）隐藏系统栏；手机上横版视频自动转横屏，平板保持自由旋转。
- 视频详情页里点播放先在封面位置的窗口里放（和封面一样大，往下滚时缩小并停在顶栏下面）；点全屏按钮、或把手机横过来进全屏，转回竖屏、返回键退回窗口。平板只听按钮。窗口位置由网页给（`player.open` 的 `inline`、`player.layout`），切换逻辑在 `PlayerWindow.java`。
- 锁屏码（4 或 6 位数字，可用指纹）：在「系统设置 › 锁屏」里开，锁屏由外壳自己画（`AppLock.java`、`LockView.java`），盖住网页、播放器和阅读器；网页自己的锁屏在外壳里不启用，只通过 `UltimateAndroid.lock` 显示设置项。设了锁屏码后，通知栏和系统锁屏的播放卡片默认只显示「Ultimate」，不写片名和封面（可关）。忘了只能清除 App 数据或重装。
- 返回键：先退出全屏 / 关掉弹层，再按网页历史后退，最后双击退出。
- 下载（含网页里的 blob 下载、视频截图）保存到「下载/Ultimate」。
- 播放视频时保持亮屏；「管理 → 切换电脑」换连别的电脑。
- 播放器手势走原生接口：全屏时左侧上下滑调屏幕亮度、右侧上下滑调系统音量，可切横 / 竖屏、系统画中画（全屏播放时按 Home 自动进小窗）；离开播放器后亮度交还系统；全屏左上角显示实时网速。

网页端配合代码在 `comic_frontend/src/runtime/androidShell.js`（只有在外壳里 `window.UltimateAndroid` 存在时才生效）。

## 打包

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File android_shell/build_apk.ps1
```

- 工具链默认在 `E:\android_toolchain`（`jdk17`、`sdk`、`gradle`、`gradle-home`），用 `-Toolchain` 换位置；脚本只给本次进程设环境变量。
- 签名用 `build/packagers.json` 里 android 段配置的 keystore；`-Debug` 打调试包（可用 Chrome `chrome://inspect` 调试网页）。
- 输出 `output/android/Ultimate-<版本>.apk`。
- 图标由 `python android_shell/tools/make_icons.py` 按品牌标生成。
