# Linux 原生 HDR、杜比视界与 HDMI 全景声

## 视频输出

Linux x64 沿用同一份 `MediaKitEngine`、音轨和播放时钟。GTK runner 在原生 Wayland 上查询当前窗口的首选色彩描述，要求合成器提供 HDR 传递函数或亮度余量，且支持 BT.2020、对应的 PQ／HLG、子表面、viewporter 和 presentation-time。HLG 源优先使用 HLG；仅有 PQ 时由 gpu-next 映射到 PQ。

播放时，mpv 的 `bilisail-wayland` 上下文将图像送至 Flutter 下方的 Wayland 子表面，EGL 配置要求每个 RGB 分量至少 10 位。Flutter 保留弹幕、控件和命中测试。成功交换缓冲区并收到合成器的 presentation feedback 后，播放器才报告原生 HDR。移窗或显示配置变化会重新探测。X11、SDR 屏和协商失败沿用媒体纹理输出。

自动解码允许使用 VA-API；用户选择软件解码时沿用该选择。P5／P8 启用逐帧检查，检查点在视频输出队列之前。进入杜比映射的帧必须同时具备原始 HEVC RPU 和 libplacebo 的解析结果。硬解丢失元数据时重试解码，并在可定位片源上恢复当前时间。软件解码仍缺少 RPU 时，P8 仅允许明确标记的 BT.2020 PQ／HLG 兼容基础层，P5 拒绝该帧。向显示器交付的色彩格式是 HDR10／HLG；本实现没有输出 HDMI Dolby Vision 隧道信号。

## HDMI 音频

播放 E-AC-3 点播或离线音轨时，mpv 查询**当前播放流所在的 Pulse sink**。活动 HDMI 端口需公布 `PA_ENCODING_EAC3_IEC61937`，适用于 PulseAudio 或提供该能力的 PipeWire-Pulse。1 倍速、100% 音量、0 dB 增益时允许编码输出；改变处理条件或接到 PCM 设备后恢复 PCM。可从独立 E-AC-3 或 AC-3 核心后的依赖子流识别 JOC。诊断须一起记录片源 JOC、实际 AO 与输出格式，接收端显示另行记录。当前范围是 DD+ 携带的 Atmos。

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
