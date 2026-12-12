# 播放器起播与输出回归

## 会话时序

[PlaybackSession](../../lib/features/playback/application/playback_session.dart) 继续持有用户意图和播放权。首次播放等待音轨或画面期间，用户暂停、撤回播放权会立即调用引擎暂停，取消尚未提交的播放。下一位播放者仍要等前一条命令和原生暂停全部结束。用实际 SharedPlayerEngine 和阻塞音频确认的模拟后端对照，两种操作的后端命令均由 `play → pause` 变为仅 `pause`。

解析媒体、读取进度、等待卡片预览释放期间，连续相对跳转从本代待定目标累加，按新片时长裁剪后交给首次打开。此目标优先于本地和云端续播，弹幕仍读取已确认位置。首次打开后由引擎合并定位。进度读取异常只产生辅助提示，允许正常云端续播。读失败后暂停在零点、直接退出时保留原本地记录。

预览释放、第一次原生打开及备线打开扣减同一段打开预算。手动暂停后重新播放仍使用独立的确认时限。缓存续读、地址刷新和换线沿用[既有恢复额度](native-route-recovery-2026-12-05.md)。

## 同一分 P 手动切换画质和音质

普通视频的前后媒体都需是有声 SDR DASH，且无杜比音频。仅在账号、分 P 一致、当前稳定播放或暂停、引擎明确允许复用时，先暂停旧源并解析新源。精选、投屏、听视频、直播、影视、离线、定位中、故障恢复中均不走这项优化。解析失败释放暂留的播放器。实际解码模式、输出配置或原生状态不兼容时，[引擎](../../packages/bili_player/lib/src/shared_player_engine.dart)仍按原流程释放重建。

Windows Debug [本地分轨回归](../../integration_test/windows_playback_test.dart)使用 320×180、160×90 两份 H.264 文件和 AAC 音轨。暂停在 2 秒后切换一次，继续播放后再切回，三次使用同一原生后端及纹理，尺寸随源改变，位置和双轨解码检查通过。模拟后端的单次切换从创建两个实例变为创建一个并重置一次。这里验证资源生命周期，未测起播延迟、功耗或掉帧改善。

## 格式与输出

- [mpv 加载状态](../../packages/bili_player/lib/src/native_load_observer.dart)保留音频输出、明确类型的准备故障和终止网络错误。普通参数写入或事件读取异常不再触发色彩回退。色彩映射的 6 秒局部等待从解码、轨道重启及输出准备完成后开始，仍受打开剩余时限约束。兼容请求若返回相同画质和编码或再次返回已拒绝的杜比视界，不再重复打开。杜比视界可退到可用的 HDR 画质。
- [Android Media3](../../packages/bili_player/lib/src/android_dolby_backend.dart) 对 JOC 与视频分别核验。运行期间 HTTP 403、410 可进入现有地址刷新，其他 HTTP 状态、网络连接失败和超时进入读失败处理，音频输出失败单独报告。平台只传固定分类。候选探测失败仍先释放再回退。见[杜比全景声方案](../dolby-atmos-playback.md)。
- [HDR 选择](../../packages/bili_player/lib/src/media_kit_video_output.dart)沿用可见宿主原有的两秒轮询。PQ 或 HLG 首次创建失败时，同一源与显示目标连续两次可见检查后最多补试一次。Apple 已有可用 sRGB 层时，等宿主重新挂载再试。Windows 根据 DirectComposition 提交结果缓存定位，失败后分别等待 100 和 200 毫秒补试，宿主卸载或位置变化使旧回执失效。Linux 沿用原呈现反馈。
- [Linux PulseAudio](linux-hdr-atmos.md) 只修正 E-AC-3 编码率字段。独立空端点验证与原始 JOC 载荷检查分别记录，未据此判定功放已收到 Atmos。

## 验证边界

- Windows 本机运行 `tool/test-windows-dolby-vision.ps1`，Profile 5 转 SDR 与参考图对比通过，自动模式使用 D3D11VA、软件模式关闭硬解，切回 SDR 恢复 D3D11VA。[HDR 宿主与回执测试](../../packages/bili_player/test/native_hdr_output_test.dart)使用模拟平台通道。
- `tool/test-windows-http-audio.ps1` 覆盖本地 HTTP 与 HTTPS 读流。[Windows 断供与换线测试](../../integration_test/windows_rebuffer_recovery_test.dart)覆盖两次短时断供、首开低速、读流截断与正常起播后持续低速。两次短时断供由原线路恢复，仅解析一次，没有请求备线。
- Android Kotlin 单元测试和 Dart 模拟通道覆盖准入、错误分类、候选超时与释放。开发包使用独立测试身份构建 ARM64 Release。Docker 未启动，构建时在隔离的 Gradle 环境校验配方、补丁、离线源码归档和既有 arm64 库的 SHA-256 后复用本地编译的 mpv。APK 检查通过，API 24 至 27 仍有[两项既有 Vulkan 符号风险](../android-tv/01-platform.md)，API 28 强符号检查通过。没有连接 Android 设备，未安装。
- 固定 Flutter 3.50.2 下运行 `tool/check.ps1 -SkipPub`，为原生封装测试配置 `BILI_MUX_LIBRARY` 和 `BILI_MUX_FFPROBE`。根应用与四个包共 8417 项通过，23 项跳过。其中播放器包的 9 项原生用例另配 Windows 库及测试素材后全部通过。
- Windows 定向集成共 45 项通过，另跳过桌面交互与公网无声视频用例。覆盖分轨起播、质量切换、后端契约、首帧、定位同步、短时断供、纯音频、无声视频、窗口缩放和预览释放。另以本地静音素材运行迷你播放器，热重载通过。

本轮未测物理 HDR 屏亮度、杜比视界专有输出、手机和电视实际解码能力、Apple 设备 EDR 和空间音频、PipeWire-Pulse、HDMI 功放、真实公网 CDN 及远端 CI。无设置迁移，保留既有解码、音频输出、缓存和弹幕默认值。
