# Windows、Apple 与 Linux 独立视频层

## 如何启用

「设置 → 画质与声音 → 视频输出」默认选择「原生独立分层」，下次打开或重载点播视频时生效。切到软件解码会暂时停用这一选项，已保存的偏好仍在。快照版本 103 引入的 `nativeVideoLayer` 和 [Android 的三档选项](android-layered-playback-2026-12-30.md)都在首次安装、旧快照缺字段、字段非法或恢复默认时使用分层。升级保留有效偏好，包括兼容渲染。

点播失败后，[播放器](../../lib/features/playback/presentation/playback_panel.dart)在原错误下方提示用户前往「设置 → 画质与声音」调整「优先视频编码」或「视频输出」。离线文件的编码固定，只提示切换输出。自动恢复期间、直播、听视频和音频设备错误不显示这条建议。

普通视频、影视、课程和离线播放通过同一个 [PlaybackSession](../../lib/features/playback/application/playback_session.dart) 传递输出偏好。纯音频、直播、悬停预览、预载、精选预备会话及需要超分或插帧的播放保留原路径。播放中开启增强或从 iOS 的 SDR 独立层进入系统画中画，会在同一播放器恢复纹理，当前源余下时间沿用纹理。HDR 和杜比视界仍受原有的颜色与画中画能力限制。

## 输出如何选择

1. [来源校验](../../packages/bili_player/lib/src/validated_source.dart)保留音视频轨、请求、音量、增益、播放速率和缓存策略。界面沿用现有弹幕、字幕、遮罩、控件和输入层。播放器只为画面清出可见区域，按 Flutter 视图和物理像素提交几何信息。
2. [选择逻辑](../../packages/bili_player/lib/src/native_layer_plan.dart)等待首帧元数据，区分片源传递函数、色域、杜比配置与显示器能力。直出还需各平台检查真实解码缓冲。只有通过检查的组合才使用直出。
3. [输出协商](../../packages/bili_player/lib/src/native_hdr_output.dart)检查实际 VO、颜色与呈现状态。直出不可用时尝试独立 GPU 输出。若安装、绑定或显示失败，[输出管理](../../packages/bili_player/lib/src/media_kit_video_output.dart)还原原有配置。Apple 的 HDR 可继续尝试原平台视图。显示器或窗口变化时重新确认，已过期的创建结果立即释放。
4. 图层变更不重开音频，不新建媒体时钟。保留原来的 Dolby Vision RPU 检查、HDR 色调映射、JOC 选择和音频接收端约束。不能从解码器名称、目标色域或音频推进单独判断画面已经显示。

| 平台 | 独立 GPU 输出 | 可选直出 | 受保护的路径 |
| --- | --- | --- | --- |
| [Windows](windows-layered-video.md) | D3D11 合成交换链、DirectComposition | 支持的 BT.709 由 D3D11 视频处理器转换后写入交换链 | HDR 和杜比视界保留 gpu-next、10 位输出协商和原系统 HDR 切换 |
| [iOS 和 macOS](apple-layered-video.md) | Flutter 下方的 Metal 图层 | VideoToolbox 像素缓冲通过 AVSampleBufferDisplayLayer 显示，HDR10 或 HLG 还需匹配 EDR 和色彩附件 | 杜比视界保留 Metal 逐帧映射 |
| [Linux](linux-video-layers.md) | Wayland 子表面和 OpenGL | 支持格式、修饰符及颜色描述的 VA-API NV12 帧通过 DMA-BUF 交给合成器 | X11 保留纹理，HDR 和杜比视界保留原有颜色管理 |

Windows x64 和 ARM64 SDK 由[独立仓库](https://github.com/CKopoer/bilisail-mpv-windows)构建。客户端 CI 只下载[固定版本](../../windows/native/layered/sdk.json)中与目标架构匹配的归档，打包前核对摘要和源码。普通本机编译沿用已有的媒体库，也可通过 `BILISAIL_WINDOWS_LAYERED_SDK` 指定该架构的本地 ZIP 绝对路径，`BILISAIL_WINDOWS_LAYERED_SHA256` 填入对应摘要。缺少处理器扩展时仍可用独立 GPU 层。显示器是否采用硬件叠加平面由系统决定。

## 对照与验收

用相同片源、视口、设备、解码偏好和音频设置比较 `compatible`、`layeredGpu`、`layered`。中间档用于分辨独立合成与进一步绕开 GPU 着色器的收益，只在测试入口暴露。结合 `inspectNativeOutputConfiguration()` 的 `layeredSurface`、`directVideo`、实际 VO、解码器和原生呈现计数归类。Flutter 不再随视频每帧重绘时，帧时间样本可能为空。分别记录解码掉帧、输出掉帧和显示反馈。

实体设备应在同一显示设置下检查 SDR 色阶、HDR10 高光、HLG、杜比视界 P5/P8、遮挡与透明度、缩放和裁剪、字幕、弹幕、截图、窗口切换、暂停定位及关闭释放。检查 E-AC-3/JOC 需同时确认实际音频路由、接收端指示和声道。模拟器、软件光栅器、文件载荷校验和虚拟回录各自只能覆盖部分链路。

## 窗口缩放时的细边（2027-01-02）

原先 Flutter 用带抗锯齿的小数矩形清除前景，原生层按取整后的边界显示。边缘有时只清除部分像素，露出视频层背后的颜色。使用白色背景时，677 × 640 客户区的上下黑边各出现一行 `#686868`，换成洋红色背景后同一行变为 `#680068`。停在该尺寸也能复现。

[共享绘制层](../../packages/bili_player/lib/src/native_video_aperture.dart)在合成时使用当前视图的完整变换，四条边各取整一次。同一矩形用于原生定位和反算 Flutter 局部清除范围，清除操作关闭抗锯齿。Wayland 按 GTK 整数逻辑坐标对齐。[Apple 分层 Metal](../../apple/AppleVideoSurface.swift)直接覆盖已适配比例的矩形，保留交换链尺寸。弹幕、字幕、控件和手势布局不变。

- [组件测试](../../packages/bili_player/test/native_video_aperture_test.dart)对比通道提交的矩形与 Flutter 前景逐像素透明度，覆盖小数缩放、平移、复用已绘制子树及 Wayland 坐标取整。
- Windows x64，Flutter 3.50.2 Profile，100% 桌面缩放。[播放探针](../../tool/validation/windows_layered_probe.dart)播放本地纯绿 1280 × 720 H.264 60 fps，使用临时采样程序改变客户区大小，读取系统合成后的画面。白底固定高 640，取宽 672、677、682、687、752 检查上下边缘。洋红底固定宽 990，取高 521、522、526、531、539 检查左右边缘。直出分层和独立 GPU 层均无漏底。连续缩放时每档采样 280 条纵线和 192 条横线，均未检出背景色或混色边缘，播放保持分层。兼容纹理通过白底对照。
- [Windows 分层回归](../../tool/test-windows-layered.ps1)的 1080p60 直出档通过首帧、播放、分离窗和返回主窗采色，暂停定位、截图、弹幕、换源与释放通过。此次未在 Android、iOS、macOS、Linux 实机验证，未验证实体 HDR 输出。

## 2026-12-30 验证记录

Windows 上以仓库固定的 Flutter 3.50.2 执行 `./tool/check.ps1 -SkipPub`，初次检查有 9,357 项通过、48 项跳过。指定分层版 libmpv、HTTP 音频夹具、封装库和 ffprobe 后全量复跑，根应用 7,532 项、四个包 1,855 项通过，合计 **9,387 项通过、18 项跳过**。定向检查还覆盖了偏好持久化与写入失败、切换输出、迟到的创建和放置回调、缩放坐标和画中画绑定。

### Windows

[Windows SDK 构建](https://github.com/CKopoer/BiliSail/actions/runs/52706050286)与[两种架构的打包验证](https://github.com/CKopoer/BiliSail/actions/runs/52707191628)通过。打包验证使用早期候选代码，后续的设备复用保护和颜色矩阵判断在本机 x64 验证。离线运行 `tool/test-windows-media.ps1` 通过 83 项，按配置跳过 2 项。Debug 本地探针完成热重载、播放、暂停定位、切换窗口和销毁。最终复测在纯视频和弹幕两段各四秒内均提交 241 次 NV12 转换，未观测到新增掉帧。

Profile、本地 H.264 3840×2160 60 fps、116.45 Mbps，三档都在 1920×1080 屏上全屏播放，使用 D3D11VA 和 WASAPI。正反顺序各一轮，每段预热 3 秒后取 10 秒。纹理中间分辨率分别为 1856×1044 和 1920×1080，两种独立层均为 3840×2160。所有区间解码和输出掉帧增量均为零。表中每格按正序、反序列出结果。

| 指标 | 兼容纹理 | 独立 GPU 层 | 独立层与 NV12 视频处理器 |
| --- | ---: | ---: | ---: |
| 纯视频 CPU，单核为 100% | 20.13% / 23.82% | 17.30% / 6.96% | 9.75% / 13.44% |
| 纯视频进程 3D 引擎 | 3.787% / 3.715% | 7.920% / 7.891% | 0.234% / 0.163% |
| 每秒 20 条弹幕时 CPU | 33.11% / 28.53% | 31.82% / 29.79% | 41.74% / 31.53% |
| 弹幕场景 Flutter 栅格 P95 | 1.420 / 1.312 ms | 1.257 / 1.114 ms | 1.226 / 1.149 ms |
| 首帧就绪 | 301 / 300 ms | 701 / 849 ms | 1,005 / 1,039 ms |

使用 NV12 视频处理器时，两轮的纯视频 CPU 相对各自基线降低 43.6%～51.6%，弹幕场景 CPU 增加 10.5%～26.1%。驱动没有单独报告视频处理引擎负载，不能从 3D 引擎推算整卡能耗。10 位 SDR P010 单独验证了硬件转换，不能据此推断 HDR 直出的效果。压力测试中曾在复用同一设备重复建立视频处理器时触发驱动挂起，现按设备限制为一次，后续请求走 GPU。详细数据、桌面采色、切换、截图和音频载荷见[Windows 记录](windows-layered-video.md)。

### macOS

[macOS 15 arm64 Release](https://github.com/CKopoer/BiliSail/actions/runs/52713431085) 在 GitHub 托管机播放本地 H.264 1080p60，按正反顺序各跑一次，每段测量四秒。兼容纹理的单核 CPU 为 117.56% 和 108.57%，mpv 输出掉帧分别为 89 和 86。自动档两次都因系统队列拥塞切回独立 Metal。排除交接过程，重新定位后测得 CPU 为 12.48% 和 32.76%，掉帧 13 和 0。兼容档使用软件渲染，自动档两次分别为 VideoToolbox 和软解，不能把差异全部归因于分层。

同机 1080p24 保持 VideoToolbox 样本直出，单核 CPU 5.00%，四秒内提交 94 帧，入队前跳过 2 帧，mpv 和 AVFoundation 分别报告 0 帧丢失。该样片只测了自动档。

[最终复测](https://github.com/CKopoer/BiliSail/actions/runs/52715979140/job/163151211612)的 60 fps 兼容档 CPU 为 103.93% 和 107.61%，mpv 输出掉帧 92 和 97。自动分层转 Metal 后 CPU 为 28.82% 和 11.72%，掉帧 0 和 3。24 fps 保持直出，CPU 4.95%，提交 87 帧，入队前跳过 8 帧，系统渲染器丢 2 帧。mpv 自身报告 0 帧丢失。常规与延迟就绪的 JOC 虚拟音频回录中，左右声道各 60 个窗口全部匹配。详见[Apple 记录](apple-layered-video.md)。

### iOS

[iPhone arm64 未签名 Release 构建与模拟器测试](https://github.com/CKopoer/BiliSail/actions/runs/52715979140)通过。iOS 26.2 Debug 模拟器上 H.264 仅软解，自动分层回退到 Metal。60 fps 两轮各四秒，自动分层输出掉帧 0 和 0，兼容纹理 153 和 153。第一轮纹理只推进 3.35 秒，不能作同等进度下的 CPU 比较。缩短软解协商后，60 fps 和 24 fps 自动档打开时间从上一作业的 5.45～5.79 秒降到 1.81～2.18 秒。

修复独立层露出灰色页面背景的问题后，四组系统截图均保留黑边、视频色条和 Flutter 前景，固定色条的最大单通道差为 1/255。原帧截图、HDR10、HLG、P5/P8、JOC 与[画中画交接](https://github.com/CKopoer/BiliSail/actions/runs/52712764316)通过。模拟器不能验证实体 iPhone 的 H.264 硬解直出、系统小窗与真实能耗。详见[Apple 记录](apple-layered-video.md)。

### Linux

Flutter 3.50.2 Release、Weston 13 和 llvmpipe 上三次运行 720p30 正反序对照，自动档均使用 GPU 分层。自动档单核 CPU 相对各次兼容基线[增加 0.73%](https://github.com/CKopoer/BiliSail/actions/runs/52707759473)、[降低 0.82%](https://github.com/CKopoer/BiliSail/actions/runs/52712944420)和[降低 3.28%](https://github.com/CKopoer/BiliSail/actions/runs/52716020588)。三次没有一致的 CPU 收益。Wayland 合计十八段没有解码或输出掉帧，采样最大音画偏差为 5.91 ms。

在另一个 WSL 精简测试工程里，同类软件渲染下三次短测的独立 GPU 层 CPU 较纹理低 12.36%～16.5%，最后一次为 13.69%。差异没有在完整 CI 工程复现。两种环境使用的 SDK 和宿主不同，不合并计算。Weston 合成截图的画面边界一致，六个色条点的最大单通道差为 2/255。详见[平台记录](linux-video-layers.md)。
