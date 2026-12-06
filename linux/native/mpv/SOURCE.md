# Linux libmpv 构建来源

`build.sh` 固定 Linux x64 构建中的 Git 提交，静态链接 FFmpeg 和 libplacebo。基础配方和 FFmpeg 格式白名单来自 [Predidit/libmpv-linux-build](https://github.com/Predidit/libmpv-linux-build/tree/c9ba197b86a38216292f87a70d6b87b7fc7fc369)。保留其 HLS、GLES 精度、Wayland 兼容与 TLS 补丁。随包的 `revisions` 记录实际检出的版本，`build.sha256` 记录部署工具加工前的库文件摘要。

mpv 使用上游默认 GPL 构建。保留 mpv Copyright、GPL／LGPL、FFmpeg 许可、libplacebo 许可及 Wayland 协议许可。RPU 检查沿用本项目 [Apple 构建](https://github.com/CKopoer/libmpv-darwin-build/tree/2c868b307e361711f705843dd27e842a275a4f11) 的逐帧检查设计；`joc_dependent.h` 基于同提交的 LGPL-2.1-or-later 实现，增加有界的完整访问单元遍历。Wayland 代码由固定协议 XML 生成；打包同时保留发行版动态库的来源与版权通知。
