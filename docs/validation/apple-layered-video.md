# iOS 与 macOS 独立视频层

「设置 → 画质与声音 → 视频输出」默认选择「原生独立分层」，更改后下次打开点播视频时生效。升级保留已保存的兼容渲染选项。应用的软解、直播、悬停预览和需要画面增强的播放保留原有路径。iOS 在进入系统画中画前将普通视频切回纹理，当前片源继续走纹理，沿用原播放器、网络请求和音频。

## 图层与选路

[Flutter 视口](../../packages/bili_player/lib/src/native_hdr_output.dart)在画面区域清除背景，使用物理像素提交画面矩形、Flutter 视图 ID 和显示所有者。[原生宿主](../../apple/AppleVideoSurface.swift)在 Flutter 前景下方放置不接收输入的 UIKit 或 AppKit 视图，按所在窗口的缩放比例恢复逻辑坐标。切换显示所有者后，旧页面的隐藏请求不能移除新画面。最后一层离开时恢复原来的前景背景设置。

| 片源与条件 | 原生输出 | 回退 |
| --- | --- | --- |
| 硬解的 BT.709 SDR，8 位双平面 YUV，色彩、矩阵、范围与系统缓冲一致 | VideoToolbox → AVSampleBufferDisplayLayer | gpu-next → Metal，失败时还原纹理 |
| 有 EDR 能力的屏幕，BT.2020 非恒定亮度、10 位限幅双平面 YUV，标记为 HLG 或 PQ | 保留原始像素缓冲，PQ 同时要求可传播的母版显示和内容亮度附件 | Metal 映射到显示器可用的 PQ 或 sRGB |
| Dolby Vision Profile 5、Profile 8 | gpu-next 和 libplacebo 继续使用 RPU 完成逐帧映射 | 保留[原有硬解检查和软解回退](apple-edr-joc.md) |
| 缺少色彩附件、额外裁剪、旋转、隔行、胶片颗粒或外部 ICC 配置 | 不提交不符合条件的原始帧 | 在同一个播放会话切回 GPU 渲染 |

[独立 VO](../../apple/mpv/vo_apple_samplebuffer.m)向 mpv 注册 VideoToolbox 设备。切换时可能收到上一个解码器留下的一帧软件画面，VO 丢弃这帧，后续遇到软帧、色彩不合规或样本包装失败就报告拒绝。播放器检查实际解码器、图层状态和颜色，降级后重新确认画面。iOS 分层 SDR 截图经 mpv 读取原帧，硬件帧仅在截图时下载。

mpv 根据音频时钟、倍速和定位结果决定每帧的呈现期限。VO 最多提前 32 ms 提交，按 mpv 启动时减去的偏移量还原 [CoreMedia 主机时间](https://developer.apple.com/documentation/avfoundation/avsamplebufferdisplaylayer/controltimebase)。系统图层不运行第二个媒体时钟。iOS 17 和 macOS 14 起通过[可在后台提交的渲染器](https://developer.apple.com/documentation/avfoundation/avsamplebufferdisplaylayer/samplebufferrenderer)直接入队。较早系统在主线程提交，繁忙时最多保留一帧待提交样本。AAC、普通 DD+、JOC 的音频输出策略和时钟沿用[原有链路](apple-edr-joc.md)。

如果最近 60 帧中至少 12 帧因系统队列未就绪或主线程积压而未能提交，原生端报告持续拥塞，可接收的帧仍继续提交。可见页面下次检查画面时会把当前会话切回独立 Metal，不重复尝试同一路直出。定位或相邻样本呈现期限相差超过 250 ms 时，清空尚未触发降级的统计窗口。

暂停打开时，解码器可能只交出一帧软件画面。样本直出 VO 已启动、有画面矩阵且连续 25 次检查确认仍为软件解码时，约 600 ms 后提前回退。若解码状态改变或尚未确认，重新计数。此规则仅用于样本直出，不缩短 Metal 或杜比视界的协商窗口。

## 构建与复验

在 Apple 构建机上先运行 `brew install meson ninja pkg-config`，按[封装包说明](../../packages/bili_mux/README.md)准备目标架构的 mux。iOS 与 macOS 在嵌入框架前均运行[构建脚本](../../tool/prepare_ios_mpv.py)，使用锁定的源码、依赖摘要和[注册补丁](../../apple/mpv/samplebuffer.patch)。缓存沿用 `build/ios-mpv`，按 SDK、脚本、补丁与架构隔离。只替换构建目录内的可执行文件，保留 macOS 框架的版本化符号链接。可在 Linux 或 macOS 运行以下离线测试。

```sh
python3 -m unittest discover -s tool -p 'test_apple_mpv.py'
python3 -m unittest discover -s tool -p 'test_ios_audio_session.py'
```

[Apple 应用工作流](../../.github/workflows/apple-playback.yml)不传候选包时直接构建仓库内的配方。[Darwin 原生工作流](../../.github/workflows/apple-native.yml)单独构建 macOS arm64 与 x86_64、iPhone arm64 及模拟器 arm64 与 x86_64。两条路径使用同一套补丁。设备验收可在[原播放探针](apple-edr-joc.md)启动参数上增加 `--dart-define=APPLE_LAYERED=<URL>`，使用工作流中生成的 10 秒 BT.709 H.264 1080p60 样片。附加 `--dart-define=APPLE_REQUIRE_DIRECT=true` 会在未进入直出时令检查失败。

[分层探针](../../tool/validation/apple_layered_playback.dart)下载一次样片，分别按正反顺序播放兼容纹理、独立 Metal、自动分层。每次在暂停状态调整窗口并定位到一秒，继续播放 900 ms 后测量四秒。按 `APPLE_LAYER_METRICS` 中的实际 `vo` 和 `decoder` 分组，仅把 `apple-samplebuffer` 与 `videotoolbox` 的组合计入直出。应用进程的用户态及系统态 CPU 时间除以实测墙钟时间，单核满载计 100%。同时记录进程常驻内存、Flutter 帧数及栅格化时间、mpv 掉帧、音画时间差和直出提交数。

直出时，`submitted` 记录系统入队次数，`coalesced` 记录入队前因积压而跳过的样本。iOS 17.4 和 macOS 14.4 起另取 [AVFoundation 渲染统计](https://developer.apple.com/documentation/avfoundation/avvideoperformancemetrics)，`rendererFrames`、`rendererDrops` 分别记录渲染器总帧数和丢帧数增量。缺失值保留为空。以上数据不能代表屏幕物理显示次数，也不能用音频推进代替画面验证。

测量发生切换时，探针记录 `APPLE_DIRECT_FALLBACK` 并丢弃混合区间，核对新的实际输出、播放意图与音频，再定位到一秒重新采样。此时 `afterHandoff` 为真，`openMs` 仍是最初打开媒体的时间。工作流另以 `APPLE_LAYERED_24` 指定 1080p24 片源，只验证自动分层在较低负载下的实际路径。

模拟器从系统合成结果检查视频色条和 Flutter 前景标记。播放器原帧截图另查分辨率。Dolby Vision 验证同一时间点的 RPU，JOC 验证实际音频设备和 macOS 回录。实体 HDR 高光、色彩、系统画中画、AirPods 或 HDMI 接收端仍需在相应设备核对。模拟器 Debug 的资源用量仅供排障，不外推到实体 iPhone。

## 本次验证

[Darwin 原生构建](https://github.com/CKopoer/BiliSail/actions/runs/52710250070)完成五个切片及两个 XCFramework 归档。[macOS arm64 作业](https://github.com/CKopoer/BiliSail/actions/runs/52710250070/job/163130442399)通过压缩 JOC 与路由检查。构建机上的短路径可以改写冒烟测试程序的动态库地址，Xcode 临时目录的长路径会超出原链接器预留空间。[构建补丁](../../apple/mpv/recipe-headerpad.patch)仅为应用构建过程中的两个自测程序预留路径空间。

[首次 macOS Release 对照](https://github.com/CKopoer/BiliSail/actions/runs/52707938964/job/163123115881)发现，按 mpv 的呈现期限才转到主线程提交时，首轮直出四秒内 mpv 丢了 85 帧，另有 8 帧在主线程提交前被合并。反向测量时 VideoToolbox 初始化失败，自动回到软件解码加独立 Metal。随后调整为先建立 VO 再绑定硬解设备，并按上文方式提前提交。

### macOS

#### 加入拥塞降级前

[调整提交时机后的 macOS 15 arm64 复测](https://github.com/CKopoer/BiliSail/actions/runs/52710439334/job/163131075521)使用 GitHub 托管构建机、Release 模式、同一本地 1080p60 片源和静止视口。下表按实际运行顺序列出六次四秒采样。CPU 包含解码、播放和应用自身开销，不含系统合成进程。

| 实际输出 | 解码器 | 打开耗时（ms） | CPU | mpv 输出丢帧 | 直出入队前跳过 | AVFoundation 入队 / 丢帧 |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| 兼容纹理 | videotoolbox-copy | 629 | 114.4% | 104 | — | — |
| 独立 Metal | 软件 | 1567 | 34.8% | 0 | — | — |
| 样本直出 | videotoolbox | 649 | 8.7% | 16 | 69 | 155 / 27 |
| 样本直出 | videotoolbox | 366 | 10.0% | 9 | 72 | 161 / 34 |
| 独立 Metal | videotoolbox | 758 | 13.8% | 1 | — | — |
| 兼容纹理 | videotoolbox-copy | 500 | 96.9% | 127 | — | — |

六次解码掉帧均为 0，末次采样的音画时间差绝对值均低于 17 ms。静止视口在计时窗口内没有 Flutter 新帧，无法比较栅格化时长。该机器的兼容纹理使用软件渲染，解码器也有变化，数据反映整条实际播放链路。独立 Metal 两轮均明显降低 CPU 和 mpv 丢帧，但打开更慢。样本直出两轮都进入硬解，尽管 CPU 占用最低，系统渲染器不能持续接收 60 fps，额外丢失了较多画面。

#### 加入拥塞降级后

[macOS 15.8.3 arm64 Release](https://github.com/CKopoer/BiliSail/actions/runs/52713431085/job/163141046403)复用相同的四秒测量方式。两轮 60 fps 自动分层都检测到系统无法持续接收样本，切回独立 Metal，表中仅列切换稳定后的测量。24 fps 单独验证直出。

| 帧率 | 请求与实际结果 | 解码器 | 打开耗时（ms） | CPU | mpv 输出丢帧 |
| ---: | --- | --- | ---: | ---: | ---: |
| 60 | 兼容纹理 | videotoolbox-copy | 737 | 117.6% | 89 |
| 60 | 指定独立 Metal | videotoolbox-copy | 1730 | 26.5% | 2 |
| 60 | 自动分层 → Metal | videotoolbox | 802 | 12.5% | 13 |
| 60 | 自动分层 → Metal | 软件 | 483 | 32.8% | 0 |
| 60 | 指定独立 Metal | videotoolbox | 500 | 14.8% | 3 |
| 60 | 兼容纹理 | videotoolbox-copy | 479 | 108.6% | 86 |
| 24 | 自动分层 → 样本直出 | videotoolbox | 689 | 5.0% | 0 |

前两行解码路径相同，独立 Metal 的进程 CPU 用量降低约 77.5%，打开慢约一秒。24 fps 直出四秒内提交 94 帧，入队前跳过 2 帧，AVFoundation 报告收到 94 帧、丢帧为 0。所有测量均无解码丢帧，末次音画时间差绝对值小于 4.6 ms。这些短样本不能推断实体设备续航、峰值亮度或全部片源的提升幅度。

三种路径均成功导出 1920 × 1080 原帧。多所有者交接、普通与全屏几何、Dolby Vision P5 和 P8 的 RPU 对照、缺失 RPU 的软解恢复、HDR10 和 HLG 映射到 sRGB 均通过。在线与离线分轨、MP4 和 MKV 的压缩音频均走 `apple-joc`，普通 DD+ 和立体声 AAC 仍走 CoreAudio。常规和延迟就绪的 JOC 回录左右声道各 60 个时间窗均匹配。未验证 macOS 窗口最终合成的逐像素颜色、实体 HDR 屏幕和真实音频接收端。

### macOS 最终复测

[缩短软解回退等待并补齐黑边后的 Release](https://github.com/CKopoer/BiliSail/actions/runs/52715979140/job/163151211612)仍在 macOS 15.8.3 arm64 测量。1080p60 两轮自动分层均先进入直出，系统渲染队列持续拥塞时切到 Metal，再单独采样四秒。

| 请求 | 实际解码器 | CPU | mpv 输出丢帧 |
| --- | --- | ---: | ---: |
| 兼容纹理 | videotoolbox-copy / videotoolbox-copy | 103.93% / 107.61% | 92 / 97 |
| 独立 Metal | videotoolbox / videotoolbox | 13.00% / 12.43% | 2 / 0 |
| 自动分层转 Metal | 软件 / videotoolbox | 28.82% / 11.72% | 0 / 3 |

1080p24 保持硬解样本直出，CPU 为 4.95%。系统入队 87 帧，入队前跳过 8 帧，AVFoundation 报告收到 87 帧、丢失 2 帧。mpv 输出掉帧为 0，不能用它推断最终画面没有丢帧。两轮 24 fps 的入队表现存在差异。所有样本的解码丢帧均为 0，测量结束时的音画偏差绝对值均小于 9 ms。普通与延迟就绪的 JOC 回录左右声道均有 60/60 个窗口匹配，最低相关系数为 0.9984。

### iOS

[iPhone arm64 Release](https://github.com/CKopoer/BiliSail/actions/runs/52713431085/job/163141045842)完成未签名应用构建，嵌入的 Mpv.framework 已通过架构检查。该作业未在真机启动。

[iOS 26.2 模拟器 Debug](https://github.com/CKopoer/BiliSail/actions/runs/52713431085/job/163141046229)通过四次[系统合成截图](https://github.com/CKopoer/BiliSail/actions/runs/52713431085/artifacts/18226620764)检查。兼容纹理、独立 Metal、60 fps 与 24 fps 自动分层画面中均检测到视频色条及 Flutter 前景标记，原帧导出均为 1920 × 1080。前一轮构建机的 `simctl io` 首次连接超过五秒，现仅在连接超时时重试一次。像素或前景检查不通过时，仍会在其余测试执行后报告失败。

| 请求 | 实际输出 | 四秒 CPU | mpv 输出丢帧 |
| --- | --- | ---: | ---: |
| 60 fps 兼容纹理 | libmpv | 121.6% / 115.2% | 133 / 155 |
| 60 fps 指定独立 Metal | gpu-next | 45.3% / 34.7% | 0 / 0 |
| 60 fps 自动分层 | gpu-next | 43.2% / 46.5% | 38 / 0 |
| 24 fps 自动分层 | gpu-next | 22.2% | 0 |

这些 H.264 样片在模拟器上均为软件解码。自动分层未收到符合条件的硬件缓冲，打开阶段回退到 Metal，用时 5.45–5.79 秒。未在 iOS 验证硬解样本直出或实体设备能耗。另一路 HEVC 测试通过了 P5、P8 的 RPU 对照及缺失 RPU 时的 VideoToolbox 转软解。HDR10、HLG 映射到 sRGB、四种 JOC 输入、普通 DD+、AAC 和共享音频会话交接均通过。

[早期测试](https://github.com/CKopoer/BiliSail/actions/runs/52709691257/job/163128601237)观察到 BT.601 样片被直出拒绝，随后进入独立 Metal。[当前画中画交接测试](https://github.com/CKopoer/BiliSail/actions/runs/52712764316/job/163138831599)在选路时排除 BT.601 直出，直接使用独立 Metal。请求画中画时播放器切回 `libmpv` 纹理，AVFoundation 收到实际画面，返回内嵌后进度继续推进。模拟器报告不支持系统画中画，未验证系统小窗和实体触控。

### iOS 最终复测

[未签名 Release](https://github.com/CKopoer/BiliSail/actions/runs/52715979140/job/163151211045)和[iOS 26.2 模拟器 Debug](https://github.com/CKopoer/BiliSail/actions/runs/52715979140/job/163151211507)均通过。H.264 仍为软解。缩短等待后，自动模式在 60 fps 两轮分别用 2,179 和 1,935 ms 打开，24 fps 用 1,814 ms。三轮均回到独立 Metal，比上轮更快，仍慢于兼容纹理。不同作业的构建机负载可能不同。

| 请求 | CPU | mpv 输出丢帧 | 四秒窗口内播放推进 |
| --- | ---: | ---: | ---: |
| 60 fps 兼容纹理 | 78.87% / 124.24% | 153 / 153 | 3,350 / 4,000 ms |
| 60 fps 指定独立 Metal | 51.55% / 48.00% | 0 / 1 | 4,016 / 4,016 ms |
| 60 fps 自动分层 | 52.42% / 47.33% | 0 / 0 | 4,000 / 4,000 ms |
| 24 fps 自动分层 | 20.71% | 0 | 4,000 ms |

首轮兼容播放末次音画差为 647 ms，进度明显落后。该轮不能作为同等播放推进下的 CPU 基线。其余各次末尾绝对音画差均小于 1 ms。HEVC 的 HDR 与杜比样本、普通音频和 JOC 测试再次通过。

旧截图中，独立层的画面外侧透出探针背景 `#181818`。视口现在绘制与兼容纹理相同的黑底，仅清除画面区域。[四张新截图](https://github.com/CKopoer/BiliSail/actions/runs/52715979140/artifacts/18226664792)均通过新增的黑边断言。按探针方式缩放到 144×144 后，纵向 24、120 行中点均为 RGB (0,0,0)，中央 Flutter 标记均为 (236,125,53)。第 64 行横坐标 12、36、60、84、108、132 的六处色条相对纹理最大单通道差 1/255。运动区域的时间戳存在差异，仅对照固定色块。四次原帧导出均为 1920×1080。
