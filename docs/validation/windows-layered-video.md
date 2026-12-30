# Windows 独立视频层

## 路径与回退

三档都由同一个 media_kit / mpv 选择解码器、驱动时钟和音轨，保留 Flutter 原来的前景、输入和弹幕组透明度。独立层仍由桌面合成器合成。是否能使用 MPO、显示器实际扫描了多少帧需另行测量。

| 探针档位 | SDR 输出 | 验收条件 |
| --- | --- | --- |
| A · `compatible` | media_kit D3D11 纹理 | 诊断没有独立层 |
| B · `layeredGpu` | gpu-next、8 位 RGB 交换链、DirectComposition | 已放置、提交了首帧、sRGB，未使用 Video Processor |
| C · `layered` | D3D11VA NV12 / P010 帧经 Video Processor 直接写入 B 的交换链 | 每段计时期间 `directVideo` 为真，实际成功的 `VideoProcessorBlt` 与 DXGI 提交计数同步增长 |

[原生通道](../../windows/runner/hdr_video.cpp)按 Flutter 视图复用下层窗口，按播放目标和当前挂载者确定位置，保留现有窗口显隐、最小化与虚拟桌面逻辑。首帧按未绕过颜色处理的 gpu-next 帧协商，检查实际交换链格式、DXGI 色彩空间和提交计数。音频推进不能替代视频检查。

[mpv 补丁](../../windows/native/layered/processor.patch)在 gpu-next 的帧队列和 Present 之间调用[可选接口](../../windows/native/layered/processor.h)。接口只在当前 VO 线程内借用纹理与解码数组切片，调用成功时推进原队列，失败时原渲染器继续渲染同一帧。仅接收 BT.709 SDR、有限范围、逐行方像素、无旋转裁剪、无 ICC / 胶片颗粒 / Dolby Vision 的 D3D11 帧。HDR10、HLG、Dolby Vision 保留[原始 GPU 和系统 HDR 策略](windows-android-native-hdr.md)，不将 RPU 送入 SDR 处理器。增强滤镜交回原纹理。普通 SDK 没有这个接口，自动使用 B。

[处理器](../../windows/runner/video_processor.cpp)验证解码和显示设备身份、输入输出格式及颜色空间转换能力，用实际可见矩形排除对齐填充，关闭自动画质增强。同一 D3D11 设备后续注册一律回退。有效画幅、格式改变或调用失败后该处理器不再尝试。早期压力夹具复用设备、重建处理器切换 NV12 / P010 时，本机 NVIDIA 617.42 曾记录驱动事件 153 和 `DXGI_ERROR_DEVICE_HUNG`。当前测试按 VO 使用不同设备，额外断言拒绝重复注册，不重放已知故障。此保护不保证其他 GPU 没有驱动问题。

## 构建

[SDK 工作流](../../.github/workflows/windows-layered.yml)复用[原生来源和许可](../../windows/native/PREDIDIT_SOURCE.md)。CI 在同一次运行中传递各架构 SDK；本地普通构建若要启用 C，先从受信任运行取回对应架构的工件。以下以已下载到 `build/validation/layered-sdk` 的 x64 工件为例。将摘要与该次工作流的构建日志核对。校验脚本不会改写 Pub 或 Dart Native Assets 缓存。

```powershell
$sdk = (Resolve-Path build/validation/layered-sdk/mpv-dev-windows-x64.zip).Path
$env:BILISAIL_WINDOWS_LAYERED_SDK = $sdk
$env:BILISAIL_WINDOWS_LAYERED_SHA256 = (Get-Content -Raw "$sdk.sha256").Trim()
./tool/build-download-mux.ps1 -Target windows-x64
flutter build windows --profile --target tool/validation/windows_layered_probe.dart
./tool/test-windows-video-processor.ps1
./tool/test-windows-layered.ps1 -Label uhd60 -Uhd
python tool/validation/windows_layered_summary.py uhd60
./tool/test-windows-layered.ps1 -Label main10 -P010 -Modes layered
python tool/validation/windows_layered_summary.py main10 layered
```

普通应用使用 `flutter build windows --release` 或原发行脚本，继承相同两个环境变量。在未设置这两个变量的新终端执行普通构建可恢复基础 SDK。比较时三档必须使用同一 DLL 和同一份样本。

## 采样与边界

[本地脚本](../../tool/test-windows-layered.ps1)通过 FFmpeg 生成 BT.709 测试图和静音 AAC，ffprobe 分别核对流及首帧颜色标签。默认 1080p60 H.264。`-Uhd` 使用 2160p60 并在测量阶段全屏。`-P010` 使用 10 位 HEVC。运行期间保持测试窗口可见。只在属于该进程的六个图表点读取桌面像素，检查原画白色、半透明黑、实色蓝、右边、底边和中灰。首帧、播放预热结束、分离窗和回到主窗均要求每通道偏差不超过 12/255。屏幕被遮挡、颜色不符、丢失分层或测量中回退都会使该组失败。未修改系统 HDR。

[Profile 探针](../../tool/validation/windows_layered_probe.dart)分别采样无弹幕和每秒 20 条合成弹幕，透明度 0.8，每段预热 3 秒后采样 10 秒。中间覆盖暂停定位、导出截图、分离窗和回到主窗。直出档还通过真实分轨切换 320 / 160 宽度、HDR10、HLG、Profile 8.4 和 SDR，最终确认原生目标全部释放。[汇总器](../../tool/validation/windows_layered_summary.py)只统计阶段内部的进程 GPU Engine 和 CPU 时间，CPU 按占单核百分比计。显卡频率可能变化，进程引擎占用不含 DWM 或全机功耗。没有 Flutter 前景帧时，raster P95 无样本。DXGI 最后提交序号和显示统计不能解释为逐帧扫描证据。

## 2026-12-30 本机记录

Windows 11 Pro 26300 x64，BIOSTAR B650MP-E PRO、Ryzen 7 7700（8 核 16 线程）、RTX 4070 Ti SUPER 617.42、1920×1080 165 Hz、缩放 100%、系统 HDR 关闭。Flutter 3.50.2 Profile，使用[验证构建](https://github.com/CKopoer/BiliSail/actions/runs/52706050286)的 x64 SDK，`libmpv-2.dll` SHA-256 为 `d5b8e4e1b27508eec4a976ba48afbef2fc3b003efd7548da81333e8882b757da`。在增量安装测试中，切回锁定 SDK 恢复了原 DLL 摘要，专属摘要和补丁均已移除，再切回测试 SDK 后核对通过。

用同一 DLL 运行 Debug 分轨切画质和 Profile 5 的 SDR 参考色测试。切画质双轨更新并复用播放器，自动硬解和软件解码的参考图 MAE 分别为 10.214、10.208，回到 SDR 后恢复 D3D11VA。独立 IEC 61937 载波回读使用 14.016 秒本地 DD+ JOC，438 个 burst，1,121,280 字节逐位一致。没有验证 HDR 显示器、接收端 Atmos 指示、实际扬声器音质、Windows ARM64 设备或不同显卡驱动。

[资源释放回归](../../tool/test-windows-video-dispose.ps1)的两个 Debug 用例通过。兼容路径在暂停和播放时调整布局都保留同一纹理，检查了 320、228 两种宽度的实际像素。预览前读在推进及定位后保持约 4.3–5.0 秒，晋升正式播放后增至 16.1 秒。[处理器硬件测试](../../windows/tests/video_processor_test.cpp)分别通过 NV12 和 P010 解码数组第二切片、1088 行对齐的 1080 行有效画面、黑红白色块、非法切片及重复注册拒绝。保护生效后本次测量与回归期间未再记录相同驱动故障。[系统 HDR 模拟测试](../../tool/test-windows-hdr-display.ps1)和基础 SDK 资产检查也通过。

### 4K60 同片全屏对照

30 秒 H.264、3840×2160 60 fps、116.45 Mbps、BT.709 有限范围，文件 SHA-256 为 `f22984c2524aea3f2baac9bc4242deecc19224999514653d307b9684e76a997e`。每档各运行一次，采样区间各有 6–7 组进程计数。三档的解码分辨率和物理显示区域相同，A 走既有按视口限幅的 1856×1044 纹理，B/C 交出 3840×2160 的交换链让 DWM 缩放。这个对照包含不同的中间处理分辨率。

[计数器脚本](../../tool/validation/windows_gpu_engine_probe.ps1)按启动时间和进程 ID 筛选 Windows GPU Engine，按时间戳汇总同类型引擎占用后取平均值。只选测量段起点后满一秒至末尾的记录，减少预热影响。单核 CPU 占用为这些记录首尾的进程累计 CPU 时间差除以墙钟时间差。初轮回插后立即全屏，采色器读到错误位置，整轮排除。加入 600 ms 静止交接时间后重新测量。

| 场景 | CPU 单核 % | 3D % | 解码 % | Copy % | Flutter 帧数 | raster P95 ms | DXGI 提交/秒 | 硬件 blit/秒 |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| A 纯视频 | 20.13 | 3.787 | 46.51 | 0.039 | 0 | — | — | — |
| B 纯视频 | 17.30 | 7.920 | 50.65 | 0.006 | 1 | 0.261 | 59.96 | 0 |
| C 纯视频 | 9.75 | 0.234 | 49.37 | 0.007 | 0 | — | 59.98 | 59.98 |
| A 弹幕 | 33.11 | 5.030 | 49.09 | 0.234 | 1668 | 1.420 | — | — |
| B 弹幕 | 31.82 | 9.521 | 59.25 | 0.109 | 1659 | 1.257 | 59.98 | 0 |
| C 弹幕 | 41.74 | 2.354 | 58.66 | 0.111 | 1653 | 1.226 | 59.96 | 59.96 |

三档使用 D3D11VA、WASAPI 和音频时钟。所有测量段 mpv 解码和输出掉帧增量均为 0，播放推进比 0.999–1.000。弹幕平均可见条数依次为 117.7、117.4、117.5。B 和 C 的 DXGI 显示序号每段前进 601，C 实际输入 NV12。各档从调用打开到收到首帧就绪分别为 301、701、1005 ms，含初始化和协商。六点颜色读数在四个阶段通过，中灰的绿色通道相差 1/255。这里只覆盖色块和边界，无法证明任意内容逐像素一致。

C 纯视频降低了单核 CPU 和 3D 引擎占用，弹幕场景的单核 CPU 却比 A 多 8.63 个百分点。B 的 3D 引擎占用高于 A。驱动未单列 Video Processing 引擎，三档 GPU 核心平均频率约为 1558/1708/1665 MHz 和 1666/2240/2273 MHz，不能据此推断整卡开销下降。Flutter 帧数是 Dart 收到的帧时序样本，静态前景的 0 或 1 个样本不足以比较开销。结论只适用于这组单次样本，继续保留兼容默认值。

### 反序复测

在上述命令中给分层测试脚本传入新标签并加 `-Uhd -Modes layered,layeredGpu,compatible`，按 C、B、A 顺序测试。样片、DLL 摘要、显示设置和每段 10 秒的测量口径与上轮一致。当前主窗恢复为 420×815，原探针按宽 960 的视口计算窗口色块，部分取样点超出客户区，进入全屏时又读到了不同位置的颜色。剔除采色失败的整轮记录。更新探针后按实际客户区、设备缩放和 16∶9 限幅计算六点，暂停阶段收到完整采色确认后才切换窗口。色差阈值没有变化。

| 指标 | A 兼容纹理 | B 独立 GPU 层 | C 独立层与处理器 |
| --- | ---: | ---: | ---: |
| 纯视频单核 CPU | 23.82% | 6.96% | 13.44% |
| 纯视频 3D | 3.715% | 7.891% | 0.163% |
| 弹幕单核 CPU | 28.53% | 29.79% | 31.53% |
| 弹幕 3D | 5.830% | 9.953% | 2.152% |
| 弹幕 raster P95 | 1.312 ms | 1.114 ms | 1.149 ms |
| 首帧就绪 | 300 ms | 849 ms | 1,039 ms |

复测的全屏纹理中间尺寸为 1920×1080，B 和 C 仍为 3840×2160。六段均无新增解码和输出掉帧。C 的硬件转换与 DXGI 提交速率均为 59.98 次/秒，四个阶段的六点采色均通过。两轮 C 相对各自 A 的纯视频 CPU 降幅为 51.6% 和 43.6%，弹幕 CPU 增幅为 26.1% 和 10.5%，弹幕 raster P95 降低 13.7% 和 12.4%。两次采样的窗口初始尺寸和纹理尺寸有差异，不合并求平均，也不能据此认定 B、C 哪种路径始终更快。

在独立层补齐黑边后，使用同一文件对 C 单独复验，窄窗、全屏、分离窗及返回主窗的六点检查均通过。纯视频、弹幕两段分别为 59.98 和 60.07 次硬件转换/秒，均无新增解码或输出掉帧。此轮没有重跑基准，不纳入性能比较。

### 1080p60 P010 与切源

另用 13.54 Mbps HEVC Main 10、BT.709 有限范围的 SDR 文件单测 C，画面区域为 960×540。首帧就绪 741 ms。纯视频和弹幕的 P010 硬件 blit 与 DXGI 提交速率分别为 59.99、59.96 次/秒，两段掉帧增量均为 0，单核 CPU 10.29%、27.51%，3D 0.504%、2.697%。四个阶段的六点颜色均通过。该组只验证 10 位 SDR 输入能进入硬件处理器，目标为 8 位 sRGB，未测 10 位 HDR 直出。

两组 C 均在暂停定位后导出了截图，分离窗与主窗间切换成功。随后分轨切换 320→160，BT.601 走独立层 GPU，HDR10、HLG 和 Dolby Vision Profile 8.4 在本机 SDR 桌面走原兼容路径，回到 320 恢复独立层。销毁后原生目标数为 0。测量后追加了对 DirectComposition 提交失败的状态校验，成功路径保持一致。
