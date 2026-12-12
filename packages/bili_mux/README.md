# bili_mux

下载完成后的本地 MP4 / MKV 流复制组件，与 `bili_player` 的 libmpv/FFmpeg 隔离。
组件构建目标为 Windows x64／ARM64、Android ARM64／ARMv7、macOS arm64／Intel x64、iOS arm64 和 Linux x64；Linux 同时用于 CI 原生回归。新增 iOS／Linux 应用包的首次远端构建及设备验收见[平台记录](../../docs/validation/ios-linux.md)，Intel macOS 构建状态见 [CI/CD](../../docs/validation/ci-cd.md#macos-dmg-安装)。

## 原生来源与构建

- FFmpeg 固定 tag [`n9.0.2`](https://github.com/FFmpeg/FFmpeg/tree/n9.0.2)。
- [源码归档](https://codeload.github.com/FFmpeg/FFmpeg/tar.gz/refs/tags/n9.0.2) SHA-256：`6e374ed621e48faa40639307dff48ba6fe574a509977956d2cce9669b7cc27e9`。
- [构建脚本](tool/build.sh)只启用 MOV/MP4 / Matroska 读取、MP4 / Matroska 写入、本地文件协议和必要的码流解析；无编码器、解码器、网络、滤镜或外部编解码库。自动依赖以 `configure.log` 为准。
- 构建报告 LGPL 2.1 or later，原文见 [LICENSE-FFmpeg.txt](LICENSE-FFmpeg.txt)。原生包装代码为本项目独立实现，没有复制上游 `remuxing.c`；封装 API 的职责参考[官方示例](https://ffmpeg.org/doxygen/trunk/remuxing_8c-example.html)。
- 手写 ABI 2 绑定对应 [bili_mux.h](native/bili_mux.h)，不使用生成器，也不对外暴露 FFmpeg 结构体。仅导出 `bili_mux_*`，其他符号隐藏，Android/Linux 额外采用本库内部符号绑定。

在仓库根目录执行，下列命令仅构建组件；首次下载约 17 MB 的源码归档，缓存于 `build/download_mux`。生成的 `native/prebuilt` 不提交 Git。修改包装代码后也需重新执行。

CI 通过[组合 Action](../../.github/actions/restore-mux/action.yml)按原生源码、构建脚本、目标和工具链身份精确恢复最终组件；不回退其他键。非 Windows 使用实际编译器／SDK；Windows 使用[固定工具链清单](../../tool/windows-mux-toolchains.json)、runner image 和编译 flags，未命中才安装 MSYS2，实际包版本匹配清单才保存快照。包版本漂移继续源码构建，但不缓存到旧身份；清单更新须审阅对应工具链。Windows 快照和源码分发包保留实际 `toolchain.txt`。快照包含配置、来源与许可，逐文件核对摘要及 PE／ELF／Mach-O 架构，失效时清理该目标并从源码重建。每目标只保留一个代际，组件上限 80 MB、上传预留 100 MB，服从仓库 9 GB 缓存预算；不缓存对象目录、源码树或测试 ffprobe。Linux 由原生回归任务唯一写入，应用构建仅读取；其他目标由各自构建任务写入。缓存命中仍下载并验证源码归档；Windows 暖路径不需要 MSYS2 或展开 FFmpeg，Apple 重新准备 CocoaPods framework 布局，原生回归照常执行。普通本地命令默认继续源码构建，不启用 CI 快照。

```powershell
# Windows：MSYS2 的 UCRT64 GCC/G++、make、curl、tar。
# 本轮验证 GCC 13.2.0；可用 -MsysRoot 指定非默认安装目录。
# 安装工具：在 MSYS2 运行 pacman -S --needed make mingw-w64-ucrt-x86_64-gcc
./tool/build-download-mux.ps1 -Target windows-x64

# Windows ARM64：在 Windows 11 ARM64 主机使用 MSYS2 CLANGARM64。
# pacman -S --needed make mingw-w64-clang-aarch64-clang mingw-w64-clang-aarch64-llvm
./tool/build-download-mux.ps1 -Target windows-arm64

# Android：固定 NDK 28.2.13676358，API 24，16 KiB ELF 页对齐。
# 可从 ANDROID_NDK_HOME、ANDROID_HOME 或 android/local.properties 找到 SDK。
./tool/build-download-mux.ps1 -Target android-arm64
./tool/build-download-mux.ps1 -Target android-armv7
# 仅用于本地 x86_64 模拟器验证。
./tool/build-download-mux.ps1 -Target android-x64

# macOS：在 Apple Silicon / Xcode 主机执行，最低 macOS 12。
./tool/build-download-mux.ps1 -Target macos-arm64

# macOS Intel：在 Intel x64 / Xcode 主机执行，最低 macOS 12。
./tool/build-download-mux.ps1 -Target macos-x64

# iOS：Xcode 主机，iPhoneOS arm64，最低 iOS 15；不含 simulator slice。
./tool/build-download-mux.ps1 -Target ios-arm64

# Linux x64：本机 C/C++ 编译器与 make。
./tool/build-download-mux.ps1 -Target linux-x64
```

macOS、iOS、Linux 也可直接执行 `bash packages/bili_mux/tool/build.sh <target>`。
组件构建完成后按通常方式执行 Flutter 构建。Windows／Linux CMake、Android Gradle 和 Apple CocoaPods 打包对应 DLL/SO/framework；各端随组件保留许可与来源/配置。iOS 与 macOS 使用各自的 framework 构建目录，FFI 按各自的 app bundle 布局加载；Linux 按可执行文件旁的 `lib/libbili_mux.so` 加载，兼容 AppImage 挂载目录与 Flatpak 沙盒。
Windows 的两种架构分别保存在 `native/prebuilt/windows-x64` 和 `native/prebuilt/windows-arm64`，CMake 按 `FLUTTER_TARGET_PLATFORM` 选择目录；ARM64 采用 Clang／LLVM 和静态 C++ 运行库，不能复用 x64 DLL。
Android 依据[架构映射](../../tool/android-targets.json)将 Flutter 的 `android-arm64` 和 `android-arm` 分别对应到 `native/prebuilt/android-arm64` 和 `native/prebuilt/android-armv7`。按目标准备组件后再指定 Flutter 的 `--target-platform`。Gradle 按变体同步所选 ABI，检查 ELF 类别、机器号、FFmpeg 架构、来源和许可，随包材料保存在 `assets/bili_mux/<ABI>/`。模拟器的 `android-x64` 仅供本地验证，Release 需使用测试版身份，不加入 CI 或正式发布矩阵。旧 x86 调试环境仍不含封装库。

Android 构建时检查指针宽度、64 位 `off_t` 和大文件进度计算。三份组件准备就绪且 Gradle 已缓存 Android 插件后，在仓库根目录运行 `./packages/bili_mux/tool/test-android-staging.ps1`，在独立目录验证连续切换、双架构、模拟器身份、错库和缺库。Android 设备上的实际封装、取消和超过 4 GiB 文件的读写需另行验收。
macOS 的两种架构分别保存在 `native/prebuilt/macos-arm64` 和 `native/prebuilt/macos-x64`，构建后将所选架构复制到同一个 CocoaPods framework 目录；切换架构必须重建组件，并让应用的 Xcode `ARCHS` 与之匹配。发布入口 `tool/build-release.ps1` 自动完成这一流程，生成两份独立 DMG。
iOS framework 使用扁平布局，`BiliMux`、`Info.plist`、`COPYING.LGPLv2.1`、`source.txt` 和 `configure.log` 均位于根目录；不能创建 macOS 式的 `Resources/`。macOS 的 CocoaPods framework 按 [Apple 版本化布局](https://developer.apple.com/library/archive/documentation/MacOSX/Conceptual/BPFrameworks/Concepts/FrameworkAnatomy.html)生成：二进制位于 `Versions/A/BiliMux`，plist、许可与来源/配置位于 `Versions/A/Resources/`；`Versions/Current -> A`，根目录的 `BiliMux` 和 `Resources` 分别链接到 `Versions/Current` 下的对应项，不保留根目录 `Info.plist`。Apple [打包步骤](tool/package-apple-framework.sh)每次重新生成 CocoaPods 使用的 framework，移除旧构建目录和签名；`native/prebuilt/<target>/BiliMux.framework` 只作为该步骤的编译中间输入。无需 Xcode 的目录回归可运行 `bash packages/bili_mux/tool/test-apple-framework.sh`，覆盖 iOS、两种 macOS 架构及重复打包。
`tool/build-release.ps1` 已自动先构建组件，并在安装包旁生成对应的 `.mux-source.zip`，包含 FFmpeg 原始归档、本项目包装源码与构建说明，便于重建与替换动态组件。
缺失原生资产时 Windows/Android 构建会提示准备命令；非目标 ABI 的运行时能力为不可用。

## 行为与回归

两个本地输入 → 显式指定 MP4 / MKV 临时输出 → 写入音视频包并提交容器。
两个容器均支持 AAC、FLAC、AC-3 和 E-AC-3 音频与 H.264、HEVC 或 AV1 视频的流复制。
不对音视频分别归零；保留压缩数据、编码参数和共享时间轴。MP4 保留 B 帧 PTS/DTS；MKV 采用容器的毫秒时间基，不存独立 DTS，逐包内容/顺序和音画相对偏移继续校验。
AV1 分片若仅在数据包中携带序列头，MKV 写头前通过已有 parser/extradata filter 做本地探测（`probesize` 8 MiB、`max_probe_packets` 256、`max_analyze_duration` 5 秒）；未编入解码器。ABI 2 将容器参数独立于临时文件后缀，旧 ABI 1 资产不可用于新绑定，需重新构建组件。
内存只持有两条待交错写入的数据包，原生任务有 3 小时 deadline。
调用方在 worker isolate 执行同步封装，只在调用 isolate 读取原子进度与发送取消；销毁前等待 worker 返回，所有文件句柄已关闭。
取消后的临时输出清理、文件 SHA-256、原子发布、manifest/SQLite 提交和源文件清理由下载仓储负责。

普通 `flutter test` 运行无原生资产的能力/取消测试。完整原生回归：

```powershell
$env:BILI_MUX_LIBRARY = (Resolve-Path packages/bili_mux/native/prebuilt/windows-x64/bili_mux.dll).Path
$env:BILI_MUX_FFPROBE = '<测试工具 ffprobe 的绝对路径>'
cd packages/bili_mux
flutter test
```

`ffprobe` 只用作测试 oracle，不进入应用资产；手动回归使用与组件一致的 FFmpeg `9.0.2`，旧版本可能遗漏 AV1 分片输入的 `duration_time`。CI 在组件构建后运行 [build-test-ffprobe.sh](tool/build-test-ffprobe.sh)，从同一份已校验源码构建仅供测试的 ffprobe，不使用系统包中的版本。提交的[合成样片](test/fixtures/README.md)覆盖 H.264/HEVC/AV1 + AAC、H.264 + FLAC／E-AC-3、B 帧、250 ms 音频偏移和 UTF-8 文件路径。用例检查数据包 SHA-256、数量、PTS、时长与相对起始偏移。MP4 额外检查 DTS，MKV 的时间比较允许 1.1 ms 容器量化误差。另有取消、输入错误和并发回归。
Windows 测试与 Android ELF 构建不替代 Android/macOS 实机或真实 DASH 长视频验收。
