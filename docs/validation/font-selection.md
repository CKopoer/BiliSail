# 内置与已安装字体选择

## 移除内置 HarmonyOS Sans（2027-01-01）

界面和弹幕默认使用抖音美好体，字幕默认跟随界面。设置、快速设置和播放器已移除内置 HarmonyOS Sans 选项。系统默认和桌面已安装字体仍可选择，缺字由系统回退。仓库及共用 Flutter 资源清单已移除三份 HarmonyOS Sans TTF、许可证和相关登记，现有字体与许可见[资源记录](../../assets/README.md#抖音美好体)。

[设置仓储](../../lib/features/settings/data/sqlite_settings_repository.dart)读取旧版 `preferences.v1` 时，逐项把 `font`、`danmakuFont`、`subtitleFont` 中的 `harmonyOsSans` 改为 `douyinSans`，包括版本 62 起重新选择该字体的用户。保留其他偏好和自行安装的同名字体。此迁移从快照版本 105 引入，写回时使用当前快照版本，SQLite 表结构不变。

迁移和待提醒项目在同一事务写入。进入工作区后，[启动弹窗](../../lib/features/settings/presentation/app_update_host.dart)等待快速设置及已有弹窗结束，合并显示本次切换的项目，弹出后清除待提醒记录。进入工作区前中断启动会保留提醒。新安装、缺失字段、无效值和没有切换字体的用户不弹窗。

| 项目 | 修改位置 |
| --- | --- |
| 界面 | 设置 → 外观与显示 → 界面字体 |
| 弹幕 | 设置 → 弹幕 → 弹幕字体 |
| 字幕 | 播放器设置 → 字幕 → 字幕字体 |

独立字体改动通过 `tool/check.ps1 -SkipPub`，根应用及四个子包共 9,533 项通过、35 项跳过。缩短弹窗文案后，使用内存 SQLite 旧快照复核 390×840、320×520（两倍字号）和 840×580 下的弹窗、滚动和重新进入行为。Android arm64 开发 Release APK 已核对文件列表、`FontManifest.json` 与 `AssetManifest.bin`，均不含原字体或许可证。抖音美好体和 OFL 文件与仓库一致。未执行设备安装升级或其他平台打包。

## 历史记录

以下记录反映各次改动时的字体和验证环境。

2026-11-09 按本机官方 Windows 客户端对齐已核对的文字排版，字体选择与资源保持现状；数值、Material 默认字距例外和验证边界见[官方客户端文字排版对齐](official-client-typography-2026-11-09.md)。

## 默认界面字体（2026-11-28）

浅色和深色主题默认使用抖音美好体，字体缺少的字符优先回退到 HarmonyOS Sans。首次启动、恢复默认设置和 `preferences.v1` 中 `font` 缺失或无效时使用新默认值。“外观 → 界面字体”可切换抖音美好体、HarmonyOS Sans 和系统默认。弹幕沿用独立字体偏好。

新枚举以 `douyinSans` 写入现有 `font` 字段。字体版本、哈希与许可证见[资源记录](../../assets/README.md#抖音美好体)。

465 项定向回归通过，覆盖设置、旧快照、账号页、评论、搜索和桌面／Android 缩放。Flutter 测试资源清单中的字体和许可证已与仓库文件核对。四个子包的离线测试和改动文件的静态分析通过。本轮未构建安装包或进行实机字体验收。

### 旧版默认界面字体迁移（2026-11-29）

首次读取无版本号或版本低于 62 的 `preferences.v1` 时，已保存的 HarmonyOS Sans 界面字体切换为抖音美好体，字体和快照版本 63 一次写入。切回 HarmonyOS Sans 后，后续启动和升级都会保留该选择。快照版本 62 起均来自已集成抖音美好体的版本，已保存的字体选择继续生效。系统默认、已安装字体、弹幕字体和其他偏好照常读取。

`tool/check.ps1 -SkipPub` 的三个阶段均通过，根应用 6,187 项、四个子包 1,526 项测试通过。迁移回归覆盖首次读取、再次加载、手动切回和其他偏好保留。未执行实机安装升级，原生测试按环境配置跳过。

## 默认弹幕字体（2026-11-12）

弹幕默认使用已有内置字体 HarmonyOS Sans。首次启动、恢复默认设置，以及旧快照缺少 `danmakuFont` 或其值无效时使用同一默认值；已保存的系统默认、HarmonyOS Sans 和已安装字体选择继续保留。仅修改默认值与缺省回退，不改变字体资源、快照字段或数据库版本。

`tool/check.ps1 -SkipPub` 通过：根应用 5260、`bili_api` 917、`bili_player` 212、`bili_danmaku` 161、`bili_mux` 5 项测试通过，格式、静态分析和打包边界检查通过；10 项 mux 原生测试因未配置 `BILI_MUX_LIBRARY` 跳过。日志为 `build/danmaku-font-default-check.log`。当前无可连接的 Flutter 调试实例，未完成热重载、安装包构建或三端实机字体视觉验收。

## 播放控件字体继承（2026-10-18）

共享 `PlaybackPanel` 的控件深色主题继承应用主题的字体族与缺字回退列表，覆盖清晰度、倍速、字幕、语音翻译、直播线路和窄窗口“更多播放选项”等菜单及悬停提示。HarmonyOS Sans、系统默认和已安装字体均沿用外观设置；保留现有字号、字重、文字颜色和深色配色，不改变独立的弹幕字体设置。

现有视频／直播菜单主题回归增加实际 `RenderParagraph` 字体断言。临时渲染探针覆盖浅／深色应用主题、视频／直播、普通／窄窗口／全屏共 12 组场景，每组在三种字体选项间切换，验证控件与菜单的字体、原字号／颜色／菜单背景及媒体打开次数保持为 1；全部通过。`tool/check.ps1 -SkipPub` 的格式、静态分析和 2555 项测试通过，另有 10 项 `bili_mux` 原生测试因未配置 `BILI_MUX_LIBRARY` 跳过；日志为 `build/player-control-font-check.log`。本轮未进行 Windows、Android、macOS 实机视觉验收或安装包构建。

## 移除内置普惠体（2026-10-07）

按用户要求，外观设置、应用弹幕设置和播放器弹幕配置均移除阿里巴巴普惠体选项。当前保留 HarmonyOS Sans、系统默认和 Windows/macOS 已安装字体选择；系统字体枚举仍返回本机实际字体名称，不额外过滤用户自行安装的字体。

四份普惠体 TTF 与许可证从 `pubspec.yaml` 声明中移除，启动时不再注册其许可证。原始文件仅在仓库保留来源记录，不进入三端共用的 Flutter 资源包；移除的字体与许可证共约 32.15 MiB 未压缩数据。HarmonyOS Sans 字体、字重与许可证保持原有配置。

旧 `preferences.v1` 中的 `alibabaPuHuiTi` 已成为未知枚举值，沿用仓储的兼容规则：界面回退到 HarmonyOS Sans，弹幕回退到系统默认；其他偏好与保存的系统字体名称保留，下一次保存写入有效枚举。JSON 字段结构与 SQLite 表结构均未改变，不需要增加快照或数据库版本，也不清空用户数据。

专项回归覆盖三处入口不再提供普惠体、剩余字体仍可选择，以及旧快照回退、其他偏好保留与保存后重载。下方 2026-10-06 的构建和测试结果保留为历史记录。

本次验证：

- 字体选择与设置仓储专项 22 项通过；`tool/check.ps1 -SkipPub` 的根应用 1294、`bili_api` 319、`bili_player` 32、`bili_danmaku` 52 项，共 1697 项测试及四处格式、静态分析全部通过，日志为 `build/font-removal-check.log`。四份锁文件未变，修改文档的本地链接与 `git diff --check` 通过。
- `flutter build windows --release --no-pub` 成功，日志为 `build/font-removal-windows-build.log`。检查 `build/windows/x64/runner/Release` 的文件、`FontManifest.json` 和 `AssetManifest.bin`，均不含普惠体或其许可证；HarmonyOS Sans 的三份字体 SHA-256 与源文件一致，原许可证仍在产物中。
- 同一 Windows Release 目录从 147,250,850 字节（140.43 MiB）减为 113,536,110 字节（108.28 MiB）；本次排除的四份字体及许可证为 33,713,727 字节（约 32.15 MiB）。此处为运行目录体积，未重新打包或测量 MSIX/MSI/EXE 安装包。
- Android/macOS 使用同一份资源声明，但本轮未重新构建；Windows 原生字体枚举集成测试、实际安装和三端视觉交互未重跑，旧安装包与已安装应用不会随源码修改自动更新。

## 范围与行为

之前界面和弹幕选项仅包含已打包的 HarmonyOS Sans 与“系统默认”，没有枚举系统字体。“系统默认”一直表示不指定字体族，由平台自行选择。

2026-10-06 接入时，界面“外观”、设置“弹幕”和播放器“弹幕配置”均可选择阿里巴巴普惠体 3.0，Regular/Medium/SemiBold/Bold 四个文件随应用打包；该内置选项已于 2026-10-07 移除。历史来源、版本、字重、SHA-256 和完整中英文法律声明见 [资源记录](../../assets/README.md#阿里巴巴普惠体-30)。

Windows/macOS 提供“选择系统字体”：弹窗支持按名称搜索、实际字体预览、当前选择标记和刷新列表。只在打开弹窗时读取列表，缓存至用户刷新；取消不会改变偏好，读取失败可重试。被卸载的已选字体保留名称，系统回退渲染，并在选择弹窗中提示重新选择。字体缺少个别汉字时仍采用平台缺字回退，不承诺所有字体均有完整中文字库。

Windows 的 `bilisail/system_fonts` MethodChannel 使用 [DirectWrite GetSystemFontCollection](https://learn.microsoft.com/en-us/windows/win32/api/dwrite/nf-dwrite-idwritefactory-getsystemfontcollection) 读取已安装字体，优先使用 en-us 家族名；资源由 COM 智能指针管理，channel 随窗口释放。macOS 使用 [NSFontManager.availableFontFamilies](https://developer.apple.com/documentation/appkit/nsfontmanager/availablefontfamilies)。没有新运行时依赖，也不复制或分发系统字体。平台能力与 MethodChannel 位于 `core/platform`，由 `app` 注入纯 Dart 端口，界面只消费应用 Provider；调用设 5 秒超时，异常不伪装为空成功。Android 当前仅显示内置字体和系统默认，明确提示暂不提供已安装字体列表。

界面与弹幕选择独立；界面字体更新浅/深色主题，点播/影视与直播弹幕共用字体族解析。弹幕配置变化沿用原有文字布局缓存释放和会话，不重开媒体。

## 持久化

2026-10-06 接入时，既有 `preferences.v1` 快照版本从 9 升为 10，保留 `font` / `danmakuFont` 枚举字段，增加 `systemFontFamily` / `danmakuSystemFontFamily`。旧快照缺字段时使用原来的默认值，未知枚举仍安全回退；系统字体名仅保存字符串，边界去除首尾空格，拒绝控制字符和超过 200 字符的名称。当时无 SQLite 表结构变化，不改变数据库版本或清空数据。移除普惠体时快照版本为 16，数据库版本为 3。

## 验证

离线测试覆盖三处入口的内置/系统字体保存、独立偏好、主题解析、搜索过滤、取消、刷新失败恢复、被卸载字体提示、原生返回值边界、旧快照兼容和 SQLite 重载。Windows 原生集成验证见 `integration_test/windows_fonts_test.dart`；它枚举本机字体并检查内置和系统字体的实际栅格差异，生成本地预览图。

- `tool/check.ps1 -SkipPub` 全部通过：根应用 617、`bili_api` 207、`bili_player` 16、`bili_danmaku` 21 项，共 861 项；四处格式与静态分析通过。日志：`artifacts/font-check.log`。最初系统字体测试使用 `testWidgets` 配合 foundation 平台覆盖，在 tearDown 前触发不变量检查；已改为初始化 binding 的普通异步测试，最终专项六项及完整检查均通过。
- `flutter test --no-pub integration_test/windows_fonts_test.dart -d windows --dart-define=FONT_PREVIEW_OUTPUT=C:/Users/14562/code/bili-lite/artifacts/fonts-preview-windows.png` 通过，原生构建成功；本机 DirectWrite 返回 273 个字体族。检查普惠体与 HarmonyOS Sans / Microsoft YaHei 的实际像素结果不同，预览图已人工检查中英文与 400/500/700 字重。日志：`artifacts/font-native-windows.log`，预览：`artifacts/fonts-preview-windows.png`。
- `flutter build windows --debug --no-pub` 再次成功，恢复普通应用入口；输出包含四个原始 TTF 和许可证，四份 TTF 与用户源文件 SHA-256 一致。日志：`artifacts/font-build-windows.log`。
- 本轮文档相对文件链接 61 项及 `git diff --check` 通过。未修改原生媒体后端；macOS/Android 的构建与实机字体视觉效果尚未验证，没有进行 profile 性能测量。

## 官方桌面客户端字重对齐

2026-10-06 按用户要求，对照本机官方 Windows 哔哩哔哩 1.13.0 的样式与字体缓存调整界面字重。参考的是 `C:\Program Files\bilibili\resources\app.asar` 中的样式，以及 `%APPDATA%\bilibili\fonts\HarmonyOS` 中的 Regular/Medium WOFF2 文件；仅核对规则与字形，没有复制或分发官方资源。两种字重各 28,928 个字符的轮廓和字宽均与项目现有 Version 1.0 TTF 一致，继续使用已有字体文件。

- 共享视频卡片标题改用 Medium 500，沿用原来的 15 逻辑像素、两行与行高；推荐、搜索、视频动态、历史、收藏、稍后再看等公共卡片同步生效。
- 小标题 `titleSmall` 与收藏夹标题统一为 500，覆盖直播卡片、个人主页横向投稿卡、播放侧栏标题等既有使用位置。
- 首页频道、搜索分类、个人主页分类的选中与未选中文字均为 500，继续由颜色和既有选中标记区分状态。
- 普通视频卡片作者、日期和统计沿用 Regular 400。评论组件有网页与客户端两套规则；继续核对客户端渲染模板后，评论用户名采用客户端规则中的 400，未沿用网页规则的 500。

界面/弹幕字体偏好、已注册字重与数据协议不变，评论之外沿用原有字号与布局。本轮为样式调整，沿用已有布局、评论、字体选择和导航测试，不新增仅复述样式实现的测试。以上是样式规则对齐，不代表 Flutter 与 Chromium 已完成像素级渲染一致性验收。

用户后续要求评论区文字一起对齐。按官方 `.reply-item-client`、`.floor-reply-item` 与 `.sub-reply-item-client` 规则，主评论及完整回复正文采用 15 逻辑像素、25 行高；楼中楼预览正文与用户名采用 14/20；主评论用户名采用 13/16.25；时间和回复入口采用 12/15，点赞计数采用 13/16。所有上述评论文字字重为 400，字间距为 0，保留用户选择的界面字体和系统文字缩放。

正文、普通用户名和元数据采用官方浅/深色 `text1`、`text2`、`text3` 色值，仅作用于评论展示；会员名和回复入口沿用应用强调色。主评论、完整楼中楼和预览共用 `CommentTextStyles`；图片预览、选择复制、徽章和用户点击入口继续沿用既有组件与行为。

本轮验证：

- 评论富文本、视频卡片、个人主页、首页布局与搜索的定向回归 52 项通过，包含窄窗口与两倍文字缩放；日志为 `build/font-weight-targeted.log`。
- `tool/check.ps1 -SkipPub` 全部通过：根应用 707、`bili_api` 227、`bili_player` 16、`bili_danmaku` 21 项，共 971 项；四处格式与静态分析通过。日志为 `build/font-weight-check.log`。
- `flutter build windows --debug --no-pub` 成功，输出 `build/windows/x64/runner/Debug/bilisail.exe`；日志为 `build/font-weight-windows-build.log`。`git diff --check` 通过。本轮未更新本机已安装的 MSIX，也未完成 Windows 实机像素对比或 Android/macOS 构建与视觉验收。
