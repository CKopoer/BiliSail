# 系统媒体通知与控制

日期：2026-10-30。

## Windows 系统媒体控制开关（2026-12-28）

[问题 #279](https://github.com/CKopoer/BiliSail/issues/279) 涉及多个播放器共用键盘或耳机媒体键的场景。Windows 可在「设置 → 播放与进度 → 开始播放」关闭「系统媒体控制（SMTC）」。新安装、旧版缺失字段、非法值和恢复默认均为开启。有效选择保存在 `preferences.v1` 的 `windowsMediaControls` 字段，快照版本升至 94，数据库表结构不变。

[应用入口](../../lib/app/bili_app.dart)在 Windows 等待设置读取完成，保存成功后才应用更改。关闭时，[系统媒体控制器](../../lib/features/playback/application/playback_system_media_controller.dart)撤销已发布的目标，停止同步各标签的媒体信息。重新开启时按当前选中会话和播放状态发布，已暂停的视频仍暂停，旧命令无法作用于重新启用的会话。切换不重开播放器，也不修改应用内快捷键、后台播放或并发策略。

[Windows 通道](../../lib/core/platform/windows_media_controls.dart)保留尚未完成的清理请求，快速重新开启时先清理再更新。[原生实现](../../windows/runner/system_media_controls.cpp)仅在首次更新时取得 SMTC 实例，清理时丢弃待处理命令、禁用控件并移除元数据。Windows 决定之后将媒体键交给哪个应用。

其他平台维持现有行为。macOS 的「正在播放」及远程命令、Linux 的 MPRIS 都存在多播放器并用场景。如后续开放，需要分别验证命令解绑及 D-Bus 名称的注册和释放。Android 的媒体通知、前台服务和画中画共用媒体会话，iOS 已在前台隐藏播放信息并在后台提供系统控制。

[设置回归](../../test/features/settings/windows_media_controls_test.dart)覆盖平台可见性、保存失败、重载及恢复默认。[会话回归](../../test/features/playback/playback_system_media_controller_test.dart)和[通道回归](../../test/core/platform/system_media_controls_test.dart)覆盖换源、迟到命令和快速开关。[Windows x64 Debug 集成测试](../../integration_test/windows_system_media_test.dart)使用本地 DASH 音视频，通过系统 API 确认关闭状态起播无测试条目、启用后可读、暂停后关闭移除条目、重新启用仍暂停，随后可以在同一引擎代次内定位、播放和停止。未验证实体键盘、蓝牙耳机、多播放器之间的按键分配或 Windows ARM64。

本轮 `tool/check.ps1 -SkipPub` 通过。根应用和四个包共 9,223 项通过、34 项跳过，包含配置 Windows x64 封装库及 ffprobe 9.0.2 后的原生封装用例。另在独立 Windows 设置页使用内存偏好检查了宽屏浅色的默认开启状态和窄屏深色的关闭状态，热重载通过。未使用真实账号。

## 移动端通话与跨应用同时播放（2026-12-19）

[问题 #250](https://github.com/CKopoer/BiliSail/issues/250) 中，来电暂停后手动点画中画播放键，系统仍可能拒绝音频焦点。旧流程在调用播放器之前就放弃了播放意图，直播暂停期间断流还会失去媒体控制目标。

“设置 → 播放 → 允许与其他应用同时播放”默认关闭。偏好保存到 `preferences.v1` 的 `allowAudioMixing` 字段，快照版本为 82。旧设置和非法值按关闭处理，后台播放与标签并发策略各自独立。

| 操作 | 视频 | 直播 |
| --- | --- | --- |
| 收到临时中断 | 暂停并保留进度 | 暂停并保留房间及媒体控制目标 |
| 在页面、浮窗或系统媒体控件主动继续 | 获准就恢复声音，音频仍被占用则从原进度静音播放。听视频保持暂停并提示 | 短暂停沿用原流。暂停达到 30 秒或已断流时先查房间状态，仍在播就按原画质和线路偏好重新取流，清空旧弹幕。确认下播后撤销系统目标 |
| 未操作，收到可恢复提示 | 只有仍被中断并拥有播放权的原会话才能续播 | 同样检查会话身份和房间状态，旧小窗命令不能操作新流 |
| 已临时静音，通话结束 | 保持静音，点“恢复声音”重新申请。系统画中画只显示静音状态，可返回页面恢复 | 同左，恢复声音无需重开直播 |
| 永久失焦或耳机断开 | 暂停出声会话，等待用户操作 | 同左 |

[焦点协调](../../lib/core/platform/playback_audio_focus.dart)按出声会话共享一次系统申请。静音、预览和预载不会单独抢焦点。自动开播、自动恢复和换源不能凭一次旧的手动指令绕过拒绝。系统调用异常、超时和过期结果也不能启动静音观看。用户暂停、定时器到期、切走播放权、换源、切换账号或关闭会话后，旧恢复事件失效。

- Android 开启混播后放弃常规媒体焦点。[引擎级监听](../../android/app/src/main/kotlin/dev/bilisail/bilisail/PlaybackAudioPlugin.kt)在有声音源时接收耳机断开广播，用音频模式识别响铃、系统及 VoIP 通话。API 31 起使用模式变化回调，旧版每秒查询一次，无需读取电话权限。其他应用和厂商策略仍可能限制同时出声，未切换通信模式的第三方通话也可能无法识别。
- iOS 继续使用 `playback`、`moviePlayback` 和系统激活流程，仅在开启时设置 `mixWithOthers`。[mpv 共享会话补丁](../../ios/native/mpv/shared-session.patch)使 AudioUnit 与 JOC 沿用该选项。中断结束时遵守系统的恢复提示。
- [播放器输出](../../packages/bili_player/lib/src/media_kit_backend.dart)在移动端静音时使用 mpv 的计时空输出，保留分轨校验与解码时钟。临时静音与标签静音、记忆音量、系统音量分开管理。

### 回归范围

[会话与系统控件](../../test/features/playback/mobile_audio_playback_test.dart)覆盖 HLS、FLV、DASH、延迟拒绝、恢复资格、下播和房间查询取消。[移动平台适配](../../test/core/platform/playback_audio_focus_test.dart)覆盖 Android 混播期间通话、耳机事件和 iOS 会话选项。[原生分轨测试](../../packages/bili_player/test/native_edl_playback_test.dart)使用仓库媒体夹具，检查同一个 mpv 实例在空输出、PCM 文件输出和空输出之间切换时两条轨道仍被选中且进度持续推进。

真机回归需在 Android 17 和 iOS 分别核对系统电话、第三方语音、外部音乐、耳机和蓝牙路由。每项在混播关闭和开启时分别测试，检查页面、系统媒体控件及支持的画中画入口，覆盖通话期间重试、主动暂停、挂断、长暂停断流和定时结束。保留脱敏后的控制目标、焦点结果、画面和声路变化。

## iOS 灵动岛的前后台切换（2026-11-28）

前台播放也出现媒体灵动岛，原因是 `audio_service` 0.18.19 的 Apple 实现会在播放进度、曲目信息和异步封面更新时写入系统“正在播放”，原有写入路径没有判断应用是否在后台。

iOS 现在在前台缓存最新曲目和进度，进入后台时立即发布，返回前台时清空系统条目。控制中心也使用这份信息，从应用内下拉控制中心属于短暂失焦，仍沿用前台状态。停止后缓存随会话清理，迟到的封面无法单独恢复展示。补丁仅应用到 iOS 的 CocoaPods 构建副本，沿用现有播放器、音频焦点和媒体键处理。[iOS 原生补丁](../../ios/patches/audio_service/now-playing.patch) · [Apple 的清除接口](https://developer.apple.com/documentation/mediaplayer/mpnowplayinginfocenter/nowplayinginfo)

本轮在 Windows 验证固定依赖的补丁应用及重复安装准备流程。iOS 回归用例覆盖前台、短暂失焦、后台、暂停后返回与停止后的迟到元数据。Xcode 构建、iOS 用例执行和实际灵动岛、锁屏显示留待设备验证。[Pod 准备回归](../../tool/test_ios_audio_service.py) · [iOS 生命周期用例](../../ios/RunnerTests/RunnerTests.swift)

## 移动端音频中断（2026-11-26）

其他应用取得音频焦点后，原生输出可能已经停止，而听视频按钮和媒体卡片仍按会话的播放意图显示暂停。此时第一次点击只会发送暂停，第二次才会重新播放。

Android 和 iOS 现在共用进程内的音频焦点管理。播放会话在起播、手动继续时申请焦点。中断开始时，持有焦点的会话暂停原播放器，听视频按钮和系统媒体卡片随之切到可播放状态。用户点一次即可重新申请焦点并从原位置继续。系统拒绝申请时，会话保持暂停，可以再次尝试。

短暂中断结束且系统允许恢复时，仅恢复仍在等待的原会话。用户暂停、定时暂停、播放权限转移、换源、账号变化或关闭页面会使原恢复请求失效。Android 永久失焦、耳机拔出以及 iOS 未给出恢复提示时保持暂停。系统要求暂时降低音量时，通过临时增益衰减约 6 dB，保留用户选择的音量。多个并发播放标签共享同一系统焦点。

实现独立参考 PiliPlus 提交 `217fb54f51f6764176319bbdedab2a7522d75401` 的中断分类、耳机拔出和用户恢复语义。哔帆沿用已锁定的 pub.dev `audio_session 0.2.4`，接入现有播放会话。[PiliPlus 音频中断处理](https://github.com/bggRGjQaUbCoE/PiliPlus/blob/217fb54f51f6764176319bbdedab2a7522d75401/lib/services/audio_session.dart) · [平台适配](../../lib/core/platform/playback_audio_focus.dart) · [会话及媒体卡片回归](../../test/features/playback/playback_system_media_controller_test.dart)

Android 16（API 36）模拟器运行 arm64 开发 Release 夹具。使用实际听视频控件、media_kit、本地合成音轨和 Android 媒体服务，另一个前台应用申请持久音频焦点并播放 PCM。系统媒体会话变为 `PAUSED`，回到播放应用后点击一次播放三角，原源代次的音频位置继续推进。测试后覆盖恢复普通入口开发 Release。iOS 中断开始、允许／不允许恢复的事件映射有自动回归，iPhone 真机、实体 Android 手机、蓝牙耳机及长时间锁屏仍待设备验收。[平台事件映射测试](../../test/core/platform/playback_audio_focus_test.dart)

## 行为与边界

- Android 使用媒体通知／锁屏媒体会话；iOS、macOS 使用系统“正在播放”；Windows 使用 SMTC；Linux 使用桌面环境提供的 MPRIS 控制入口。系统决定实际显示的按钮和位置，不保证各系统都有单独的关闭按钮。
- 视频、影视、直播和离线播放共用 `PlaybackManager` 的会话。系统控制目标优先为最近选择的播放页；切到首页等普通页面继续沿用该目标，关闭目标后回退到仍保留的媒体会话。并发播放时系统只显示一个目标。
- 播放、暂停和停止调用 `PlaybackSession`，不额外创建播放器。播放命令幂等；点播支持系统 seek，并限制到有效时长内，直播不提供 seek。停止终止该会话的媒体源并清理通知；关闭标签只影响自己的会话；账号变化、退出应用清理系统目标，Android 从最近任务移除应用时停止全部会话。
- 命令携带控制目标和源 generation，执行前检查账号 scope／epoch。普通／全屏沿用同一会话，隐藏绘制层不影响媒体状态同步。高频 position 样本按整秒去重，暂停、缓冲、seek、源和元数据变化立即同步。
- Android 和 iOS 系统后台保留当前播放器及媒体源，见[后台播放策略](listen-video.md#移动端后台保留播放源2026-10-31)；后台连续播放、音频焦点、PiP 和长期保活仍需逐平台验收。
- 系统只收到标题、作者、时长、状态与公开封面。封面限 `hdslb.com`，移除 query、fragment 和凭据；不传媒体 CDN 地址、headers、账号 ID 或本地文件路径。平台初始化／通信失败使用固定诊断文案降级，不中断有效视频。

## 实现与依赖

- `core/platform/system_media_controls.dart` 是平台端口，`PlaybackSystemMediaController` 负责会话选择和命令分发；组合根注入 `PlaybackManager`，悬停预览不加入系统媒体会话。
- Android／Apple 采用 MIT 的 [`audio_service` 0.18.19](https://pub.dev/packages/audio_service/versions/0.18.19)，使用其官方 Android `AudioServiceActivity`、媒体服务与接收器。声明 WAKE_LOCK、FOREGROUND_SERVICE 和 FOREGROUND_SERVICE_MEDIA_PLAYBACK；单色图标以 `raw/keep.xml` 保留。媒体会话通知属于 [Android 通知权限豁免](https://developer.android.com/develop/ui/compose/notifications/notification-permission#exemptions)，此处不增加普通推送权限弹窗。
- Linux 采用 MIT 的 [`audio_service_mpris` 1.0.0-beta.3](https://pub.dev/packages/audio_service_mpris/versions/1.0.0-beta.3)。稳定版 0.2.1 依赖 dbus 0.7，与工程已有 wakelock_plus 1.8.1 的 dbus 0.8 不兼容；使用已支持 dbus 0.8 的固定 beta，未强制覆盖 dbus。该依赖仍为预发布，Linux 运行验收保留。Flatpak 仅增加 `org.mpris.MediaPlayer2.bilisail.*` 名称所有权。
- Windows 独立编写 runner 小型适配，通过 `ISystemMediaTransportControlsInterop::GetForWindow` 绑定现有主 HWND，使用 Video 元信息、状态、倍速与时间轴，不创建另一个 MediaPlayer。WinRT 事件只投递最多 32 条带源身份的命令，再经窗口消息在 Flutter 平台线程分发；关闭时撤销订阅。Dart 通道仅保留一个在途调用和一个待更新状态，并设 3 秒通信超时。线程约束依据 [Microsoft SMTC 文档](https://learn.microsoft.com/en-us/windows/apps/develop/media-playback/system-media-transport-controls)。
- iOS 声明 `UIBackgroundModes/audio` 以满足系统媒体会话插件配置；macOS 沿用已有最低系统和权限边界。未修改播放器 fork、SDK、数据库 schema 或持久化设置。

## 参考与许可

只读参考本机 PiliPlus 提交 `936072449e82e3d90c28c728c0087bf5136fa441` 的 `lib/services/audio_handler.dart`、`lib/services/audio_session.dart` 和 Android Manifest，借鉴“向系统广播已有播放状态、系统按钮回调既有播放器”的职责。PiliPlus 使用其自有 audio_service／audio_session Git 分支，本项目未采用这些浮动 ref。PiliPlus 应用源码为 GPLv3；本轮独立实现 Dart、Kotlin 配置和 C++，未复制其应用源码或资源、未修改相邻仓库。

## 验证

- 根检查的格式、静态分析、五份锁文件可复现解析和打包边界检查通过。主工作区进入测试时被同期进程占用的 `build/native_assets/windows/sqlite3.dll` 阻挡，因此在 `build/system-media-validation-workspace` 的独立源码快照补齐根测试；最终 3499 项通过、13 项既有跳过。日志：`build/system-media-check.log`、`build/system-media-root-tests-final.log`。
- 四个包通过：bili_api 496、bili_player 96、bili_danmaku 118、bili_mux 5；10 项 mux 原生测试因未配置 `BILI_MUX_LIBRARY` 跳过，不计为原生覆盖。日志：`build/system-media-packages.log`。
- 新增 14 项平台适配／会话行为测试覆盖元数据、幂等命令、失败重试、源和账号 epoch 隔离、多标签目标、停止／任务移除、直播能力、更新去重和原生通道顺序，包含在完整根测试中。
- Windows Debug 构建通过。独立快照中本地 DASH 音视频均确认解码；通过 Windows 全局媒体 API 完成读取元数据、暂停、seek、播放、停止和系统条目清理，整个过程保留同一 engine generation。最终原生回归 1 项通过，日志：`build/system-media-native-final.log`。没有操作其他应用的媒体会话，也未使用公网媒体或真实账号。
- Android arm64 mux 组件与普通入口开发 Release／AOT APK 构建通过，包名 `dev.bilisail.bilisail.test`、名称 `BiliSail 测试版`、版本 `1.2.5+0`／12500；沿用本机开发证书并校验不可调试。产物 `build/development/android-arm64/BiliSail-test-arm64-release.apk`，SHA-256 为 `aa49b279b8b8fbe919f596af125a8d18f5d304c38b637e50f769203087f67ec5`，元信息和校验文件位于同目录；日志：`build/system-media-android-build-delivery.log`。未连接设备、未安装或清理任何已有包。
- 本轮文档 211 个本地链接与 `git diff --check` 通过。未进行性能测量，未构建 Apple／Linux 目标。
- 独立 Windows 调试探针连接 DTD 并热重载成功（`Success`）；探针只挂载本轮平台适配器，不恢复真实账号或打开用户数据库，完成后已退出。

Windows 原生回归已接入 `tool/test-windows-media.ps1`，也可单独使用本地 DASH 音视频 fixture 运行：

```powershell
$env:BILI_TEST_MEDIA_DIR = (Resolve-Path test/fixtures/media).Path
$env:BILI_TEST_SYSTEM_MEDIA_SCRIPT = (Resolve-Path tool/windows-system-media-command.ps1).Path
flutter test integration_test/windows_system_media_test.dart -d windows
```

`windows-system-media-command.ps1` 仅匹配标题为 `BiliSail system media fixture` 的测试会话，通过 Windows 全局媒体 API 读取元信息、请求暂停／seek／播放／停止，并检查系统会话移除。不会控制其他应用的会话。

待设备验收：Android 通知栏／锁屏按钮、通知滑除、最近任务移除、后台暂停后恢复、通知点击回到应用；iOS 控制中心／锁屏与系统中断；macOS 双窗口／控制中心；Linux GNOME／KDE、Flatpak 与 D-Bus 断开恢复。尚无 Android 设备连接，Apple／Linux 工具链不在当前 Windows 主机上。

## Android Release 通知缺失修复（2026-10-31）

定位到 Release 资源压缩丢失动态图标的问题。修复前可用的开发 Release APK（1.2.5+1，SHA-256 `776c9f6db9804831d27e4c5ffcda33a31670f9d665e0064e027a3b02885522dd`）中，`aapt2 dump resources` 仅能找到 `ic_media_notification`，找不到 `audio_service_play_arrow`、`audio_service_pause`、`audio_service_stop`；构建的 `resources.txt` 也把三者标为不可达。基线证据保存在 `build/android-media-notification-baseline.log`。

`audio_service` 0.18.19 的 `AudioService.getResourceId` 用 `Resources.getIdentifier` 按 Dart 传来的名称查图标，Android 资源压缩器无法据此识别 Dart 的引用。Android 13+ 的 `createCustomAction` 会为停止按钮创建 `PlaybackStateCompat.CustomAction.Builder`，而实际解析到的 androidx.media 1.7.0 要求图标 ID 非零；该构造器在图标缺失时抛出异常，发生在 `enterPlayingState` 和通知创建之前。通过本机固定依赖的原生源码及 AAR 字节码核对了这条失败路径，未将缺图误判为缺少通知运行时权限。

- [资源保留规则](../../android/app/src/main/res/raw/keep.xml) 明确保留小图标与三种实际使用的媒体按钮图标，继续开启 Release 代码／资源压缩，不扩大为保留所有 drawable。依据为 [Android 动态资源保留说明](https://developer.android.com/topic/performance/app-optimization/customize-which-resources-to-keep)。
- [APK 媒体资源检查](../../tool/android-media-notification.ps1) 读取实际编译后的资源表，要求四个 drawable 都具有非零资源 ID 和文件资源值；仅有名称、空资源或相似名称均拒绝。开发构建和正式／CI 打包在产物校验阶段调用它，缺图时停止，不进入安装／分发流程。
- [离线边界检查](../../tool/test-android-media-notification.ps1) 已接入根检查，21 项通过；覆盖正式与测试包名、LF／CRLF、逐个缺图、仅 spec、空值、零 ID 和相似名称。新检查也成功拒绝修复前的实际 APK。
- `tool/check.ps1 -SkipPub` 通过：格式、静态分析、打包边界检查通过；根应用 3649 项通过、13 项既有跳过，bili_api 497、bili_player 101、bili_danmaku 136、bili_mux 5 项通过。mux 另有 10 项原生用例因未配置 `BILI_MUX_LIBRARY` 跳过，不计为原生通过。日志：`build/android-media-notification-check.log`。
- 普通入口开发 Release／AOT APK 构建通过，并通过新增的实际资源检查；`aapt2` 确认四个 drawable 均存在，资源压缩报告明确按 keep 规则保留媒体按钮。产物为 `build/development/android-arm64/BiliSail-test-arm64-release.apk`，包名 `dev.bilisail.bilisail.test`，版本 `1.2.5+1`／12501，沿用原开发签名、不可调试；SHA-256 `6c160f047c039a04b5605218d2c98f38a41678e2a100a06de8fee1297e714174`。日志：`build/android-media-notification-release.log`、`build/android-media-notification-fixed.log`。构建复用本机已有 arm64 mux 资产，没有执行安装或清理数据。
- 本轮不修改播放状态、后台策略、凭据、SDK、依赖或安全存储；没有修改 Pub 缓存。未连接 Android 设备，通知栏实际操作仍需设备验收。

## 播放通知样式与完播清理（2026-10-31）

- 对照本机 PiliPlus `936072449e82e3d90c28c728c0087bf5136fa441` 的 `lib/services/audio_handler.dart`，点播系统媒体卡片提供后退 10 秒、播放／暂停、前进 10 秒；直播不提供跳转。Android 系统版本和厂商决定最终卡片布局及按钮位置。按钮调用现有会话并按实时位置和时长限制，保留系统停止命令；图标由本项目独立绘制，未复制 GPL 应用源码或资源。
- 自然完播后该会话退出系统媒体目标；没有其他可用会话时清除媒体条目与通知，多标签时回退到其他未结束会话。重播或连播新源重新发布；暂停与缓冲不清除。账号、source generation 和旧指令隔离仍然适用。
- 新增 Android 两个动态引用图标的资源保留和 APK 检查，防止 Release 压缩导致媒体按钮不可用。具体设备的通知栏、锁屏样式、按钮与完播清除仍需 Android 实机验收。
- 定向系统媒体测试 17 项及 Android 通知资源边界检查 25 项通过；独立包测试 bili_api 497、bili_player 101、bili_danmaku 136、bili_mux 5 项通过，mux 另有 10 项因未设置 `BILI_MUX_LIBRARY` 跳过。`flutter analyze --no-pub` 通过。初次根检查在同期临时集成探针的格式检查处中断；该探针移除后分别运行检查脚本 Lint、RootTests 和 PackageTests 阶段，均通过。根测试 3697 项通过、13 项跳过。
- Android 普通入口开发 Release 构建及 APK 资源检查通过，复用既有 mux 资产；构建时工作区存在同期修改，产物并非只含本轮变更。未连接设备，未安装；未验证通知栏／锁屏的实际按钮、自动连播衔接与清除。

## Android 退出播放页后通知残留（2026-10-31）

页面关闭已通过 `PlaybackManager.release` 移除会话，并由系统媒体控制器发布空目标；问题位于固定 `audio_service` 0.18.19 的 Android 停止路径。工程设置 `androidStopForegroundOnPause: false`，以保留后台暂停／换源能力。插件的 `stop()` 只取消通知并调用 `stopSelf()`，前台归属和唤醒锁直到 `onDestroy()` 才释放。Activity 的 MediaBrowser 仍绑定服务时，销毁会延后；前台服务通知不能单靠通知管理器的 `cancel()` 移除。此外，`notificationCreated` 仍为 true，迟到的封面回调还能重新发布已停止的通知。

- [构建补丁](../../android/patches/audio_service/apply.gradle) 在原生 `stop()` 中立即清除通知发布标记和排队封面回调，调用 `stopForeground(STOP_FOREGROUND_REMOVE)`，再停用媒体会话、释放唤醒锁并停止服务。后续播放仍由插件的正常进入播放路径重新创建通知；暂停、缓冲和多标签目标回退沿用原流程。
- 补丁只处理 Gradle 构建目录内的源码副本，校验上游完整 `AudioService.java` 的规范化 SHA-256；依赖源码变化时拒绝构建，须重新审查。Java、Kotlin 与 lint 明确依赖副本准备任务；未修改 Pub 缓存、依赖版本或相邻仓库。上游源码及此处引用的方法来自 MIT 的 `audio_service` 0.18.19。
- Android 配置显式关闭 `androidResumeOnClick`，防止已关闭、无可恢复播放源的会话保留系统恢复卡片或接收恢复广播；仍保留活动会话的系统播放／暂停控制及后台策略。
- [原生方法回归](../../android/patches/audio_service/StopNotificationTest.java) 从实际源码提取并编译停止、通知更新、媒体停用与唤醒锁释放方法，以绑定服务及前台通知生命周期 fake 验证。未补丁源码失败于“停止后仍拥有前台通知”；补丁源码通过 11 项断言，覆盖即时移除、排队／迟到封面、重复停止和后续新播放。该测试验证原生方法行为，不代替 Android 系统通知栏实测。
- 新增页面关闭行为回归：播放中／暂停后关闭最后一页均清空系统目标，旧媒体命令失效，之后打开新页正常发布。系统媒体定向测试共 18 项通过。

原生方法回归可在 Android 构建环境中运行：

```powershell
cd android
.\gradlew.bat :audio_service:testBilisailAudioServiceStop -PbilisailDevelopmentBuild=true --console=plain
```

验证结果：

- `tool/check.ps1 -SkipPub` 全部通过：格式、静态分析、打包边界及根应用 3761 项测试通过（13 项既有跳过）；bili_api 499、bili_player 105、bili_danmaku 145、bili_mux 5 项通过。mux 另有 10 项原生用例因未配置 `BILI_MUX_LIBRARY` 跳过，不计为原生通过。日志：`build/android-media-stop-check.log`。
- Gradle 的 `testBilisailAudioServiceStop` 通过，确认测试读取实际构建副本；`javap` 核对 Release 编译后的 `AudioService.stop()`，包含清除标记、移除回调、`STOP_FOREGROUND_REMOVE` 和唤醒锁释放。日志：`build/android-media-stop-baseline.log`、`build/android-media-stop-native.log`、`build/android-media-stop-gradle-test.log`、`build/android-media-stop-targeted.log`。
- 普通入口 Android arm64 开发 Release／AOT 构建和 APK 校验通过，复用既有 mux 资产；包名 `dev.bilisail.bilisail.test`、名称 `BiliSail 测试版`、版本 `1.2.5+3`／12503，沿用原开发签名且不可调试。产物 `build/development/android-arm64/BiliSail-test-arm64-release.apk`，SHA-256 `064dc204bf111beb25df3439b44684e420cd3e8cbfe85437d4cbfe4ee4c97890`；日志 `build/android-media-stop-release.log`。构建包含同期工作区修改，未执行安装或数据清理。
- 连接现有 Windows Profile 应用尝试热重载，VM 明确返回 AOT 模式禁用编译；Android 原生改动以重新构建的 APK 生效，未将热重载计为通过。

当前未连接 Android 设备；仍需在修复后的 APK 中实测播放中返回、暂停后返回、快速开关页面、封面加载中退出和后台恢复。未构建 Apple／Linux 目标，未进行性能测量。
