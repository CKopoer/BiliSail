# Windows 播放库来源

播放器核心与视频插件固定到 CKopoer/media-kit 的 `f982c315a7720bf59448dd3f51d9cba1aa300da0`。该 fork 基于 MIT 许可的 Predidit/media-kit `484639aca5ffc754a65876c22f01dbb070225732`。单条媒体通过 mpv 的 `loadfile` 打开。两个 Windows SDK、D3D11 render API 和应用的首帧与生命周期补丁保持不变。[固定清单](https://github.com/CKopoer/media-kit/blob/f982c315a7720bf59448dd3f51d9cba1aa300da0/media_kit/hook/native_bundles.json)

| 目标 | 原生归档 | SHA-256 |
| --- | --- | --- |
| Windows x64 | [mpv-dev-windows-x64.zip](https://github.com/CKopoer/libmpv-win32-video-cmake/releases/download/windows-ddp-ffmpeg-9.1-2026-12-06/mpv-dev-windows-x64.zip) | `25d58df76b80e5f3044f892a8709f0f86ce6964b3c353d42ba93564575e0a12f` |
| Windows ARM64 | [mpv-dev-windows-arm64.zip](https://github.com/CKopoer/libmpv-win32-video-cmake/releases/download/windows-ddp-ffmpeg-9.1-2026-12-06/mpv-dev-windows-arm64.zip) | `9523f62d16d07cc1ef41c3682d139eb5f0ae145565357c56571443f901121612` |

Windows SDK 固定 mpv `1eb941fdb974fe25dc0ac68a33652c145ff41f9d` 和 FFmpeg 9.1 `74e4393595cf2b5857f0da925c4e0dd74ea306e5`。配方在 9.1 上移植 HLS 补丁，并启用 `spdif` 封装器，将 E-AC-3 JOC 原始帧写入 IEC 61937 载波。交叉编译使用固定摘要的 BtbN LGPL 静态依赖镜像，mpv 关闭 GPL，FFmpeg 启用 version3 并关闭 GPL 和 nonfree。[构建配方](https://github.com/CKopoer/libmpv-win32-video-cmake/blob/ff27455342b1908224fe10119dd880fa806bceb8/scripts/bilisail-windows-sdk.sh) · [双架构构建](https://github.com/CKopoer/libmpv-win32-video-cmake/actions/runs/47650870972) · [回跳、HLS、HDR 与透传验证](../../docs/validation/windows-ffmpeg-9.1-seek.md)

Dart Native Assets hook 校验归档和解包文件。安装包的 `data/licenses/mpv` 保留许可文本、资产清单和 `provenance` 子目录，其中包含源码提交、镜像摘要、FFmpeg 配置、mpv 构建参数与子依赖声明。[播放能力与设备验证](../../docs/dolby-atmos-playback.md)
