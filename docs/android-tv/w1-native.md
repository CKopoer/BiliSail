# W1 · 原生构建与开发安装记录

2026-12-12，源码基线 `438ace63`，Windows x64，Flutter stable `7ba05ddf9b7af365a5d690bd7c42718d74a17a75`，应用 `1.3.3+1`，版本码 13301，minSdk 24，targetSdk 36。仅使用 `dev.bilisail.bilisail.test`（BiliSail 测试版），普通入口为 `lib/main.dart`。本地开发证书 SHA-256 为 `1a69fd8175656b4c091bea4dda3f30772901280f193a4c774c1412679ca30d1b`。

## B03、B04

| 开发 Release APK | ABI | SHA-256 |
| --- | --- | --- |
| BiliSail-test-armv7-release.apk | armeabi-v7a | `33cbc32206de91cfb501973e0485b11bdfb87210e06526eecc42e1907c437191` |
| BiliSail-test-arm64-release.apk | arm64-v8a | `371a57caba237be2badae437267c659beb31d0e3f743cda6dd126f2965c689aa` |
| BiliSail-test-x64-release.apk | x86_64，仅本地 | `0dd039207f71b96a4b00f63d2808a4999830801dc2caadb0b743f1185ea9500b` |

- 三个目标均使用[同一映射](../../tool/android-targets.json)。mpv 使用固定的 Predidit 构建提交、NDK r30 和仓库的三个补丁。Docker 内部下载 mbedtls 时发生 TLS 断连，本轮在本机预取源码，核对 11 个依赖的提交及子模块后，在原镜像内编译。仅本地 Gradle 初始化脚本复用本轮构建结果，核对源码归档、配方、补丁和各 ABI 成品哈希。未改证书校验或锁定版本，默认联网冷构建仍需复验。
- [整包检查](../../tool/verify-android-apk.py)调用 aapt、zipalign 与 NDK 28.2.13676358 的 llvm-readelf。逐个检查 8 个库的 ELF 头、LOAD、动态符号、DT_NEEDED 和重定位读取，按每个库自己的依赖闭包对照 NDK sysroot，检查关键运行时入口。开发入口另用 apksigner 校验证书。ARM32、ARM64 的打包 mpv 和 mux 与自编文件 SHA-256 一致，所有 LOAD 至少 16 KiB 对齐。没有 16 KiB 系统运行结果。
- 三份 Release 的 API 28 依赖与强引用均能解析。API 24–27 的 mpv 均缺少 `vkGetPhysicalDeviceProperties2` 和 `vkGetPhysicalDeviceQueueFamilyProperties2`，保留启动风险。静态解析无法覆盖厂商固件、动态查询、编解码器和真实设备的加载时机。
- [mux 切换测试](../../packages/bili_mux/tool/test-android-staging.ps1)覆盖 ARM64 → ARMv7 → ARM64、缺库、错误 ELF 和开发专用目标。Windows x64 使用本轮 DLL 与 ffprobe 9.0.2 完成 19 项原生回归，另用 2 GiB 和 4 GiB 以上偏移的稀疏文件验证 MP4、MKV 的音视频包与最终进度。Android 编译检查指针宽度、64 位文件偏移和大文件进度，未在 ARM 设备上处理大文件。
- `tool/check.ps1 -SkipPub` 在 W1 开发期间通过。根应用通过 6572 项、跳过 14 项，四个包分别通过 1131、312、168、19 项，播放器另跳过 9 项。后续新增或调整的目标、缓存、打包与设备脚本另行定向复测。

## B05

2026-12-12 补测。固定 Flutter 引擎 `243fd893673d44defeb76ee3f6d310a5f386b419` 的 Android Debug 归档中，只有 `arm64-v8a` 包含 `libVkLayer_khronos_validation.so`。[整包检查](../../tool/verify-android-apk.py)按 ABI 检查该库，[离线回归](../../tool/test_android_apk.py)覆盖三个 ABI 的缺失或多余文件。Profile 和 Release 的校验规则不变。

临时 Google Android TV API 36 x86_64 虚拟机按 Release → Debug → Release 覆盖安装同一测试包。Debug 包通过原生检查、启动和 Flutter 热重启。ARM 的 Debug 库清单已核对 SDK 归档，未在 ARM 设备上运行。

[开发入口离线回归](../../tool/test-android-development.ps1)覆盖三种开发模式、三种 ABI、版本与证书不匹配、设备 API 和 ABI 拒绝、安装失败保留原应用。模拟安装结果只验证脚本执行路径。

Android TV 虚拟机 `BiliSail_TV_1080p_API_36` 使用 `system-images;android-36;android-tv;x86_64` 修订版 4，1920×1080、320 dpi、2 GB，4 KiB 内存页，系统报告 `x86_64,arm64-v8a`。模拟器 36.1.9 使用主机图形加速并关闭模拟 Vulkan，启动到电视桌面。系统同时声明 Leanback 和触屏。这里只运行原生 x86_64 测试包，不将翻译执行视作 ARM 验收。

在上述模拟器上运行一次 `tool/test-android-video-startup.ps1 -Target android-x64 -DeviceId emulator-5572 -SkipMuxBuild`。Profile 报告指针 8 字节，自动解码选中 MediaCodec，软件解码关闭硬解，两者分别验证暂停打开和直接播放。四组都读到音频和三帧彩条，未出现未初始化画面闪回。模拟图形驱动记录了 EGL 参数错误，未阻断画面和后续用例。准备期间取消、播放器释放、临时数据库关闭后重开均通过。MP4 输出 479421 字节，MKV 输出 476911 字节。完整结果位于本机 `build/validation/android-video-startup-x64/results.json`。测试后已用 `adb install -r` 恢复普通入口，复核运行包为 x86_64、13301、不可调试，电源配置恢复到原值。

ARM32 盒子、ARM64 电视和低版本手机均未连接。两种 ARM 环境的真实冷启、数据库、分轨播放、封装、进程退出和带旧数据的覆盖升级仍待验证。没有真实账号读写、远端 CI、正式签名或发布。
