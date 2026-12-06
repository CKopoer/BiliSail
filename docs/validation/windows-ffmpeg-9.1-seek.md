# Windows FFmpeg 9.1 播放库验证

2026-12-06 在 Windows x64 对照了已安装的 BiliSail 1.3.2.6 和重建的播放库。新库使用正式标签 `n9.1` 对应的 FFmpeg 提交 `74e4393595cf2b5857f0da925c4e0dd74ea306e5`，保留 mpv `1eb941fdb974fe25dc0ac68a33652c145ff41f9d`、EDL 分轨和原有 Windows 构建镜像。应用 master 已采用上述构建产物。[固定版本 SDK](https://github.com/CKopoer/libmpv-win32-video-cmake/releases/tag/windows-ddp-ffmpeg-9.1-2026-12-06) · [原生库改动](https://github.com/CKopoer/libmpv-win32-video-cmake/commit/ff27455342b1908224fe10119dd880fa806bceb8) · [双架构构建记录](https://github.com/CKopoer/libmpv-win32-video-cmake/actions/runs/47650870972) · [FFmpeg 9.1](https://github.com/FFmpeg/FFmpeg/tree/n9.1)

## media-kit 与 HLS 补丁

复测前 BiliSail 固定的 CKopoer/media-kit 提交为 `3bffdad42162d85efa7261a31d397c56a9472590`。相对共同基线 `484639ac`，Predidit/main 增加了 12 月 5 日的 Linux Desktop GL 改动。它优先创建桌面 OpenGL 上下文，再回退到 GLES 3、GLES 2，以支持用户着色器中的计算着色阶段。此次提交未更改 Windows 或 Native Assets 清单。项目现有 Linux 补丁可应用到当前基线，在新提交的 `linux/video_output.cc` 上应用失败。同步该提交需要单独合并 Linux 输出改动并验证桌面 GL 与 GLES 回退。[上游差异](https://github.com/Predidit/media-kit/compare/484639aca5ffc754a65876c22f01dbb070225732...7b5dd6cd72cf7f98def6ad8a71f67f9817b296be) · [项目 Linux 补丁](../../tool/media-kit-patches/linux.patch)

Windows 配方的两个构建入口均已固定到同一 FFmpeg 提交。9.1 的 HLS 播放列表解析器缺少原补丁依赖的 discontinuity 序号逻辑。移植时在读取 `#EXT-X-DISCONTINUITY` 时为下一段打标，沿用原有 `hls_ad_filter` 开关、分段探测及时间戳处理。已在官方 9.1 源码上检查完整补丁可应用。对照 x64 两份 `config_components.h`，旧库独有的启用项为 `CONFIG_PCM_PAMF_DECODER`，用于 PS3 PAMF 文件的 LPCM。B 站常用的 AAC、E-AC-3 和本次使用的 D3D11VA 解码路径均保留。[上游 PCM PAMF 说明](https://code.ffmpeg.org/FFmpeg/FFmpeg/pulls/23393)

## 分片 MP4 与进度条

使用同一条公开视频 `BV1GcCAzHEp7`、CID `44200560609` 的匿名 480p H.264 视频和 AAC 音频。视频 SHA-256 为 `1c547f847043f89bd30b2e9cbb18aa6d650f964a8fde49324213fb4b1f4ca43e`，音频为 `b4976ab2b6b34649dab750a3edca87ed2c9180b443684868f0a585c2b5cc98dd`。先在同一 EDL 会话中跳到 153.699、304.966、489.033、129.433 秒，再回拖。应用夹具使用应用提交 `d992539e` 的 Windows Release、实际进度条和 MediaKitEngine，核对了进程中加载的 DLL 路径。

| Windows x64 用例 | 安装包同版 DLL | 9.1 候选 DLL |
| --- | --- | --- |
| 原生 EDL 回拖到 22.587 秒，读取重启位置 | 126.566 秒 | 三轮分别为 22.633、22.600、22.600 秒 |
| 鼠标进度条回拖，实际像素对应 22.459 秒，3.2 秒后读取播放位置 | 129.699 秒 | 25.633 秒，音频时钟也到达 25.66 秒 |
| 本机 HTTP Range 分轨，鼠标点击／拖动五次 | — | 五次均确认，最后回拖后正常播到 25.633 秒 |

旧库在鼠标用例中约 339 毫秒就完成了应用的 seek 确认，随后仍播回旧时间。这组样本的回跳来自确认之后的媒体时间戳推进。它不能单独判定现场每一次“音视频播放失败”的原因。早期夹具开启 Flutter 语义树时，两种 DLL 均出现 Windows AXTree 错误和测试进程退出。鼠标对照在夹具中排除了该语义子树，未验证屏幕阅读器路径。

## HLS、HDR 和音频

| 用例 | x64 候选库的结果 |
| --- | --- |
| HTTP HLS | MPEG-TS、fMP4、带 discontinuity 标记的 TS、无扩展名且使用通用 MIME 的播放列表均识别为 HLS。H.264 与 AAC 正常解码，向前和向后跳转后继续播放。开启过滤的两例均记录到 discontinuity 处理日志。 |
| 真实显示器 HDR | 在 X41 显示器开启 10 位输出，P5、P8、HDR10、HLG 均使用 D3D11VA 和 gpu-next，目标传递函数为 PQ。窗口区域 FP16 抓帧通过 HDR 亮度及叠加层检查。SDR 回到普通纹理，显示器恢复原先的 HDR 关闭、8 位状态。 |
| DD+／Atmos 载荷 | JOC 识别及 PCM／透传切换通过。8 秒样片产生 250 个 IEC 61937 突发，解包后 640,000 字节与原始 E-AC-3 帧完全相同。 |
| 本机 WASAPI | 默认端点和 X41 HDMI 请求 E-AC-3 时均未建立编码输出，单独切换到 float PCM 后均能播放。实体 Atmos 功放的锁定与点灯仍待设备验证。 |

## 产物和采用范围

| 架构 | SDK ZIP SHA-256 | libmpv-2.dll SHA-256 |
| --- | --- | --- |
| Windows x64 | `25d58df76b80e5f3044f892a8709f0f86ce6964b3c353d42ba93564575e0a12f` | `f3d31ef2b972393adae98e8f760d355bb847052e94d4618ecb2b5dbfad9432dc` |
| Windows ARM64 | `9523f62d16d07cc1ef41c3682d139eb5f0ae145565357c56571443f901121612` | `8ca41c5be374f941088f6f072347caed50d2f003ee1153b4bfe5b18295ad9165` |

两份下载物核对了 Actions artifact 摘要。ARM64 本次只验证了构建和归档。个人 media-kit fork 的 `679e6c07` 固定了两个 Windows SDK 的下载地址和 SHA-256，根应用与 bili_player 的 Git ref 和锁文件均固定到该提交。[清单差异](https://github.com/CKopoer/media-kit/compare/3bffdad42162d85efa7261a31d397c56a9472590...679e6c07ae560a1cafde48f1a671de99b29d3891) · [Windows 资产断言](../../tool/test_windows_media_assets.py)

## master 接入复核

用项目固定的 Flutter 3.50.2 从普通入口 `lib/main.dart` 构建 Windows x64 Release。产物中 DLL 的 SHA-256 与上表一致，随包的 Native Assets 清单及 FFmpeg、mpv、构建配方三项源码提交也与 SDK 一致。直接加载该 Release 目录的 DLL 重放故障样本，文件和 HTTP Range 两种输入均从 129.433 秒回拖到 22.587 秒，实际恢复在 22.633 秒。HTTP 音、视频轨各收到 6 次 206 响应。四种 HLS 用例和 JOC 逐字节载荷校验均通过。

根应用和四个包通过 `tool/check.ps1 -EnforceLockfile`。本次已配置 `BILI_MUX_LIBRARY` 和 9.0.2 的 `BILI_MUX_FFPROBE`，下载封装原生用例一并执行。另在 Windows 上运行了 9 个 seek 同步集成用例，覆盖视频数据延迟时的播放、暂停、停止，以及新跳转取代旧跳转，均通过。[Windows seek 同步测试](../../integration_test/windows_seek_synchronization_test.dart)
