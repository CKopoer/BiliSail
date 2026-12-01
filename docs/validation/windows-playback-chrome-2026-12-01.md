# Windows 播放页无标题栏与侧栏滚动性能

日期：2026-12-01。用户反馈：Windows 客户端帧率上不去、滑动不流畅；播放页顶部标题栏占空间，希望把返回和主页按钮嵌入播放器、去掉标题栏，并把最小化／最大化／关闭放到页面“更多”之后。

## 实现

- [独立播放窗口](../../lib/app/workspace_playback_window.dart)不再绘制 `PlaybackWindowChrome` 标题栏行；原生 `PlaybackWindowFrame` 仍负责移除系统标题栏、保留窗口缩放命中和 DWM 主题，所以窗口可以完整铺到顶部。
- [播放页导航](../../lib/app/shell.dart)在 Windows 双标签独立播放窗中把 `showInPlayer` 设为真，播放器顶部渐变栏显示返回和回到主页按钮；这两个按钮原本只在 Android／iOS 单标签播放页显示。
- [播放信息标签栏](../../lib/shared/ui/playback_info_tabs.dart)在“更多”菜单之后追加窗口按钮组，仅在播放窗 `hasCustomPlaybackTitleBar` 时出现。按钮组包含最小化、最大化／还原、关闭播放；置顶和迷你小窗继续使用播放器顶部栏已有按钮，不重复添加。
- [播放器顶部栏](../../lib/features/playback/presentation/playback_panel.dart)的空闲区域承担独立播放窗的拖动和双击最大化，按钮和可横向滚动的工具行保留自己的手势。
- [播放窗顶边](../../lib/app/workspace_playback_window.dart)另保留 8 逻辑像素的透明拖动条；播放器控件自动隐藏时也能拖动窗口或双击最大化，且不遮挡返回、主页和窗口按钮。
- [播放页布局](../../lib/shared/ui/playback_page_layout.dart)在宽屏左右分栏下缓存已构建的播放器与信息区：右侧简介／评论滚动不再逐帧重建整个播放器子树。窄屏折叠/展开等会改变播放器高度的路径继续走原动画和滚动协调。

## 帧率问题的上游限制

经本机对照，Flutter 3.50 的 Windows 合并 UI／平台线程在 300 Hz 显示器上会把空闲动画压到约 60 FPS 附近；上游临时规避方式是 `set_ui_thread_policy(RunOnSeparateThread)`。但在本工程中该策略会让 `flutter_window` 无法创建独立播放窗口（播放页退回主窗口），与双标签独立播放窗冲突，因此本次不启用，也不声称解决了高刷帧率问题。需要在 Flutter 上游修复或改为单窗口模式后再评估。

## 验证

- `flutter analyze --no-pub lib`：无问题。
- `flutter test --no-pub test/core/platform/playback_window_chrome_test.dart test/app/workspace_playback_window_test.dart test/shared/ui/playback_info_tabs_test.dart test/shared/ui/playback_page_layout_test.dart`：通过 31 项；新增顶边拖动／双击最大化回归通过。
- `flutter test --no-pub test/features/playback/playback_panel_test.dart --plain-name "top controls show navigation and viewers without title or skip status"`：通过。
- `flutter test --no-pub test/features/playback/continuous_playback_test.dart --plain-name "watch later advances and wraps while the mini player stays open"`：通过。
- Windows release 构建通过；产物安装到本机 `C:\Program Files\bilisail`，可启动。
- 本机最终构建实测：独立播放窗顶边 8 逻辑像素拖动后窗口从 `241,348` 移至 `311,390`，拖动生效；页面顶部无标题栏，窗口按钮位于“更多”之后，播放器控件可见时左侧显示返回／主页。

## 未验证

- 真实高刷显示器上的 FPS、不同 GPU／显示器组合、Windows 10 与多显示器 DPI 未测量；上游合并线程限制仍在。
- 新标题栏布局的实际鼠标操作、窗口拖动、最大化／还原、迷你小窗和跨显示器行为需要用户实机确认。
- 本轮只改 Windows；Android、macOS、Linux 未构建或实机验证。
