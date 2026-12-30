# Android 独立分层接入实际播放页

2026-12-30 · 小米 13 · Android 16 / API 36 · arm64 · Flutter 3.50.2 · Skia

本文记录第二阶段的 SDR 分层与 HDR、杜比兼容性回归。[第三阶段](android-layered-hdr-2026-12-30.md)已将独立宿主扩展到原生 HDR 和 Media3 视频输出。

## 使用和选路

在 **设置 → 画质与声音 → Android 视频输出** 选择 **原生独立分层（实验）**，下次打开播放源时生效。普通入口可用，无需启动参数。兼容渲染仍为默认值，原来的直出纹理保留。沿用已有的 `androidVideoOutput` 字段，新增值 `layeredSurface`。升级保留有效偏好，字段缺失或无效时使用默认值。软件解码时禁用选择，保留偏好。

- [PlaybackSession](../../lib/features/playback/application/playback_session.dart) 使用原会话和播放控制。打开时已启用超分或插帧、精选等场景走兼容输出。分层期间没有 mpv GPU 着色器处理，临时打开画面增强不会热切换输出。需要这类功能时请在打开视频前启用或选兼容渲染。
- [播放计划](../../packages/bili_player/lib/src/validated_source.dart) 限制为自动硬解的 SDR 音视频分轨点播，识别 AVC、HEVC 和 AV1。预载、预览、直播、单文件、未知编码、HDR、杜比视界和 E-AC-3 保留原有路径。系统低于 Android 11、缺少可用宿主、系统没有声明对应硬解或无法创建原生层时使用兼容渲染。设备声明硬解不保证能解所有规格，解码器启动后失败仍使用已有错误处理。
- [播放输出](../../packages/bili_player/lib/src/media_kit_video_output.dart) 通过 [原生通道](../../android/app/src/main/kotlin/dev/bilisail/bilisail/HdrVideoSurfaces.kt) 创建独立的解码目标。mpv 通过 `mediacodec_embed` 直出，首个可复制缓冲确认后才报告画面就绪。截图取解码画面。释放时先关闭播放器再释放 JNI 引用。
- [Flutter 画面](../../packages/bili_player/lib/src/android_layered_video.dart) 在视频区域清空前景，保留黑边、弹幕、字幕、控件和手势。依据合成变换换算物理像素，矩形未变时不发送布局消息。[宿主](../../android/app/src/main/kotlin/dev/bilisail/bilisail/LayeredVideoHost.kt) 将 SurfaceView 放在 FlutterView 下方。前景仅在有可见宿主时启用透明置顶。全屏和内嵌交接通过各自的标识更新位置，共用原解码目标。暂停期间以变换移动和缩放宿主，避免等待下一帧才完成调整。

## 实机方法

使用 [本地入口](../../tool/validation/android_layered_page.dart) 自动驱动真实的 VideoScreen、PlaybackPanel 和 PlaybackSession，替换为本地分轨、访客和内存设置。没有向在线账号发送操作。普通构建无需此入口。普通入口 Release 与自动化 Profile 均为开发包身份，版本 1.3.4+9。

1. 准备 [4K60 色条](android-layered-output-2026-12-30.md)及独立 AAC，命名为 `surface-video.mp4` 和 `surface-audio.m4a`。使用 FFmpeg 的 testsrc2 生成 360 × 640、30 fps 的 H.264 竖屏 `portrait.mp4`。将[仓库样片](../../test/fixtures/media/README.md)中的 hdr10、hlg 和 p84 循环封装为同名约 12 秒文件。[杜比样片准备脚本](../../tool/dolby-vision-fixtures.ps1)校验固定片段，本地分别复制前 14 秒的 P5 视频流和 JOC 音轨为 `p5.mp4`、`joc.m4a`，不提交样片。
2. 在测试包外部文件目录放置样片和 `cases.txt`，每行一个[记录中的用例名](data/android-layered-playback-2026-12-30.json)。用 `flutter build apk --profile --target-platform android-arm64 --split-per-abi --target tool/validation/android_layered_page.dart --android-project-arg=bilisailDevelopmentBuild=true --dart-define=LAYER_FILES=<设备样片目录>` 构建采集入口。不传第一阶段的渲染器、HCPP 或独立宿主实验参数。
3. 同一 APK 对比各设置。无后缀使用分层偏好，`compat` 选择兼容、`texture` 选择直出纹理、`soft` 使用软件解码。常规用例每秒投放 12 条测试弹幕，`clean` 关闭投放，保留字幕。起播后暂停、定位至 3 秒、请求导出、进入全屏、恢复并返回内嵌。`zoom` 额外在暂停时执行 1.5 倍居中缩放和复位。
4. 对照应用解码信息、系统截图、SurfaceFlinger 的视频子层、缓冲颜色信息和呈现时间。记录中的 `presentationCount` 是起播采样窗口中视频子层不重复的有效呈现时间数，采样窗口长度随用例变化。纹理组不计该字段。性能比较见[第一阶段](android-layered-output-2026-12-30.md)，本次只做功能回归。

## 画面对照

色条图初版在暂停状态下外框铺满但内容被放大。修正物理像素换算、SurfaceControl 源矩形与宿主变换后，对比直出纹理和独立分层，六条色带的起始横坐标完全一致。

| 状态 | 屏幕物理尺寸 | 可见色带起点 x，单位 px |
| --- | --- | --- |
| 内嵌、全屏返回 | 1080 × 2400 | 0、180、360、540、720、900 |
| 横屏全屏 | 2400 × 1080 | 240、560、880、1200、1520、1840 |
| 暂停放大 1.5 倍 | 2400 × 1080 | 0、240、720、1200、1680、2160 |

竖屏样片在两种模式下均为内嵌横向 101–978 px，竖屏全屏覆盖完整宽度，返回恢复。两组分别回读同一暂停位置的 3840 × 2160 和 360 × 640 JPEG，逐字节相同。带弹幕用例的全屏截图可见视频、弹幕、字幕和原有控件。软件解码实际走 mpv GPU 输出。

在 `sdr-hold` 中通过 ADB 点击唤出控件、打开设置并点按外侧关闭。截图确认遮罩和加载弹窗盖在视频上方，未验证弹窗内每个设置项。切桌面后重新调回同一 Activity，进程和视频子层未变，回到前台两次采样的最新呈现时间相差 2.88 秒，画面可见，退出全屏时进度为 33.016 秒。此处只验证保留进程和 Activity 的短暂切换。

## HDR 与杜比

下面六组分别选择分层和兼容，在相同片源、设备和音频输出下对照。两种设置的实际后端、解码器、视频缓冲颜色信息和音频输出格式一致。每组均有独立视频层的有效呈现记录，暂停、全屏和返回保持同一个视频子层，音视频就绪。没有将这些样片强制送到新增的 SDR 路径。

| 片源 | 视频输出 | 音频及导出 |
| --- | --- | --- |
| HDR10、HLG 各一组 | mpv `gpu-next` 与 `mediacodec-copy`，输入分别为 PQ、HLG。该机两者的原生 HDR 层均报告 `BT2020_PQ` | AAC，均可导出 |
| 杜比视界 P5、P8.4 各一组 | Media3 `video/dolby-vision`，`c2.dolby.decoder.hevc`，缓冲数据空间 `0x10ca0000` | AAC，沿用原来不开放导出的行为 |
| 杜比视界 P5 + 全景声 | 同上 | E-AC-3 JOC，不开放导出 |
| SDR AVC + 全景声 | Media3 `c2.qti.avc.decoder`，缓冲数据空间 `0x10c10000` | E-AC-3 JOC，可导出 |

两组全景声音轨均识别为 `audio/eac3-joc`，实际使用 `c2.dolby.eac3.decoder.eac3-joc`，设备音频输出报告 PCM 16-bit。没有接外部功放，未证明码流直通或主观空间听感。系统缓冲标记也无法单独确认面板亮度、色准或杜比视界动态映射。

## 结果和范围

两批共 20 个用例均完成，未报告 Flutter 错误。设备已覆盖恢复到普通入口开发 Release，保留应用数据，回读 APK SHA-256 为 `d7bcb085b8226f877c4f9817c5b6b7c451dae5e8b8682761905a33c8d6715e1f`。实机设置页有三个输出选项，已有的直出纹理选择保留。已清理本次设备样片和导出文件。未安装或修改正式包。

静态分析、四包测试和 Android 采集脚本的 19 项测试通过。根应用 7523 项通过、18 项跳过、3 项失败。基线 `cb091987` 的快照版本为 102，预测返回、推荐和响应式布局测试仍断言 100。本次沿用快照结构。输出设置专项 12 项通过。

未覆盖在线账号取流、不同厂商与 API 等级、SDR HEVC 和 AV1 硬解实机、画中画、Activity 销毁重建、连续转场逐帧同步、手动双指缩放、长时间运行与温升。保留为实验选项。
