# Windows 与 Android 的原生 HDR 视频输出

本文记录 media_kit 的视频呈现路径，以及 Android 对杜比视界的系统硬解。带全景声音轨的系统播放条件见[杜比全景声播放方案](../dolby-atmos-playback.md)。

BiliSail 沿用 media_kit、mpv 的播放时钟与独立音轨。Windows 和 Android 在确认视频色彩信息及当前显示设备的输出能力后，由同一播放器切换到专用 HDR 显示面。gpu-next 使用 libplacebo 解释杜比视界 RPU，并将画面映射到系统支持的 HDR 输出。系统或电视收到已经渲染的 HDR 像素；这条路径不向外置显示器发送 Dolby Vision 码流。

| 平台 | 启用条件 | 视频输出 |
| --- | --- | --- |
| Windows | 窗口所在显示器已手动或自动开启系统 HDR，D3D11 交换链支持 BT.2020/PQ 呈现 | DirectComposition 合成 RGB10A2 视频。保留用户解码偏好，杜比硬解丢失 RPU 时尝试软件解码。 |
| Android | Android 10（API 29）起，当前显示器报告 HDR10 或 HLG，Vulkan 能建立对应输出 | gpu-next 写入独立的 10 位 Surface。优先 PQ，仅支持 HLG 的设备请求 HLG。杜比视频使用软件 HEVC 解码保留 RPU，普通视频沿用解码偏好。 |

按当前所选视频轨识别 Profile 5、Profile 8、PQ 和 HLG，包括缺少业务层 HDR 标记的离线文件。Profile 5 需要杜比色彩重建，Profile 8 优先使用 RPU；如果解码器只能提供明确标为 BT.2020/PQ 或 BT.2020/HLG 的兼容基础层，仍可输出 HDR。原生输出协商失败或 Windows 关闭 HDR 时恢复原有纹理呈现，Profile 5 的 SDR 色彩映射继续生效。播放诊断中的 `nativeHdrSurface`、`targetTransfer` 和 `videoOutputMatrix` 分别反映呈现路径、输出传递函数和渲染输入矩阵。

## Windows 自动切换系统 HDR（2026-12-13）

Windows 在「设置 → 播放 → 视频编解码」提供「自动切换系统 HDR」。启用和关闭 Windows HDR 时，整块显示器都可能短暂黑屏。偏好保存在 `preferences.v1` 的 `windowsHdrSwitch` 字段，快照版本 77。新安装、旧版缺失或非法值、恢复默认均为关闭。设置保存成功后应用到正在播放的视频。

| 模式 | 当前播放画面可请求开启系统 HDR 的范围 |
| --- | --- |
| 关闭 | 只读检测。用户已手动开启 HDR 时仍使用原生 HDR 输出。 |
| 仅全屏 | 播放器进入全屏后，退出全屏时释放。窗口最大化和迷你播放器均按窗口处理。 |
| 始终自动 | 包括普通播放页、独立播放窗、全屏、迷你播放器和精选当前画面。 |

卡片悬停预览、后台预载和 SDR 媒体不请求切换。播放暂停时保留 HDR 画面。切换模式、关闭页面或换到 SDR 后，同一屏幕最后一个请求释放约 800 毫秒后恢复，给全屏交接和相邻 HDR 节目留出时间。应用正常退出时立即清理。用户原本开启的 HDR 保持开启。检测到手动关闭后，当前请求不会反复重开。强制结束进程、拔屏或驱动拒绝恢复时无法保证还原。

[播放器](../../packages/bili_player/lib/src/media_kit_video_output.dart)按可见画面的所有者申请显示模式。[Windows 实现](../../windows/runner/hdr_display.cpp)从窗口所在屏幕查询活动显示路径，在工作线程上按设备路径合并请求。优先使用 Windows 11 的 HDR 专用接口，旧系统检查 Advanced Color 并排除强制宽色域。复制桌面等无法确定单一目标的配置跳过自动切换。只有 DXGI 确认 PQ 且 10 位交换链通过验证后才启用专用视频面，驱动拒绝、协商超时或输出创建失败时保留原有兼容路径。

参考 [Kodi 的 Windows 显示配置](https://github.com/xbmc/xbmc/blob/d1c9a259827f557d09125be1ae1f6d0c8ca49902/xbmc/platform/win32/DisplayUtilsWin32.cpp#L87-L184)和 [MPC Video Renderer 的切换策略](https://github.com/Aleksoid1978/VideoRenderer/blob/6fe181b614c3a53e9b9ba910cf275b0d1598b10d/Source/DX11VideoProcessor.cpp#L1895-L2025)，按本应用的多窗口和播放生命周期独立实现。系统接口见 [QueryDisplayConfig](https://learn.microsoft.com/en-us/windows/win32/api/winuser/nf-winuser-querydisplayconfig) 和 [DisplayConfigSetDeviceInfo](https://learn.microsoft.com/en-us/windows/win32/api/winuser/nf-winuser-displayconfigsetdeviceinfo)。

### Windows 验证

- `./tool/test-windows-hdr-display.ps1` 使用模拟显示器验证跨屏、全屏交接、用户手动修改、策略限制、设备重新枚举和驱动失败。此测试不会切换实际显示器。
- `./tool/test-windows-dolby-vision.ps1 -CheckAutoHdr` 会实际开关 Windows HDR，可能短暂黑屏。需要支持 HDR 且起始状态为关闭的显示器，首次准备样本可加 `-PrepareSample`。不传 `-CheckAutoHdr` 时只验证原有输出路径。
- Windows 11（26300）x64 Debug、单台 X41 实测通过。悬停预览源和关闭自动切换时均保持 SDR。播放中启用后，同一窗口内两个播放器都报告 `nativeHdrSurface=true`、`targetTransfer=pq` 和 `videoOutputMatrix=dolbyvision`。第一个换到 SDR 后系统保留 HDR，第二个换到 SDR 后系统恢复关闭。独立显示查询确认从 8 bpc 切到 10 bpc，再恢复 8 bpc。
- 另用本地 HDR10、HLG、杜比视界 Profile 5 和 8.4 样本验证播放进度推进且输出为 PQ。模拟用户从外部关掉 HDR 后，当前播放回到 SDR 并保持关闭。手动重开后再移除视频画面，系统仍保持开启。全屏进退与三档设置由组件测试覆盖。未验证多台实体显示器、旧版 Windows、强制结束进程或实际峰值亮度。

## Android 杜比视界倍速与弹幕（2026-12-03）

Android 10 及以上，所选画质或编码标记为杜比视界，且使用自动视频解码、默认 Android 音频输出设置及零启动增益时，播放器先用 Media3 准备原始音视频。AAC 等普通音轨也可走这条路径。应用核对实际选中的杜比视频轨、显示器的 Dolby Vision 能力、硬件解码器配置时的 MIME 和首帧。若只有兼容的 HEVC 基础层、设备缺少杜比支持或准备失败，就释放候选播放器，使用原有 media_kit 路径。JOC 音轨还需通过原有音频解码或编码输出验证。

小米 13（Android 16，横屏 2400×1080、120 Hz）播放一份 188 秒的离线 MKV。视频为 3840×2160 HEVC Main 10，23.976 fps，Dolby Vision Profile 8.4，逐帧抽查确认带 RPU，音频为 AAC LC。Profile/AOT 使用正式离线仓储、播放器和该任务的 198 条弹幕。各场在片中约 26–72 秒的区间内采样，按墙钟计时 12–36 秒。旧路径在高倍速下落后于目标进度，各场实际覆盖的媒体时长有差异。

| 倍速与弹幕 | 原 gpu-next 每秒提交 | 系统硬解每秒呈现 | 系统视频层帧间隔 P95 | Flutter raster P95 |
| --- | ---: | ---: | ---: | ---: |
| 1× 开 | 8.55 | 23.97 | 41.34 ms | 3.53 ms |
| 2× 开 | 4.05 | 47.92 | 24.80 ms | 3.15 ms |
| 3× 开 | 3.98 | 71.93 | 16.54 ms | 3.05 ms |
| 3× 关 | 4.41 | 71.95 | 16.54 ms | 2.89 ms |

原路径数据来自 Perfetto 中独立 HDR 缓冲区的 Vulkan 提交。1× 下 309 次提交对应 308 次交换链创建，创建累计占用约 35 秒，内含约 32.5 秒的缓冲分配等待。高倍速时还存在软件 HEVC 解码负担。独立复测的 SurfaceFlinger 视频层在 1×、3× 下分别约 9.16、4.11 fps。将中间面缩至 1080p 的实验分别提高到 24.00、6.97 fps，交换链仍频繁重建。交付的系统硬解保留 4K 视频输出。

系统硬解数据来自 SurfaceFlinger 实际显示的独立视频子层。Media3 把 `video/dolby-vision` 交给 `c2.dolby.decoder.hevc`，系统启用厂商杜比显示处理，合成 3840×2160 的 10 位 P010 视频层。音频为系统 AAC 解码和 PCM 16-bit AudioTrack。四组均无播放缓冲，Media3 掉帧计数增量均为零。3× 开弹幕时平均同屏约 30 条。关闭弹幕后设备 GPU 忙碌率由 41.5% 降到 15.4%，视频层仍达到约 72 fps。

移除临时观测钩子后重新构建，3× 开弹幕复测为 72.00 fps，视频层帧间隔 P95 为 16.54 ms，Media3 丢帧计数增量为零。手动选软件解码可进入原 libmpv HDR 路径，两条路径都完成暂停中定位、恢复和播放中定位。额外用 Profile 5 + JOC 样片验证了系统杜比音视频和暂停首帧。最后覆盖恢复了手机原有的普通入口测试包并回读核对 SHA-256。

本次未测物理面板亮度、扬声器到屏幕的绝对同步、长时间热降频或其他机型。系统杜比映射与原 gpu-next 的 PQ 映射可能有亮度和色调差异。构建当前 mpv 配方时上游依赖下载遇到 TLS 中断，Profile 包复用了已有开发 Release 的 mpv 库，系统硬解由设备 MediaCodec 执行。

## media_kit 验证范围

| 设备 | 实际观测 |
| --- | --- |
| Windows x64，RTX 4070 Ti SUPER，X41 | 系统 HDR 开启时，Profile 5、8.4、HDR10、HLG 都以 D3D11VA 解码并输出 PQ。两段杜比样片报告 `dolbyvision` 矩阵。Windows Graphics Capture 的 FP16 合成图中，视频高光超过同一画面的 SDR 白点。播放中关闭系统 HDR 后恢复纹理，重新开启后恢复 PQ。测试恢复了显示器原有的 HDR 关闭状态。 |
| 小米 13，Android 16 | Profile 5（1080p）及 8.4（4K）都由 gpu-next 输出 PQ。SurfaceFlinger 的视频层为 RGBA_1010102、BT.2020/PQ，系统报告 HDR 层存在。切至 SDR 后该层消失，MediaCodec 硬解恢复。使用独立开发包，测试后覆盖恢复普通入口。 |

两端都在应用播放器内使用分轨音视频测试暂停、seek 和恢复。Windows 另外用不透明和半透明色块覆盖视频，检查桌面最终合成的像素，验证窗口移动、最小化、恢复与换回 SDR 后的显示面释放。原生视频面位于 Flutter 窗口下方，采集整个显示器能得到完整画面，只抓取 Flutter 窗口的第三方工具可能漏掉视频层。

Windows Release（AOT）最后一轮在相同屏幕设置和采样区域内，SDR 白色的线性 scRGB 值为 3.0，Profile 5 和 8.4 的最高 RGB 分量分别为 57.94 和 12.05。这些数值来自桌面合成缓冲区，物理面板亮度需要光度计测量。Profile 5 转 SDR 的独立参考图测试在自动与软件解码下 RGB 平均绝对误差均约 8.94，低于阈值 12。

Windows 可运行 `tool/test-windows-dolby-vision.ps1`，Android 可运行 `tool/test-android-dolby-vision.ps1 -DeviceId <设备序列号>`。首次运行带 `-PrepareSample` 准备公开的 Profile 5 样片。脚本先将 SDR 映射与参考图对照，再按实际显示设备能力验证 HDR 输出及暂停定位。

小米 13 在杜比样片复测完成后断开连接，独立 HDR10、HLG 样片及最后构建的 Android 安装包尚待真机复验。仅支持 HLG 的屏幕也未实测。上述观测覆盖系统合成层，面板实际峰值亮度、持续 4K 播放的帧率与功耗需单独测量。

根应用和四个包共通过 7,493 项 Dart／Flutter 测试，21 项按测试条件跳过。检查已配置 Windows 原生 mux 和 ffprobe。Windows 的分轨音视频、暂停与 seek、缓冲恢复、独立窗口及 HTTP 音频等受控回归通过。Windows x64 普通入口与 Android arm64 独立开发包均完成 Release 构建。

Windows 的交换链色彩空间与 Android 的显示能力、SurfaceView 约束分别见平台文档。[Windows Advanced Color](https://learn.microsoft.com/en-us/windows/win32/direct3darticles/high-dynamic-range) · [Android HDR 播放](https://developer.android.com/media/grow/hdr-playback)
