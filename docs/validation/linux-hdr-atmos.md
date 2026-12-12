# Linux 原生 HDR、杜比视界与 HDMI 全景声

## 视频输出

Linux x64 沿用同一份 `MediaKitEngine`、音轨和播放时钟。GTK runner 在原生 Wayland 上查询当前窗口的首选色彩描述，要求合成器提供 HDR 传递函数或亮度余量，且支持 BT.2020、对应的 PQ／HLG、子表面、viewporter 和 presentation-time。HLG 源优先使用 HLG；仅有 PQ 时由 gpu-next 映射到 PQ。

播放时，mpv 的 `bilisail-wayland` 上下文将图像送至 Flutter 下方的 Wayland 子表面，EGL 配置要求每个 RGB 分量至少 10 位。Flutter 保留弹幕、控件和命中测试。成功交换缓冲区并收到合成器的 presentation feedback 后，播放器才报告原生 HDR。移窗或显示配置变化会重新探测。X11、SDR 屏和协商失败沿用媒体纹理输出。

自动解码允许使用 VA-API；用户选择软件解码时沿用该选择。P5／P8 启用逐帧检查，检查点在视频输出队列之前。进入杜比映射的帧必须同时具备原始 HEVC RPU 和 libplacebo 的解析结果。硬解丢失元数据时重试解码，并在可定位片源上恢复当前时间。软件解码仍缺少 RPU 时，P8 仅允许明确标记的 BT.2020 PQ／HLG 兼容基础层，P5 拒绝该帧。向显示器交付的色彩格式是 HDR10／HLG；本实现没有输出 HDMI Dolby Vision 隧道信号。

## HDMI 音频

播放 E-AC-3 点播或离线音轨时，mpv 查询**当前播放流所在的 Pulse sink**。活动 HDMI 端口需公布 `PA_ENCODING_EAC3_IEC61937`，适用于 PulseAudio 或提供该能力的 PipeWire-Pulse。1 倍速、100% 音量、0 dB 增益时允许编码输出；改变处理条件或接到 PCM 设备后恢复 PCM。可从独立 E-AC-3 或 AC-3 核心后的依赖子流识别 JOC。诊断须一起记录片源 JOC、实际 AO 与输出格式，接收端显示另行记录。当前范围是 DD+ 携带的 Atmos。

### PulseAudio 编码率与载波率（2026-12-12）

固定版 mpv 将 E-AC-3 封装为 192 kHz 的 IEC 61937 载波，PulseAudio 16.1 在读取编码格式时还会将采样率乘四。原来填写 192 kHz 导致服务端尝试 768 kHz，超出上限。[输出补丁](../../linux/native/mpv/linux-output.patch)仅在 `ao_pulse.c` 的 `set_format` 中为 E-AC-3 填写载波率的四分之一。mpv 仍以 192 kHz 计算缓冲大小和播放时钟，PCM、AC-3 及其他输出驱动保持原逻辑。

在 Ubuntu 24.04 安装 `pulseaudio`、`pulseaudio-utils` 和 `ffmpeg`，构建播放库后运行 [PulseAudio 回归](../../tool/validation/linux_pulse_passthrough.py)。

```sh
python3 tool/validation/linux_pulse_passthrough.py build/linux-media/libmpv.so.2
```

脚本启动独立 PulseAudio 实例，只加载本地套接字和空输出端点，使用本地生成的音频核对服务端实际接受的流格式。WSL 上的 Ubuntu 24.04 以固定提交的缓存重编译 PulseAudio 输出模块并重新链接。旧库无法建立 DD+ 流，修复后服务端接受 `eac3-iec61937`，编码率为 48 kHz，载波为双声道 16 位 192 kHz。192 kHz PCM、48 kHz AC-3 和 DD+ 解码后的 48 kHz PCM 对照均通过。

另用[载荷验证](../../tool/validation/windows_ddp_carrier.py)逐字节比对 5.1、7.1 JOC 各 8 秒的正片，两组各 250 个突发均匹配。7.1 原容器另有 5 个负时间戳预卷包，新旧库从零点输出的完整载波一致。上述验证未覆盖 PipeWire-Pulse、实体 HDMI 端口识别和功放接收。

## 自动验证与实体设备验收

[分支工作流](../../.github/workflows/linux-playback.yml)使用固定版本的 Linux 播放器、Dolby 官方 P5＋JOC 样片及仓库内的 P8.4、HDR10、HLG。Xvfb 对照使用软件解码：按帧 PTS 与来源 NAL 核对 RPU 的 SHA-256；移除 P8.4 后半段的 RPU，检查 HLG 基础层及回跳后的映射恢复。音频回归拆开 IEC 61937 载波比对原始 E-AC-3 数据，并验证 PCM／编码切换。应用探针另走正式 GTK runner、VideoSurface 及 DASH 分轨路径。

2026-12-06 在 Ubuntu 24.04 上另用 Weston 16.0.2 的 headless 后端配置 BT.2020／PQ 输出。分别播放 HDR10、HLG、P5 和 P8.4，GTK 宿主与实际 libmpv 的 EGL 子表面均收到 `wp_presentation_feedback.presented`。协议跟踪显示视频缓冲区为 XRGB2101010。该合成器提供 PQ，四项实际目标曲线均为 PQ，两个杜比片段保留对应帧的原始 RPU。该次使用 llvmpipe。8 秒的 5.1 JOC 和带依赖子流的 7.1 JOC 各产生 250 个载波突发，分别还原出与片源完全相同的 640,000 和 1,664,000 字节。

实体 Linux 机器可在已登录的 Wayland 桌面运行同一个[应用探针](../../tool/validation/linux_playback_probe.dart)，或作为带有 `bilisail-hdr-atmos` 标签的自托管 runner，通过工作流的 `physical` 参数执行。runner 进程须能访问该用户的 Wayland 与音频会话。严格模式要求实际硬解器、已呈现的 HDR surface、带 RPU 的暂停定位帧及 JOC 的编码输出。

| 实体设备项目 | 通过依据 |
| --- | --- |
| 显卡与显示器 | 在 Intel／AMD VA-API 机器各播放 HDR10、HLG、P5、P8。记录解码器、帧 RPU、目标传递函数、屏幕 HDR 状态。用灰阶、高光和肤色片段检查黑位、裁切、偏色与条带。 |
| 桌面合成 | 检查窗口／全屏、不同缩放比例、HDR 与 SDR 屏间移动、切换标签、弹幕和控件遮挡、暂停 seek，以及缺少 HDR 协议时的纹理回退。 |
| HDMI 功放或回音壁 | 同一路由播放 JOC 与普通 DD+ 对照。JOC 应在接收端显示 Dolby Atmos，普通 DD+ 显示 Dolby Digital Plus。拔线、切耳机、调音量或倍速再恢复时应回到相应的 PCM／编码输出。 |
| 发行包 | 分别用 AppImage 和 Flatpak 重复上述测试，记录桌面合成器、显卡驱动、音频服务器、屏幕与接收端型号。 |

构建输入、补丁和来源说明随包位于 `data/licenses/mpv/linux/`，发行包另记录构建前后 ELF 摘要。[Linux 原生构建](../../linux/native/mpv/build.sh)

## FFmpeg 9.1 回归（2026-12-06）

Ubuntu 24.04 x64 重建了 `libmpv.so.2`，本次产物 SHA-256 为 `cfa586afe7d937000c0c7d55167286b4b14a903fd945d73b33207173341b7df7`。mpv 为 `09cf7a11`，libplacebo 为 `b7852298`，点播继续用原来的音视频双轨 EDL。[构建来源](../../linux/native/mpv/SOURCE.md)

对照新旧构建的 `config_components.h`，启用项仅减少 `LCEVC_DEMUXER` 和 `PCM_PAMF_DECODER`。这两项分别用于独立 LCEVC 数据流和 PS3 PAMF 中的 LPCM。

**进度回跳。** 使用与 Windows 对照相同的 H.264／AAC 样片，在同一会话依次跳到 153.699、304.966、489.033、129.433、22.587 秒。文件和本机 HTTP Range 分别跑三轮。旧库六轮都在末次回拖后从 126.566 秒恢复，9.1 六轮均从 22.600～22.633 秒恢复，随后音视频继续同步推进。直接读取 AAC 包，旧库从 20.064 秒跳到 125.600 秒，新库的下一包为 20.096 秒。本次通过原生播放器发起跳转。[样片身份与摘要](windows-ffmpeg-9.1-seek.md#分片-mp4-与进度条)

Linux 播放工作流另用 FFmpeg 本地生成带全局 SIDX 的视频和音频分轨。此用例在旧库上能复现错误落点，并检查每次恢复后的播放时钟和音频时钟。可运行 `python3 tool/validation/linux_fragmented_mp4_seek.py build/linux-media/libmpv.so.2`，或加 `--media-dir` 指向含原始 `video.mp4`、`audio.m4a` 的目录。[离线回归用例](../../tool/validation/linux_fragmented_mp4_seek.py)

| 项目 | 新库结果及设备范围 |
| --- | --- |
| HLS | HTTP MPEG-TS、fMP4、带 discontinuity 的 TS 和无扩展名播放列表均解码 H.264／AAC，前跳和回拖后继续播放。带 PNG、GIF 签名的 TS 分段也通过。开启过滤并插入时间戳倒退的片段后，日志记录了一次检出及一次恢复，播放到达正片末尾。 |
| VA-API | WSL 的 Mesa D3D12 驱动实际使用 RTX 4070 Ti SUPER。H.264、HEVC Main 10 和 AV1 在播放及回拖后都报告 `vaapi-copy`，HEVC 解码帧为 P010。在同一 WSL 环境销毁播放器时，新旧库均出现 SIGSEGV。GDB 记录的故障指令地址位于销毁前映射、故障时已卸载的 `libd3d12core.so` 地址区间。物理 Linux 的 VA-API 零拷贝及退出仍待实机验证。 |
| HDR | gpu-next 的 P5、P8.4 暂停与 seek 帧按 PTS 核对原始 RPU 哈希通过。后半段缺少 RPU 的 P8.4 回到 HLG，回拖后恢复杜比映射。HDR10、HLG、P5 和 P8.4 均在 Weston 16 无头 PQ 输出下收到呈现反馈，视频子表面使用 XRGB2101010。实体 HDR 屏的亮度和颜色仍待验证。 |
| DD+／Atmos 载荷 | 5.1 和 7.1 JOC 各产生 250 个 IEC 61937 突发，拆包后分别有 640,000 和 1,664,000 字节，与原始 E-AC-3 数据完全相同。[载荷验证](../../tool/validation/windows_ddp_carrier.py) |

**PulseAudio 16.1 端点。** 使用声明支持 `eac3-iec61937` 的独立测试 sink。PCM 可以打开，新旧库申请 DD+ 编码输出均失败。两版 mpv 都把 192 kHz 载波率传给 PulseAudio 的编码格式字段，PulseAudio 对 E-AC-3 再乘四，得到超过该版本上限的 768 kHz。仅在诊断进程将该字段改报 48 kHz，同一端点即以 `spdif-eac3` 打开。该对照未改变发布库的音频输出逻辑。本次未接入 HDMI Atmos 功放。[mpv 的采样率设置](https://github.com/mpv-player/mpv/blob/09cf7a11f27d9caed31b3e8a6c9ddc45ed788c95/audio/out/ao_pulse.c) · [PulseAudio 的 E-AC-3 载波换算](https://github.com/pulseaudio/pulseaudio/blob/v16.1/src/pulsecore/core-format.c)
