# 设置页日志压缩导出

日期：2026-11-06（Asia/Shanghai）。按用户要求在设置页标题栏增加“导出日志”，无需电脑或调试包。导出期间禁用重复操作，成功后显示可选择、可复制的保存位置；失败保留原始日志并允许重试。

## 恢复默认与日志导出按钮布局

2026-11-07 按用户反馈再次调整标题栏：标题居左，“恢复默认设置”和“导出日志”作为紧邻的操作组居右，始终同排。设置页实际可用宽度不足 600 逻辑像素时，两个操作显示为带提示文字的图标按钮，点击区域至少为 48 × 48 逻辑像素；宽屏显示图标与完整文案。字号放大时按按钮文字缩放比例提高紧凑布局阈值，保持同排。组内间隔 8 逻辑像素，分类栏位于标题栏下方，随内容滚动时保持固定。

宽窄布局切换保留日志导出组件与操作状态，日志导出期间缩放窗口仍能展示完成弹窗；恢复默认的确认与保存、导出过程的忙碌／失败／重试行为沿用原实现。

## 内容与隐私

- 压缩包为 `BiliSail-logs-<UTC 时间>-<进程号>.zip`，包含 `logs/core-*.log`、`logs/playback-*.log`（含轮转文件）、Android 的 `logs/startup-*.log`、`diagnostics.json` 与中文说明。
- 核心日志新增启动／就绪／退出、启动失败、Flutter 框架与未处理异步异常、API 请求成功／取消／错误分类及耗时、账号会话切换事件、下载队列数量及失败摘要。下载进度变化不逐次写入；相同摘要去重。原有错误处理继续执行。
- 只记录结构化允许字段：异常类型／错误分类、数量、耗时及最多 16 条 package/Dart 栈位置。异常消息、原始栈文本、本机路径、账号 ID、Cookie、Token、二维码 key、请求／响应正文及完整 URL 均不记录。播放器继续沿用既有脱敏事件；不导出系统 logcat／bugreport、数据库、安全存储、WebView 数据或离线媒体。
- 元信息包含应用版本、平台、系统／Dart 版本、日志通道可用状态、导出时间及文件数量。Android 另含厂商、型号、系统 API 与 ABI，不采集序列号或设备唯一标识。版本／设备元信息读取失败不阻止已有日志导出。
- 核心与播放通道共享有界文件写入器：每文件最多 256 KiB，每通道最多约 6 个文件，写入等待队列最多 64 项；溢出计数随下一条事件记录，存储不可用不阻止正常业务。历史保留按通道独立清理。
- 导出先 flush 已排队写入，再在 worker isolate 读取、压缩。只读取日志目录直属且名称符合规则的常规日志文件，不递归读取或跟随已发现的链接。最多 32 个文件、单文件 512 KiB、日志总量 8 MiB；优先较新的文件，超限或轮转期间消失的文件计入 `skippedLogFiles`。没有日志时仍导出说明与零文件计数。
- 无自动上传或第三方遥测，不改变账号、下载偏好或数据库 schema。日志不会追溯补录升级前缺少的核心事件，也不包含持续掉帧／音画时钟差采样。

## Android 启动停留在图标（#293）

复现时记下设备时间。如果出现等待提示，直接点“导出日志”。如果始终只有启动图标，重新进入后尽快在“我的 → 设置 → 更多操作 → 导出日志”保存压缩包。按文件名末尾的进程号和事件时间对照。压缩包名只标识导出进程。同一进程可能重建 Activity，媒体服务也可能先于 Activity 执行 Dart。

- [MainActivity](../../android/app/src/main/kotlin/dev/bilisail/bilisail/MainActivity.kt) 在 Flutter 挂载前开始独立记录。每次 Activity 创建产生一份 `startup` 日志，保留最近 5 份，每个阶段最多一条。时间 `timeMs` 为 Unix 毫秒。`cachedEngine` 表示创建 Activity 前已有音频服务共享引擎，不能据此断定是谁唤起了进程。
- [Dart 入口](../../lib/main.dart) 的核心日志使用 UTC 时间，`startupStage.elapsedMs` 从核心日志对象创建时起算。`bindingReady` 保留入口生命周期。[Android 启动逻辑](../../lib/core/platform/android_startup.dart) 在引擎还没有界面时记 `waitingForActivity`，收到已挂载的生命周期信号或有效窗口尺寸后记 `activityAvailable` 并继续初始化。两者间隔可能是用户尚未打开应用的时间。系统栏设置在首次进入 resumed 时异步发出，2 秒未返回记 `systemUiTimeout`，不阻塞启动，也不在后续恢复前台时重置全屏。
- `dependenciesStarted` 到 `dependenciesReady` 之间依次核对数据库、设备能力、媒体控制及下载初始化。`ready` 只表示已调用 runApp。设置或快速引导读取未完成时，[启动等待页](../../lib/app/startup_wait.dart) 延迟首帧，5 秒后记录仍在等待的项目，放行提示页，用户可以导出日志或重试。读取完成后自动继续。等待期间不提前进入首页。
- `frameAllowed` 表示释放启动等待，`firstFrameRasterized` 表示 Flutter 首帧光栅化。再对照原生的 `flutterUiDisplayed`、`windowDraw` 和 `windowFocused`，区分 Flutter 回调、Android 窗口绘制与焦点。超时提示页也可能是首帧。单个回调不能证明用户看到了首页。
- 原生日志异步写入应用私有目录。进程过早退出、存储不可用、文件轮转等都可能导致缺记录。没有 `startup` 或日志突然中断不能单独证明系统栏调用阻塞或进程崩溃。

2026-12-29 在 API 36 x86_64 临时模拟器验证了开发 Debug 包。普通冷启动和外部 MediaBrowser 提前绑定 6 秒再点图标均进入快速设置，后者沿用原进程并记录 `cachedEngine=true`。通过设置页导出的 ZIP 包含两次启动的原生与 Dart 日志，均有首帧及窗口绘制记录。模拟器使用本机 BuildKit 缓存的同架构 mpv，已核对三份补丁和 APK 原生库。未验证反馈机型、厂商系统或正式发行包。

## 各平台默认位置

| 平台 | 保存位置与方式 |
| --- | --- |
| Android 10+ | 公共 `Download/BiliSail/logs/`；MediaStore Downloads 先写入 pending 项，成功后发布，失败删除未完成项；无需申请广泛存储权限 |
| Android 7–9 | 同一公共下载子目录；申请既有 `WRITE_EXTERNAL_STORAGE` 权限，拒绝时说明失败；临时文件写完后发布 |
| Windows／macOS | 默认应用文档根目录下 `BiliSail/exported_logs/`，与默认 `BiliSail/offline/` 相邻 |
| iOS | 应用 Documents 下 `BiliSail/exported_logs/`；启用系统文件共享与原地打开，使用户可在“文件”中取出压缩包 |
| Linux | 应用 support 根目录下 `exported_logs/`，与既有默认 `offline/` 相邻，遵守 Flatpak 私有持久目录边界 |

桌面／iOS／Linux 先写 `.partial` 再改名。目录规则复用 `FileAccessService.defaultDownloadDirectory` 的平台根目录，不随用户自选的离线下载目录变化。文件名包含微秒时间与进程号；Android 原生层只接受限定文件名及最多 10 MiB 的 ZIP 字节。

## 依赖与源码

- 新增精确依赖 `archive: 4.5.2`（MIT，Brendan Duncan；[官方仓库](https://github.com/brendan-duncan/archive)），用于纯 Dart ZIP 编码；传递依赖 `posix: 6.5.2`。本功能只编码 ZIP，不调用外部工具或增加原生压缩库。根锁文件同步；其他四个包依赖未变。
- [核心日志](../../lib/core/logging/core_diagnostic_log.dart)、[共享写入器](../../lib/core/logging/diagnostic_log_writer.dart)、[导出仓储](../../lib/features/settings/data/diagnostic_log_export_repository.dart)、[平台保存适配](../../lib/core/platform/log_archive_storage.dart)、[Android 发布](../../android/app/src/main/kotlin/dev/bilisail/bilisail/LogExportHandler.kt)。

## 验证

- `tool/check.ps1 -EnforceLockfile` 完整通过，覆盖可复现依赖解析、打包边界脚本、格式与静态分析，以及根应用 4416、bili_api 659、bili_player 148、bili_danmaku 161、bili_mux 5，共 **5389 项测试**。13 项 Windows 符号链接测试因权限跳过，10 项 mux 原生用例因未配置 `BILI_MUX_LIBRARY` 跳过，不计为原生集成通过。日志：`build/log-export-check.log`。
- 定向回归覆盖核心／播放日志的轮转及洪泛限流、异常敏感信息过滤、API 结果与会话事件、ZIP 两通道／轮转文件汇总、排除私有与嵌套文件、空日志、容量限制、flush 与重复导出去重、权限失败后重试、默认保存路径／Android channel 及设置按钮忙碌／成功／失败状态。已有设置页测试一并通过。
- Windows Debug 构建并启动隔离验证入口，调用生产导出仓储与文件保存适配器，生成含两个日志文件的实际 ZIP；使用独立 Python `zipfile` 校验 CRC、两通道、manifest 文件数及敏感测试值缺失。随后 DTD 热重载成功，未发现运行时错误，并关闭本任务启动的进程。此入口只使用构建目录内的假数据，不读取真实账号；不等于完整正式入口验收。日志与输出：`build/log-export-preview.log`、`build/validation/log-export/`。
- `tool/build-android-development.ps1 -Mode Release -SkipMuxBuild` 复用已有 Android arm64 mux 资产构建通过，原生 Kotlin 保存通道参与编译。产物 `build/development/android-arm64/BiliSail-test-arm64-release.apk`，包名 `dev.bilisail.bilisail.test`、名称 `BiliSail 测试版`、版本 1.2.6+7／12607；脚本完成签名及不可调试等身份校验。SHA-256：`50d4e55a9ceebd860905af668658a2ff918b08c26999c7b208b5cf1313d20615`。未安装到设备。构建保留既有插件 KGP 与图标字体告警，无编译错误；日志：`build/log-export-android-build.log`。
- 文档新增相对链接及 `git diff --check` 通过。当前无 adb 设备连接；Android 公共目录写入、旧系统授权、iOS 文件共享、macOS／Linux 实际目录访问仍需对应平台验收，不由单元测试或构建结果替代。未执行 Apple／Linux 构建、性能或真实账号测试。

### 后续按钮布局验证

- `tool/check.ps1 -SkipPub` 完整通过：打包边界、格式与静态分析通过，根应用 4417、bili_api 659、bili_player 148、bili_danmaku 161、bili_mux 5，共 **5390 项测试**。13 项 Windows 符号链接测试因权限跳过，10 项 mux 原生用例因未配置 `BILI_MUX_LIBRARY` 跳过，不计为原生集成通过。未修改依赖或锁文件。日志：`build/settings-actions-check.log`。
- 设置页面、分类滑动与日志导出定向回归 56 项通过，覆盖 320／375／599／600／1280 逻辑像素、两倍字号、标题与分类固定、按钮可点击且不重叠，以及导出过程中反复跨断点缩放后仍展示成功弹窗。日志：`build/settings-actions-targeted.log`。
- Windows Debug 构建并启动隔离预览入口，以内存设置渲染真实设置页，确认宽屏、窄屏、两倍字号与深色主题截图；DTD 热重载成功，运行时无错误。截图与预览源码位于 `build/validation/settings-actions/`，运行日志为 `build/settings-actions-preview.log`；已关闭该预览进程。此项不读取真实账号或偏好，不等于移动设备或完整正式入口验收。本次布局调整未执行 Android／Apple／Linux 构建、设备或性能测试。

### 2026-11-07 单行标题栏验证

- `tool/check.ps1 -SkipPub` 完整通过：打包边界、格式与静态分析通过，根应用 4517、bili_api 677、bili_player 181、bili_danmaku 161、bili_mux 5，共 **5541 项测试**。13 项 Windows 符号链接测试因权限跳过，10 项 mux 原生用例因未配置 `BILI_MUX_LIBRARY` 跳过，不计为原生集成通过。依赖和锁文件未变。日志：`build/settings-header-check.log`。
- 设置页与日志导出定向回归 **54 项通过**，覆盖 320／375／599／600／1280 逻辑像素、两倍字号、标题和操作同排、窄屏提示文字与 48 × 48 点击区域、恢复默认确认与取消，以及从窄屏／宽屏发起导出后反复缩放仍展示完成弹窗。日志：`build/settings-header-targeted.log`。
- Windows Debug 构建并运行内存设置预览，检查宽屏、375 宽度、320 宽度加两倍字号及深色主题截图；DTD 热重载成功，运行时无错误，已关闭本次预览进程。截图与源码：`build/validation/settings-header-2026-11-07/`，运行日志：`build/settings-header-preview.log`。此项仅验证隔离预览，不等于完整正式入口或移动设备验收；本次未执行 Android／Apple／Linux 构建、设备或性能测试。
