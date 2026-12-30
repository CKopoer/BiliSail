# Linux libmpv 构建来源

`build.sh` 将 Linux x64 播放库固定在 FFmpeg 9.1（`74e4393595cf2b5857f0da925c4e0dd74ea306e5`），静态链接 FFmpeg 和 libplacebo。mpv、libplacebo、FFmpeg 格式白名单及 GLES 精度、Wayland 兼容与 TLS 补丁沿用原 Linux 配方。随包的 `revisions` 记录实际检出的版本，`build.sha256` 记录部署工具加工前的库文件摘要。[FFmpeg 9.1](https://github.com/FFmpeg/FFmpeg/tree/n9.1) · [Predidit Linux 配方](https://github.com/Predidit/libmpv-linux-build/tree/c9ba197b86a38216292f87a70d6b87b7fc7fc369)

`ffmpeg-hls-9.1.patch` 移植了 Linux 原有的 HLS 分段探测、播放列表识别及可选的时间戳过滤。9.1 在解析 `#EXT-X-DISCONTINUITY` 时需要显式标记下一段。过滤沿用原有字幕播放列表豁免和 seek 后重置逻辑。[原始 HLS 补丁](https://github.com/Predidit/libmpv-linux-build/blob/c9ba197b86a38216292f87a70d6b87b7fc7fc369/patch/ffmpeg/ffmpeg-hls-kazumi-combined.patch)

mpv 使用上游默认 GPL 构建。保留 mpv Copyright、GPL／LGPL、FFmpeg 许可、libplacebo 许可及 Wayland 协议许可。RPU 检查沿用本项目 [Apple 构建](https://github.com/CKopoer/libmpv-darwin-build/tree/2c868b307e361711f705843dd27e842a275a4f11) 的逐帧检查设计；`joc_dependent.h` 基于同提交的 LGPL-2.1-or-later 实现，增加有界的完整访问单元遍历。Wayland 代码由固定协议 XML 生成；打包同时保留发行版动态库的来源与版权通知。

独立视频层复用同一份 libmpv。GTK 与 mpv 通过 `wayland_target.h` 的 v2 接口传递视频输出目标和 VA-API 图像引用。`linux-output.patch` 将可选直出检查接到 gpu-next 的实际选帧位置，保留原来的输出队列、截图时间和音频时钟。Wayland 的 linux-dmabuf-v1 和 color-representation-v1 绑定与既有协议一样从 [wayland-protocols 固定提交](https://github.com/wayland-mirror/wayland-protocols/tree/810f1adaf33521cc55fc510566efba2a1418174f) 生成，随包保留 `wayland-protocols-COPYING`。不增加预编译库。
