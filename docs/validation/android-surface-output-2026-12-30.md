# Android 独立视频层第一阶段实测与 HCPP 复测

2026-12-30 · Xiaomi 13 · 本地 SDR 4K60 · 仅开发包

**建议维持 Android 现有默认值。** 在本轮三条链路中，Skia 配合解码直出纹理的 CPU、GPU 占用最低。独立视频层能在前景降帧时保持视频节奏，但传统 Hybrid Composition（HC）下的前景代价较高，暂不向普通播放开放。Impeller Vulkan 在这个场景下没有带来整体收益。

后续[原生 SurfaceView 底层与透明 FlutterView 前景实测](android-layered-output-2026-12-30.md)绕开 PlatformView，降低了 CPU 和 GPU 占用。该轮更新了 mpv 二进制，另做了同包对照。

## 三条输出链路

| 代号 | mpv 输出与呈现 | Flutter 参与范围 |
| --- | --- | --- |
| gpu | MediaCodec → mpv `vo=gpu` → SurfaceTexture | 兼容渲染，视频与前景一起合成 |
| direct | MediaCodec → `vo=mediacodec_embed` → SurfaceTexture | 解码直出纹理，视频与前景一起合成 |
| hc | MediaCodec → `vo=mediacodec_embed` → SurfaceControl 子层 → SurfaceView 宿主 | 方案 A，视频独立呈现，Flutter 保留弹幕、字幕、控制与手势 |

探针共用实际的 `PlaybackSession`、`PlaybackPanel` 和全屏路由。区别于[早期原型](android-surface-output-2026-11-07.md)，这次在打开媒体前由 [AndroidBenchmarkSurface](../../packages/bili_player/lib/src/android_benchmark_surface.dart) 绑定一次解码目标，跳过视频纹理控制器。通过 [SurfaceBenchmarkViews](../../android/app/src/main/kotlin/dev/bilisail/bilisail/SurfaceBenchmarkViews.kt) 复用 [HDR 输出宿主](../../android/app/src/main/kotlin/dev/bilisail/bilisail/HdrVideoSurfaces.kt) 的不透明解码层。切到全屏时迁移同一子层，保持解码器目标和 JNI 引用，播放器释放后再关闭 Surface。启动阶段用 PixelCopy 确认可读取缓冲，计时期间不取帧。

仅 `dev.bilisail.bilisail.test` 注册实验通道，只有专用探针入口请求固定尺寸的 SDR 实验输出。Gradle 同时检查开发包及 `bilisailSurfaceProbe` 才启用额外追踪。Impeller 参数通过 Profile 清单传递，无需改写主清单。普通入口没有新增选项，已保存的设置、HDR／杜比选路与默认兼容渲染保持原样。

## 实测结果

Skia 取两轮等权均值，Impeller 为一轮。P95 两列是逐场间隔的 95 分位数，Skia 显示两次测量范围，四舍五入相同时合并。

| Flutter | 倍速 | 输出 | 视频 fps | 弹幕前景 fps | 视频 P95 ms | 前景 P95 ms | 应用 CPU % | 整机 GPU % |
| --- | --- | --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Skia | 1× | 兼容渲染 | 60.0 | 120.9 | 16.5 | 8.3 | 74.3 | 33.7 |
| Skia | 1× | 直出纹理 | 59.9 | 120.8 | 16.5 | 8.3 | 67.0 | 23.1 |
| Skia | 1× | 独立视频层 | 60.0 | 120.8 | 16.5 | 8.3–9.5 | 126.6 | 41.5 |
| Skia | 2× | 兼容渲染 | 116.1 | 121.0 | 8.3 | 8.3 | 98.2 | 39.3 |
| Skia | 2× | 直出纹理 | 116.0 | 120.5 | 8.3 | 8.3 | 84.8 | 22.7 |
| Skia | 2× | 独立视频层 | 116.2 | 119.7 | 8.3 | 8.3–9.5 | 149.6 | 41.7 |
| Impeller | 1× | 兼容渲染 | 59.8 | 111.3 | 24.8 | 16.5 | 95.2 | 78.9 |
| Impeller | 1× | 直出纹理 | 60.0 | 114.7 | 24.8 | 16.5 | 87.7 | 74.1 |
| Impeller | 1× | 独立视频层 | 60.0 | 78.8 | 16.5 | 16.5 | 118.0 | 68.3 |
| Impeller | 2× | 兼容渲染 | 108.8 | 111.4 | 16.5 | 16.5 | 119.8 | 83.8 |
| Impeller | 2× | 直出纹理 | 111.7 | 113.9 | 16.5 | 16.5 | 106.6 | 73.6 |
| Impeller | 2× | 独立视频层 | 115.9 | 75.9 | 8.3 | 16.5 | 138.6 | 67.3 |

[逐场测量数据](data/android-surface-output-2026-12-30.json)保留每次的采样时长、实际速度、帧间隔、长间隔次数、应用 CPU、GPU、弹幕密度和原生掉帧。前景指持续绘制弹幕、字幕和控件的实际呈现层，表内 fps 为采样窗口均值。

### 哪些差异值得继续追踪

1. **Skia 下独立层的优势在偶发长帧。** 直出纹理的 2× 视频在两轮分别为 115.28、116.76fps，独立层为 116.00、116.38fps。均值差小于复测波动。所有独立层样本均未观察到超过 25 ms 的视频间隔，Skia 直出纹理四场共 6 次，最长 49.54 ms。持续时间很短，不能由此推断长期卡顿率。
2. **HC 的成本集中在应用侧。** Skia 下独立层相对直出纹理，1× 多用约 0.60 个 CPU 核心，2× 多用约 0.65 个核心，整机 GPU 增加约 18–19 个百分点。第二轮 Skia 1× 的应用主线程、HeapTaskDaemon 和 RenderThread 分别占单核 60.3%、20.9%、19.6%。直出纹理同场主线程和 raster 线程为 18.7%、24.4%。线程归属会随 HC 改变。这给出合成与回收开销的排查方向，尚未定位具体分配点。
3. **Impeller 下视频和弹幕出现明显分离。** 独立层 2× 视频 115.9fps，Flutter FrameTiming 约 93.2fps，前景最终呈现只有 75.9fps。两类纹理的 raster 耗时 P95 约 9.65–10.25 ms，超过 120 Hz 的 8.33 ms 帧预算。1× 平均视频仍接近 60fps，但间隔 P95 已从约 16.5 ms 增至 24.8 ms。
4. **负载一致性。** 18 场均完成，36 次启动和全屏前后截图检查均通过。270 个采样点中音视频均就绪，未采到缓冲，字幕和控件均在，弹幕同时可见 33–36 条。1× 每场调度舍弃 192–199 条，2× 为 468–473 条。每场解码掉帧增量均为 0，mpv 输出掉帧增量为 0–3。纹理匹配率 99.70%–100%，CPU 覆盖率至少 99.93%。36 份场前场后温控快照均为状态 0，无法排除频率变化。

## 怎样读这些数

- **视频**。独立层按 SurfaceFlinger `--latency` 中 `[BBQ] BiliSail codec video` 的实际呈现时间去重。纹理路径只有合成后的图层。在测试包中对 SurfaceTexture 的新时间戳做 [Trace 标记](../../tool/media-kit-patches/android-surface-probe.patch)，按时间匹配同一 raster 线程的 BLAST 缓冲获取事件与已呈现的 Flutter 缓冲。请求时刻与获取事件相差不超过 1 ms，按最后一次纹理变化对实际呈现时刻去重。匹配不足 98% 时不报视频 fps。该值是呈现更新估计，mpv 重绘、相同像素和显示面板扫描仍须光学验证。
- **弹幕**。纹理用 Flutter BLAST 层，HC 用 Activity 层，取 SurfaceFlinger 实际呈现时间。第一轮 Skia 的 HC 宿主没有可用的延迟历史，用 Perfetto FrameTimeline 中 Activity 已呈现帧的结束时间补齐，另两轮直接采集 Activity。显示间隔 P95 越小越好。Flutter FrameTiming 用于对照，不能单独证明上屏。弹幕舍弃计数含轨道拥挤等调度策略，不等于丢失动画帧。前景帧率也不能证明每一条文字都无抖动。
- **CPU**。Perfetto `sched` 按测试应用 UID 累计运行时间，100% 表示占满一个核，排除其他 UID 的系统合成与解码服务。用时钟快照将 trace 时间换算到应用单调时钟，在稳态窗口内截取。
- **GPU**。高通 KGSL `gpubusy` 整机滚动计数，合并相邻重复读数后按总时长加权，约 1 秒粒度，边界可能包含少量预热。受其他进程和动态频率影响，不能据此计算应用功耗或确认硬件叠加、零拷贝。
- **窗口**。每场 14 秒，每 0.65 秒读取一次滚动历史，剔除待呈现值与窗口外样本。首尾覆盖差异见数据文件。120 Hz 是标称刷新率，约 8.26 ms 的实际周期可得到略高于 120 的读数。2× 的 120fps 是目标值，原生掉帧和最终呈现差额不一定相等。

## 环境与复现

- 基线 `c2badbcd`（1.3.4+9）加本次改动，Flutter stable 3.50.2 `7ba05ddf`，media-kit `d4c90bc4`。Android 16 / API 36，2211133C，arm64，横屏 2400 × 1080，120 Hz，Profile AOT。三条路径均为 libmpv、`mediacodec`，设备日志确认 `c2.qti.avc.decoder`。Impeller 确认为 Vulkan，两轮 Skia 使用同一 APK。三轮均未启用 HCPP。
- 同一份 120 秒本地双轨素材。视频为带帧号的合成测试图，10 秒片段重复 12 次，3840 × 2160 H.264 High、8-bit 4:2:0、BT.709、60fps、25.316 Mbps。独立 AAC 静音音轨，48 kHz，播放器音量为零。每媒体秒 20 条弹幕，滚动占 80%，每两秒切换一条字幕。控件持续显示，不走账号和在线取流。
- 各场开播、暂停、定位到 5 秒，采集内嵌画面，调用产品全屏按钮再采集画面。两次检查已知非黑样片中央区域。恢复播放、定位到 15 秒并预热后计时。截图及转场不计入性能窗口。各轮依次为 Skia、Impeller、Skia，轮内顺序见数据文件。
- 本地 Docker 冷构建受外部下载阻塞，复用与仓库配方、补丁相符的 BuildKit 缓存 arm64 libmpv，SHA-256 为 `9e793f7d17d5ee563a4bb37f6cb9212b3d9a1d0bb8a94d236892b0976268c1f8`。三轮相同。未改动仓库的原生资产构建策略。

准备已安装开发包的空闲 Android 10 及以上 arm64 设备、上述双轨文件、ADB、FFmpeg、Python 与 Perfetto trace_processor。在仓库根目录运行，按本机情况替换设备 ID、文件及 trace_processor 的路径。以下用相同文件名生成单轮场景，第二轮增加 `-EnableImpeller`，每次使用新标签。执行完成后脚本自动覆盖恢复普通入口测试版 Release 并校验摘要，样片由操作者按实际路径单独清理。

```powershell
$id = '<device-id>'
$dir = '/sdcard/Android/data/dev.bilisail.bilisail.test/files/surface-phase1'
adb -s $id shell mkdir -p $dir
adb -s $id push surface-video.mp4 surface-audio.m4a "$dir/"
$base = 'file:///storage/emulated/0/Android/data/dev.bilisail.bilisail.test/files/surface-phase1'
$cases = foreach ($name in 'gpu1','direct1','hc1','hc2','direct2','gpu2') {
  @{
    name=$name
    backend='mpv'
    video="$base/surface-video.mp4"
    audio="$base/surface-audio.m4a"
    direct= !$name.StartsWith('gpu')
    surfaceView=$name.StartsWith('hc')
    durationSeconds=120
    seconds=14
    rate=[int]$name.Substring($name.Length-1)
    verifyStartupPixels=$true
  }
}
ConvertTo-Json -InputObject @($cases) | Set-Content surface-cases.json
./tool/test-android-surface.ps1 -DeviceId $id -Label skia_a -ConfigPath surface-cases.json
./tool/test-android-surface.ps1 -DeviceId $id -Label vk_a -ConfigPath surface-cases.json -EnableImpeller
python tool/validation/summarize_android_surface.py build/validation/android-4k60/skia_a build/validation/android-4k60/vk_a --trace-processor 'C:\tools\trace_processor_shell.exe' --output summary.json
```

## 验证范围

- 原始记录保留在本机忽略目录 `build/validation/android-4k60/{skia01,impl01,skia02}`，合成样片保留在 `build/validation/android-surface`。本轮分别构建 Profile 后，复用已校验的 APK 运行 `test-android-4k60.ps1 -UsePreparedApks`，没有完整重跑上方冷构建命令。各轮结束均从设备回读普通入口测试版 Release，SHA-256 为 `b5da9857bf2ed5dd336c1c129f9d8396adc4b351842e257de58d077ebd7d6da1`。恢复原充电常亮配置，移除测试转发和两份设备样片。
- `./tool/check.ps1 -SkipPub` 通过，根应用 7516、bili_api 1255、bili_player 368、bili_danmaku 172、bili_mux 5 项通过。另有 48 项跳过，涉及符号链接权限、原生媒体、封装等环境条件。Python 汇总测试 4 项通过。构建后的清理分支、缺失 GPU 计数器处理和汇总校验调整未另行打包上机。Flutter tester 的本地热重载仅覆盖未绑定的占位组件，Android 性能数据来自实机 Profile 冷启动。

## SurfaceView + HCPP 复测

**HCPP 显著改善 Impeller 下的弹幕前景帧率，视频帧率接近传统 HC，GPU 忙碌率上升。** 现有 Skia 直出纹理的前景更接近 120 Hz，CPU 与 GPU 占用也更低。保留原有默认和用户选择，HCPP 继续限于测试包。

下表只比较同一台手机上的 Impeller Vulkan 独立视频层。各单元格取两场等权均值，差值由未取整数据计算。前景长间隔占比统计相邻两次呈现间隔超过 12.5 ms 的比例，在标称 120 Hz 下相当于跨过 1.5 个刷新周期。

| 合成 | 倍速 | 视频 fps | 弹幕前景 fps | 前景 P95 ms | 前景长间隔占比 | 应用 CPU | 整机 GPU |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: |
| HC | 1× | 60.0 | 78.8 | 16.52 | 51.5% | 118.3% | 68.5% |
| HCPP | 1× | 60.0 | 116.4 | 8.26 | 3.6% | 118.6% | 82.3% |
| HC | 2× | 115.9 | 75.4 | 16.52 | 57.4% | 137.7% | 66.9% |
| HCPP | 2× | 115.8 | 116.4 | 8.26 | 3.7% | 143.5% | 82.3% |

- 1× 和 2× 的前景分别增加 37.6 和 40.9fps，P99 间隔从约 24.8 ms 降至 16.5 ms。HCPP 四场前景为 115.82–116.96fps，Flutter FrameTiming 为 120.06–121.06fps，仍有差距。首轮 HCPP 前景出现 9 次超过 25 ms 的间隔，最长 49.56 ms，反序复测为 0 次。样本不足以认定偶发停顿已消除。
- 2× 时 HCPP 与 HC 视频平均帧率相差不到 0.1fps。所有场次均未观察到超过 25 ms 的视频呈现间隔，每场原生解码掉帧增量为 0，mpv 输出掉帧增量 0–3。采样期间同时可见 33–36 条弹幕，无缓冲采样点。
- 1× 时应用 CPU 基本不变，2× 时增加约 5.9 个百分点。整机 GPU 忙碌率分别增加 13.9、15.4 个百分点。HCPP 同时呈现更多前景帧，不能把这项差值全部归为单帧合成开销。对比上文 Skia 直出纹理的 2× 数据，HCPP 没有显著的视频收益，前景稍慢且资源占用较高。

### 实机验证和测量边界

- [Flutter 官方条件](https://docs.flutter.dev/platform-integration/android/platform-views)为 Android API 34 及以上和 Impeller Vulkan。核对 Profile 清单、Vulkan 启动日志、每次播放的 `isHcppEnabled`、`attached` 与 SurfaceFlinger 父子关系。仅 HCPP 组返回 `hcpp=true`，全部使用 `mediacodec_embed` 和 `c2.qti.avc.decoder`。两类样本均已验证两轨、倍速推进和全屏转场前后的非黑截图。新增六场的内嵌截图均测得视频区域为 1920 × 1080，左侧偏移 240 像素。抽查暂停在 5 秒的全屏截图，视频居中、两侧留黑，字幕、控件及弹幕可见。
- 先在 `hcpp01` 试跑确认图层拓扑。设备同时有两个 `ImpellerSurface`，容器 `[BBQ] Flutter Overlay Surface` 的延迟记录为空。试跑不计入比较。[采集器](../../tool/validation/android_4k60_collector.py)根据[父子关系](../../tool/validation/android_surface_layers.py)找到测试应用视口下 `Flutter Overlay Surface → [BBQ] → ImpellerSurface` 的前景缓冲层。HC 取 Activity 层。二者的视频都取独立的 `[BBQ] BiliSail codec video`。核对相邻两批有效的 SurfaceFlinger 记录有重叠，防止滚动历史截断导致虚假的长间隔。
- 复用上轮 `impl01` 的两场 HC，新增 `hcpp02`（1×、2×）、`hc_repeat`（2×、1×）、`hcpp03`（2×、1×），共八场有效样本。[逐场数据](data/android-hcpp-2026-12-30.json)包含 APK 和素材摘要、实际输出、P99、最长间隔、原生掉帧和 CPU 覆盖率。每场 14 秒，帧率和占用均沿用上文口径。所有场前场后温控状态为 0，不能排除动态调频。
- `hcpp02` 结束恢复时 ADB 短暂超时，随后回读普通入口测试版 Release 的摘要一致。最后一轮恢复后再次确认包身份、版本、摘要及启动状态。未改正式包、用户偏好或主清单。未覆盖日常页面中其他 PlatformView、转场动画、完整手势、长期稳定性及不同 GPU 设备。
- 复现时先运行上文 PowerShell 片段生成 `$cases`，保留其中两条 `surfaceView` 场景，给每条加上 `hcpp=true`。传统 HC 对照使用同一组场景并将 `hcpp` 改为 `false`，构建开关改为 `-EnableImpeller`。下列命令在同一 PowerShell 会话中运行。

```powershell
$hcpp = @($cases | Where-Object { $_.surfaceView } | ForEach-Object {
  $case = $_.Clone()
  $case.hcpp = $true
  $case.name = $case.name.Replace('hc', 'hcpp')
  $case
})
ConvertTo-Json -InputObject $hcpp | Set-Content hcpp-cases.json
./tool/test-android-surface.ps1 -DeviceId $id -Label hcpp_a -ConfigPath hcpp-cases.json -EnableHcpp
python tool/validation/summarize_android_surface.py build/validation/android-4k60/hcpp_a --trace-processor 'C:\tools\trace_processor_shell.exe' --output hcpp-summary.json
```

## 后续决策

保留 Skia 与现有两种纹理输出。已知兼容的 SDR 硬解场景优先评估现有直出纹理，维持用户选择。[Flutter 的 Impeller 文档](https://docs.flutter.dev/perf/impeller)与本次启动日志均提示需要关注渲染器迁移。若后续必须迁移到 Impeller，独立视频层优先考虑 HCPP。投入产品适配前，先在另一种 GPU 上复测前景合成成本，验证旋转、退出、反复换源，以及不满足 HCPP 条件时的回退。

本次只覆盖一台设备的短时横屏负载。未验完整手势和样式一致性、动态尺寸、裁剪缩放、小窗、后台、长时温升、实际功耗、物理音画同步、截图导出、直播、HDR／杜比、软件解码及其他机型。探针未提供这些功能的产品回退，不满足全面替换条件。
