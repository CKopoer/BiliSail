# Android 系统手势条背景修复

日期：2026-10-30。

## 原因与处理

- 当前固定的 Flutter 3.47.6 中，`MaterialApp._themeBuilder` 使用 `SystemUiOverlayStyle.light/dark`；这两个预设都将系统导航栏设为黑色，导航图标设为浅色。此前应用没有自己的系统栏样式，因此浅色页面底部可能仍保留黑底。
- [应用入口](../../lib/main.dart)显式启用 edge-to-edge，使 Android 10–14 也使用贯穿系统栏的安全区布局；Android 15/16 沿用系统强制的 edge-to-edge，不退出该模式。
- [AndroidSystemUi](../../lib/core/presentation/android_system_ui.dart)在 [MaterialApp builder](../../lib/app/bili_app.dart) 内以 `AnnotatedRegion<SystemUiOverlayStyle>` 提供随当前应用主题变化的样式。兼容系统使用主题 `surface` 底色，浅色主题使用深色图标、深色主题使用浅色图标；关闭导航栏对比度遮罩并清除分隔线。Android 15+ 手势区由系统透明合成，实际背景由 Flutter 绘制。
- [工作区](../../lib/app/shell.dart)在既有窄屏底色修复之上，让 Android 的 Scaffold 统一使用主题 `surface`，底栏／侧栏布局的手势区都能与界面衔接；`SafeArea` 继续保留，按钮和内容不进入手势条区域。其他平台保持原背景与系统栏策略。
- [Android 全屏适配](../../android/app/src/main/kotlin/dev/bilisail/bilisail/MobileWindowHandler.kt)在 API 26–29 改变系统栏可见性时保留深浅图标标志，避免退出全屏后出现浅底浅图标。全屏显隐与方向策略仍由既有窗口服务管理。
- [共享全屏播放路由](../../lib/features/playback/presentation/playback_panel.dart)显式使用黑底、浅色系统栏图标，确保浅色应用主题下临时唤出系统栏仍可见；路由关闭后恢复当前页面主题，不改变播放器或会话所有权。

官方依据：[Flutter 系统栏样式与 AnnotatedRegion](https://api.flutter.dev/flutter/services/SystemChrome/setSystemUIOverlayStyle.html)、[edge-to-edge 迁移与 Android 16 限制](https://docs.flutter.dev/release/breaking-changes/default-systemuimode-edge-to-edge)。本次没有引入依赖或复制上游源码。

## 验证

- [系统栏回归](../../test/core/presentation/android_system_ui_test.dart)的 6 项用例覆盖实际平台通道样式、浅色→深色→浅色切换、含 AppBar／黑底全屏的路由进出、390×844／900×600 两种布局的浅深色底部实际像素与安全区几何，以及 iOS 不应用 Android 策略。
- 为隔离同期功能修改，验证使用 `8396b88` 基线、已提交的窄屏背景修复 `2ee2ef5` 和本次改动组成的独立检出。五份锁文件的 `--enforce-lockfile` 解析通过；`tool/check.ps1 -SkipPub -Stage Lint` 的格式、全工程静态分析及打包边界检查通过。最后补充的全屏样式与测试也通过定向静态分析。
- 根应用全量运行得到 3401 项通过、9 项下载仓储超时、13 项符号链接权限跳过；9 项失败均在未修改的 `sqlite_download_repository_test.dart`。随后以 `--concurrency=1` 复查本次系统栏／外壳／窗口服务及该下载文件：125 项通过、1 项权限跳过，其中界面与窗口 92 项、下载 33 项通过，原 9 项超时未复现。保留首次失败记录，不将它改写为单次全量通过。
- 四包测试通过：bili_api 496、bili_player 96、bili_danmaku 118、bili_mux 5，共 715 项。10 项 mux 原生用例因未配置 `BILI_MUX_LIBRARY` 跳过，不代表原生封装验收。
- Android arm64 mux 准备通过；最终执行 `tool/build-android-development.ps1 -Mode Release -SkipMuxBuild` 通过，复用未修改的 mux 资产。实际 APK 校验为 `dev.bilisail.bilisail.test`／`BiliSail 测试版`、`1.2.5+0`（versionCode 12500），Release/AOT 且不可调试，沿用现有开发证书。没有安装到设备。保留既有 CupertinoIcons 字体资源和第三方 Java 弃用警告。
- 隔离检出首次下载 SQLite／media-kit 原生资产时发生 TLS 握手失败；复用本机缓存后，原构建钩子继续检查归档及库的哈希，未改动 Pub 缓存、TLS 验证或依赖来源。
- 完整日志、最终 APK 及校验元信息保留在 `build/validation/android-system-navigation-2026-10-30/`；文档本地链接和 `git diff --check` 通过。
- 本轮 `adb devices -l` 没有连接设备，未做真实系统手势条、三键导航、输入法收起及全屏往返验收。DTD 未发现调试应用，热重载调用未能执行。组件/构建验证不能代替这些设备检查；未构建或操作 Windows/macOS，也未作性能测量。

## 2026-11-01 图片预览系统栏灰条（issue #46）

[Issue #46](https://github.com/CKopoer/BiliSail/issues/46) 报告 Android／Samsung Tab S9 在图片预览时，系统手势条周围出现灰色长条；截图中的顶部状态区也被压暗。

原因是[共享图片查看器](../../lib/shared/ui/image_viewer.dart)虽然使用 `Dialog.fullscreen`，承载它的 `DialogRoute` 仍默认 `useSafeArea: true`。路由在构建查看器之前就消耗系统栏安全区，查看器的底色和模糊图片背景只能绘制到安全区内，系统栏区域露出下方页面与 `black54` 模态遮罩的混合色。查看器内部已有 `SafeArea`，因此应由内部保护交互内容，而不应裁掉外部背景。此外，原系统栏样式仍为 Android 14 及以下指定不透明主题底色，无法随模态遮罩或模糊背景自然合成。

修复将图片预览路由设为 `useSafeArea: false`，让背景延伸到系统栏后方；图片操作栏继续使用内部安全区，关闭按钮和顶部提示补上对应安全区偏移。`AndroidSystemUi` 的默认导航栏底色改为透明，保留图标亮度、关闭对比度遮罩和透明分隔线，普通页面仍由既有 Scaffold 绘制底色，播放全屏的显式黑底保持原策略。没有新增原生适配或依赖。

依据：[Flutter DialogRoute 的安全区默认值及实现](https://api.flutter.dev/flutter/material/DialogRoute/DialogRoute.html)、[Android edge-to-edge 与交互控件安全区](https://developer.android.com/develop/ui/views/layout/edge-to-edge)。固定 Flutter 3.47.6 的本地实现也已核对。

- [新增组件回归](../../test/features/image_viewer/image_viewer_system_ui_test.dart)覆盖 390×844、900×600 两种布局和浅／深色主题，走实际 `showImageViewer` 路由，检查全屏范围、关闭按钮与工具栏安全区、加载／失败重试／图片完成后的四边实际像素，以及透明系统栏平台通道参数和关闭返回。
- 修复前，新增四项布局回归全部失败：例如 900×600 窗口的查看器实际范围为 `(16, 24)–(884, 576)`；更新后的系统栏透明色断言同样失败。修复后，连同原有系统栏回归共 10 项全部通过。
- `tool/check.ps1 -SkipPub` 完整通过：格式、全工程静态分析与打包边界检查通过；根应用 3,912、`bili_api` 538、`bili_player` 121、`bili_danmaku` 153、`bili_mux` 5 项，共 4,729 项测试通过。根应用 13 项因 Windows 符号链接权限不足跳过，mux 10 项因未配置 `BILI_MUX_LIBRARY` 跳过，不计为原生回归通过。定向修复前／后和完整检查日志分别保留在本机忽略目录 `build/issue-46-regression-before.log`、`build/issue-46-regression-after.log`、`build/issue-46-check.log`；文档相对链接和 `git diff --check` 通过。
- 按用户要求不构建、不安装、不进行实机操作或性能采样。未发现运行中的 DTD／调试应用，热重载无法执行；Samsung One UI 的实际系统合成、手势／三键导航和横竖屏往返仍由后续实机验收确认。

## 2026-12-26 Android／iOS 底部手势区

Android 导航栏已经透明，但[工作区](../../lib/app/shell.dart)的外层 `SafeArea` 会把整页截在手势区上方，露出固定的主题底色。iOS 共用此布局。组件测试在高度 844、底部安全区 24 的窗口复现了页面只绘制到 820 的现象。

移动端无外框页面现在绘制到屏幕底边。[底栏](../../lib/shared/ui/bottom_navigation_scroll_region.dart)可见时由底栏背景填满手势区，收起或没有底栏时由页面接管。[列表末尾](../../lib/shared/ui/sliver_bottom_inset.dart)留出可滚动的安全距离，固定输入框和贴近底边的播放控件单独避让。顶部状态栏、带外框的侧栏布局和全屏系统栏策略保持原样。

[页面像素](../../test/core/presentation/mobile_playback_status_bar_test.dart)、[底栏切换](../../test/app/bottom_navigation_scroll_test.dart)、[相关推荐末项](../../test/features/video/video_screen_test.dart)和[评论输入框](../../test/shared/ui/playback_comments_scroll_test.dart)均有组件回归。未构建或安装应用。Android 手势／三键导航和 iOS 主屏幕指示条的实际系统合成仍需实机确认。
