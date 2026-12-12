# 01 · Android 平台与双架构构建

[返回总览](README.md) · [下一章](02-navigation.md)

## 基线与风险

| 层次 | 已知情况 | 工程判断 |
| --- | --- | --- |
| 发布包 | 前次调研按区间读取 [v1.3.2+9 APK](https://github.com/CKopoer/BiliSail/releases/download/v1.3.2%2B9/BiliSail-1.3.2%2B9-android-arm64.apk) 的目录、清单、库头和部分符号。版本码 13209，只有 ARM64，8 个库满足 16 KB 静态对齐 | 未核对当时整包摘要和签名，也未在电视上运行。每次发版都需复验 |
| Flutter | [固定提交](../../.flutter-version)采用 Flutter 3.50 系列，[官方支持](https://docs.flutter.dev/reference/supported-platforms)包含 API 24 起的 Arm32／Arm64 | 不降级 Flutter 或降低 targetSdk。手机现有 [Gradle 配置](../../android/app/build.gradle.kts) 保持不变 |
| 播放器 | [锁文件](../../pubspec.lock)中的 media_kit 和 media_kit_video 同为 CKopoer 提交 `679e6c07ae560a1cafde48f1a671de99b29d3891`。Android 会替换打包的 mpv | [Gradle 补丁](../../android/patches/media_kit/android-audio.gradle)和 [Docker 配方](../../android/native/mpv/Dockerfile)已有 ARMv7 路径，尚需真正编译、装包并验证 |
| 下限 | [上游脚本](https://github.com/Predidit/libmpv-android-video-build/blob/0443048272a511d7a990a2a3d5ca6bbaf55a869a/buildscripts/build.sh)使用 API 26。前次检查发现 ARM64 mpv 强引用 `vkGetPhysicalDeviceProperties2`、`vkGetPhysicalDeviceQueueFamilyProperties2`，两者由 [AOSP](https://android.googlesource.com/platform/frameworks/native/+/6fe2befa82/vulkan/libvulkan/libvulkan.map.txt#201) 标为 API 28 引入 | [插件注册阶段](https://github.com/CKopoer/media-kit/blob/679e6c07ae560a1cafde48f1a671de99b29d3891/media_kit/android/src/main/java/com/alexmercerind/media_kit/MediaKitPlugin.java#L9-L10)就加载库，缺符号时可能在 Dart 首屏前失败。尚无具体电视的崩溃证据 |

电视验收覆盖 API 28、29–31 和较新系统。API 28 需重点验证低内存及旧解码器，API 29 起才走项目自定义 HDR／杜比原生桥。即使 Android 版本新，固件也可能只开放 32 位应用，例如 [Google TV Streamer 首发固件](https://www.androidauthority.com/google-tv-streamer-android-14-for-tvs-3469245/)。国内机型缺少可靠的版本占比，设备抽样按 API、ABI、内存与厂商固件交叉选择。

共用 APK 在安装时无法给手机和电视分别设置最低 API。电视支持说明写明 Android 9 起，同步公开 7.x／8.x 的已有启动风险。优先排查引入符号的静态库，按 [NDK 新接口兼容指南](https://developer.android.com/ndk/guides/using-newer-apis)评估运行时查询、受保护的弱引用或兼容构建。保留新设备原生能力，禁止全局关闭硬解或仅在 Dart 层捕获。若需要扩大到 API 24–27，须验证两个 ABI 的完整符号集和冷启动，另行记录结论。

## B01 · 让电视桌面找到应用

1. 在 [清单](../../android/app/src/main/AndroidManifest.xml) 中，给现有 `MainActivity` 单独添加 `MAIN + LEANBACK_LAUNCHER` 意图过滤器。普通 `LAUNCHER` 继续放在当前两个手机图标别名上。电视入口不依赖哪个别名启用，不新建第二个 FlutterEngine。
2. 声明 `android.software.leanback`、`android.hardware.touchscreen`、`android.hardware.faketouch`、`android.hardware.wifi` 均为 `required=false`。检查所有插件合并的硬件要求，尤其是组播权限推断的 Wi-Fi。网线设备可直接浏览、播放和投屏。
3. 复用自有品牌素材，新增含名称的 320×180 横幅与至少 160×160 的 xhdpi 图标，区分正式／测试身份。检查 [AppIconHandler](../../android/app/src/main/kotlin/dev/bilisail/bilisail/AppIconHandler.kt) 切换前后，手机只有一个图标，电视入口不消失。横屏策略只影响电视界面。
4. 电视桌面冷启、应用内返回后重开、已有进程再次点图标、从系统媒体卡片重入，均验证只有一个工作区和一个应有的播放源。标准桌面与混合显示两种类别的厂商桌面分别检查重复入口。

参考 [Android TV 启动入口](https://developer.android.com/training/tv/get-started/create)及[硬件能力声明](https://developer.android.com/training/tv/get-started/hardware)。

## B02 · 设备识别与切换

在 [MainActivity](../../android/app/src/main/kotlin/dev/bilisail/bilisail/MainActivity.kt) 注册只读设备能力适配器，返回 `FEATURE_LEANBACK`、`UI_MODE_TYPE_TELEVISION`、是否有触屏、`isLowRamDevice`、API 和受支持 ABI。只读取完成适配所需信息，不采集序列号。原生回调随 Activity 解绑，重建后重新附着，配置变更只更新已变化的值。

| 已保存模式 | 设备信号 | 生效方式 |
| --- | --- | --- |
| 自动 | Leanback 或电视 UI 模式 | 首帧即用电视布局 |
| 自动 | 无电视标志、无触屏 | 显示可用方向键操作的模式选择。默认焦点放在电视模式，允许保留普通布局 |
| 自动 | 其余设备或探测失败 | 保留 Android 自适应布局。首次收到方向键且根页没有可操作焦点时，提供“切换电视模式”入口 |
| 电视／普通 | 任意 | 遵从手动选择。两种模式都保留可聚焦的设置入口及“恢复自动” |

设备识别和界面偏好分开。平板分屏、接键盘、投屏和旋转不独立触发电视模式。真实电视上的系统功能限制仍按平台能力判断。读取偏好与设备探测一起纳入现有初始化，超时或缺插件按表退回。用户已手动选择后，迟到的探测结果不得覆盖选择。切换模式复用原工作区及播放器，详见[设置迁移](06-settings-performance.md)。

## B03 · 双架构构建契约

仓库内部使用 `android-armv7`，传给 Flutter 时转换为 `android-arm`。沿用现有 ARM64 目标名。[目标配置](../../tool/android-targets.json)由开发脚本、mpv、mux、SQLite 和[整包检查](../../tool/verify-android-apk.py)读取。

| 项目 | ARM32 | ARM64 |
| --- | --- | --- |
| 仓库目标 | `android-armv7` | `android-arm64` |
| Flutter 目标 | `android-arm` | `android-arm64` |
| APK 下的 lib 子目录 | `armeabi-v7a` | `arm64-v8a` |
| mpv 构建架构 | `armv7l` | `arm64` |
| mux Clang 目标 | `armv7a-linux-androideabi24` | `aarch64-linux-android24` |
| ELF 类别与机器号 | ELF32、EM_ARM 40 | ELF64、EM_AARCH64 183 |
| SQLite 资产 | `libsqlite3.arm.android.so` | `libsqlite3.arm64.android.so` |
| Release 文件后缀 | `-android-armv7.apk` | `-android-arm64.apk` |

每个 CI 作业只构建一个目标，调用现有封装脚本，内部按目标传 `--target-platform` 和 `--split-per-abi`。不要把 `android-armv7` 直接传给 Flutter。APK 必须只含目标 ABI。以最终 Release 包检查 `libapp`、`libflutter`、`libmpv`、事件循环、JNI 辅助库、Dart JNI、SQLite 与 `libbili_mux`，依赖变更时同步修订清单。校验实际库头和依赖闭包，不能只检查文件夹名称。参见 [Android ABI](https://developer.android.com/ndk/guides/abis)。

## B04 · 原生构建和产物检查

| 修改点 | 实施要求 | 反例测试 |
| --- | --- | --- |
| [mux 脚本](../../packages/bili_mux/tool/build.sh)、[调用入口](../../tool/build-download-mux.ps1) | 新增 ARMv7 的 FFmpeg `--arch=arm` 与工具链映射，分别生成 `native/prebuilt/<目标>`。保持 NDK 28.2.13676358、固定 FFmpeg 源码摘要、LGPL 材料、ABI 2、流复制及隔离符号 | 用错误架构归档构建必须失败，检查 32 位指针、64 位文件偏移和大文件进度 |
| [mux Gradle](../../packages/bili_mux/android/build.gradle) | 按请求架构逐项预检并复制，输出目录按构建变体和 ABI 隔离。同步或清理本任务的旧 staging，禁止残留上次构建的库 | ARM64 → ARM32 → ARM64 连续构建，无需删除用户缓存。任一目标缺库不可静默发布分轨版 |
| [mux 缓存](../../tool/mux-cache.ps1)、[CI 缓存](../../tool/ci-mux-cache.ps1)、[缓存策略](../../tool/ci-cache-policy.cjs) | 当前 ELF 检查固定 class 2，且非 x64 默认 183。改为显式类别与机器号映射，精确校验目标、工具链、源摘要、许可和缓存键 | 拒绝 ELF64 冒充 ARM32、坏摘要、缺少来源文件、错目标回退 |
| [SQLite 预取](../../tool/prepare-sqlite-assets.py)与 mpv 补丁 | 增加 ARM32 资产映射，复核锁定包摘要。验证自编 mpv 在正确的 staging 覆盖预置库，检查 ARMv7 的事件回调和 FFI 句柄无截断 | 冷缓存、热缓存均能重建，运行真实 SQLite 读写和播放器创建／释放 |

对最终产物执行 `aapt dump badging`、`aapt dump xmltree`、`apksigner verify --print-certs`、`zipalign -c -P 16 -v 4`。解包后用 `llvm-readelf -h -l -d -r --dyn-syms -W` 检查架构、LOAD 对齐、依赖、强引用和重定位。对照对应 ABI 的 NDK 符号表检查 API 28 及声称支持的更低版本。按 [16 KB 页面指南](https://developer.android.com/guide/practices/page-sizes)验证 ARM64 分包及 16 KB 环境实际启动。ARM32 另验真实 32 位运行环境。

## B05 · 开发安装与升级

[开发入口](../../tool/build-android-development.ps1)和[身份检查](../../tool/android-development.ps1)默认 ARM64 Release。`-Target android-armv7` 选择 ARM32，`-Target android-x64` 仅用于本地模拟器，三者分别保存到 `build/development/<目标>/`。安装前读取 `ro.build.version.sdk`、`ro.product.cpu.abilist`、可用时的页大小，拒绝低于 minSdk 或 ABI 不符的包，API 24–27 提示已知启动风险。跨架构沿用同一开发证书。

本地电视验证可用 Android SDK 的 `system-images;android-36;android-tv;x86_64` 与 `tv_1080p` 设备配置。使用 `adb devices -l` 确认本次虚拟机编号。以下示例只针对指定测试虚拟机。

```powershell
./tool/build-android-development.ps1 -Target android-x64 -Install -DeviceId emulator-5572
./tool/test-android-video-startup.ps1 -Target android-x64 -DeviceId emulator-5572
```

[启动测试](../../tool/test-android-video-startup.ps1)先保存普通 Release，再运行同架构 Profile 入口。它使用回环地址的合成分轨、独立临时 SQLite 文件和临时封装目录，断言指针宽度、可见视频帧、音频解码、取消与释放、数据库重开、MP4 和 MKV 输出，最后覆盖恢复普通测试版。结果保存在 `build/validation/android-video-startup[-armv7|-x64]/results.json`。虚拟设备音频解码和画面输出无法验证扬声器、HDMI 路由或实体电视解码器。

开发包所有模式沿用 `dev.bilisail.bilisail.test`、BiliSail 测试版及同一开发签名。默认 Release，普通入口 `lib/main.dart`，构建不传 `--no-pub`。核对名称、包名、版本、证书、ABI 及 Release 不可调试后才执行 `adb install -r`。安装失败保留原应用。集成测试按项目约定使用 `--keep-app-running` 和普通入口恢复流程。升级验收覆盖 SQLite、凭据、下载断点、离线文件和设置。正式包名 `dev.bilisail.bilisail` 不用于开发测试。

## B06 · 发布流水线

2026-12-12 已接入两个 ARM 构建目标。每次按需补建时只选一个 Android 任务写共享 Gradle 缓存，每个 ABI 单独校验和缓存原生组件。发布任务汇总后执行[最终 APK 校验](../../tool/verify-android-release.ps1)，包括复用的产物。校验包名、签名证书、调试标记、版本、依赖闭包与 ELF 架构。测试包、直接调用 Gradle 的非开发 x64 目标均不可用于发布。见[本地验证与远端待测项](w10-distribution.md)。

同步更新 [构建矩阵](../../tool/ci-build-plan.ps1)、[CI](../../.github/workflows/ci.yml)、[构建脚本](../../tool/build-release.ps1)、[发布](../../.github/workflows/release.yml)、[产物复用](../../tool/release-ci-reuse.cjs)和[下载表生成器](../../tool/update-readme-downloads.cjs)。检查所有只判断 `android-arm64` 的分支，包括 NDK 安装、签名环境、预览包身份、缓存和证书检查。两个目标均沿用[紧凑版本码](../../tool/android-version.ps1)，不叠加 ABI 偏移。发布元数据记录目标、版本、源码提交、签名类型和 SHA-256。禁止将同名错架构、错误提交或开发签名包复用为正式产物。

下载说明用“系统支持的 ABI”指导选包，保留既有 ARM64 链接模式。双架构任一缺失时，不对外标记完整电视支持。沿用[既有发布流程](../validation/ci-cd.md)，方案本身不触发构建或发布。
