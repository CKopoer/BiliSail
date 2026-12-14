# iOS 与 Linux 工程、CI 和预览包

日期：2026-10-26。按用户要求增加平台工程及 GitHub Actions；首次接入时未在本地构建 iOS／Linux 应用或安装包。后续 Linux 远端首次失败及修复见文末，构建和设备验收分别记录。

## 平台与产物

| 目标 | 主机 | 最低范围 | 产物 |
| --- | --- | --- | --- |
| `ios-arm64` | `xcode-27` / Apple Silicon / Xcode 27.1 / CocoaPods | iOS 15，iPhoneOS arm64 | `BiliSail-<version>-ios-arm64-unsigned.ipa` |
| `linux-x64` | `ubuntu-24.04` / GTK 3 / libsecret / libmpv / dpkg-dev | AppImage 和 DEB 基线为 Ubuntu 24.04，Flatpak Freedesktop 25.08，原生 Wayland 优先，兼容 X11 | `BiliSail-<version>-linux-x64.AppImage`、`.flatpak`、`.deb` |

两个平台均复用 [CI](../../.github/workflows/ci.yml) 的并行检查、原生 mux 回归及 [build-release.ps1](../../tool/build-release.ps1)。push／PR 默认构建全部五个平台，手动 CI 和 [Release preview](../../.github/workflows/release.yml) 通过 `enable_ios`、`enable_linux` 分别选择。构建在检查成功后启动，所选目标全部成功才创建 Release 草稿；继续使用 `github.token`，无需增加 GitHub secret。原有 Android、Windows 和 macOS 签名方式沿用现有配置。

每个目标保留 `.build-info.json`、SHA-256 文件和 `.mux-source.zip`；Actions artifact 保留 14 天。Release 不自动公开，旧 Release 不会自动补上新增包。

## iOS

2026-11-08：1.2.8 的 Sideloadly 重签失败、真实 Avutil FAT 差异及新打包门槛见[侧载兼容性记录](ios-sideload-2026-11-08.md)。未签名 IPA 现在包含为后续重签准备的 ad-hoc 签名，仍需用户自己的 Apple 签名流程才能安装；下文保留首次接入与旧 BiliMux 布局问题的历史记录。

- [工程](../../ios/Runner.xcodeproj/project.pbxproj) 与 Linux runner 均由固定 Flutter 3.47.6 模板生成。iOS bundle ID 为 `dev.bilisail.bilisail`，显示名 BiliSail；Swift 入口注册原生插件，使用 CocoaPods，与根配置的禁用 SwiftPM 保持一致。
- iOS 首次构建播放库需联网，并先安装 `brew install meson ninja pkg-config`。构建来源、缓存与验证见 [iOS 多播放器共用音频会话](apple-edr-joc.md)。
- `flutter build ios --release --no-codesign` 构建真实设备 arm64 应用，再将 `Runner.app` 按 `Payload/Runner.app` 布局压缩。脚本核对版本名、构建号、bundle ID、主程序和必需 framework 的 arm64 架构，以及压缩包内的实际布局。
- [bili_mux](../../packages/bili_mux/README.md) 从已有固定 FFmpeg 源码构建独立的 iOS 动态 framework；通过 CocoaPods 嵌入，不借用播放器 FFmpeg。最低 iOS 15，暂不提供 simulator slice。媒体/CDN 可能提供 HTTP 地址，Info.plist 允许 ATS 非 HTTPS 请求，仍保留系统 TLS 证书校验。
- 安全存储继续使用系统 Keychain；[entitlements](../../ios/Runner/Runner.entitlements) 声明空的 Keychain access groups，不添加团队或共享组标识。后续安装签名须结合实际 provisioning profile 重新生成应用及 framework 签名和最终 entitlement。
- **GitHub Actions token 不能替代 Apple 开发者证书或 provisioning profile**。未签名 IPA 需自行签署才能安装；本轮没有配置 Apple 账号、上传 App Store 或承诺商店审核。[Flutter iOS 发布说明](https://docs.flutter.dev/deployment/ios)

### 2026-10-28：BiliMux framework 安装检查失败

用户报告当前构建的未签名 IPA 在后续安装时失败，错误为 `MIInstallerErrorDomain error 35` / `PackageInspectionFailed`，提示 `BiliMux.framework` 的 Info.plist 没有预期键；将 framework 根目录的 `Resources/` 改名后即可安装。

根因在 [原生构建脚本](../../packages/bili_mux/tool/build.sh)的 CocoaPods 资产生成步骤：iOS／macOS 共用 `mkdir -p BiliMux.framework/Resources`，将 `configure.log`、`COPYING.LGPLv2.1` 和 `source.txt` 放入该目录，但 iOS `Info.plist` 位于 framework 根目录。[iOS plist 模板](../../packages/bili_mux/native/Info.ios.plist)已经包含可执行名、标识、包类型和版本；旧发布检查仅验证二进制架构和少量 ZIP 路径，没有检查 framework 布局。

Apple 公开的 [bundle 布局识别实现](https://github.com/apple-oss-distributions/CF/blob/main/CFBundle_Resources.c)中，`_CFBundleGetBundleVersionForURL` 会优先将具有 `Resources/` 的 framework 识别为旧式 bundle；对应的 [plist 查找实现](https://github.com/apple-oss-distributions/CF/blob/main/CFBundle_InfoPlist.c)从该目录读取 Info.plist，找不到时返回空字典。结合用户的改名验证，这解释了根 plist 明明有键却仍报缺键的现象；这里没有直接调试设备上的私有 installd 实现。[CMake 官方文档](https://cmake.org/cmake/help/latest/prop_sf/MACOSX_PACKAGE_LOCATION.html)也明确说明 iOS 使用扁平布局，没有 `Resources` 目录。

[Apple 打包步骤](../../packages/bili_mux/tool/package-apple-framework.sh)现在重新生成各平台 CocoaPods 使用的 framework，清除旧构建目录及签名残留。iOS 将三份许可／来源／配置材料直接放在根目录，与 `BiliMux`、`Info.plist` 同层；macOS 的材料仍位于 `Resources/`。二进制、FFI 路径、plist 模板和签名方式沿用原值。[发布校验](../../tool/ios-package-validation.ps1)同时检查暂存 `.app` 和最终 IPA 的 BiliMux 条目，拒绝 `Resources/`／`Versions/`，要求五个根文件齐全；Xcode 主机另用 `plutil` 核对实际 framework plist 的可执行名、标识及包类型。

Windows/MSYS2 与 WSL Ubuntu 22.04 上的 [目录生成回归](../../packages/bili_mux/tool/test-apple-framework.sh)通过：从含旧 `Resources/` 和签名文件的目录分别构造 iOS／macOS 产物，连续生成两次，逐文件比对内容并检查无陈旧文件。另有 [14 项目录与 ZIP 边界检查](../../tool/test-ios-package-validation.ps1)通过，覆盖原错误布局、空目录残留、根文件缺失及正常归档；已分别接入 CI 和根检查。Bash／PowerShell 语法、actionlint 1.7.12 与 `git diff --check` 通过。本机为 Windows，没有重建、重签或安装修复后的真实 IPA；最终 iOS 安装结果仍需 Xcode 构建与设备验证。

本轮 `tool/check.ps1 -SkipPub` 完整通过格式、静态分析、打包边界检查和 3897 项离线测试（根应用 3198、API 495、播放器 83、弹幕 116、封装 5）。13 项 Windows 符号链接用例因权限条件跳过，另有 10 项 mux 原生用例因未配置 `BILI_MUX_LIBRARY` 跳过；这些跳过项不计为通过。五份锁文件无变化。

## Linux

[GTK runner](../../linux/runner/my_application.cc) 使用系统原生标题栏。桌面窗口、全屏、快捷键、音视频和弹幕沿用共享能力；独立播放窗口目前仅在 Windows／macOS 开放，Linux 双标签在同一应用窗口中显示。

[package-linux.sh](../../tool/package-linux.sh) 处理 Flutter 已生成的完整 bundle：

1. 保留可执行文件相邻的 `lib/` 和 `data/`，显式添加由播放器 `dlopen` 的 `libmpv.so.2`；linuxdeploy 收集动态依赖，GTK hook 收集其资源及加载器。不把宿主 GPU 驱动目录作为应用资产。
2. linuxdeploy 固定 `1-alpha-20251107-1`，GTK 部署脚本固定提交 `7a3fbc31a9e5075073ff8790f26effbac5f84453`；两者下载后校验 SHA-256 才执行。`APPIMAGE_EXTRACT_AND_RUN=1` 使 CI 不依赖 FUSE 挂载。
3. [校验脚本](../../tool/linux-package-validation.py) 核对应用版本、`libmpv.so.2` 和动态依赖，并保留 Ubuntu binary／source 包版本及版权文本。从同一 AppDir 生成 AppImage、DEB 和 Flatpak。临时 CI runner 安装导出的 Flatpak 后，使用实际 Runtime 另运行一遍动态依赖校验，缺库即失败，避免 SDK 的额外库掩盖问题。该检查不等于真实播放或启动通过。
4. [Flatpak manifest](../../linux/packaging/dev.bilisail.bilisail.json) 使用 Freedesktop 25.08 Runtime／SDK，图形权限随桌面选择 Wayland 或 X11，另开放网络、IPC、PulseAudio、DRI 和 Secret Service。数据库、缓存与默认下载均在沙盒内持久保存，默认离线目录为应用支持目录下的 `offline/`。可通过系统选择器授权[自定义下载目录](#linux-自定义下载目录)。
5. [DEB 打包脚本](../../tool/linux-deb.sh) 保留完整版本号 `x.y.z+N`，包名为 `bilisail`，架构为 `amd64`。应用及第三方说明位于 `/opt/bilisail`，桌面菜单和 `/usr/bin/bilisail` 通过同一份 AppRun 启动。用 `dpkg-shlibdeps` 分析程序、私有库和 WebKit 辅助进程的系统依赖，[包配置](../../linux/packaging/debian/control) 另声明 GLES、WebKit 沙盒工具和证书。生成后解包检查元数据、启动入口、图标和动态依赖。

AppImage 和 DEB 的宿主要求由 Ubuntu 24.04 构建基线决定。[linuxdeploy 文档](https://docs.appimage.org/packaging-guide/from-source/linuxdeploy-user-guide.html)

从本次构建变更起，[启动器](../../linux/packaging/AppRun)默认让 GTK 先连接 Wayland，再尝试 X11，也允许调用者显式选择后端。[Flatpak 清单](../../linux/packaging/dev.bilisail.bilisail.json)使用 `wayland` 和 `fallback-x11`，在提供 Wayland 的桌面仅暴露 Wayland 套接字。在 X11 桌面继续使用 X11。需要在 Wayland 桌面临时诊断 XWayland 时，AppImage 可用 `GDK_BACKEND=x11` 启动，Flatpak 可用 `flatpak run --nosocket=wayland --socket=x11 --env=GDK_BACKEND=x11 dev.bilisail.bilisail` 单次启动。[Flatpak 图形权限](https://docs.flatpak.org/en/latest/sandbox-permissions.html)

已发布的 `1.3.0+6` 两种安装包均强制 X11。在 KDE 让旧式应用自行缩放时，GTK 3 窗口读到整数倍率，150% 会表现为 1 倍。原生 Wayland 下 GTK 3 仍可提交整数倍率的缓冲区，由合成器将窗口映射到输出的小数缩放，Flutter 的设备像素比可以和桌面倍率不同。[反馈 #167](https://github.com/CKopoer/BiliSail/issues/167)

“设置 → 外观 → 界面缩放”默认为自动。启动时 runner 按窗口实际使用的 GDK 后端检测。X11 上，Plasma 通过 XSETTINGS 发布 GTK 整数倍率和剩余的 DPI，BiliSail 据此计算目标倍率，再扣除当前 GTK 窗口已应用的倍率。若 Plasma 的 GTK 服务没有公布 DPI，在 Plasma X11 会话中还可读取当前用户可见的 `kdeglobals` 的 `[KScreen] ScaleFactor`。旧式桌面可通过 `Xft/DPI` 或 X 资源 `Xft.dpi` 提供等效 DPI。有效的显式 `GDK_SCALE` 优先。原生 Wayland 直接采用平台窗口指标。只公布字体倍率或没有可用信息的桌面可手动指定倍率。X11 桌面设置在下次启动时重读，应用内切换立即生效。[原生读取](../../linux/runner/x11_interface_scale.h) · [Plasma 的 XSETTINGS 实现](https://github.com/KDE/kde-gtk-config/blob/v6.8.3/kded/gtkconfig.cpp)

2026-11-23 用当前源码构建 Linux x64 Debug，在两个独立的 3840×2160 显示会话上测量首页。X11 通过 xsettingsd 提供 Plasma 格式的配置，原生 Wayland 使用关闭 XWayland 的 Sway。两者在 100%、150%、200% 冷启动时，同一段 56 逻辑像素高的区域均分别显示为 56、84、112 物理像素。150% X11 桌面恢复已保存的手动 100% 时，从首个可测界面开始均为 56 像素。另用 GTK 窗口验证 X11 下 250% 时 GTK 提供 2 倍，应用补足 1.25 倍。Fedora KDE 实机及混合倍率多屏仍待验证。

2026-11-23 以 `1.3.0+6` 的发布二进制重打测试包，在 Ubuntu 24.04 的独立 Sway 会话关闭 XWayland。AppImage 和安装在 Freedesktop 25.08 Runtime 内的 Flatpak 分别在 100%、150%、200% 冷启动，主窗口均使用原生 `xdg_shell`。同一个 1280×720 逻辑窗口在 4K 输出截图上依次占 1280×720、1920×1080、2560×1440 物理像素。独立的 Flutter 3.50.1／media_kit 软件视频纹理样例在三档的画面和 Flutter 对照色块均按比例显示。两种测试包也在纯 X11 显示上成功打开主窗口。Fedora KDE 和实际 GPU 硬解仍待实机验证。

运行中从 100% 切换到 150% 时，该视频样例的 240 逻辑像素宽色块被绘制到约 720 物理像素，重新打开后恢复约 360 像素。Flutter 3.50.1 的 Wayland 子表面在创建时设置缓冲区倍率，更换不同倍率的显示器也可能触发这一上游问题。切档后出现裁切或点击错位时，可退出并在目标显示器上重新启动。[Flutter #196476](https://github.com/flutter/flutter/issues/196476)

Linux 的箭头、手形和文本指针由 GTK 按 Flutter 请求的系统光标名称选择。界面倍率只作用于 Flutter 内容。Flatpak 将宿主用户和系统安装的图标主题分别挂载到 `/run/host/user-share/icons` 和 `/run/host/share/icons`。包内 Ubuntu 光标库默认不搜索这两个位置，主题缺失时可能在进入窗口后退回很小的指针。[Flatpak 启动器](../../linux/packaging/flatpak-launcher)将这两个目录加入 `XCURSOR_PATH`，保留用户显式指定的路径优先级，由桌面和 GTK 决定主题和大小。[Flatpak 桌面集成](https://docs.flatpak.org/en/latest/desktop-integration.html#icons) · [用户反馈](https://github.com/CKopoer/BiliSail/issues/167#issuecomment-7095995519)

使用反馈对应的 `1.3.0+7` CI 二进制，在 Freedesktop 25.08 沙盒内启动 BiliSail，以独立 Sway 会话和软件渲染复测 4K、150% 下的 Breeze 光标。GTK 请求 48 像素档时，原启动路径加载了 10×16 的后备箭头，修复后加载 Breeze 的 64×64 图像。图像尺寸包含主题的透明留白。同一沙盒内的 X11 测试通过 GTK 设置光标，再用 XFixes 读取实际指针。24 像素档下，修复后箭头、手形和文本指针均使用 32×32 的主题图像。测试包与 CI 包的文件树仅有 `/app/bin/bilisail` 不同。[对应 CI 构建](https://github.com/CKopoer/BiliSail/actions/runs/45135360166)

AppImage 可直接读取宿主文件。包内 X11 光标库默认会漏掉 `$XDG_DATA_HOME/icons`，X11 和 Wayland 光标库都会漏掉额外的 `$XDG_DATA_DIRS` 主题目录。主题装在 `/usr/share/icons` 时两者均可正常加载。[AppImage 启动器](../../linux/packaging/AppRun)在 GTK 打包脚本改写环境前，按宿主的用户目录、系统目录顺序设置光标搜索路径，并保留显式的 `XCURSOR_PATH`。使用同一份 `1.3.0+7` AppImage，仅替换 `AppRun`，分别在独立 X11 和原生 Wayland 会话以 4K、150% 启动。将 Breeze 装在上述自定义目录并隐藏系统主题后，原包窗口加载 10×16 的后备箭头，修复包在两个后端均加载 64×64 的 Breeze 图像（含透明留白）。[打包回归测试](../../tool/test_linux_appimage.py)

Flatpak 单文件不携带 Runtime。本地需先安装 Flatpak，并确保存在 Flathub remote；包内指定 runtime 仓库供解析依赖：[Flatpak 单文件说明](https://docs.flatpak.org/en/latest/single-file-bundles.html)。

```sh
flatpak remote-add --user --if-not-exists flathub https://dl.flathub.org/repo/flathub.flatpakrepo
flatpak install --user ./BiliSail-<version>-linux-x64.flatpak
flatpak run dev.bilisail.bilisail

chmod +x ./BiliSail-<version>-linux-x64.AppImage
./BiliSail-<version>-linux-x64.AppImage
# 缺少 FUSE 时可用 --appimage-extract 后运行 squashfs-root/AppRun。

# DEB 在下载目录执行，将 <version> 替换为文件名中的完整版本号。
sudo apt install ./BiliSail-<version>-linux-x64.deb
bilisail
```

登录持久化要求桌面具有已解锁的 `org.freedesktop.secrets` 服务，例如 GNOME Keyring 或兼容的 KWallet。DEB 将两者列为可选其一的推荐依赖。服务不可用或保存失败不能退回明文。Flatpak 与 AppImage／DEB 的数据目录可能不同，不自动迁移账号或下载文件。

### Linux 的 VAAPI 硬解（2026-12-14）

[#237](https://github.com/CKopoer/BiliSail/issues/237) 报告 `1.3.3+2` 在 Intel Iris Xe 上播放 H.264 和 HEVC 都回落到软解。linuxdeploy 将 Ubuntu 24.04 的 libva 2.20 收入 AppDir，[AppRun](../../linux/packaging/AppRun) 又优先搜索应用私有库。旧库无法使用 Freedesktop 25.08 的 iHD 驱动导出的 `__vaDriverInit_1_22`，只改驱动搜索路径仍无法初始化。

三个发行包都从同一份 AppDir 生成，原包的 `libva`、`libva-drm`、`libva-wayland`、`libva-x11` 逐字节相同。打包时按以下方式成套选择四个库，避免混用。

- [Flatpak](../../linux/packaging/dev.bilisail.bilisail.json) 从 `/app` 副本移除这四个库和符号链接，使用 Freedesktop Runtime。
- [DEB](../../tool/linux-deb.sh) 在运行 `dpkg-shlibdeps` 前移除私有副本，通过 [Depends](../../linux/packaging/debian/control) 安装系统的 `libva2`、`libva-drm2`、`libva-wayland2`、`libva-x11-2`。DEB 和 Flatpak 均更新 `packages.tsv` 并保留版权文本。[运行时校验](../../tool/linux-runtime-validation.sh) 会检查每份 `libmpv.so.2` 的四个库是否来自系统或 Runtime。
- [AppImage](../../tool/linux-appimage.sh) 将四个库单独放在 `vaapi-fallback/`。[AppRun](../../linux/packaging/AppRun) 用 `ldd` 检查 libmpv，宿主缺少任一库或探测失败时才将整套备用库加入搜索路径。备用库可补齐启动依赖，但仍可能与较新的显卡驱动不兼容。此时应安装发行版配套的四个库再重启应用。

使用 `1.3.3+2` 的二进制重打 AppImage 和 DEB，在 Debian 13 隔离环境中通过 AppRun 启动探针，分别加载两份 libmpv。宿主库齐全时，两种包都加载系统的 2.22。宿主缺少 `libva-wayland.so.2` 时，AppImage 的四个库均从备用目录加载。三种环境下分别用两份 libmpv 播放 H.264 和 HEVC 样片，12 次均正常解码到结尾。探针使用 `hwdec=auto` 和 `vo=null`，实测均为软件解码。

在隔离目录安装原版 Flatpak，再用同一批二进制重新打包并覆盖安装。升级前后分别在 Freedesktop 25.08 Runtime 中加载两份 libmpv，进程映射显示四个库均从 `/app/usr/lib` 的 2.20 切换到 `/usr/lib/x86_64-linux-gnu` 的 2.22。Intel iHD 与 Mesa 26.2.7 radeonsi 驱动均可加载并导出 1.22 入口。验证环境没有 `/dev/dri`，仍需在 Intel 和 AMD 设备上不带临时预加载设置，用自动解码播放受支持的 H.264 和 HEVC，核对播放统计中的实际硬解和像素格式。

### Linux 自定义下载目录

「下载 → 下载设置」可用系统文件夹选择器更改后续任务的存储根目录。AppImage 和 DEB 还可以填写绝对路径。Flatpak 内手填的宿主路径可能指向临时文件系统，退出后文件会消失，因此只提供系统选择和恢复默认。[文件访问适配器](../../lib/core/platform/file_access_service.dart)通过现有 `file_selector_linux` 的 `GtkFileChooserNative` 请求[桌面授权](https://docs.flatpak.org/en/latest/portals.html)，无需在清单中开放用户主目录。

2026-12-13 在 WSL Ubuntu 24.04、Xvfb、Flutter 3.50.2 的 Linux 引擎上，用独立测试程序加载真实 GTK 插件和项目下载文件组件。选择含中文和空格的目录、取消、写入归属标记、拒绝只读路径和符号链接均通过。文件访问和下载文件组件 23 项测试通过，Windows／macOS 专用通道用例跳过。

另用独立应用 ID、Freedesktop 25.08 Runtime 和隔离的 Flatpak 安装目录验证。初测发现 `$XDG_RUNTIME_DIR/doc` 指向 `/run/flatpak/doc`，会触发原有符号链接保护。仅解析这一系统挂载点后，选择器返回的目录可以写入，在宿主机确认任务标记存在。重启测试进程与桌面授权服务后，沿用已保存路径再次创建任务成功。目录内部仍逐级拒绝符号链接。未构建整套发行包，未验证实际音视频下载和封装。

### DEB 验证（2026-12-12）

Ubuntu 24.04 x64（WSL）用本地 `1.3.0+7` 光标测试包解出的 AppDir 生成 DEB，检查包名、版本、架构、文件归属、桌面入口和动态依赖。apt 模拟安装通过，在临时根目录用 dpkg 安装、同版本覆盖及卸载通过。旧版程序在缺少或未解锁 Secret Service 时出现 `LibsecretError` 并退出。确认临时 GNOME Keyring 已解锁后，从安装目录的 `usr/bin/bilisail` 在 Xvfb 中打开主窗口。该样本只验证打包及启动路径，当前源码的完整 Linux 构建、跨版本升级、登录和播放仍待验证。

[打包回归](../../tool/test_linux_deb.py) 用小型 ELF 样本检查实际生成的 DEB，覆盖私有库与宿主依赖区分、桌面入口、GTK 启动钩子以及缺少 WebKit 辅助进程时中止输出。

## Linux 网页登录

2026-11-14：已迁移到 `webview_all 1.5.0`／WebKitGTK 4.1，移除占位插件并开放官网密码／短信入口，补充辅助进程、注入库与依赖打包校验。现行方案和验收边界见[全平台 WebView 迁移](webview-all-linux-2026-11-14.md)。以下为首次接入时的降级记录。

当前锁定 `flutter_inappwebview_linux 0.1.0-beta.1` 的上游实验实现依赖 WPE WebKit 和相应 backend，不是只安装 GTK 即可分发。本轮不引入该浏览器引擎及独立的 helper 进程打包链。

根应用使用显式的 Dart 平台占位适配 覆盖该实现，没有复制上游代码或修改 Pub 缓存；Flutter 的生成器因此不注册其原生 CMake 插件。登录页面通过平台能力隐藏密码／短信入口，保留扫码和既有会话验证。其他平台继续使用上游 WebView；恢复 Linux 网页登录前须一起验证引擎、TLS、Cookie 元数据、账号隔离、helper 路径与沙盒权限。

## 验证边界

Windows x64／Flutter 3.47.6 本轮验证：

- `tool/check.ps1 -EnforceLockfile` 完整通过格式、统一分析、打包边界检查及 3357 项离线测试（根应用 2718、API 460、播放器 81、弹幕 93、mux 5）；10 项 mux 原生用例因未配置 `BILI_MUX_LIBRARY` 跳过。
- 随后调整 Linux 默认下载位置并增加平台适配检查后，`tool/check.ps1 -Stage Lint -EnforceLockfile` 及登录／下载目录的 24 项定向测试通过。下载目录测试在 Windows 验证原位置，在 Ubuntu CI 会检查应用支持目录分支。
- actionlint 1.7.12、PowerShell／Bash 解析、Python 编译检查、全部 32 种平台选择组合、两个新目标的错误主机拒绝、19 条 iOS 图标尺寸／RGB 配置、plist／entitlement／生成插件选择、Flatpak 权限、文档链接与 `git diff --check` 通过。根锁文件只替换 Linux WebView 平台适配来源，依赖版本及其他四份锁文件保持。
- 没有可连接的 DTD／调试应用，未执行热重载。

上述首次接入验证未执行 iOS／Linux 本地构建、远端新工作流、签名安装、图形启动、DASH 双轨、PGC／直播、下载封装、账号恢复、退出释放、硬解或性能验收。两个新平台的工程／CI 接入不代表这些设备能力已通过。

## 2026-10-26：Linux 许可证归属误匹配与依赖缓存

[CI 40214248464 的 Linux job](https://github.com/CKopoer/BiliSail/actions/runs/40214248464/job/121233229596) 在提交 `db982b7aaa545506e5484fae03f0ddef07778b01` 上完成 Flutter Release 编译，随后公共 AppDir 的许可证收集报错：`Distro license text missing: google-chrome-stable`。失败前约 5 分 21 秒，不是两个安装包构建成功的耗时，也不是 Flutter 编译失败。

原脚本按 `*/<库文件名>` 查询 dpkg 归属，同名库会把 runner 预装应用的私有副本也算入依赖，例如 `/opt/google/chrome/` 中的库。修复将归属查询限制为 Ubuntu x64 的 `/usr/lib/x86_64-linux-gnu/`、`/lib/x86_64-linux-gnu/`，再匹配包中实际库名；保留嵌套 GTK 模块和多归属解析，忽略 diversion 说明行。真实系统依赖仍必须附版权文本、binary/source 包名及版本，缺失时继续失败；没有通过忽略 Chrome 错误或关闭许可证校验放行。

[依赖安装脚本](../../tool/setup-linux-build.sh) 将 apt 包列表与网络重试／连接超时集中管理，从 Flatpak manifest 读取 Runtime／SDK 分支。[下载辅助脚本](../../tool/linux-downloads.sh) 保留原有固定版本及哈希，缓存命中重新校验，损坏条目重新下载，错误下载不发布为缓存。CI 对 `.deb`、固定打包工具和 Flatpak Runtime／SDK 分别恢复并在应用构建前保存；每周生成新键并允许同配置回退，缓存恢复后仍核对上游包和 Runtime 更新。缓存范围与失效条件见 [CI/CD](ci-cd.md)。

离线回归包含 Chrome／其他应用同名库排除、usrmerge 路径、嵌套模块、多归属、查询失败、真实许可证缺失，以及工具缓存首次下载、命中、损坏重下和哈希错误拒绝；已加入 CI 的 Lint job。

本轮验证：

- Windows 与 WSL 内实际 Ubuntu 24.04.4 的 12 项 Python 回归、4 项本地文件下载／缓存回归通过；Python 标准库 trace 统计校验脚本行覆盖率 93%。Ubuntu 真实 dpkg 查询和 Vulkan 版权文本／source 版本收集通过。
- 固定 linuxdeploy 下载通过，三份固定资源的 SHA-256 和缓存读取通过。WSL／Windows 直连 `raw.githubusercontent.com` 的文本下载遇到 TLS 连接中断，文本改由 GitHub 只读连接取得后核对既有固定哈希，没有关闭 TLS 或修改哈希。
- actionlint 1.7.12、Bash 语法、Python 编译、40 条相对文档链接与 `git diff --check` 通过。
- `tool/check.ps1 -SkipPub` 重跑完整通过格式、分析、打包边界脚本和 3430 项测试（根应用 2791、API 460、播放器 81、弹幕 93、mux 5）；10 项 mux 原生测试因未配置 `BILI_MUX_LIBRARY` 跳过。首轮根检查曾因 `build/native_assets/windows/sqlite3.dll` 缺失产生 46 项数据库测试失败；随后设置仓储文件的 42 项定向复测及全套重跑通过，没有为此修改应用或 SQLite 源码。

尚未复跑修复后的远端 CI、完整 AppImage／Flatpak 构建及设备启动；apt／Flatpak 缓存上传、命中和实际提速需新 CI 验证。本地脚本回归不替代这些验收。

## 同日补查：Linux 依赖下载偶发长时间低速

对照同一源码提交的两条运行：

- [push CI 的 Linux job](https://github.com/CKopoer/BiliSail/actions/runs/40214248464/job/121233229596)：apt 共新增 335 个包、升级 18 个包，175 MB 的 `.deb` 在 14 秒内下载完成（日志约 12.3 MB/s）；随后完成解包／配置。Flatpak Runtime、GL／Locale 扩展及 SDK 安装约 45 秒；依赖整个步骤从 UTC 17:05:12 到 17:06:54，约 1 分 42 秒。
- [Release 的 Linux job](https://github.com/CKopoer/BiliSail/actions/runs/40214401648/job/121233826103)：该依赖步骤从北京时间 01:07:42 到 01:37:43，实际耗时 30 分 1 秒。任务后续取消，日志归档后确认 apt 明确报告 `Fetched 173 MB in 28min 32s (101 kB/s)`；下载源为 `http://azure.archive.ubuntu.com/ubuntu`，`libsystemd-shared` 出现重试。其后 Flatpak 安装仍只约 45 秒，耗时差异几乎全在 apt 下载链路。28 分 32 秒中持续有包下载进度：例如 11.2 MB 的 cmake 相邻下载记录间隔约 141 秒，13.6 MB 的 libflite1 间隔约 186 秒。日志能确认低吞吐，不能进一步区分镜像节点与具体 runner 网络路由。

主要问题落在 apt 到 Azure 镜像的下载链路，额外的重复下载由此前缺失 Linux 依赖缓存放大。GitHub runner-images 维护者在 [issue 12949](https://github.com/actions/runner-images/issues/12949) 中确认过该镜像偶发低速；[官方 runner 配置](https://github.com/actions/runner-images/blob/main/images/ubuntu/scripts/build/configure-apt-sources.sh) 将 Azure 设为 priority 1、Ubuntu archive 为 2、security 为 3。[APT 镜像选择](https://manpages.ubuntu.com/manpages/noble/man1/apt-transport-mirror.1.html) 优先数值较低的条目，[HTTP 超时](https://manpages.ubuntu.com/manpages/noble/man1/apt-transport-http.1.html) 是连接／数据超时，不能作为整个下载的总时限。

因此在刚增加的缓存之外，加入 [镜像优先级调整](../../tool/linux-apt-mirrors.py)：仅在 hosted CI 的既有镜像列表上将官方 archive／security 提前、Azure 后移，保留签名验证、其他镜像和元数据，不安装额外第三方 Action。安装脚本增加四个阶段的分组和耗时输出。新增 6 项镜像优先级回归，与原有 12 项 Python 和 4 项下载缓存回归在 Windows／Ubuntu 24.04 均通过；actionlint、Python 编译、Bash 语法和更新后的 41 条相对文档链接通过。`tool/check.ps1 -SkipPub` 再次完整通过 3430 项测试，10 项 mux 原生测试按配置跳过。实际新镜像链路及缓存提速仍须新 CI 验证。

提交前另运行 `tool/check.ps1 -Stage Lint -EnforceLockfile`，五份锁文件的解析、格式、静态分析和打包边界检查通过。按用户后续要求，本次以源码版本 `1.2.1+3` 触发 Release，仅选择 Android、Windows、macOS、iOS，明确关闭 Linux；Linux 修复的远端完整打包与缓存命中继续保留为未验项。本次提交跳过重复的 push 矩阵，由手动 Release 运行全部检查及选中的四端构建，不修改工作流的平台默认值。

## 同日补查：Flatpak Runtime 校验静默失败

[CI #147 的 Linux job](https://github.com/CKopoer/BiliSail/actions/runs/40220618910/job/121252679168) 对应 `687a046bc3e01e09815fcafe1512c89a212328f7`。原始日志确认 Flutter Release 编译、AppImage 生成及 Flatpak 仓库导出完成，随后在安装及 Runtime 校验阶段仅报告 `bash failed: 1`。依赖缓存已命中，APT 安装耗时 35 秒；本次没有再出现旧的 Chrome 许可证错误。

原 Runtime 检查在 `sh -e` 中将 `ldd` 的输出捕获到变量；命令返回非零时，shell 会在打印错误之前退出。主程序的依赖输出又被写入沙盒临时文件，未传回日志。因此现有日志不能确定具体失败库或 ABI，不能据此宣称依赖问题已修复。

[Runtime 检查脚本](../../tool/linux-runtime-validation.sh) 现在通过标准输入在已安装应用的 Runtime 中执行，统一检查主程序和共享库，打印失败路径、退出码及完整输出。非零退出和 `not found` 都继续使任务失败；未跳过库文件或放宽依赖要求。检查回归沿用 CI 的 `test_linux_*.py` 入口。

本地 Debian 13 的 23 项 Python 回归及 4 项下载缓存检查通过；真实 GCC/ELF/ldd 探针验证完整依赖通过、移除共享库失败且显示缺失 SONAME。Shell 语法与 `git diff --check` 通过。本机没有 Flutter、PowerShell 和 Flatpak，未运行根检查脚本或完整 Linux 打包。具体 Runtime 失败原因仍待带诊断的新 CI 确认；这些检查不代表图形启动或实机播放验收。

### 诊断 CI 确认的两个根因

[诊断提交 5769b3f 的 Linux job](https://github.com/CKopoer/BiliSail/actions/runs/40257170639/job/121362968972) 明确报告：

- `org.gnome.desktop.sound.gschema.xml` 被 `*.so*` 匹配，`ldd` 返回 `not a dynamic executable`。Runtime 检查原先缺少宿主 AppDir 校验已有的 ELF 文件头筛选，数据文件导致误报。现仅对 ELF 运行依赖检查，主程序缺失或不是 ELF 仍报错。
- `/app/usr/bin/lib/libdartjni.so` 的 `libjvm.so => not found` 是真实缺依赖。锁定的 `path_provider_android 2.3.1` 传递引入 `jni 1.1.0`；后者作为桌面 FFI 插件，仅在发现 JDK 时生成 JNI 库并链接该 JDK。runner 安装了 JDK，宿主检查因而通过，但 Flatpak Runtime 不提供该 JVM。Linux 应用实际使用 `path_provider_linux`，源码没有 JVM 集成；在 Linux CMake 引入生成插件规则前设置 `CMAKE_DISABLE_FIND_PACKAGE_JNI`，使用上游支持的可选探测路径，不构建或分发这份 Android 传递依赖的桌面 JNI 库。Android 和其他平台配置不变，未修改 Pub 缓存、生成插件清单或锁文件，也未添加 JVM 运行时。

两份上游包归档的 SHA-256 均与 `pubspec.lock` 一致。本地用锁定 JNI 源码、系统 JDK 与 CMake 3.31.6 对照验证：默认配置生成 `libdartjni.so` 并链接 `libjvm.so`；禁用 JNI 探测后配置和构建成功，不生成该库。更新后 25 项 Python 回归通过，新增精确 XML 文件名误匹配及非 ELF 主程序拒绝用例；真实缺库和 `ldd` 非零返回仍失败。最终应用构建、Flatpak Runtime 检查和产物上传以修复提交的后续 CI 结果为准。
