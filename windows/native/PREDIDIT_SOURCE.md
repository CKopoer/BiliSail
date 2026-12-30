# Windows 播放库来源

播放器核心与视频插件固定到 CKopoer/media-kit 的 `f982c315a7720bf59448dd3f51d9cba1aa300da0`。该 fork 基于 MIT 许可的 Predidit/media-kit `484639aca5ffc754a65876c22f01dbb070225732`。单条媒体通过 mpv 的 `loadfile` 打开。下表列出基础 Windows SDK，CI 打包使用下文的独立视频层扩展版。两者共用 D3D11 render API 和应用的首帧与生命周期补丁。[固定清单](https://github.com/CKopoer/media-kit/blob/f982c315a7720bf59448dd3f51d9cba1aa300da0/media_kit/hook/native_bundles.json)

| 目标 | 原生归档 | SHA-256 |
| --- | --- | --- |
| Windows x64 | [mpv-dev-windows-x64.zip](https://github.com/CKopoer/libmpv-win32-video-cmake/releases/download/windows-ddp-ffmpeg-9.1-2026-12-06/mpv-dev-windows-x64.zip) | `25d58df76b80e5f3044f892a8709f0f86ce6964b3c353d42ba93564575e0a12f` |
| Windows ARM64 | [mpv-dev-windows-arm64.zip](https://github.com/CKopoer/libmpv-win32-video-cmake/releases/download/windows-ddp-ffmpeg-9.1-2026-12-06/mpv-dev-windows-arm64.zip) | `9523f62d16d07cc1ef41c3682d139eb5f0ae145565357c56571443f901121612` |

Windows SDK 固定 mpv `1eb941fdb974fe25dc0ac68a33652c145ff41f9d` 和 FFmpeg 9.1 `74e4393595cf2b5857f0da925c4e0dd74ea306e5`。配方在 9.1 上移植 HLS 补丁，并启用 `spdif` 封装器，将 E-AC-3 JOC 原始帧写入 IEC 61937 载波。交叉编译使用固定摘要的 BtbN LGPL 静态依赖镜像，mpv 关闭 GPL，FFmpeg 启用 version3 并关闭 GPL 和 nonfree。[构建配方](https://github.com/CKopoer/libmpv-win32-video-cmake/blob/ff27455342b1908224fe10119dd880fa806bceb8/scripts/bilisail-windows-sdk.sh) · [双架构构建](https://github.com/CKopoer/libmpv-win32-video-cmake/actions/runs/47650870972) · [回跳、HLS、HDR 与透传验证](../../docs/validation/windows-ffmpeg-9.1-seek.md)

Dart Native Assets hook 校验归档和解包文件。安装包的 `data/licenses/mpv` 保留许可文本、资产清单和 `provenance` 子目录，其中包含源码提交、镜像摘要、FFmpeg 配置、mpv 构建参数与子依赖声明。[播放能力与设备验证](../../docs/dolby-atmos-playback.md)

## 可选的 DirectComposition 视频处理器

带 `data/licenses/mpv/layered-sdk.sha256` 的包使用同一固定源码、静态依赖镜像、构建配方和 D3D11 render API 重建的 Windows SDK，额外包含 [gpu-next 接入点](layered/processor.patch)和 [D3D11 回调](layered/processor.h)。两者按 LGPL-2.1-or-later 提供，随包保留在 `provenance`，可按其中的 `bilisail-windows-sdk.sh` 重建。此时实际播放库来自该文件标明的 SDK 归档，Native Assets 清单记录的是基础 SDK。

[独立构建工作流](https://github.com/CKopoer/bilisail-mpv-windows/blob/v1.0.0/.github/workflows/build.yml)在固定摘要的镜像中调用[包装脚本](https://github.com/CKopoer/bilisail-mpv-windows/blob/v1.0.0/build.sh)，发布[双架构 SDK、源码和许可材料](https://github.com/CKopoer/bilisail-mpv-windows/releases/tag/v1.0.0)。客户端按[版本和 SHA-256](layered/sdk.json)下载对应架构的归档。[安装阶段](install-layered-sdk.cmake)复核归档摘要、目标架构的构建镜像、配方、mpv 和 FFmpeg 源码提交、回调与补丁。开发者可不指定分层 SDK，继续使用上表的基础库。此时独立视频层通过 gpu-next 渲染，不会进入 Video Processor。详情见 [Windows 独立视频层](../../docs/validation/windows-layered-video.md)。
