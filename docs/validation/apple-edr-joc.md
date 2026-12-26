# Apple 视频输出与 JOC 音频播放

## 视频

macOS 和 iOS 共用 BiliSail 的 media_kit 播放会话、分轨请求、缓冲、seek 和音频时钟。选中的视频轨为 Dolby Vision Profile 5、Profile 8、HDR10 或 HLG 时，Flutter 平台视图承载独立的 CAMetalLayer。mpv 的 gpu-next 和 libplacebo 通过 MoltenVK 向该层提交画面。普通 SDR 源沿用原有纹理。Apple 原生依赖包含可重建配方、源码版本、补丁和许可。[应用显示面](../../apple/AppleVideoSurface.swift) · [Apple 固定依赖](https://github.com/CKopoer/libmpv-darwin-build/releases/tag/apple-videotoolbox-dovi-2026-12-03)

| 源与设备 | 接入行为 | 如何判读 |
| --- | --- | --- |
| Profile 5 | 硬解设置优先 VideoToolbox，软解设置使用软件 HEVC。gpu-next 按逐帧 RPU 完成 IPTPQc2 色彩重建 | 核对实际解码器、gpu-next 的杜比映射和已呈现帧的原始 RPU 摘要 |
| Profile 8 | 与 Profile 5 共用逐帧检查。硬解缺少 RPU 时先回退软件 HEVC；软解仍缺少 RPU 时可采用有明确 BT.2020 和 PQ／HLG 标记的兼容基础层 | 按已呈现帧的时间戳对照原片 RPU 的 SHA-256；基础层回退另行检查 |
| HDR10、HLG | 沿用解码偏好，按当前显示器输出能力映射 | 核对源、`targetTransfer` 和 `nativeHdrSurface` |
| 有 EDR 能力的屏幕 | macOS 查当前 Flutter 窗口所在屏幕；iOS 16 起查当前场景屏幕。优先输出 BT.2020/PQ | mpv 协商 PQ、原生层采用高精度 PQ 色彩空间、Metal 首帧提交呈现后才报告原生 HDR |
| SDR 屏、较早的 iOS 或 PQ 协商失败 | 尝试同一渲染器输出 BT.709/sRGB。显示面建立失败时，两种杜比档次均用软件 HEVC 和 libplacebo 转换到 SDR 纹理 | sRGB 输出时 `nativeHdrSurface=false` |

选择硬解时，播放器在 gpu-next 的输出队列前检查每个 VideoToolbox 帧是否同时带有原始 RPU 字节和供 libplacebo 使用的解析映射。任意一项缺失便丢弃该硬解帧并切换软件 HEVC，可定位的源从同一播放时间重新解码。旧原生库缺少这项检查时也选用软件 HEVC。选择软解时直接进入软件解码。正片播放只检查元数据引用；诊断工具按需对已呈现帧的原始 RPU 计算 SHA-256。

2026-12-03 的 macOS Release 和 iPhone 模拟器均以实际 `hwdec-current=videotoolbox` 播放 P5、P8.4。每段在五个不同时间点分别以 VideoToolbox 和软件 HEVC 暂停定位，两个平台共 40 项校验。已呈现帧的 RPU SHA-256 全部与原 MP4 对应时间戳的字节一致。另一个 P8.4 样片仅移除后 36 帧的 RPU，保留 HLG 图像和杜比容器标记，两端均从 VideoToolbox 切换到软件 HEVC。两台运行器的显示目标均为 sRGB。[原生切片构建](https://github.com/CKopoer/BiliSail/actions/runs/46934350793) · [macOS 播放记录](https://github.com/CKopoer/BiliSail/actions/runs/46934683646/job/143653127457) · [iPhone 模拟器播放记录](https://github.com/CKopoer/BiliSail/actions/runs/46934683646/job/143653127362)

SDR 路径在带 sRGB 标记的 Metal drawable 被提交呈现后确认交接。iOS 模拟器使用该路径。真机 PQ 路径另要求窗口挂载、高精度 PQ 图层及非零呈现时间戳。

这条视频路径在播放器内解释杜比元数据，再把渲染结果交给 Apple 合成器。显示器是否进入 Dolby Vision 专有信号模式须另行观测。窗口移动或全屏切换会重新确认显示目标。显示器的 EDR 能力、当前亮度余量及画面实际高光分别验证。[Apple 对 Metal EDR 的说明](https://developer.apple.com/videos/play/wwdc2022/110565/) · [MoltenVK 交换链实现](https://github.com/KhronosGroup/MoltenVK/blob/v1.4.2/MoltenVK/MoltenVK/GPUObjects/MVKSwapchain.mm)

### 普通窗口与全屏的画面裁切

旧实现把 Metal 图层的 `bounds` 缩到播放器大小，同时把 `drawableSize` 设回片源分辨率。mpv 用后者设置绘制区域。MoltenVK 用 `bounds × contentsScale` 计算表面的自然像素尺寸，两者不一致时，libplacebo 可以按较小的表面重建交换链。此时 mpv 仍按原来的区域绘制，小窗只显示画面的一部分，扩大窗口后可见范围随之增大。[mpv 的 MoltenVK 上下文](https://github.com/mpvkit/MPVKit/blob/d9194243bdc68b87d8989376ab52aee7da6c8e0b/Sources/BuildScripts/patch/libmpv/0001-player-add-moltenvk-context.patch) · [MoltenVK 表面尺寸](https://github.com/KhronosGroup/MoltenVK/blob/v1.4.2/MoltenVK/MoltenVK/OS/CAMetalLayer%2BMoltenVK.mm) · [libplacebo 交换链](https://github.com/haasn/libplacebo/blob/v7.360.1/src/vulkan/swapchain.c)

现在 Metal 图层的本地坐标与 drawable 使用相同的片源显示尺寸。窗口布局只更新图层的中心和等比缩放，Core Animation 将完整画面合成到播放器内。播放回归在 P5、P8.4 暂停时依次切到小窗大小、整个窗口、再回到小窗，读取实际图层，检查交换链尺寸和投影后的四边。[Apple 显示层](../../apple/AppleVideoSurface.swift) · [回归入口](../../tool/validation/apple_hdr_probe.dart)

macOS Release 上，1920×1080 的 P5 从 320×180 点放大至 1024×576 点，再缩回原大小，三次 drawable 均为 1920×1080。iPhone 模拟器的 402×874 点竖屏窗口内，画面居中占约 402×226 点。两端均通过 P5、P8.4 的尺寸检查，以及 HDR10、HLG 的播放回归。运行环境使用 sRGB 输出。[macOS 记录](https://github.com/CKopoer/BiliSail/actions/runs/46012058890/job/140549795858) · [iOS 记录](https://github.com/CKopoer/BiliSail/actions/runs/46012058890/job/140549795291)

另用一段 1280×720 的 P8.4 样片对照修复前后的系统截图。样片在黑色背景的四角各有一个白块。macOS 和 iPhone 模拟器的旧版小窗都只显示局部，修复后小窗和铺满窗口都能在四个预期位置采到白块，中心保持黑色。[macOS 截图对照](https://github.com/CKopoer/BiliSail/actions/runs/46014122536/job/140557068159) · [iOS 截图对照](https://github.com/CKopoer/BiliSail/actions/runs/46017805345)

### iOS 播放器截图与 VideoToolbox

1.3.4+2 的用户反馈点击截图后立即提示「当前画面暂时无法截图」。此时[截图服务](../../lib/features/playback/application/player_screenshot.dart)还没有请求写入照片。对应视频为 H.264 1080p，使用 VideoToolbox 解码。播放和暂停时均有相同的播放器错误分类，日志未保留原生错误原文。

mpv 0.41.0 在取当前帧时检查了底层像素格式，可能把带有 NV12 描述的硬件帧直接交给软件转换器。iOS 构建现在应用[上游 c66204b6](https://github.com/mpv-player/mpv/commit/c66204b69ba201cf6611daae7e515442eed4b9cd) 的[截图补丁](../../ios/native/mpv/screenshot-hardware-frame.patch)，按实际帧格式判断是否需要先读回硬件帧。原有解码偏好、播放输出和相册授权流程保持不变。

本地使用通过 SHA-256 校验的固定源码验证[构建脚本](../../tool/prepare_ios_mpv.py)的常规准备流程和 `--patch-only` 入口，两者生成的 `player/screenshot.c` 均与上游修复版完全一致。用模拟输出调用 mpv 的 `screenshot_get`，修复前漏掉硬件帧读回，修复后读回一次，软件帧直接返回，读回失败返回空。待在 iPhone 或 iPad 上用「实时播放信息」确认实际硬解为 `videotoolbox`，在播放和暂停时分别截图，检查相册中的画面、尺寸及播放状态。

## 正式播放器的 JOC 输出

在线 DASH、离线分轨和本地 MP4／MKV 都使用现有 media_kit 会话。mpv 检查选中音轨的实际 E-AC-3 profile，将确认的 JOC 原始压缩包交给 `apple-joc` 音频输出。输出驱动从码流重建带 `dec3` 的格式描述，并确认 Apple 返回 `ec+3`。随后由 `AVSampleBufferAudioRenderer` 消费压缩样本，队列延迟反馈给 mpv 音频时钟。请求头、Range、缓存和视频仍由同一次打开操作管理。[原生输出源码](https://github.com/CKopoer/libmpv-darwin-build/blob/17b615f65b44e674d4d896a2f67e02a010884e78/bilisail/ao_apple_joc.m) · [播放器回归入口](../../tool/validation/apple_joc_playback.dart)

在 1×、0 dB 时自动选择 JOC 输出。音量和静音作用于系统渲染器。变速、额外增益使用 PCM，恢复设置后可以重新启用 JOC。普通 DD+、AAC 走已有解码输出。播放信息在当前音频输出为 `apple-joc` 且 Apple 渲染器进入 rendering 并收到样本后，显示「Apple 系统渲染 JOC」。耳机、扬声器及 HDMI 的最终输出取决于系统和当前路由。[Apple 音频渲染接口](https://developer.apple.com/documentation/avfoundation/avsamplebufferaudiorenderer)

### 带 AC-3 核心的 7.1 Atmos 无声（2026-11-28）

样片是 48 kHz、1,664 kbps 的 7.1 E-AC-3 JOC。整段的 10,872 个音频包均由 2,560 字节的 AC-3 核心和 4,096 字节的 E-AC-3 依赖帧组成。后者携带后环绕声道位置与值为 16 的 JOC 复杂度。旧驱动用 FFmpeg 的 MP4 封装器生成 Apple 格式描述，得到的 `dec3` 只计入核心的 640 kbps，声道位置错误，同时缺少 JOC 扩展。Apple 将其识别为普通 DD+。旧驱动已选择压缩输出，首个样本创建失败后，8 秒片段在 macOS 实测提交 0 包，左右声道回录全为零。[修复前回录与格式对照](https://github.com/CKopoer/BiliSail/actions/runs/46126977751/job/140923625772)

解码器现在按同步帧边界读取依赖帧的声道映射和 JOC 扩展，用整个音频包计算码率，再将修正后的描述交给 Apple。确认支持 `ec+3` 后，播放器提交原始压缩包。若协商失败，播放器直接使用已经解出的 PCM，可从首帧发声。[原生驱动与测试](https://github.com/CKopoer/libmpv-darwin-build/tree/17b615f65b44e674d4d896a2f67e02a010884e78/bilisail) · [ETSI TS 102 366 的依赖帧与声道位置定义](https://www.etsi.org/deliver/etsi_ts/102300_102399/102366/01.03.01_60/ts_102366v010301p.pdf)

macOS 播放同一段 8 秒原始音频，观测到 `apple-joc` 提交 231 包，双声道系统回录 RMS 分别为 2,604 和 2,622（16 位 PCM）。与直接通过 Apple 渲染已修正格式描述的同一码流相比，左声道 64/67、右声道 65/68 个有声窗口的相关系数达到 0.95。测试另行让 Core Media 拒绝压缩格式，播放器切到 `coreaudio`，JOC 计数为 0，双声道 RMS 为 2,606 和 2,624。[修复后回录和回退实测](https://github.com/CKopoer/BiliSail/actions/runs/46127757802/job/140926029240)

macOS Release 和 iPhone 模拟器使用同一条 7.1 音轨验证了在线 DASH、离线分轨、MKV 和 MP4。四条路径在暂停、跳转后都恢复 JOC，MP4 继续播放约三秒时又分别提交了 95 和 94 包。普通 DD+ 和 AAC 仍走 PCM。macOS 另用原有 5.1 样片测试正常和延迟就绪两种条件，双声道均为 60/60 个有声窗口匹配。[macOS 应用与 5.1 回录](https://github.com/CKopoer/BiliSail/actions/runs/46127757802/job/140926029550) · [iPhone 模拟器应用](https://github.com/CKopoer/BiliSail/actions/runs/46127757802/job/140926029455)

iPhone 模拟器也使用正式 iOS 驱动播放原始片段，宿主机从模拟扬声器输出回录。同步录音与播放起点后，观测到 231 个 JOC 包，左右声道 RMS 分别为 972 和 954。对照同一模拟器的 Apple 参考渲染，左声道 68/70、右声道 69/71 个有声窗口匹配。实体 iPhone、AirPods 和 HDMI 接收端仍需分别试听。[iPhone 模拟器双声道回录](https://github.com/CKopoer/BiliSail/actions/runs/46129181482/job/140930391282)

### AirPods 切换固定与头部追踪（2026-11-28）

用户报告在控制中心切到「固定」或「关闭」后，JOC 播放听起来仍在追踪头部。旧版 `apple-joc` 只检查渲染状态和播放时钟。Apple 自动清空渲染队列时，时钟可以继续走，驱动仍把已经清掉的压缩包计入剩余音频。Apple 在输出配置与已排队格式不匹配时也会通知客户端重新提交样本。[Apple 自动清队列说明](https://developer.apple.com/documentation/avfoundation/avsamplebufferaudiorendererwasflushedautomaticallynotification) · [输出配置通知](https://developer.apple.com/documentation/avfoundation/avsamplebufferaudiorendereroutputconfigurationdidchangenotification) · [macOS 切换三种模式时的实机通知日志](https://github.com/iina/iina/issues/4920)

两端的 JOC 驱动按渲染器实例接收这两种通知。音频输出在与送包串行的位置清空队列，按原时间戳重新提交半秒缓冲中尚未开始播放的完整压缩包，继续使用同一播放时钟和暂停状态。iOS 也监听系统空间播放能力变化，并在应用启动时声明可提供多声道内容。固定、头部追踪和关闭都由系统控制中心选择。[原生实现](https://github.com/CKopoer/libmpv-darwin-build/blob/38c376b0885ae3a209b6a22607b6a1629980c3cf/bilisail/ao_apple_joc.m) · [Apple 空间音频接口](https://developer.apple.com/videos/play/wwdc2021/10265/)

macOS arm64 上用同一段 Dolby 样片向正式渲染器注入通知。旧版 r3 在播放中收到配置变化、暂停中收到自动清队列通知后，均未重新提交待播样本。新版两次均重新提交了原样本，暂停时渲染时钟速率保持为零，恢复后仍使用 `apple-joc`。[新旧二进制对照日志](https://github.com/CKopoer/BiliSail/actions/runs/46125231286/job/140918256864)

macOS Release 和 iPhone 模拟器使用本次发布的归档，通过在线／离线 DASH、MKV、MP4、普通 DD+ 和 48 kHz AAC 播放回归。macOS 的正常播放和延迟就绪提示两种条件下，左右声道回录均有 60/60 个时间窗匹配 PCM 参考。[macOS 播放与波形](https://github.com/CKopoer/BiliSail/actions/runs/46125266765/job/140919180908) · [iPhone 模拟器播放](https://github.com/CKopoer/BiliSail/actions/runs/46125266765/job/140919181176)

实体 AirPods 验收使用同一段带居中对白的 JOC 视频，保持设备静止，在连续播放中依次选「头部追踪 → 固定 → 关闭 → 头部追踪」并转头。固定模式下对白应随头保持居中，重新启用追踪后对白应随转头偏向屏幕方向。另在暂停时切换一次，确认恢复播放后采用新模式。两端的实际耳机听感仍待确认。[Apple 的 AirPods 模式说明](https://support.apple.com/guide/airpods/dev00eb7e0a3/web)

#### iOS 选择固定后重新打开 Atmos 视频

报告者的 iPhone 在控制中心选中「固定」后重新打开 Atmos 视频，仍能听到头部追踪，普通视频听感正常。前次回归验证了清队列后重新送包。本次回归按点播页面的顺序，以暂停状态打开源、申请音频焦点，然后开始播放。JOC 原生输出使用电影播放模式，`audio_session` 首次申请焦点时却以默认音乐配置重新设置同一个 `AVAudioSession`。iOS 焦点适配现在也使用 `playback / moviePlayback`。[焦点适配](../../lib/core/platform/playback_audio_focus.dart) · [播放器回归](../../tool/validation/apple_joc_playback.dart)

同一段 Dolby 样片在 iPhone 模拟器上运行新旧对照。旧版打开在线 DASH 后，申请焦点使系统报告的模式从 `moviePlayback` 变为 `defaultMode`。修复版在线分轨、离线分轨、MKV 和 MP4 四种路径申请焦点前后均为 `moviePlayback`，并保持 `apple-joc` 输出。普通 DD+ 和立体声 AAC 均经 `audiounit` 播放。未签名的 iPhone arm64 安装包也已构建。[旧版复现](https://github.com/CKopoer/BiliSail/actions/runs/46142232784/job/140970626764) · [修复版回归](https://github.com/CKopoer/BiliSail/actions/runs/46142232784/job/140970626790) · [真机构建](https://github.com/CKopoer/BiliSail/actions/runs/46142232784/job/140970626476)

报告者在旧版后台播放时也能复现。空间播放能力通知中的布尔值只表示空间音频是否启用，无法区分「固定」和「头部追踪」。修复后这两种模式的听感仍待实体 iPhone 与 AirPods 对照确认。[Apple 空间播放能力通知](https://developer.apple.com/documentation/avfaudio/avaudiosession/spatialplaybackcapabilitieschangednotification)

### macOS 的 48 kHz PCM 输出（2026-11-28）

在报告者的 M5 MacBook Air 内置扬声器上，播放 48 kHz 立体声 AAC 时，CoreAudio 为平面浮点（`floatp`）设置输入声道布局返回 `-50`。应用已获得视频帧，但必需音轨一直没有就绪。同机、同一音轨改用交错浮点（`float`）后能正常初始化。重载时的 libmpv 错误码 `-14` 也表示音频输出初始化失败。[复现与单变量对照](https://github.com/CKopoer/BiliSail/issues/183)

macOS 播放器在打开媒体前设置 `audio-format=float`，采样率和声道数继续协商。mpv 只对解码后的 PCM 应用此选项，JOC 压缩包仍交给 `apple-joc`。单个驱动初始化失败时允许 mpv 继续尝试后备输出。mpv 确认所有输出失败时，播放器结束等待并提示检查系统声音输出设备。[mpv 音频输出协商](https://github.com/mpv-player/mpv/blob/41f6a6450/player/audio.c)

Windows 上用同一段 48 kHz 双声道 AAC 和 libmpv 空输出对照，默认输出为 `floatp`，设置后为 `float`，两次均为 48 kHz 双声道。原生故障回归另行验证输出初始化失败可到达设备错误提示。本次 macOS Release 回归已确认 48 kHz 立体声 AAC 实际输出为 `coreaudio / float`。报告者的内置扬声器仍待复测。[macOS 播放日志](https://github.com/CKopoer/BiliSail/actions/runs/46125266765/job/140919180908)

### macOS 等待音轨及切换输出设备闪退（2026-11-29）

`v1.3.1+0` 与修复前的主分支原生库均基于 mpv `41f6a6450`。旧 CoreAudio 驱动把 `AudioChannelLayout` 传给要求 `SInt32[]` 的 `kAudioOutputUnitProperty_ChannelMap`。部分设备返回 `-50`，此时视频可以已经解码，必需的音轨却一直无法就绪。主分支此前使用交错浮点规避了报告者的 48 kHz 样例，底层仍会调用这个接口。[报告者的同机对照](https://github.com/CKopoer/BiliSail/issues/183) · [mpv 对声道映射的修正](https://github.com/mpv-player/mpv/commit/3dae21b1ed4793912a8f9de1c5eb3cf32d227bce)

旧驱动先注册设备列表和默认输出监听，再初始化 AudioUnit。后续初始化失败时，mpv 释放音频输出对象，监听仍持有其地址。正常销毁时也会先释放 AudioUnit，再撤销监听。下一次设备变化可能访问失效对象。上游有相同回调的崩溃栈，本次报告未附现场栈。[旧版驱动](https://github.com/mpv-player/mpv/blob/41f6a645068483470267271e1d09966ca3b9f413/audio/out/ao_coreaudio.c) · [上游崩溃记录](https://github.com/mpv-player/mpv/issues/18274)

本次固定的 macOS 原生库使用系统协商的声道映射，AudioUnit 就绪后才监听设备。注册部分成功时会撤回已装的监听，关闭前在串行队列上解除回调与播放对象的关联。系统默认输出变化时由原播放会话重新打开音频输出，按新设备协商格式。[原生补丁](https://github.com/CKopoer/libmpv-darwin-build/blob/6756a2f329cb6ca04c894bec7b94e66bc726fbb2/bilisail/macos-coreaudio.patch)

macOS arm64 原生回归用 48 kHz 立体声 AAC，令系统边界拒绝一次音频初始化并核对 libmpv 错误 `-14`。切换默认设备后，同一播放器重新打开音频并推进至 0.57 秒。播放中切回原设备推进至 1.16 秒，暂停时再切换，确认暂停状态并在继续后推进至 1.70 秒。每次都核对 CoreAudio 实际接受的设备 ID。arm64、x86_64 均完成原生构建，报告者的扬声器、蓝牙耳机及 HDMI 输出仍待对应硬件复测。[双架构构建](https://github.com/CKopoer/BiliSail/actions/runs/46226165458) · [故障和切换实测](https://github.com/CKopoer/BiliSail/actions/runs/46226409152/job/141232368550)

macOS arm64 的应用 Release 使用新发布的依赖也通过了这组切换回归。48 kHz 立体声 AAC、普通 DD+ 均得到 `coreaudio / float`。在线与离线分轨、MKV 和 MP4 的 Atmos 音轨继续使用 `apple-joc`。正常和延迟就绪两组 JOC 回录中，左右声道各 60 个时间窗全部匹配 PCM 参考。[应用播放、设备切换与回录](https://github.com/CKopoer/BiliSail/actions/runs/46226618146/job/141233012031)

### iOS 上缺少输出声道布局（2026-11-29）

旧版 RemoteIO 驱动在打开立体声前也要读取声道布局。读取失败时可能阻止 PCM 启动，其中一条错误路径还会重复释放布局。现在立体声直接打开，多声道仅在系统返回完整、有效的声道描述时采用该映射，否则回退到立体声。iPhone arm64 和模拟器 arm64、x86_64 使用同一份修复。[原生补丁](https://github.com/CKopoer/libmpv-darwin-build/blob/a66ec5b1adb5b13c73626fb101c63913db5d027f/bilisail/ios-audiounit.patch) · [三架构构建](https://github.com/CKopoer/BiliSail/actions/runs/46228900696)

iPhone 模拟器已用应用内播放器打开分轨的 48 kHz 立体声 AAC，实际输出为 `audiounit / floatp`，并通过暂停与恢复。设备构建已生成未签名 IPA。模拟器未覆盖蓝牙、USB 或 HDMI 实物切换。[模拟器播放回归](https://github.com/CKopoer/BiliSail/actions/runs/46229436550/job/141241731630) · [iOS 安装包](https://github.com/CKopoer/BiliSail/actions/runs/46229740381/job/141243326206)

### iOS 多播放器共用音频会话（[反馈 #236](https://github.com/CKopoer/BiliSail/issues/236)）

精选从 A 切到 B 再切到 C 时，A 的音频输出可能在 C 已经起播后才销毁。旧版 AudioUnit 在每次销毁时都对进程共享的 `AVAudioSession` 调用 `setActive:NO`。这会影响仍在播放的输出。日志未直接记录系统会话的状态变化，原设备还需复测。

[iOS 补丁](../../ios/native/mpv/shared-session.patch)让 PCM AudioUnit 和压缩 JOC 输出共用[同一份计数](../../ios/native/mpv/ios_audio_session.c)。首个输出配置并激活会话，暂停、静音的已打开输出仍持有会话。初始化失败退回本次占用，最后一个输出释放时才由驱动停用会话。互斥锁只覆盖申请和释放，音频回调不加锁。应用层播放焦点、中断处理、精选预加载、上一个引擎保留和播放信息缓存策略均沿用原实现。

iOS 构建机先用 `brew install meson ninja pkg-config` 准备工具。Xcode 嵌入框架前调用[构建脚本](../../tool/prepare_ios_mpv.py)，首次需要联网获取固定源码和静态依赖。脚本按 Flutter 实际架构生成真机或模拟器库，复用 `build/ios-mpv` 下的缓存，仅替换本次构建中的 `Mpv.framework` 二进制。应用构建与 [Darwin 原生库工作流](../../.github/workflows/apple-native.yml) 使用相同补丁。手动指定原生候选包时，模拟器直接验证该包。

- 在 Linux 或 macOS 运行 `python3 -m unittest discover -s tool -p 'test_ios_audio_session.py'`。Linux 已验证三路输出、重复释放、失败回滚和并发交接，系统会话调用以测试替身代替。
- [Apple 播放回归](../../tool/validation/apple_joc_playback.dart)使用同一个焦点持有者和三个真实的 AudioUnit。A、B 暂停后让 C 播放，释放 A，检查 C 在两秒内至少推进 1.2 秒。纯音频素材可以排除视频时钟的影响。
- 本次 Linux 环境未运行 Xcode 构建、模拟器和真机。真机需在精选连续上下滑动、回滑并停留，确认音画持续推进、没有叠音，再检查暂停恢复、退出后其他应用音频恢复，以及普通音频与 JOC 的交接。

## 构建与验证

| 环境 | 实际观测 |
| --- | --- |
| macOS、iOS 原生依赖 | macOS arm64、x86_64，iOS 真机 arm64，以及同一归档中的两种模拟器架构均编译链接完成。归档 SHA-256 与发布摘要一致。[构建记录](https://github.com/CKopoer/BiliSail/actions/runs/45861827586) |
| macOS 应用视频 | Release 通过实际播放器打开 Profile 5、8.4、HDR10、HLG，四种片源均运行 gpu-next，暂停、定位、继续播放和音轨检查通过。前两种的输入矩阵为 `dolbyvision`，同源 HLG 为 `bt.2020-ncl`。当前屏幕支持 sRGB，四次输出均为 SDR。[播放日志](https://github.com/CKopoer/BiliSail/actions/runs/45872185913/job/140090161070) |
| iPhone 模拟器应用视频 | 使用 iOS Runner 打开相同四段素材。四次均向 Metal 提交 sRGB 图像，P5 和 P8.4 收到 Dolby Vision 矩阵，分轨音频、暂停定位和继续播放通过。[播放日志](https://github.com/CKopoer/BiliSail/actions/runs/45872185913/job/140090160715) |
| 应用打包 | macOS [arm64](https://github.com/CKopoer/BiliSail/actions/runs/45872186024/job/140091685377)、[Intel x64](https://github.com/CKopoer/BiliSail/actions/runs/45872186024/job/140091685440) 安装包和 [iOS arm64 未签名 IPA](https://github.com/CKopoer/BiliSail/actions/runs/45872186024/job/140091685447) 均构建成功。 |
| macOS 正式播放 JOC | Release 播放在线 DASH、离线分轨、MKV 和 MP4，四组均在暂停定位后恢复为 `apple-joc / E-AC-3 JOC`。普通 DD+、AAC 均输出 `coreaudio / floatp`，JOC 计数为 0。MKV 验证了静音、音量、1.25× 与 +3 dB 回退，以及恢复 1×、0 dB 后重新输出 JOC。[播放日志](https://github.com/CKopoer/BiliSail/actions/runs/45995280770/job/140493360999) |
| iOS 正式播放 JOC | iPhone 模拟器运行相同的播放器和六组样片。四组 JOC 在暂停、跳转和恢复后均报告 `apple-joc / E-AC-3 JOC`，各次采样已有 7 至 8 个已提交包。普通 DD+、AAC 均输出 `audiounit / floatp`，JOC 计数为 0。MKV 音量、倍速和增益切换通过。[播放日志](https://github.com/CKopoer/BiliSail/actions/runs/45995280770/job/140493361402) |
| 本次 Apple 打包 | iOS arm64 未签名 IPA、macOS arm64 与 x64 构建均通过。[iOS](https://github.com/CKopoer/BiliSail/actions/runs/45995276570/job/140494559148) · [macOS arm64](https://github.com/CKopoer/BiliSail/actions/runs/45995276570/job/140494559203) · [macOS x64](https://github.com/CKopoer/BiliSail/actions/runs/45995276570/job/140494559465) |
| macOS JOC 原型 | Dolby 公开样片识别为 Atmos，格式配置 15 字节；接收 87 包、222720 字节，跳转后接收 48 包。渲染器进入 rendering，时钟随 mpv 恢复，错误码 0。[原型日志](https://github.com/CKopoer/BiliSail/actions/runs/45861827586) |
| iPhone 模拟器 JOC 原型 | 同一样片识别为 Atmos，末次接收 84 包、215040 字节，跳转后接收 46 包，时钟检查通过，错误码 0。[模拟器日志](https://github.com/CKopoer/BiliSail/actions/runs/45872185913/job/140090160715) |

表中的 JOC 原型记录来自独立的单音轨 MP4 程序。现行工作流使用应用内的同一个 `MediaKitEngine` 与 `VideoSurface` 播放全部样片，每次换源和跳转后读取当前音频输出。在线分轨服务要求携带 Referer 并接受 Range，离线组先把文件写入应用沙盒，再以文件 URI 打开。[工作流与样片生成命令](../../.github/workflows/apple-playback.yml)

实际 HDR 面板需验看高光和 Profile 5 色彩。Profile 8 可使用带／去 RPU 的同源对照。耳机、内置扬声器的对象渲染和 HDMI 接收端的 Atmos 指示均需在对应硬件分别验收。

## JOC 播放破音

在 `fa793d86` 的原生依赖上，48 kHz 的 Dolby《Glass Blowing》样片每个压缩包包含 1,536 个采样，时长 32 ms。旧驱动遇到 `readyForMoreMediaData=false` 就停止送包，下一次定时检查按标称设备缓冲计算，间隔可达 62.5 ms。当系统直到播放队列接近耗尽才重新给出就绪提示时，剩余音频可能撑不到下次补包。mpv 报告 underrun 并反复重启音频。先前的短时包数检查在队列首次填充后即可通过。[Apple 对就绪提示和有界入队的说明](https://developer.apple.com/documentation/avfoundation/avsamplebufferaudiorenderer/isreadyformoremediadata?language=objc)

新驱动使用 Apple 的预缓冲机制启动音频，再按队列的实际剩余时长安排补包。驱动用已排定音频的剩余时长控制送包，目标上限为 500 ms。只要队列仍有音频，每隔 4 至 16 ms 检查一次余量，并按完整压缩包补充。半秒上限同时限制片尾暂停时排空队列所需的时间。音量只在值变化时写入。压缩包时长与解码帧覆盖的时长不一致，或有数据且应当播放时渲染时钟持续停滞，会触发已有的 PCM 回退。[原生修复与重建配方](https://github.com/CKopoer/libmpv-darwin-build/tree/1146169ce340ddec08d2f139de830dc301d76e28/bilisail)

macOS 用 BlackHole 回录同一段八秒样片。压力测试在起播一秒后延迟就绪提示，继续使用系统解码、时钟和音频输出。基准取自同一音轨，由 FFmpeg 离线解码并按 Lo/Ro 混成立体声。测试将回录整段对齐一次，左右声道分别按 100 ms 有声窗口比较，匹配门槛为相关系数 0.95。

| macOS 回录条件 | 旧依赖 | 新依赖 |
| --- | --- | --- |
| 正常接包 | 播放至结尾，波形与参考匹配 | 四轮中三轮为 60/60，另一次为 57/60，左右声道一致 |
| 剩余音频低于 20 ms 才给出就绪提示 | 出现队列断供，重复测试中录得静音并超时 | 四轮均为左右声道各 60/60 个窗口匹配，保持 `apple-joc` 直至播完 |

中间版本在系统暂缓接包时只保留 250 ms 音频。一次压力回录中，原生驱动保持 JOC 输出直至播完，所有入队时间戳连续；实际录音仍在多个压缩包边界附近出现约 6 至 37 ms 的静音。最终驱动在两种条件下都维持半秒队列，给系统解码留出相同余量。失败的回归会保留原始录音和 PCM 参考。[中间版本的时间戳和原始回录](https://github.com/CKopoer/BiliSail/actions/runs/46021975222/job/140583631641)

六个播放位置的原生暂停耗时为 0.038 至 0.991 秒。macOS Release 与 iPhone 模拟器的应用回归覆盖在线分轨、离线分轨、MKV 和 MP4，以及暂停、跳转和音频模式切换。实体 iPhone、Mac 扬声器、耳机及 HDMI 接收端仍需分别试听。[旧驱动断供与时间戳中断](https://github.com/CKopoer/BiliSail/actions/runs/46024220187) · [压力回录对照](https://github.com/CKopoer/BiliSail/actions/runs/46024019716) · [暂停耗时](https://github.com/CKopoer/BiliSail/actions/runs/46023790133) · [五个原生切片构建](https://github.com/CKopoer/BiliSail/actions/runs/46023603560)

## 在设备上复验

[独立验证入口](../../tool/validation/apple_hdr_probe.dart) 通过正式 macOS 窗口或 iOS Runner 打开样片，检查实际 Metal 输出、暂停定位、继续播放及解码音轨。先按 [bili_mux 说明](../../packages/bili_mux/README.md) 准备该设备的组件。对实机选设备 ID，样片 URL 必须可被该设备访问。下例中的 URL 代表各自含音轨、时长超过两秒的受控片源。

```sh
flutter run --release -d macos -t tool/validation/apple_hdr_probe.dart \
  --dart-define=APPLE_P5=https://example.org/p5.mp4 \
  --dart-define=APPLE_P8=https://example.org/p8.mp4 \
  --dart-define=APPLE_REQUIRE_HDR=true
```

可另传 `APPLE_HDR10`、`APPLE_HLG`。Profile 5 样片使用自带音轨，其余样片可用 `APPLE_COMPANION_AUDIO` 指定独立音轨。Apple Silicon 上测试 iPhone 模拟器先运行 `bash packages/bili_mux/tool/build.sh ios-simulator-arm64`，再为模拟器执行 debug 构建。要求 HDR 的检查在仅支持 SDR 的屏幕上会失败。测试入口打印实际输出，执行完毕退出。

在 macOS 或 iPhone 模拟器复验 JOC 时，按工作流准备测试文件，运行 `python3 tool/validation/apple_fixture_server.py build/fixtures`，并向同一 Flutter 入口传入 `--dart-define=APPLE_JOC_BASE=http://127.0.0.1:18085/`。使用实体 iPhone 时可将同一套素材及分轨路由部署到设备可达的 HTTPS 地址。普通用户在播放信息中可查看「音轨格式」「音频输出格式」和「音频传输」。
