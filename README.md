<p align="center">
  <img src="assets/branding/app_icon.png" width="144" height="144" alt="BiliSail 哔帆应用图标">
</p>

<h1 align="center">BiliSail · 哔帆</h1>

<p align="center">
  专注观看体验的跨平台 Bilibili 第三方客户端<br>
  基于 Flutter 与 Dart，面向 Windows、Android、macOS、iOS 和 Linux
</p>

<p align="center">
  <a href="https://github.com/CKopoer/BiliSail/actions/workflows/ci.yml"><img src="https://img.shields.io/github/actions/workflow/status/CKopoer/BiliSail/ci.yml?label=CI" alt="CI 状态"></a>
  <a href="pubspec.yaml"><img src="https://img.shields.io/badge/dynamic/yaml?url=https%3A%2F%2Fraw.githubusercontent.com%2FCKopoer%2FBiliSail%2Fmaster%2Fpubspec.yaml&amp;query=%24.version&amp;label=version&amp;color=fb7299" alt="源码版本（pubspec.yaml）"></a>
  <a href="https://github.com/CKopoer/BiliSail/releases"><img src="https://img.shields.io/github/v/release/CKopoer/BiliSail?include_prereleases&amp;sort=date&amp;label=release&amp;color=fb7299" alt="最新公开发布版本（含预发布）"></a>
  <a href="docs/validation/ci-cd.md"><img src="https://img.shields.io/badge/Flutter-stable-02569B?logo=flutter&amp;logoColor=white" alt="Flutter stable"></a>
  <a href="https://github.com/CKopoer/BiliSail/stargazers"><img src="https://img.shields.io/github/stars/CKopoer/BiliSail?style=flat" alt="GitHub Stars"></a>
  <a href="https://github.com/CKopoer/BiliSail/forks"><img src="https://img.shields.io/github/forks/CKopoer/BiliSail?style=flat" alt="GitHub Forks"></a>
</p>

<p align="center">
  <a href="https://ckopoer.github.io/BiliSail/">项目主页</a> ·
  <a href="#下载与安装">下载与安装</a> ·
  <a href="docs/README.md">项目文档</a> ·
  <a href="https://github.com/CKopoer/BiliSail/issues">问题反馈</a> ·
  <a href="#参与贡献">参与贡献</a>
</p>

---

BiliSail（哔帆）支持视频、影视、直播和课程播放，提供原生播放器、弹幕、云端观看历史、本地续播和离线下载。你可以选择单标签、双标签或多标签浏览。晴湾界面支持侧栏和底部导航，视频网格与播放详情布局会随窗口宽度调整。

## 功能亮点

- **发现内容**　浏览推荐、热门、分区和关注动态，在精选中滑动切换视频，也可以搜索视频、番剧、直播和 UP 主。
- **播放与连播**　调整画质、倍速、字幕和弹幕样式。稍后再看、收藏夹和 UP 主投稿列表支持顺序、倒序或随机连播。
- **投屏与遥控**　将视频、影视和直播投到同一局域网内的 DLNA 设备。点播时可在哔帆里拖动进度条、切换画质和选集，具体功能取决于接收设备。iOS 暂不支持投屏。
- **下载与离线**　批量下载视频、分 P 或剧集，支持断点续传，可保存为 MP4、MKV 或音视频分轨。下载的视频按合集归类，番剧按季归类，离线时也能看已保存的字幕和弹幕。
- **账号与互动**　可用扫码、密码或短信登录，查看云端历史、收藏、稍后再看和私信，也能发表评论、点赞和投币。普通视频和精选页支持长按点赞按钮或点赞快捷键（默认 `Q`）一键三连，进度环走满前松开即可取消。
- **桌面操作**　鼠标悬停预览视频，自定义播放快捷键。Windows 和 macOS 的双标签页模式提供独立播放窗口，可以边看边逛。多标签页模式可自定义播放标签数量上限。
- **Android TV**　用电视遥控器浏览推荐、搜索视频、切换剧集和调整弹幕。手机、平板和电视共用 Android 安装包。

如何开启独立播放窗口、离线观看弹幕或安装 Linux 版？请查看[常见问题](https://ckopoer.github.io/BiliSail/#faq)。各版本的功能变化见[发布说明](https://github.com/CKopoer/BiliSail/releases)。

## 界面预览

<p align="center">
  <a href="docs/screenshots/desktop-home.jpg"><img src="docs/screenshots/desktop-home.jpg" width="100%" alt="BiliSail 桌面端首页与推荐视频网格"></a>
</p>

<p align="center">
  <a href="docs/screenshots/desktop-playback.jpg"><img src="docs/screenshots/desktop-playback.jpg" width="76%" alt="BiliSail 桌面端播放页，展示弹幕、进度预览和详情侧栏"></a>
  <a href="docs/screenshots/android-playback.jpg"><img src="docs/screenshots/android-playback.jpg" width="18%" alt="BiliSail Android 播放页，展示视频详情和合集选集"></a>
</p>

## 下载与安装

[按设备选择安装包](https://ckopoer.github.io/BiliSail/#downloads) · [最新正式版](https://github.com/CKopoer/BiliSail/releases/latest) · [全部版本（含预发布）](https://github.com/CKopoer/BiliSail/releases)

<!-- release-downloads:start -->
下载版本：[v1.3.5+4](https://github.com/CKopoer/BiliSail/releases/tag/v1.3.5%2B4)。

| 平台 | 最新正式版下载 |
| --- | --- |
| Windows x64 | [EXE](https://github.com/CKopoer/BiliSail/releases/download/v1.3.5%2B4/BiliSail-1.3.5%2B4-windows-x64.exe) / [MSI](https://github.com/CKopoer/BiliSail/releases/download/v1.3.5%2B4/BiliSail-1.3.5%2B4-windows-x64.msi) / [MSIX](https://github.com/CKopoer/BiliSail/releases/download/v1.3.5%2B4/BiliSail-1.3.5%2B4-windows-x64.msix) / [证书 CER](https://github.com/CKopoer/BiliSail/releases/download/v1.3.5%2B4/BiliSail-1.3.5%2B4-windows-x64.cer) |
| Windows ARM64 | [EXE](https://github.com/CKopoer/BiliSail/releases/download/v1.3.5%2B4/BiliSail-1.3.5%2B4-windows-arm64.exe) / [MSI](https://github.com/CKopoer/BiliSail/releases/download/v1.3.5%2B4/BiliSail-1.3.5%2B4-windows-arm64.msi) / [MSIX](https://github.com/CKopoer/BiliSail/releases/download/v1.3.5%2B4/BiliSail-1.3.5%2B4-windows-arm64.msix) / [证书 CER](https://github.com/CKopoer/BiliSail/releases/download/v1.3.5%2B4/BiliSail-1.3.5%2B4-windows-arm64.cer) |
| Android arm64 | [APK](https://github.com/CKopoer/BiliSail/releases/download/v1.3.5%2B4/BiliSail-1.3.5%2B4-android-arm64.apk) |
| Android ARMv7 | [APK](https://github.com/CKopoer/BiliSail/releases/download/v1.3.5%2B4/BiliSail-1.3.5%2B4-android-armv7.apk) |
| macOS arm64 / Intel x64 | [Apple Silicon DMG](https://github.com/CKopoer/BiliSail/releases/download/v1.3.5%2B4/BiliSail-1.3.5%2B4-macos-arm64.dmg) / [Intel x64 DMG](https://github.com/CKopoer/BiliSail/releases/download/v1.3.5%2B4/BiliSail-1.3.5%2B4-macos-x64.dmg) |
| iOS arm64 | [未签名 IPA](https://github.com/CKopoer/BiliSail/releases/download/v1.3.5%2B4/BiliSail-1.3.5%2B4-ios-arm64-unsigned.ipa) |
| Linux x64 | [Flatpak](https://github.com/CKopoer/BiliSail/releases/download/v1.3.5%2B4/BiliSail-1.3.5%2B4-linux-x64.flatpak) / [AppImage](https://github.com/CKopoer/BiliSail/releases/download/v1.3.5%2B4/BiliSail-1.3.5%2B4-linux-x64.AppImage) / [DEB](https://github.com/CKopoer/BiliSail/releases/download/v1.3.5%2B4/BiliSail-1.3.5%2B4-linux-x64.deb) |
<!-- release-downloads:end -->

- **Android**　手机、平板和电视共用 APK。系统支持 `arm64-v8a` 时优先选 arm64，仅支持 `armeabi-v7a` 时选 ARMv7。
- **Android TV**　电视适配仍在[验证中](docs/android-tv/08-checklist.md)。建议使用 Android 9 或更高版本，部分旧系统可能缺少播放器所需的 Vulkan 符号。可在「设置 → 外观与显示 → 界面模式」中手动切换。
- **Windows**　EXE、MSI、MSIX 任选其一。使用测试签名的安装包时，请按[安装说明](docs/validation/ci-cd.md#windows-msix-签名与安装)核对并信任随包提供的证书。
- **macOS 与 iOS**　Mac 请按芯片选择相应的 DMG，详见 [macOS 安装说明](docs/validation/ci-cd.md#macos-dmg-安装)。iPhone 和 iPad 的 IPA 需自行签名。
- **Linux**　各格式的安装命令和运行依赖见 [Linux 安装说明](docs/validation/ios-linux.md#linux)。

### iOS 软件源

在 iPhone 或 iPad 上用 Safari 打开[安装与更新](https://ckopoer.github.io/BiliSail/#ios)，可通过 SideStore 或 LiveContainer 添加哔帆官方软件源，也可直接安装最新版。手动添加时请复制下面的地址。

```text
https://ckopoer.github.io/BiliSail/apps.json
```

只变更构建号时，SideStore 可能不提示更新，可从上面的页面安装新版。LiveContainer 更新时请选择替换原应用，沿用原数据容器。

## 参与贡献

欢迎通过 [Issues](https://github.com/CKopoer/BiliSail/issues) 反馈问题和建议。提交 [Pull Requests](https://github.com/CKopoer/BiliSail/pulls) 前，可参阅[开发约定](AGENTS.md)了解项目结构和检查方法。

## 使用声明

BiliSail（哔帆）是一款开源 B 站第三方客户端，与哔哩哔哩官方无隶属关系。视频、影视、直播、课程及相关内容均来自哔哩哔哩。

本项目可作为学习交流与编程技术研究的参考。

如果侵犯了您的合法权益，请及时联系开发者，我们会第一时间处理并删除相关内容。可通过[项目问题反馈](https://github.com/CKopoer/BiliSail/issues)联系我们。

## 许可与致谢

项目自有源码采用 [GPL-3.0-only](LICENSE)。各依赖和素材的来源与许可见[第三方说明](THIRD_PARTY_NOTICES.md)。

感谢 [biliuwp-lite](https://github.com/xiaoyaocz/biliuwp-lite)、[bili-kernel](https://github.com/Richasy/bili-kernel)、[PiliPlus](https://github.com/bggRGjQaUbCoE/PiliPlus) 及所有[贡献者](https://github.com/CKopoer/BiliSail/graphs/contributors)。

感谢 [LINUX DO](https://linux.do/) 社区为开发者提供分享开源项目、交流技术的平台。

## Star 趋势

如果 BiliSail 对你有帮助，欢迎点亮 Star，支持项目持续完善。

<a href="https://www.star-history.com/?repos=CKopoer%2FBiliSail&amp;type=date">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="https://api.star-history.com/chart?repos=CKopoer/BiliSail&amp;type=date&amp;theme=dark">
    <source media="(prefers-color-scheme: light)" srcset="https://api.star-history.com/chart?repos=CKopoer/BiliSail&amp;type=date">
    <img src="https://api.star-history.com/chart?repos=CKopoer/BiliSail&amp;type=date" alt="BiliSail Star 数量随时间的变化趋势">
  </picture>
</a>
