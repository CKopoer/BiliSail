# Android 原生 SurfaceView 底层与透明 FlutterView 前景

2026-12-30 · 小米 13 · Android 16 / API 36 · 2400 × 1080 · 标称 120 Hz · arm64 Profile

本文记录第一阶段的独立探针。普通构建已增加实验选项，适用条件和实机结果见[第二阶段实际播放页验证](android-layered-playback-2026-12-30.md)。

**建议继续验证 Skia 独立分层，暂时保留普通播放的输出和渲染器默认值。** 同一测试包内，相比解码直出纹理，独立分层在 1× 和 2× 分别少用 11.5、7.3 个百分点的应用 CPU，整机 GPU 忙碌率少 3.8、3.7 个百分点。弹幕前景都接近 120 fps。2× 视频平均只相差 1.5 fps，仍未稳定达到 120 fps。收益主要体现在合成开销。

## 这次怎样分层

1. [MainActivity](../../android/app/src/main/kotlin/dev/bilisail/bilisail/MainActivity.kt) 在创建 FlutterView 前检查测试包名、专用 Profile 清单标记和启动参数。保持 `RenderMode.surface`，仅分层组使用透明、置顶的 FlutterSurfaceView。普通入口没有新增开关或持久化变更。
2. [原生宿主](../../android/app/src/main/kotlin/dev/bilisail/bilisail/SurfaceBenchmarkViews.kt) 在同一个 Activity 的内容区把不接收焦点的 SurfaceView 放到 FlutterView 下方。复用 HDR 宿主的 SurfaceControl 子层，mpv 通过 `mediacodec_embed` 将 MediaCodec 输出送到这个子层。分层组不创建 Android PlatformView，不经过 HC 或 HCPP。
3. [Flutter 画面区域](../../packages/bili_player/lib/src/android_benchmark_surface.dart) 在布局后把物理像素矩形交给原生宿主，在绘制弹幕、字幕和控件前只清空视频矩形，保留黑边。内嵌切全屏继续使用原解码目标。复用产品 PlaybackSession、PlaybackPanel 和全屏路由。
4. [采集器](../../tool/validation/android_4k60_collector.py)按[原生视图标识和图层父子关系](../../tool/validation/android_surface_layers.py)找到透明 Flutter 的 BLAST 和底层宿主下的 `[BBQ] BiliSail codec video`。实机观察到前景 z=1、宿主 z=-2，视频子层跟随宿主。[汇总脚本](../../tool/validation/summarize_android_surface.py)要求两层都有呈现时间，拒绝回退到 HC 或拿 Activity 更新代替透明前景。

## 同一 Skia APK 对照

[逐场数据](data/android-layered-2026-12-30.json)按采样顺序记录。独立分层和直出纹理各做两次，取等权均值。传统 HC 每个倍速各一次，作辅助对照。长间隔指相邻两帧实际呈现相隔超过 12.5 ms 的比例。

| 倍速 | 输出 | 视频 fps | 视频 P95 ms | 弹幕前景 fps | 前景长间隔 | 应用 CPU | 整机 GPU |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: |
| 1× | 直出纹理 | 59.8 | 24.8 | 120.8 | 0.15% | 111.0% | 22.7% |
| 1× | 独立分层 | 60.0 | 16.5 | 120.7 | 0.27% | 99.5% | 18.9% |
| 1× | 传统 HC | 59.9 | 16.5 | 120.6 | 0.36% | 142.5% | 41.4% |
| 2× | 直出纹理 | 111.4 | 16.5 | 120.6 | 0.21% | 139.2% | 22.6% |
| 2× | 独立分层 | 113.0 | 16.5 | 120.7 | 0.36% | 132.0% | 19.0% |
| 2× | 传统 HC | 115.6 | 8.3 | 119.6 | 1.02% | 163.1% | 42.1% |

- **视频节奏**。1× 时分层的 P95 更接近 60 fps 的目标周期。2× 时分层两次为 113.29、112.65 fps，纹理为 110.80、112.06 fps。合计四场分层出现 3 次超过 25 ms 的视频间隔，最长 33.02 ms。四场纹理共 8 次，最长 49.53 ms。HC 的 2× 视频最高，但只测了一次。所有路径都存在偶发长帧。
- **弹幕**。三组前景间隔 P95 都约 8.25 ms。分层与直出纹理均值接近，分层的长间隔占比还略高，不能据此宣称弹幕更流畅。前景呈现包含弹幕、字幕和控件，无法证明单条弹幕的每一步位移都正确。弹幕调度舍弃也包含轨道拥挤等策略。
- **CPU**。2× 时，Perfetto 中独立分层的 Flutter raster 线程为单核的 32.2%–32.5%，直出纹理为 39.3%–39.5%。同期 MediaCodec_loop 从纹理的 16.7%–17.1% 上升到分层的 20.5%–20.6%。传统 HC 的主线程、HeapTaskDaemon、RenderThread 分别为 70.0%、24.0%、20.4%。不同合成方式会改变线程分工。
- **GPU**。分层四场为 18.81%–18.99%，相比 HC 约少 22–23 个百分点。这里只测到整机 GPU 忙碌时间，不能确认硬件叠加、零拷贝或电池续航变化。

## 独立分层下的 Impeller

| 渲染器 | 倍速 | 视频 fps | 弹幕前景 fps | 前景长间隔 | 应用 CPU | 整机 GPU |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| Skia | 1× | 60.0 | 120.7 | 0.27% | 99.5% | 18.9% |
| Impeller Vulkan | 1× | 60.0 | 119.8 | 0.60% | 104.8% | 47.7% |
| Skia | 2× | 113.0 | 120.7 | 0.36% | 132.0% | 19.0% |
| Impeller Vulkan | 2× | 113.1 | 120.8 | 0.21% | 133.2% | 47.6% |

两种渲染器都能保持接近刷新率的前景，2× 视频均值相差不到 0.1 fps。Impeller 的整机 GPU 忙碌率高约 29 个百分点，现有数据不足以支持切换。上次 [Impeller + HCPP](android-surface-output-2026-12-30.md) 的前景约 116.4 fps、GPU 约 82.3%，当时的 mpv 和探针版本不同，只作历史参考。本次未重跑 HCPP。

## 证据和测量口径

- 两次构建均使用 1.3.4+9、Flutter stable 3.50.2（`7ba05ddf`）、media-kit `f982c315`，相同预构建 libmpv（SHA-256 `6393bbd5d5f850f04e636b2e0f25a93b0d3621693a54efe5901cfccf022e76fc`）与 Flutter 引擎。三批 Skia 共用 `ab035c8f` 加实验改动构建的同一 APK（SHA-256 `8da351081730b60645160e6a987ec074c15647ba5ee8ee72d4b3f6e9676040c8`）。反序运行时工作区已到 `e57196a6`，未重建 Skia。Impeller 在这次播放器像素对齐改动后另行构建（SHA-256 `d4e15dcafa5e54153bdaf34b1b51a6096f714871742c67e79ae47540b0945a42`），只测独立分层。两份 APK 的 Dart AOT 有差别，跨渲染器比较仅供选型参考。核对了安装包清单、运行日志和 `c2.qti.avc.decoder`。
- 沿用[第一阶段](android-surface-output-2026-12-30.md)的本地双轨素材和弹幕负载，3840 × 2160、H.264、60 fps、约 25.3 Mbps，独立静音 AAC。每媒体秒 20 条弹幕，字幕每两秒更新。暂停定位到 5 秒，内嵌比例设为 0.75，调用全屏按钮并检查画面，恢复后定位到 15 秒并预热，每场稳态约 14 秒。计时期不截图或 PixelCopy。
- 14 场共 28 张转场前后截图均通过非黑检查。按测试图彩色区域核对，内嵌画面为 1440 × 810，左上角为 (180, 0)，全屏画面宽 1920，左右各 240 像素。八个分层样本全屏时原生宿主均回报 (240, 0, 1920, 1080)。抽看内嵌和全屏，弹幕、字幕和控件叠在视频上，黑边可见。静态画面只验证转场两端。
- 210 个采样点音视频就绪、字幕和控件均在、同时可见 33–36 条弹幕，未采到缓冲，实际倍速均符合目标。每场解码掉帧增量为 0，mpv 输出掉帧增量 0–23。28 份场前场后温控快照均为状态 0，仍可能存在动态调频和顺序影响。
- 分层与 HC 的视频采用 SurfaceFlinger 视频层的实际呈现时间。前景分别取透明 Flutter 层与 Activity。直出纹理取 Flutter 层作为前景，结合视频纹理时间戳变化和 BLAST 缓冲获取事件估算视频更新，匹配率 99.82%–99.94%。各层相邻有效批次的滚动历史均有重叠。没有用 Flutter 帧数或解码帧数代替视频呈现，也未用光学设备验证面板扫描。
- 应用 CPU 取 Perfetto 中同 UID 的线程调度时间，100% 表示占满一个核，覆盖率至少 99.95%。整机 GPU 按高通 KGSL `gpubusy` 去重并按时长加权，受其他进程和频率影响。报告中的差值均在四舍五入前计算。单机短测无法证明统计显著性。

## 复现与验证边界

准备一台已安装同签名测试版的空闲 arm64 手机，按[第一阶段记录](android-surface-output-2026-12-30.md)准备相同本地样片并推送到测试版专用目录。透明度在创建 FlutterView 时确定，必须把分层和对照放到不同启动批次。下面示例使用仓库脚本构建并复用首轮的 Profile 和普通入口 Release。重复测试请换新标签。

```powershell
$id = '<device-id>'
$base = 'file:///storage/emulated/0/Android/data/dev.bilisail.bilisail.test/files/surface-phase1'
$groups = [ordered]@{
  layer01 = 'layer1','layer2'
  layer_controls = 'direct1a','direct2a','hc2','hc1','direct2b','direct1b'
  layer02 = 'layer2','layer1'
  layer_vk = 'layer1','layer2','layer2b','layer1b'
}
$root = 'build/validation/android-4k60'
New-Item -ItemType Directory -Force $root | Out-Null
foreach ($label in $groups.Keys) {
  $cases = foreach ($name in $groups[$label]) {
    $layered = $name.StartsWith('layer')
    @{
      name=$name
      backend='mpv'
      video="$base/surface-video.mp4"
      audio="$base/surface-audio.m4a"
      direct=$true
      surfaceView=($layered -or $name.StartsWith('hc'))
      layered=$layered
      inlineScale=0.75
      durationSeconds=120
      seconds=14
      rate=if ($name.Contains('2')) { 2 } else { 1 }
      verifyStartupPixels=$true
    }
  }
  $argsForRun = @{DeviceId=$id; Label=$label; ConfigPath="$root/$label.json"}
  ConvertTo-Json -InputObject @($cases) | Set-Content -LiteralPath $argsForRun.ConfigPath
  if ($label -eq 'layer01') {
    ./tool/test-android-surface.ps1 @argsForRun
  } elseif ($label -eq 'layer_vk') {
    ./tool/test-android-surface.ps1 @argsForRun -EnableImpeller -SkipReleaseBuild
  } else {
    ./tool/test-android-4k60.ps1 @argsForRun -UsePreparedApks
  }
  python tool/validation/summarize_android_surface.py "$root/$label" `
    --trace-processor 'C:\tools\trace_processor_shell.exe' --output "$root/$label/summary.json"
}
```

本次分别构建两份 Profile，使用 `test-android-4k60.ps1 -UsePreparedApks` 执行各批次。每次均覆盖恢复普通入口开发 Release，回读 APK 的 SHA-256 为 `7a30eb72ca5b5dd9f536a84581e399b90d4b91f5ebe5c2b54abd992e26574943`。设备端样片需按推送时的实际路径单独清理。

本机已清理两份设备样片和测试转发，恢复原充电常亮设置。四批均保留应用数据，未操作正式包。`./tool/check.ps1 -SkipPub` 分阶段通过 Lint、RootTests 和 PackageTests。根应用 7516、bili_api 1255、bili_player 372、bili_danmaku 172、bili_mux 5 项通过，另有 48 项跳过。Android 采集和汇总相关 Python 测试 19 项通过。检查期间有并行的导航和设置改动，上述结果仅对应各阶段运行时的工作区。

当前只验证固定 16∶9 SDR 视频的布局变化。布局回调不能跟踪所有仅移动或裁剪的动画，内嵌和全屏的静态截图也不能排除转场中的瞬间错位。探针未启用播放器的导出帧功能，ADB 截图只用于检查显示结果。下一步优先在测试版普通播放页验证滚动、返回和全屏往返时的同步裁剪与遮挡，再验证截图导出、弹窗、输入法、手势、旋转、画中画、后台恢复、宿主重建和失败回退。尚未覆盖 HDR、杜比视界、直播、真实在线双轨、长时间温升或其他 GPU。
