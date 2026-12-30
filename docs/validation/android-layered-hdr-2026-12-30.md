# Android HDR 与杜比共用独立视频层

2026-12-30 · 小米 13 · Android 16 / API 36 · arm64 · Skia · 横屏 2400 × 1080 · 标称 120 Hz

## 使用范围

在「设置 → 画质与声音 → Android 视频输出」选「原生独立分层（实验）」，下次加载播放源生效。仍默认兼容渲染，不新增设置字段或迁移。Android 11 及以上、硬件解码优先、点播且打开时未请求超分或插帧时可使用独立宿主。直播、预览、预载、精选和纯音频保留原路径。宿主不可用时，已有原生视频面回到 PlatformView。媒体格式和设备能力仍决定能否启用 HDR 或系统杜比后端。

[第二阶段](android-layered-playback-2026-12-30.md)建立了普通 SDR 的直出链路。[第三阶段播放计划](../../packages/bili_player/lib/src/validated_source.dart)单独保留宿主偏好，避免在杜比探测失败或 HDR 需要颜色变换时误用 SDR 解码目标。

| 内容 | 继续负责生成画面与解码的组件 | 独立宿主的职责 |
| --- | --- | --- |
| 普通 SDR 分轨 | mpv 的 MediaCodec 直出 | 放置原有直出层 |
| HDR10、HLG 或 mpv 的 HDR 回退 | [NativeHdrOutput](../../packages/bili_player/lib/src/native_hdr_output.dart) 执行原有 gpu-next 色彩协商与回退 | 放置已创建的 10-bit 输出层 |
| 杜比视界、带 JOC 音轨的视频 | [AndroidDolbyBackend](../../packages/bili_player/lib/src/android_dolby_backend.dart) 和 Media3 继续验证实际选轨、解码器与首帧 | 放置原 Media3 视频层，音频和播放时钟仍由同一播放器管理 |

[原生通道](../../android/app/src/main/kotlin/dev/bilisail/bilisail/HdrVideoSurfaces.kt)按视频面 ID 确认独立宿主可用。[Flutter 视口](../../packages/bili_player/lib/src/android_layered_video.dart)只更新可见矩形，[宿主](../../android/app/src/main/kotlin/dev/bilisail/bilisail/LayeredVideoHost.kt)在内嵌和全屏间交接同一个 SurfaceControl。复用宿主不会取得释放权或 SDR 截图权限。字幕、弹幕、手势、控件及设置弹层继续由 Flutter 处理。

## 显示对照

使用同一份 [Profile 播放页入口](../../tool/validation/android_layered_page.dart)和访客本地分轨。8 组片源分别选择兼容渲染与分层，自动执行起播、暂停定位至 3 秒、导出、全屏、恢复播放和返回。16 个用例均确认音视频就绪、视频子层有实际呈现，内嵌与全屏使用同一队列。4K PQ 和 P5 额外在暂停时执行 1.5 倍居中缩放并复位。实测结果和文件指纹见[逐场数据](data/android-layered-hdr-2026-12-30.json)。

- HDR10 与 HLG 继续使用 mpv `gpu-next` 和 `mediacodec-copy`，输入分别为 PQ、HLG，本机系统输出均为 `RGBA_1010102` 和 `BT2020_PQ`。HDR 截图沿用原处理。
- P5、P8.4 和 P5 + JOC 保持 `video/dolby-vision` 与 `c2.dolby.decoder.hevc`。视频缓冲为 `Y_CBCR_420_P010_UBWC`，报告 `0x10ca0000`，系统合成记录为 `0x108a0000`。两种宿主均未开放杜比视界帧导出。
- P5 + JOC、SDR + JOC 都使用 `audio/eac3-joc` 和 `c2.dolby.eac3.decoder.eac3-joc`，设备报告 PCM 16-bit。SDR + JOC 继续由 Media3 使用 `c2.qti.avc.decoder`，可导出画面。未连接外部功放，无法据此确认码流透传或主观空间效果。
- 暂停状态关闭弹幕投放，保留字幕和控件。对同位置系统截图的中央 1200 × 420 像素区逐通道比较，避开标题、控件、黑边与字幕。4K PQ、4K HLG、SDR + JOC 的全屏区域相同。仓库 HDR10、HLG、P8.4 和 4K PQ 放大后最大差 1 个 8-bit 码值。P5、P5 + JOC 的平均绝对差分别为 1.625、1.495，P5 放大后为 1.788，最大差均为 3。截图反映系统截屏结果，未使用色度计，无法保证面板色准、峰值亮度或动态映射完全一致。

- 支持导出的 5 组片源（HDR10、HLG、4K PQ、4K HLG、SDR + JOC）各在两种模式下取同一位置，逐组核对 JPEG 的 SHA-256，全部一致。
- 1080p HDR10 在 3 秒处保留前景，比较全屏截图中播放键、时间、锁定、设置、字幕和右下操作区的亮像素位置（RGB 三通道均 ≥ 125），六处的像素集合分别一致。另在分层下对 HDR10、P5 + JOC 和 SDR + JOC 注入点击，播放器锁定后播放键、时间和设置隐藏，解锁后恢复，三组缩放复位及退出全屏后均有声音轨和视频轨就绪并继续推进。未覆盖全部手势、在线换源、外接显示器或其他机型。

## 性能采集

沿用相同的 Skia Profile APK，每秒投放 12 条测试弹幕，字幕每 2 秒更新。全屏 1× 播放，定位至 3 秒，再恢复至约 5.1 秒，留出 7 秒区间。每场在其中按 500 ms 间隔采集 13 次，首尾相距约 6 秒。截图、帧导出、转场都在测量区间外。

1. [采集器](../../tool/validation/android_layered_benchmark.py)读取 SurfaceFlinger 的父子关系。视频取 `[BBQ] BiliSail HDR video` 或 `[BBQ] BiliSail codec video` 的实际呈现时间。兼容模式使用 Skia 混合合成的 Activity 窗口前景，分层模式使用 z=1 的 Flutter SurfaceView 下的 BLAST。拒绝没有目标层、时间戳断档和采样中换层的用例。
2. 取 `--latency` 第二列，去重后按呈现间隔算帧率。前景帧率反映有连续弹幕滚动时整层的呈现节奏，不能逐条追踪弹幕。前景长间隔指相邻呈现超过 12.5 ms。视频层呈现数也不能区分内容完全相同的重复帧。
3. 应用 CPU 取测试进程 `/proc/<pid>/stat` 的用户态与内核态时间增量，按设备时钟节拍和实测时长换算，单核满载为 100%。整机 GPU 取高通 KGSL `gpubusy`，舍弃起始存量和相邻重复读数，忙碌时间总和除以有效总时长。两者均不代表独立硬件解码器占用。
4. 第一批交替顺序测试 4K PQ、4K HLG、P5、P8.4、P5 + JOC、SDR + JOC。第二批加入 1080p HDR10 与 HLG，并反转顺序复测两个 4K HDR 组和两个 JOC 组。表中同组多场取等权平均。样本较短，不能外推到其他芯片、在线带宽、长时间温升或续航。

### 性能结果

箭头均表示兼容渲染（PlatformView）→ 原生独立分层。P95 是视频相邻呈现的第 95 百分位间隔，长间隔列只统计弹幕前景。

| 片源 | 每种模式场数 | 视频 fps | 视频 P95 ms | 弹幕前景 fps | 长间隔 % | 应用 CPU % | 整机 GPU % |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| HDR10 1080p60 | 1 | 59.93 → 60.01 | 16.53 → 16.53 | 117.36 → 121.02 | 2.98 → 0.00 | 150.25 → 89.82 | 68.62 → 62.62 |
| HLG 1080p60 | 1 | 60.01 → 60.01 | 16.53 → 16.53 | 112.03 → 121.02 | 7.88 → 0.00 | 148.91 → 96.83 | 72.29 → 63.84 |
| 杜比视界 P5 1080p59.94 | 1 | 59.96 → 59.96 | 16.52 → 16.52 | 120.76 → 121.08 | 0.28 → 0.00 | 128.29 → 88.19 | 38.44 → 18.16 |
| 杜比视界 P8.4 144p24 | 1 | 23.98 → 24.01 | 41.31 → 41.31 | 121.07 → 121.06 | 0.00 → 0.00 | 130.23 → 79.03 | 34.98 → 14.27 |
| P5 1080p59.94 + JOC | 2 | 59.94 → 59.94 | 16.52 → 16.52 | 120.38 → 121.05 | 0.56 → 0.00 | 130.89 → 83.77 | 38.54 → 18.02 |
| SDR 4K60 + JOC | 2 | 60.01 → 59.97 | 16.53 → 16.53 | 120.18 → 121.02 | 0.69 → 0.00 | 130.92 → 86.43 | 34.47 → 13.88 |
| PQ 4K60 | 2 | 9.00 → 8.72 | 156.99 → 161.10 | 94.99 → 120.96 | 25.36 → 0.07 | 207.49 → 146.98 | 70.05 → 66.07 |
| HLG 4K60 | 2 | 9.82 → 9.17 | 140.44 → 148.71 | 107.47 → 120.96 | 12.39 → 0.07 | 209.22 → 144.42 | 69.23 → 69.15 |

1080p HDR 和 Media3 测试组都维持片源帧率，分层下应用 CPU 占用均降低，Media3 组整机 GPU 忙碌比例下降约 20 个百分点。1080p HLG 的前景长间隔占比从 7.88% 降至 0。P8.4 的小尺寸片段仅用于核实输出链路。

**4K60 HDR 仍不流畅。** 两种模式均保留了 mpv 的 `mediacodec-copy` 和 `gpu-next`。PQ 两轮分别为 9.96 → 9.67、8.03 → 7.76 fps，HLG 分别为 9.88 → 9.68、9.75 → 8.67 fps。分层后前景接近屏幕刷新率，但视频呈现帧率在四次配对中均略低，HLG 的整机 GPU 占用也几乎没变。当前样本不足以定位具体瓶颈或区分温升的影响。保留实验选项和原默认值。

### 复现

按[第二阶段](android-layered-playback-2026-12-30.md)准备音视频分轨和本地入口。准备同格式的 HEVC Main 10 测试图，使用 FFmpeg `testsrc2`，60 fps、时长 15 秒、BT.2020 非恒定亮度。4K 分别使用 PQ 和 HLG，NVENC 约 26 Mbps，保存为 `pq4k.mp4`、`hlg4k.mp4`。1080p 使用 x265 约 12 Mbps，PQ 输入带静态母版和亮度元数据，第二批分别替换测试目录中的 `hdr10.mp4`、`hlg.mp4`。第一轮显示对照中同名文件为仓库的 256 × 144、24 fps 样片。P5 和 JOC 仅用本地测试片段，不随报告分发。

每批在设备端样片目录下写入 `cases.txt`，每行一个用例，名称如 `pq4k-compat-bench` 和 `pq4k-bench`。一批内名称唯一。启动测试入口后以开发包 PID 采集，参数为设备 ID、PID 和本机输出目录。

```powershell
$appPid = (adb -s $device shell pidof dev.bilisail.bilisail.test).Trim()
python tool/validation/android_layered_benchmark.py $device $appPid $outDir
```

检查事件末行 `complete 0`、每场的 `measure` 和 `measured`、实际后端、音视频就绪及返回状态。对照用例清单与 `metrics.json`，每场原始采样单独保存。完成后按项目设备约定覆盖恢复普通入口开发 Release。

## 验证范围与交付

- 显示和性能对照使用同一 Profile 产物，其 SHA-256 见逐场数据。随后修正诊断字段，让 `layeredSurface` 也识别 HDR 和 Media3。锁定与解锁三组使用修正后的 Profile，未更改解码、合成或播放参数。
- `tool/check.ps1 -SkipPub` 分阶段运行，Lint 通过。四包共 1812 项通过，30 项跳过。播放后端设置专项 12 项、Android 采集脚本测试 22 项通过。
- 根测试 7523 项通过，18 项跳过，3 项失败。`predictive_back_settings_test.dart`、`recommendation_settings_test.dart` 和 `responsive_layout_settings_test.dart` 仍期待设置快照版本 100，基线 `cb091987` 已写入 102。本阶段未修改快照版本和这些无关断言。
- 测试后已移除设备上的本次样片和截图，覆盖恢复并启动普通入口 `dev.bilisail.bilisail.test` arm64 Release 1.3.4+9。回读 APK 的 SHA-256 为 `0953b2b2ae647b9ffe73e8c7382f895897cb557ca920044ef0a63db747a10fe7`，与本地构建一致。
