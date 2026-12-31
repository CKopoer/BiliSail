# 关于页与每日更新检查

## 2026-12-27 应用内更新

桌面和 Android 直发版沿用每日检查、预发布开关、完整构建号比较和现有更新弹窗。首次升级到带下载能力的版本仍需手动安装。iOS 保持原有 Release 跳转。自动检查只获取元数据，用户点击「下载更新」才获取文件，校验通过后再次点击才安装或保存。关闭弹窗后可以在「设置 → 关于」继续操作。退出进程会中断下载，重新检查后再次选择同一安装包时会复核并复用完整缓存。

- [GitHub 检查仓储](../../lib/features/settings/data/github_update_repository.dart)针对本机平台、进程架构及安装方式精确匹配附件。跳过未提供对应包的版本，再选择最高完整版本。若目标附件重复、未上传完成、大小越界、下载地址和版本不匹配，或缺少合法的 SHA-256，则阻止应用内下载。
- [下载器](../../lib/features/settings/data/update_files.dart)单独发起无凭据 HTTPS GET。原始地址来自 GitHub 的 browser_download_url，镜像按前缀拼接，保留 %2B。最多跟随四次同主机或指定 GitHub 附件主机的安全跳转，拒绝其他目标。完整包限制 512 MiB，流式写入应用缓存的 app_updates 目录，核对大小与 SHA-256 后改名。安装或另存前再次校验。取消、超限和校验失败清理临时文件。首版不提供跨进程断点续传或自动安装。

### 更新下载源

在「设置 → 关于 → 更新下载源」选择 GitHub 直连、[gh-proxy.com](https://gh-proxy.com/)、[gh-proxy.org](https://gh-proxy.org/) 或自定义 HTTPS 前缀。偏好沿用快照版本 93 的 `updateMirror`。保存的合法地址继续有效，缺失、非法及恢复默认均使用直连。旧选项 `ghproxy.net` 不支持 GitHub API，已从预设移除，已保存此地址的用户需手动换源。

- 手动和每日自动检查都将前缀与 `https://api.github.com/repos/CKopoer/BiliSail/releases?per_page=100` 拼接。下载时同样拼接完整附件 URL。自定义镜像须支持两类请求。请求不携带账号凭据，检查不跟随重定向，失败不自动换源。用户手动打开 Release 页面仍使用 GitHub 原始链接。
- 切换地址会取消旧源的在途检查，下次检查使用新地址。已打开的提示保留原版本信息和摘要，下载使用新地址。镜像返回的更新说明不自动加载远程图片。
- 镜像也提供版本、更新说明及 SHA-256。界面标出本次检查的镜像。文件与摘要均由同一镜像提供时，校验只能确认内容一致，无法独立证明来源。请使用可信镜像。Windows 和 Android 的本机签名检查继续生效。

### 安装方式

| 安装来源 | 用户确认后的操作 |
| --- | --- |
| Windows EXE / MSI | 通过安装目录、相关产品及内层 MSI 的隐藏标记区分。系统验证签名和预期发布者后打开对应向导，再请求正常退出。需要时由系统提示管理员授权。签名不受信任时可另存，应用不会自动信任 CER。 |
| Windows 侧载 MSIX | 核对当前包身份、签名类型及新文件签名，打开 Windows 应用安装程序。Store 等托管来源不走直发安装。当前没有发布 .appinstaller 订阅。 |
| Android 手机、平板、电视 | 只有正式直发构建声明安装请求权限。Android 8 起未授权时进入应用来源设置，返回后再次点安装。核对应用 ID、更高 versionCode 和相同签名后提交 PackageInstaller 会话，处理系统确认和取消。.test 及预览签名包保留原有跳转。 |
| macOS | 打开 DMG，手动退出并在 Applications 替换应用。签名和公证状态不变。 |
| Linux | DEB 尝试交给桌面关联程序。AppImage 和 Flatpak 通过保存对话框导出供用户手动更新。未知 Windows 或 Linux 安装只可选包另存。 |

平台入口见[适配器](../../lib/core/platform/app_update_platform.dart)、[Windows 通道](../../windows/runner/app_update.cpp)和 [Android 安装会话](../../android/app/src/main/kotlin/dev/bilisail/bilisail/AppUpdateHandler.kt)。打开外部安装程序不代表安装完成，下次检查以实际启动版本为准。

### Windows 10 侧载 MSIX 更新

在 Win10 上，应用内直接打开更新包可能提示“解析应用包时出错”，同一包另存后可以安装。旧流程将应用缓存路径转成 `file:` URI 交给外部程序。[Windows 的 AppData 虚拟化](https://learn.microsoft.com/windows/msix/desktop/desktop-to-uwp-behind-the-scenes)可能将文件写入包的 LocalCache，外部应用安装程序无法依赖 BiliSail 进程看到的路径。

直接安装 MSIX 时，先拒绝被替换为链接的文件，再通过 Dart 的 `resolveSymbolicLinks()` 获取文件句柄对应的实际路径。重新核对该文件的名称、大小和 SHA-256 后，Windows 通道复核当前侧载包身份、签名信任和发布者，用 `ShellExecuteExW` 将同一个本地路径交给应用安装程序。不会自动退出、导入证书或在下载目录创建副本。另存为、仅导出、EXE 和 MSI 沿用原流程。

在 Linux 上用[更新文件测试](../../test/features/settings/update_files_test.dart)模拟目录重定向，旧逻辑传出了别名，修复后传出实际路径。另用 x64 的 `1.3.4+7` 和 `1.3.5+0` 发布包核对摘要和传出的路径。以上验证未启动系统安装器。

从旧版首次升级到含修复的版本时，若仍报错，可点「另存为」后手动安装。实机回归需要从含修复的侧载版本发起下一次更新，Win10 和 Win11 分别确认应用安装程序显示正确版本、允许升级，重启后版本已更新。

### 本次验证范围

- Flutter 3.50.2、Dart 3.14.2，Windows x64。定向测试 162 项通过。配置本地 mux 和 ffprobe 后运行 `./tool/check.ps1 -SkipPub`，格式及分析通过，根应用与四个包共通过 9,186 项、跳过 34 项。
- Windows Debug 隔离入口实际调用平台通道，确认未安装版仅可导出、拒绝未签名的测试程序。Android arm64 开发配置 Kotlin 编译通过，Gradle 源集核对了正式直发、开发和预览签名三种配置。
- 初版从 GitHub 直连、`ghproxy.net` 和 `gh-proxy.com` 下载 v1.3.4+2 的第三方说明，均通过同一份 GitHub 摘要核验。三条线路的 EXE 范围请求均返回 206，完整 EXE 下载在测试时限内未完成。另以本地 68,580,288 字节的旧版 EXE 作为输入，验证流式写入、中途取消、清理和两次摘要核验，未启动安装程序。
- 检查与下载共用镜像后，定向测试 166 项通过。再次运行 `./tool/check.ps1 -SkipPub`，格式和静态分析通过，根应用与四个包共通过 9,190 项、跳过 34 项。
- Windows Debug 通过直连及两个当前预设检查到相同的 v1.3.4+2 正式版、Windows x64 EXE 文件名及 SHA-256。两条镜像均下载了第三方说明，校验结果与 GitHub 一致。本轮直连下载该附件时两次在收到完整响应头前断开，curl 单独请求同一地址也在重定向前断开。
- 未进行真实覆盖安装、UAC 或证书信任操作。Android 设备和电视安装、macOS 沙盒打开 DMG、Linux 桌面关联和 Flatpak 导出仍需各平台实测。

## 自动检查与提醒

应用在启动时后台检查更新，首次快速设置期间暂缓。按本地自然日记录成功日期。检查成功后当天重启不再自动检查，即使没有新版本或候选版本已跳过。自动检查失败、超时或取消时保持静默，下次启动重试。保持应用运行跨天或从后台恢复不会触发检查。

- 「稍后再说」、直接关闭弹窗和「前往 Release」均不记录跳过。次日启动时，如果该版本仍是适用的新版本，会再次提醒。
- 「跳过此版本」只关闭所选完整版本的自动提醒。跳过 `1.1.1+3` 后，`1.1.1+4` 仍可提醒。各版本独立记录，保存失败时提示用户。
- 「设置 → 关于 → 检查更新」不受成功日期或跳过记录限制。手动检查与正在进行的自动检查共享请求，按已安装版本展示结果，不清除跳过记录。

2026-10-28 增加“设置 → 关于 → 检查预发布更新”，默认关闭，沿用 2026-10-25 的正式版筛选行为。关闭时，手动与每日自动检查均排除 GitHub 标记为 `prerelease: true` 的预发布版本，只从正式 Release 中选择候选；开启时，两类检查均将正式版和预发布版按完整版本号比较，选择最新候选，弹窗保留预发布标记。`draft: true` 的草稿始终排除，渠道不按标签拼写猜测。没有候选时，手动检查按开关提示“暂无已发布的正式版本”或“暂无已发布的版本”，自动检查保持安静，也不写入自动版本提醒记录。

开关通过 `AppSettings`、设置控制器与 `SqliteSettingsRepository` 保存，保存后用于后续检查，无需重启。在途检查沿用发起请求时的渠道选择。检查等待已保存设置加载后再请求，避免启动时把已开启的选择当作默认关闭。保存失败沿用回退和错误提示。旧快照缺失字段、非法值及恢复默认均关闭，显式保存的布尔值保持有效。切换渠道后可手动检查。

新版本弹窗显示版本与更新说明；“稍后再说”关闭弹窗，“前往 Release”调用系统浏览器打开该版本页面。只有用户点击才打开外部页面，不自动下载、安装或打开浏览器。提示由进程级宿主管理，切换或关闭设置标签不会取消整个应用的更新检查；同一请求不产生重复弹窗。退出或请求超时会取消网络读取，迟到响应不更新状态。

2026-10-27 更新说明改用 `flutter_markdown_plus` 的 `MarkdownBody` 渲染 GitHub Flavored Markdown，支持标题、粗体／斜体、列表、任务列表、引用、表格、行内与围栏代码及链接。正文仍可选择复制，沿用弹窗纵向滚动，长表格和代码行使用组件自带的横向滚动；文字、引用和链接跟随深浅主题与系统字号。空白说明保留原下载提示。“前往 Release”仍打开已校验的发布地址；正文 HTTP(S) 链接仅在点击后通过已有公开网页打开端口交给系统浏览器，相对链接以该 Release URL 解析，失败时提示且保留弹窗。Markdown 图片复用公开图片组件，不携带账号凭据；本地文件、应用资源等非 HTTP(S) 图片只显示替代文字。不解析内嵌 HTML，GitHub 的 HTML 扩展布局不在本次支持范围内。

## 协议、版本与存储

- 独立无凭据 `HttpClient`，单次 GET `https://api.github.com/repos/CKopoer/BiliSail/releases?per_page=100`；`Accept: application/vnd.github+json`、`X-GitHub-Api-Version: 2026-03-10`。不附 Bilibili Cookie/token，不跟随重定向、不自动重试，保留系统 TLS 验证。
- 检查列表第一页最多 100 个 Release，要求 `draft`、`prerelease` 为 JSON 布尔值；始终要求 `draft: false`，默认还要求 `prerelease: false`，仅在开启“检查预发布更新”时接受预发布版。不根据标签名称推断 GitHub 的预发布标记。空列表或全部被渠道筛选排除表示暂无符合渠道的发布；存在符合渠道的记录但均非有效版本时不伪装成“已是最新”。仍保留最多 100 项的查询上限，不继续翻页查找更早的版本。
- 2026-10-25 核对并于 2026-10-28 复核 [GitHub List releases 官方协议（API 2026-03-10）](https://docs.github.com/en/rest/releases/releases?apiVersion=2026-03-10#list-releases)：公开资源可匿名读取，响应为 Release 数组，分页参数只有 `per_page`（最多 100）和 `page`，不提供服务端排除预览版的查询参数，因此在客户端检查 `draft`／`prerelease`。另有 [Get the latest release](https://docs.github.com/en/rest/releases/releases?apiVersion=2026-03-10#get-the-latest-release) 返回单个非草稿、非预览版对象；官方说明其 latest 选择关联 `created_at`，不等同于本项目按语义版本和数字构建号取最大值，因此继续使用列表端点按设置筛选渠道。
- 版本先按 `major.minor.patch` 与预发布标识比较，再按数值比较 Flutter `+N` 构建号，支持 `v0.1.0+2`。缺失或非数字构建元数据的比较值为 0。
- `package_info_plus 10.2.2` 从已有锁定的传递依赖提升为直接依赖，BSD-3-Clause，支持 Android/Windows/macOS，未改变解析版本。常规运行读取平台包版本，[Release 脚本](../../tool/build-release.ps1) 通过 `BILISAIL_RELEASE_VERSION` 注入实际 `x.y.z+N`，避免 Android split APK 的 `versionCode +2000` 被当作 Release 构建号。自行执行 split APK 构建时应传相同 Dart define。
- 网络总读取期限 12 秒，整个检查期限 20 秒；响应最多 2 MiB，展示说明最多 12000 字符。说明按 Markdown 显示；作为更新目标的 Release 链接只接受本仓库的 HTTPS 地址，拒绝其他 host、仓库、端口、userinfo、query 或 fragment。正文链接与图片限制为不含 userinfo 的 HTTP(S) URL；打开正文链接最多等待 12 秒。
- 新增精确依赖 [`flutter_markdown_plus 1.0.12`](https://pub.dev/packages/flutter_markdown_plus/versions/1.0.12)，BSD-3-Clause；采用其 Flutter 组件和传递依赖 `markdown 7.3.1`，无新增原生插件或二进制资产。包声明覆盖项目目标平台，实际设备展示仍需逐平台验证。根应用锁文件同步，四个独立包不增加 Markdown 依赖。
- 沿用 SQLite 的 `settings` 表，与账号无关。自动检查成功后通过事务写入 `app_update.last_successful_day.v1`。只有点击「跳过此版本」才写入 `app_update.skipped_version.v1.<完整版本>`。旧版的 `app_update.last_startup_day.v1` 记录尝试日期，`app_update.last_prompted_version.v1` 记录已提醒版本，升级时不沿用这两项，因此升级当天可能再次检查。

## 参考与采用范围

只读参考相邻 biliuwp-lite 提交 `7c1baab53a5afb80235323ef5b37463e4b93db9f`：

- [AboutSettingsControl.xaml](../../../biliuwp-lite/src/BiliLite.UWP/Controls/Settings/AboutSettingsControl.xaml) / [代码](../../../biliuwp-lite/src/BiliLite.UWP/Controls/Settings/AboutSettingsControl.xaml.cs)：关于页检查入口。
- [BiliExtensions.CheckVersion](../../../biliuwp-lite/src/BiliLite.UWP/Extensions/BiliExtensions.cs)：版本比较、更新说明弹窗和查看详情。
- [App.xaml.cs](../../../biliuwp-lite/src/BiliLite.UWP/App.xaml.cs)：窗口启动后的静默检查入口。
- [GitApi.cs](../../../biliuwp-lite/src/BiliLite.UWP/Models/Requests/Api/GitApi.cs)：参考项目使用自有 `new_version.json`，本项目独立接入自己的 GitHub Release。

仅借鉴流程与职责，独立编写 Dart/Flutter。未复制 C#/XAML、资源、版本描述 schema，亦不依赖或修改相邻仓库。

## 验证

2026-12-31 每日提醒与跳过版本：[更新检查](../../test/features/settings/app_update_test.dart)和[更新文件](../../test/features/settings/update_files_test.dart)共 68 项离线测试通过，覆盖失败后当天重启、成功后当天去重、跨日提醒、主动跳过、手动检查、旧记录兼容、日期写入取消回滚和窄屏大字号操作。改动涉及的 Dart 文件静态分析通过。未构建应用，未执行原生集成测试、在线检查或实机验收。

2026-11-29 构建号提醒：离线回归覆盖同版本高构建自动弹窗、跨日去重、回退、旧三段记录兼容及手动重复检查。根检查的格式、静态分析、打包边界和离线测试通过，共 7745 项测试通过。根应用 14 项因 Windows 符号链接权限跳过，bili_player 9 项需要额外原生测试配置，bili_mux 14 项因未配置 `BILI_MUX_LIBRARY` 跳过。本轮验证使用离线数据，实机弹窗和 GitHub 在线读取未复验。

2026-10-28 预发布开关：更新检查、SQLite 设置与恢复默认的 104 项定向测试通过，覆盖两类检查的渠道选择、草稿排除、跨渠道版本排序、预发布标记与协议校验、设置加载等待、无需重启切换、空候选提示、界面保存失败回退、旧快照及非法值回退、保存选择和各平台恢复默认。`tool/check.ps1 -SkipPub` 通过格式、静态分析、打包边界和离线测试：根应用 3209、bili_api 495、bili_player 83、bili_danmaku 116、bili_mux 5 项通过，共 3908 项；根应用 13 项因 Windows 符号链接权限不足跳过，mux 10 项原生用例因未配置 `BILI_MUX_LIBRARY` 跳过。日志 `artifacts/app-updates-prerelease-setting-check-20261028.log`。本次复核 GitHub 官方文档，未执行实际发布列表的在线烟测；未构建安装包或进行平台实机验收，未发现可热重载的运行中调试实例。验证结束时存在其他会话的导航与标签保留相关修改，本次保持原样，验证结果以本轮日志为准。

离线测试覆盖版本及构建号排序、预览/草稿、空列表、错误协议与链接、容量、SQLite 日期重开、跨日/失败后重启、手动合并、取消/超时与迟到结果、窄窗口、弹窗确认及浏览器打开失败。Windows 原生入口为 [windows_app_updates_test.dart](../../integration_test/windows_app_updates_test.dart)，在线读取需显式 `--dart-define=BILI_UPDATES_ONLINE=true`，正常检查不访问真实账号或外网。

2026-10-27 Markdown 渲染：更新专项 40 项测试通过，新增覆盖深浅主题下 360 × 640 窄窗口与 1.5 倍字号、标题／列表／任务／引用／表格／代码、长表格和代码横向滚动、正文链接仅点击打开及相对链接解析、拒绝本地／脚本协议、浏览器打开失败、非网络图片和空白说明后备。`tool/check.ps1 -EnforceLockfile` 通过锁文件解析、格式、静态分析、打包边界和离线测试：根应用 3015、bili_api 478、bili_player 83、bili_danmaku 93、bili_mux 5 项通过，共 3674 项。根应用 13 项因 Windows 符号链接权限不足跳过，mux 10 项原生用例因未配置 `BILI_MUX_LIBRARY` 跳过；日志 `artifacts/app-updates-markdown-check-20261027.log`。文档 7 条本地链接和 `git diff --check` 通过。本次未构建或执行 Windows／Android／macOS 实机验收。

2026-10-25 正式版筛选：更新专项 33 项测试通过，覆盖高版本预览版不遮挡正式版、只有草稿／预览版时无候选、GitHub 布尔字段校验，以及实际 Repository 到手动／自动检查控制器的行为。`tool/check.ps1 -SkipPub` 通过格式、静态分析、打包边界和离线测试：根应用 2687、bili_api 456、bili_player 81、bili_danmaku 93、bili_mux 2 项通过；mux 另有 10 项原生用例因未配置 `BILI_MUX_LIBRARY` 跳过，日志 `artifacts/app-updates-stable-check-20261025.log`。另通过实际 `GitHubUpdateRepository` 的匿名 HTTP 请求取得正式版 `1.1.1+7`，确认 `prerelease: false`，日志 `artifacts/app-updates-stable-online-20261025.log`。Windows 集成测试 fixture 已加入更高版本的预览版并保留正式版提示断言，但本次未执行原生集成测试、构建或三端实机验收；未发现运行中的调试实例可供热重载。

2026-10-24 自动提醒调整：更新专项 28 项离线测试通过，包含数据库重开后保留提醒记录、同版本跨日与构建号变化静默、下一三段版本再次弹窗、手动重复检查与合并请求仍提示、存储迟到响应不恢复弹窗。`tool/check.ps1 -SkipPub` 通过根应用与四个包的格式、静态分析、离线测试和打包边界检查；mux 的 10 项原生用例因未配置 `BILI_MUX_LIBRARY` 跳过，日志 `artifacts/app-updates-version-reminders-check.log`。此次未构建或进行 Windows／Android／macOS 实机验收，无运行中的调试实例可供热重载；下方为 2026-10-06 的历史验证记录。

本轮在 Windows / Flutter 3.47.6 / Dart 3.13.5 完成：

- `tool/check.ps1 -EnforceLockfile` 通过：根应用 641、bili_api 207、bili_player 16、bili_danmaku 21 项，共 885 项；根应用和三个包格式检查、静态分析均通过。更新专项 24 项包含在根应用计数中；日志 `artifacts/app-updates-check.log`。
- `flutter test integration_test/windows_app_updates_test.dart -d windows --dart-define=BILI_UPDATES_ONLINE=true` 通过 2 项。真实 Windows 包读取 `0.1.0+1`，原生窗口显示更新提示，SQLite 当日标记与弹窗操作正确；实际无凭据 GitHub 查询取得已公开的 `0.1.0+2`。外部打开端口在此测试中记录目标 URI，没有实际启动浏览器；日志 `artifacts/app-updates-windows.log`。
- 原生截图 `artifacts/app-updates-windows.png` 已查看，关于页、版本、GitHub 地址、检查入口与更新弹窗布局正常。
- 显式 `BILISAIL_RELEASE_VERSION=1.2.3+45` 的版本读取回归通过，验证发布版本覆盖平台包的原生版本码；日志 `artifacts/app-updates-version-override.log`。
- `flutter build windows --debug` 的普通应用入口构建成功，产物 `build/windows/x64/runner/Debug/bilisail.exe`；日志 `artifacts/app-updates-build.log`。PowerShell 构建脚本语法、110 条本地文档链接及 `git diff --check` 通过。

正常离线检查不访问真实账号或外网，本轮只读访问 GitHub，没有发布 Release、下载更新包或更改账号。Android/macOS 构建与实机运行、真实系统浏览器打开，以及修改后版本的 MSIX 安装升级待验证；Windows 原生验证不代表这些平台或安装链路已经验收。
