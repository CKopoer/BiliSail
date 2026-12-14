# 播放器滑动调节亮度与音量

日期：2026-10-26。

2026-11-02 修复视频底层缩放识别器抢占画面滑动的问题，见 [Issue #58 原因与回归](touch-swipe-seek.md#2026-11-02视频底层手势抢占issue-58)。

## 行为与设置

- 视频、影视、直播及离线播放复用共享播放面板。普通／全屏画面左侧三分之一区域纵向滑动调节亮度，右侧三分之一区域调节音量。向上增加，向下减少，并显示百分比。按下的位置决定本次操作，跨过中线仍保持原操作。滑过一个画面高度对应 100 个百分点。亮度范围 1%–100%，音量范围 0%–100%。
- 设置 → 播放与播放器设置均提供「滑动调节亮度和音量」，默认开启，关闭立即取消当前手势并恢复亮度。保存失败遵循原设置流程回退。原实现将 `preferences.v1` 快照版本增至 24；本次非全屏扩展保留 `fullscreenSwipeControls` 字段与现有快照版本，缺失或非法字段回退为开启，已保存的有效开关保留；数据库表结构不变。
- 仅触摸画面生效，鼠标拖动、横向滑动和控件区域保留原行为。纵向滑动与长按倍速参与同一手势仲裁；页面隐藏、播放源变化、应用失活、模态弹层或手势取消后不再接收旧手势更新。
- 应用内音量复用 `PlaybackSession.setVolume`，沿用命令合并、播放源隔离和本次应用运行内的音量继承，不改写默认音量，也不改变播放、暂停、倍速或位置。

## 亮度边界

Android 通过 `WindowBrightnessService` 与 `WindowBrightnessHandler` 修改当前 Activity 的窗口亮度，不需要修改系统设置权限，也不改系统亮度。第一次覆盖时保存原窗口值（包括跟随系统的 `-1`），退出全屏、关闭开关、页面隐藏、切到后台或销毁时恢复；引擎脱离另有原生恢复。窗口命令携带 owner，旧窗口的清理不能覆盖新 owner；写入串行、滑动更新合并为一个待写值，原生读取和写入有 2 秒超时。快速松手可等待本次亮度读取完成，取消、切源、隐藏和弹窗会丢弃迟到读取。

iOS 通过前台窗口场景的 [UIScreen.brightness](https://developer.apple.com/documentation/uikit/uiscreen/brightness) 调整整块屏幕。每次起滑读取当前值，拖动时连续写入。打开控制中心会取消手势，保留已调亮度。关闭手势、隐藏或销毁播放面板、应用进入后台时，只有当前亮度仍与播放器最后写入的值一致才恢复原值。用户在控制中心修改后再次滑动，以修改后的亮度为起点和恢复值。

桌面平台用黑色遮罩调暗播放画面，控件保持可读，不修改显示器或系统亮度。退出全屏、关闭开关、页面隐藏或销毁后遮罩释放。

## iOS 系统亮度回归（2026-12-15）

原先 [WindowBrightnessService](../../lib/core/platform/window_brightness_service.dart) 仅在 Android 启用原生通道，iOS 播放器只改变遮罩透明度。修复前，[手势测试](../../test/features/playback/player_swipe_controls_test.dart)模拟 iOS 左侧上滑时没有收到任何亮度通道调用。修复后，松手前已从 40% 调至 60%，且无画面遮罩。[播放面板测试](../../test/features/playback/playback_panel_test.dart)覆盖普通／全屏、开关和音量分流。

[Swift 回归](../../tool/test_ios_window_brightness.py)在 Linux 上用模拟屏幕执行 [iOS 通道](../../ios/Runner/AppDelegate.swift)，验证旧面板清理、控制中心改值、后台恢复和无前台场景时拒绝写入。真机仍需检查屏幕与控制中心滑块是否同步，以及切到后台时的恢复效果。

## 初版全屏实现验证

- 在基于 `45fb2fc` 的独立工作树完成初检后，合入已提交的同期下载修改并基于 `d0dfa5e` 复查；未提交部分仅包含本次功能。`tool/check.ps1 -SkipPub` 完整通过：根应用 2851、`bili_api` 460、`bili_player` 83、`bili_danmaku` 93、`bili_mux` 5，共 **3492 项离线测试通过**，格式和静态分析通过。13 项 Windows 符号链接测试因权限要求跳过，10 项 mux 原生测试因未配置 `BILI_MUX_LIBRARY` 跳过，均不算通过覆盖。五份锁文件已用 `--enforce-lockfile` 解析，未发生变更。日志：[完整检查](../../build/validation/fullscreen-swipes/isolated-check.log)。
- 新增 21 项测试覆盖左右侧与方向、跨中线、上下限、鼠标／横滑／关闭、快速松手、原生亮度读取延迟、取消／切源／后台／销毁、写入合并及恢复顺序、读取错误、设置迁移与两处开关保存／失败回退；恢复默认的既有用例也确认开关恢复开启。既有播放器长按、按钮、普通／全屏与控件显隐回归继续通过。
- 已构建 Android arm64 原生 mux；最终代码的 Debug 测试 APK 构建通过。命令：`flutter build apk --debug --no-pub --target-platform android-arm64 -t integration_test/android_fullscreen_orientation_test.dart`。日志：[Android 构建](../../build/validation/fullscreen-swipes/android-build.log)。
- Android 设备 2211133C 的测试 APK 安装被设备拒绝：`INSTALL_FAILED_USER_RESTRICTED: Install canceled by user`。未重试或绕过，**真机专项未执行**。新增专项准备验证视频／直播共用全屏面板的亮度变化与退出恢复、音量滑动、旋转及不重开播放源；其中播放器为测试实现，亮度为真实窗口通道，不能替代真实媒体解码、主观响度或手感验收。
- 无可连接的调试进程；已尝试发现 DTD 和热重载，工具返回无活动连接。Windows/macOS/iOS/Linux 设备运行、Android 实际亮度与触摸手感仍未验证；本轮不作性能结论，不使用在线账号或媒体请求。

原工作目录中的同期下载和导航改动未纳入此提交；原目录检查期间遇到过这些改动尚未完成的接口及构建产物冲突，最终通过结果以上述隔离检查为准。

## 非全屏扩展（2026-10-26 后续）

- 共享 `PlaybackPanel` 移除全屏启用条件，仅受现有设置开关与页面可见性约束；手势组件更名为 `PlayerSwipeControls`。两处设置文案同步更新，保存字段、默认值和有效旧选择保持。
- 新增 4 项播放面板回归，覆盖普通／全屏与开关开启／关闭的组合；验证左右侧滑动、亮度遮罩与百分比、会话音量，且滑动不改变播放意图、倍速、位置或重新打开播放源。修改前普通模式开启用例失败、其余 3 项通过；修改后通过。连同既有手势、播放面板与设置测试，265 项定向测试通过，日志：[定向检查](../../build/validation/inline-swipe-targeted.log)。
- `tool/check.ps1 -SkipPub` 完整通过：格式、静态分析、打包边界检查通过；根应用 2873、`bili_api` 460、`bili_player` 83、`bili_danmaku` 93、`bili_mux` 5，共 **3514 项离线测试通过**。13 项 Windows 符号链接测试因权限要求跳过，10 项 mux 原生测试因未配置 `BILI_MUX_LIBRARY` 跳过，不计作原生覆盖。文档相对链接与 `git diff --check` 通过，日志：[完整检查](../../build/validation/inline-swipe-check.log)。
- 此次仅调整 Flutter 手势启用范围与文案，未修改原生播放器或亮度通道。未另行构建安装包或执行设备测试；DTD 发现无可连接调试进程，热重载尝试返回无活动应用连接。Android 实际亮度、音量与非全屏触摸手感及其他平台设备运行仍待验收，本轮不作性能结论。

## 移动端滑动音量目标（2026-12-03）

- Android 和 iOS 可在「设置 → 播放 → 右侧滑动调节」选择系统音量或应用内播放音量。新安装、恢复默认及旧偏好缺失或非法时均选择系统音量。`preferences.v1` 快照版本为 71，数据库表结构保持原样，已有播放器音量和手势总开关继续沿用。
- 系统音量每次起滑时读取当前值，显示滑动目标百分比。Android 通过 `AudioManager.STREAM_MUSIC` 按设备的媒体音量档位设置，iOS 使用 `AVAudioSession.outputVolume` 读取并通过 `MPVolumeView` 滑块调整当前输出。系统音量操作独立于播放器音量记忆，切换到应用内播放音量后继续使用原有会话音量。平台接口见 [Android AudioManager](https://developer.android.com/reference/android/media/AudioManager) 和 [Apple MPVolumeView](https://developer.apple.com/documentation/mediaplayer/mpvolumeview)。
- 滑动期间合并尚未发出的系统音量更新。快速松手会继续应用本次读数和最终位移。取消、切源、后台、切换音量目标和销毁会放弃尚未执行的手势更新。精选和上下滑观看继续优先处理翻页。
- 自动测试通过模拟平台通道覆盖普通／全屏音量分流、快速松手、选择持久化、保存失败回退和切换时取消。按用户要求，本轮保留 Android／iOS 应用构建和实机验收由用户执行。

## iOS 冷启动后的首次滑动（2026-12-15）

首次滑动时，[iOS 音量通道](../../ios/Runner/AppDelegate.swift)才把 `MPVolumeView` 加入窗口。原先完成布局就返回系统音量，Flutter 随即写入目标值。如果这时系统尚未创建或启用滑块，写入会返回 `volume_unavailable`，[手势组件](../../lib/features/playback/presentation/player_swipe_controls.dart)随即结束本次滑动并提示“系统音量调节失败”。

现在起滑时先检查滑块，就绪后立即读取当前输出音量。未就绪时在主队列每隔 20 毫秒异步复查，最多等待 1 秒，早于 Dart 通道的 2 秒超时。等待期间 Flutter 继续累计位移，取消手势后丢弃读数。原生层不缓存或重放写入。持续不可用时仍提示失败，停止操作 300 毫秒后移除音量控件，让实体音量键恢复系统提示。

[Swift 回归](../../tool/test_ios_system_media_volume.py)在 Linux 上使用模拟滑块执行实际通道代码。延迟 350 毫秒启用滑块时，原实现首次写入失败，修复后按最新读数写入一次。持续禁用时返回错误，两条路径均会移除控件。[Flutter 测试](../../test/features/playback/player_swipe_controls_test.dart)覆盖快速松手和等待期间取消。真机仍需核对冷启动后首次短滑、连续拖动的实际音量变化及松手后实体键的系统提示。
