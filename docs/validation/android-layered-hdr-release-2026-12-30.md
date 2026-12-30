# Android 原生独立分层的 HDR 直出

2026-12-30 · 小米 13（2211133C）· Android 16 / API 36 · arm64 · Skia · 横屏 2400 × 1080 · 标称 120 Hz

[逐场结果和构建摘要](data/android-layered-hdr-release-2026-12-30.json)记录最终复测、早期公网直出对照、连续播放检查点与导出色块读数。

## 普通构建的行为

沿用设置中的「Android 视频输出 → 原生独立分层（实验）」。新安装、缺失偏好和恢复默认仍使用兼容渲染。已选分层的用户下次打开符合条件的视频时自动尝试直出。无需构建参数、数据库迁移或重设偏好。

1. [播放会话](../../lib/features/playback/application/playback_session.dart)沿用原有增强、预览和预载限制。[分轨判断](../../packages/bili_player/lib/src/validated_source.dart)使用实际选中的 HEVC HDR 视频轨与独立音轨。杜比视界及 E-AC-3/JOC 保留原 Media3 资格判断，软件解码、未知编码、合并文件和直播保留原处理。
2. [Android 宿主](../../android/app/src/main/kotlin/dev/bilisail/bilisail/HdrVideoSurfaces.kt)检查独立视频层和硬件解码类型。为保留 HDR 截图能力，直出要求 Android 14 及以上。绑定前还不知道片源的传递函数，当前保守要求显示器同时支持 HDR10 和 HLG。
3. [mpv 后端](../../packages/bili_player/lib/src/media_kit_backend.dart)在剩余打开时限的三分之一内暂停准备。实际驱动须为 `mediacodec_embed`，硬解须为 `mediacodec`，输入须为 BT.2020 且传递函数为 PQ 或 HLG。校验分轨和首个视频缓冲后交给同一会话。候选未通过时先释放，再按原渲染计划打开。网络拒绝、读错及音频错误保留原错误类别。没有加入播放中途自动重开媒体的策略。
4. 视频底层与 Flutter 弹幕、字幕和控件继续用原有宿主。分层下非杜比 HDR 的[帧导出](../../packages/bili_player/lib/src/media_kit_video_output.dart)在两路上都优先读取当前视频面，由系统映射到 SDR JPEG。Vulkan 视频面读回失败仍可使用 mpv 截图。HLG 源优先让 gpu-next 协商 HLG，未协商成功时保留 PQ 选择。导出完成后仍检查换源、输出绑定、尺寸和 seek 代次。

## 实测口径

- 使用测试身份 `dev.bilisail.bilisail.test`，版本 1.3.4+9。使用 [Profile 播放页](../../tool/validation/android_layered_page.dart)和通常的 VideoScreen、PlaybackPanel、PlaybackSession。直出组不传实验选路参数。用固定的测试仓储提供画质列表、每秒 12 条弹幕和每 2 秒更新的字幕，1× 播放，无观看进度写入。独立静音 AAC 经 ADB 反向端口提供，杜比用例使用对应的音轨。
- 公开片源使用 Gnattu 的 [Jellyfin Test Videos](https://mirror.lzu.edu.cn/jellyfin/test-videos/)（[CC BY-SA 4.0](https://creativecommons.org/licenses/by-sa/4.0/)）。手机直接从 HTTPS 读取 4K HEVC HDR10 40M 和 1080p HEVC SDR 5M 两个视频文件。用 ffprobe 核对前者是 3840 × 2160、60 fps、10-bit 有限范围、BT.2020 非恒定亮度、SMPTE ST 2084。在线结果只覆盖公开媒体文件，不包含会员取流、真实业务画质列表或线上音轨网络表现。
- [采集器](../../tool/validation/android_layered_benchmark.py)读取 SurfaceFlinger 两个独立队列的呈现时间，前景帧率代表持续弹幕负载下整个 Flutter 层。无法逐条判定弹幕运动或识别画面内容重复。应用 CPU 取进程时钟差，单核满载计 100%。GPU 取整机 KGSL 有效忙碌区间，包含合成与其他进程。常规采样约 6 秒，和截图、缩放、导航错开。
- 长测将已校验 SHA-256 的 29.95 秒原视频以 FFmpeg `-stream_loop -1 -t 660 -an -c:v copy -movflags +faststart` 封装至 660 秒。用支持 Range 的本机 HTTP 服务传输。这样能观察同一个解码器和视频面持续工作的情况，公网带宽和 CDN 的长时稳定性需另测。

## 在线 4K60 和画质切换

同一份最终 Profile、同一公网文件、同一段落，先直出再 gpu-next。两路的解码掉帧计数都没有增加。采样前后约 7 秒内，mpv 的渲染掉帧计数在直出时保持 0，gpu-next 从 106 增至 460。下表使用该时段内部的 SurfaceFlinger 采样，不能把两种计数直接相减。

| 路径 | 视频 fps | 视频 P95 间隔 | Flutter 前景 fps | 前景间隔 >12.5 ms | 应用 CPU | 整机 GPU |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| mpv + MediaCodec 直出 | 59.95 | 16.52 ms | 120.90 | 0.14% | 85.33% | 9.88% |
| mpv + mediacodec-copy + gpu-next | 9.31 | 140.43 ms | 120.73 | 0.28% | 156.83% | 64.10% |

直出层实际使用 3840 × 2160 的 TP10 缓冲、BT.2020 / PQ 有限范围，gpu-next 使用 10-bit RGB、BT.2020 / PQ 全范围。系统报告一个 HDR 图层。两组弹幕前景帧率相近，视频呈现差异明显。首次公网直出另测得 59.97 fps、前景 121.11 fps、CPU 86.38%、GPU 11.56%。这些数值只代表该设备及片源。

在实际播放页调用 `PlaybackSession.changeQuality`，内嵌暂停和全屏播放中各做一次 HDR → SDR → HDR。两次切换都确认选中档位及传递函数在 125/PQ、80/BT.1886、125/PQ 间变化。暂停组保持 3.000 秒，播放组在换源后继续推进。覆盖 seek、原画导出、全屏、1.5× 缩放复位和退出全屏。未自动点击画质菜单中的每个按钮。

## 杜比与回退

- P5 + JOC、P8.4 + AAC 均由 Media3 选中 `video/dolby-vision` 和 `c2.dolby.decoder.hevc`，保持独立视频层和原来的杜比视界截图限制。P5 + JOC、SDR + JOC 均报告 `audio/eac3-joc`、`c2.dolby.eac3.decoder.eac3-joc`，设备输出 PCM 16-bit。只能确认 JOC 选轨与解码，未验证外接透传或空间音效。
- 故意将 1080p HEVC SDR 标为 125，首帧的实际传递函数为 BT.1886。直出候选被拒绝，最终由 mpv `gpu` 输出 SDR，暂停定位、导出、全屏、恢复和返回均完成。真实 HDR 的 gpu-next 对照通过显式选择验证，未在本机强制制造 HDR 解码器故障。

## 截图一致性

保留原生视频层的截图路径。第四阶段的直出使用系统读回，gpu-next 用 libplacebo 导出到 sRGB，两种色调映射结果相差明显。仅统一读回时，HLG 在本机仍被 gpu-next 转成 PQ，最高一级灰阶相差 27。让分层下的 Vulkan 输出优先匹配源传递函数后，实际 HLG 缓冲为 `0x0a060000`。

| 3 秒处的原画 JPEG | 十级灰阶最大差 | 六色色块最大差 |
| --- | ---: | ---: |
| PQ | 2 | 3 |
| HLG | 3 | 1 |

表中取两条路径各通道中位数之差的绝对值，单位为 8-bit 码值。公网视频同一暂停点两张 JPEG 逐通道平均绝对差为 1.24，局部最大差 32。结果支持色调大体一致，仍有细节差异。两个 PQ 文件都把 0 和 0.1 nit 色块导出为 0，暗部级差有损失。导出结果是 SDR 图片，无法用它代替 HDR 面板测量。兼容渲染、杜比视界的导出限制及不支持系统读回时的 mpv 截图保持原处理。

## 持续播放

同一次打开、同一播放器，全屏 1×。第 0 到第 10 分钟各取一个窗口，视频和前景分别采样 65.98 秒。每个窗口前后检查播放状态、进度、轨道、输出与累计掉帧，合计 22 个检查点。每分钟另取一次进程常驻内存、电池温度和视频缓冲信息。

| 项目 | 结果 |
| --- | --- |
| 采样时钟 / 媒体推进 | 606.969 秒 / 607.000 秒，检查点最大偏差 31 ms |
| 视频实际呈现 | 均值 60.00 fps，各窗口 59.95–60.05 fps，最长采样间隔 24.78 ms |
| 弹幕前景 | 均值 121.09 fps，最长采样间隔 8.26 ms，未出现超过 12.5 ms 的间隔 |
| CPU / GPU | 各窗口平均 68.28% / 9.97% |
| mpv 统计 | 全部检查点均在播放，解码掉帧和渲染掉帧计数均为 0 |
| 视频缓冲 | 10 次均为 3840 × 2160、数据空间 `0x11c60000`（BT.2020 / PQ 有限范围） |
| 进程 RSS / 电池温度 | 346.1–353.7 MiB / 28.3–29.5 °C |

长测覆盖单次连续播放，不代表连续多小时表现。两次采样之间没有完整的逐帧记录。长测后补强了取流错误转交和截图读回错误保护，最终 Profile 另行复测在线和画质切换。两个 Profile 的构建摘要分开记录。

## 复测

按[第四阶段](android-hdr-direct-2026-12-30.md)准备独立 Profile 入口和样片。预先备份对应普通入口测试版 Release，覆盖安装前检查身份、签名和版本，结束后在 finally 中恢复普通入口。所有脚本只操作指定的开发包。

- 电脑仅在回环地址的 19875 端口提供 `/silent.m4a` 和 `/longhdr.mp4`，运行 `adb -s <设备> reverse tcp:19875 tcp:19875`。静音 AAC 使用 48 kHz 双声道，在线对照长度约 30 秒，长测 660 秒。用完移除本次映射。
- 在线用例在 `cases.txt` 中每行写一个名称，分别为 `online-mpv-bench`、`online-gpu-bench`、`online-switch-zoom`。长测单独使用 `longhdr-mpv-soak`。采集器按进程筛选 LayerPage 事件，检查输出身份、传递函数和画质变化。
- 色阶片由[生成脚本](../../tool/validation/android_hdr_chart.py)提供。用 `chart-mpv`、`chart-gpu`、`hlgchart-mpv`、`hlgchart-gpu` 比较 3 秒处的原分辨率 JPEG。将图像解码为 RGB24，在灰阶中心 (192 + 384i, 730) 和彩色中心 (320 + 640i, 1200) 取 24 × 24 像素的各通道中位数。结果反映导出一致性，面板亮度、色准、暗部损失和高光映射仍需仪器验证。
- 杜比视界和 JOC 的分轨素材沿用[第二阶段](android-layered-playback-2026-12-30.md)的 Dolby 公开测试片段与仓库合成片。将上述公开 SDR 5M 流的前 15 秒以流复制方式另存为验证目录下的 `hdr10.mp4`，再运行 `hdr10-mismatch`，可单独检查错误 HDR 标记的处理。

## 验证边界

最终 Profile 共完成 11 场，页面未报告 Flutter 错误。结束后覆盖安装普通入口 Release，启动并拉回已安装 APK 核对 SHA-256，与本地构建一致。已移除手机验证目录、ADB 反向端口并停止临时回环服务。

静态分析、任务文件格式、24 项 Android 采集器检查和四包测试通过。根测试通过 7523 项、跳过 18 项、失败 3 项。与[第四阶段](android-hdr-direct-2026-12-30.md)相同，`predictive_back_settings_test`、`recommendation_settings_test`、`responsive_layout_settings_test` 仍断言快照版本 100，当前仓库写入 102。本阶段未改快照格式。

本轮只有小米 13，未测电视、外接显示器、外部功放、硬件解码器在播放中途失效或全部手势。Profile 入口用于可重复测量，普通入口使用本地测试签名的 Release。构建检查仍提示 libmpv 在 API 24–27 缺少两个 Vulkan 符号，API 28 的强导入检查通过。该提示涉及旧系统兼容性，不影响这台 API 36 的实测。
