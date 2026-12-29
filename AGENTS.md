# BiliSail（哔帆）开发约定

BiliSail 是用 Flutter 和 Dart 编写的 Bilibili 第三方客户端。仓库包含根应用 `bilisail` 和四个独立包。项目文档默认中文，代码命名、文件名和 Git 提交信息用英文。

## 开始与交付

1. 先看 `git status --short --branch`、相关 diff 和近期提交。读[文档索引](docs/README.md)、[整体架构](docs/architecture.md)和对应专项。早期里程碑、提案和旧章节可能过时，现状以当前源码、锁文件、脚本和最近的验证记录为准。
2. 分析问题先沿实际调用链排查。对照客户端时核准版本、账号状态、内容、设备和请求来源。区分已复现现象、源码证据和假设。实现时只改约定范围，优先修复共享入口并检查其他使用方。
3. **未经用户明确确认，不创建 worktree。** 优先在主分支 `master` 提交。同步时优先 rebase，保持线性历史。保留已有及同期修改，不清理、覆盖或重排无关文件。
4. 交付前复查工作区、暂存区和本次差异。只提交任务改动。已有无关暂存时可用 `git commit --only -m "..." -- <paths>` 限定整文件，同一文件夹杂其他改动时逐块暂存，复核暂存区后再提交。提交、推送、发布分别按用户授权执行。
5. 说明行为变化、升级影响、验证和未验项，提交后给出短哈希及推送状态。全量检查受阻时记录具体失败，完成可独立运行的定向检查。遵守用户指定的验证范围，取消构建时停止相关子任务和后续安装。

## 按任务查阅

| 任务 | 首选入口 |
| --- | --- |
| 导航、标签和播放窗 | [单／双标签会话复用](docs/validation/single-page-navigation.md) · [多标签容量与并发](docs/validation/multi-tab-playback.md) · [工作区实现](lib/app/workspace_tabs.dart) |
| 共享界面和输入 | [视频卡片](docs/validation/shared-video-cards.md) · [图片缓存](docs/validation/feed-scroll-image-cache.md) · [快捷键与 IME](docs/shortcut-system/implementation-results.md) · [滚轮动画](docs/validation/scroll-animation-switch-2026-11-15.md) |
| Android TV | [实施索引](docs/android-tv/README.md) · [逐项验收表](docs/android-tv/08-checklist.md) · [遥控导航](docs/android-tv/w3-navigation.md) · [遥控播放](docs/android-tv/w5-playback.md) |
| 协议与账号 | [API 方案](docs/api-design.md) · [统一登录](docs/unified-login-design.md) · [私信 gRPC 与收藏](docs/validation/grpc-messages-and-favorites.md) · [动态互动](docs/validation/dynamic-interactions.md) |
| 推荐、历史与上报 | [App 推荐](docs/app-recommendation-design.md) · [云端观看历史](docs/validation/cloud-watch-history.md) · [播放进度上报](docs/validation/cloud-playback-progress.md) |
| 播放、弹幕与队列 | [播放设计](docs/playback-and-danmaku.md) · [线路恢复](docs/validation/native-route-recovery-2026-12-05.md) · [队列顺序与分页](docs/validation/favorite-playback-queue.md) · [后台播放](docs/validation/android-background-playback.md) |
| 投屏与离线 | [DLNA](docs/validation/dlna-casting.md) · [遥控与连播](docs/validation/casting-remote-player.md) · [下载](docs/downloads.md) · [离线播放](docs/offline-playback-page-design.md) · [封装组件](packages/bili_mux/README.md) |
| 原生媒体 | [media-kit 链路](docs/validation/predidit-playback-2026-11-23.md) · [杜比音频](docs/dolby-atmos-playback.md) · [Windows／Android HDR](docs/validation/windows-android-native-hdr.md) · [Apple EDR／JOC](docs/validation/apple-edr-joc.md) · [Linux HDR／Atmos](docs/validation/linux-hdr-atmos.md) |
| 构建与发行 | [CI/CD](docs/validation/ci-cd.md) · [Android 分包](docs/android-tv/w10-distribution.md) · [macOS 启动与安全存储](docs/validation/macos-release-startup.md) · [iOS／Linux](docs/validation/ios-linux.md) |

重要取舍更新[架构决策](docs/decisions.md)，里程碑见[实施与验收](docs/implementation-plan.md)。长期规则写在这里，具体版本、复现步骤、结果和未验范围记入对应专项。

## 代码归属与依赖

- `lib/app` 是唯一组合根，由 [dependencies.dart](lib/app/dependencies.dart) 等注入实现。Riverpod 管状态和依赖，go_router 管路由。平台差异放入 `lib/core` 的平台适配器，通过能力判断开放入口，不在页面探测系统或另设全局服务定位器。
- `lib/features/<feature>/` 按需建层。`domain` 用纯 Dart 定义不可变模型、规则和 Repository 契约，不引入 Flutter、Riverpod、Dio、数据库或插件。`data` 实现接口、转换 DTO 并处理缓存和持久化。`application` 编排业务，简单功能直接调用 Repository，复杂规则或跨仓储编排再引入 UseCase。`presentation` 消费控制器和领域状态，不直接联网、访问数据库、解析协议或调用 media_kit。
- 跨功能优先用公开领域契约，禁止导入其他功能的 `data` 或 `presentation`，避免循环依赖。共用领域类型放 `lib/domain`，共用映射和界面放 `lib/shared`。包不反向依赖主应用，不跨包导入 `src/`。账号策略、业务身份和队列留在主应用。

| 包 | 职责 |
| --- | --- |
| [bili_api](packages/bili_api/lib/bili_api.dart) | 纯 Dart 协议、传输、签名与远端模型，不持有页面、数据库或产品设置 |
| [bili_player](packages/bili_player/lib/bili_player.dart) | 通用媒体源、轨道、引擎、画面输出、合成与控件，不认识 Bilibili API、bvid、cid 或账号 |
| [bili_danmaku](packages/bili_danmaku/lib/bili_danmaku.dart) | 由调用方提供事件和时钟，负责调度、布局与绘制，不访问网络或绑定具体播放器 |
| [bili_mux](packages/bili_mux/lib/bili_mux.dart) | 独立精简 FFmpeg 与 Dart FFI，仅做本地 MP4／MKV 流复制，不联网、解码、转码或复用播放器私有 ABI |

### Dart 与异步状态

- 文件和目录用 `snake_case`，类型用 `UpperCamelCase`，成员用 `lowerCamelCase`。遵循 sound null safety，在边界区分未知、空和零，不用 `dynamic`、强制 `!` 或宽泛 catch 掩盖错误。外部 ID 避免浮点转换，时间用 `Duration` 或在字段名标明单位。
- 进程持有会话管理、下载、数据库和日志，页面持有查询与交互。订阅、Timer、Ticker、isolate、连接及文件句柄随所有者释放。位置和弹幕等高频更新限于局部 Stream、Listenable 或绘制，不逐帧重建页面。
- 异步请求有总时限、取消和错误分类。账号用 scope 和 session epoch，查询用 generation，播放用源代次。切换账号、同账号重登、刷新、换源或销毁后，旧响应和清理回调不得影响新状态。取消不弹通用错误，局部失败保留其余内容。

### 参考代码和工具链

- [相邻仓库](docs/references.md)只读参考。`../biliuwp-lite` 对照交互，`../bili-kernel` 是 C#/.NET API 参考，`../PiliPlus` 对照协议和播放。核对实际入口、overrides、锁文件和精确提交，独立实现所需行为，不引入相邻仓库作为运行依赖。
- 自有源码采用 [GPL-3.0-only](LICENSE)。分清 PiliPlus 应用与 media-kit 的许可。新增依赖、补丁、schema 或素材核查来源、许可、目标平台和二进制影响，更新[第三方说明](THIRD_PARTY_NOTICES.md)及分发材料。当前不依赖 Rust，有性能数据或明确复用需求时按决策 D2 评估。
- 用 `flutter --version --machine` 核对 stable、实际路径和 [.flutter-version](.flutter-version) 固定的完整提交，使用同一 SDK 自带的 Dart。升级同步脚本、CI 和验证记录。直接依赖固定精确版本，根应用和四包共五份 `pubspec.lock`，重新生成受影响的锁文件。生成代码记录输入、版本和命令，不手改输出。
- `media_kit` 与 `media_kit_video` 锁定 CKopoer/media-kit 同一完整提交，核对[根应用](pubspec.yaml)和[播放器包](packages/bili_player/pubspec.yaml)的声明、overrides 与两份锁文件。检查 Native Assets、补丁、原生配方、架构、校验值和许可。Android 通过 media_kit Native Assets 下载并校验[独立构建的 mpv](https://github.com/CKopoer/bilisail-mpv-android)，本地打包无需 Docker。下载封装库仍单独准备。

## 工作区、界面与设置

### 导航与页面生命周期

- [Shell](lib/app/shell.dart) 统一生成底栏和侧栏入口。一级切换保留各分支状态，不新建可关闭标签或返回记录，固定根页不可关闭。精选入口遵守可见性设置，区分根页精选和占用播放标签的 Story。
- 各平台默认单标签，已保存的有效模式优先。切换模式保留页面身份和 PageStorage。单、双标签连续打开媒体时复用播放标签和会话。**历史不按条数截断，常驻页仍限 16 个**。历史保留路由、位置、播放意图及选项，回看时按需重建页面和重开媒体，不常驻历史播放器。
- 单标签按访问顺序返回，视频 A → UP 主空间 → 视频 B 应先回空间再回 A。双标签分别维护浏览和播放，返回时关闭离开的临时浏览页，播放返回先走媒体历史，耗尽后关闭播放窗并释放对应会话。换 P、选集、队列连播在原页更新。
- 多标签保留最近 64 次访问，浏览标签最多 16 个（含根页）。播放标签单独计数，`playbackTabLimit` 默认 16、可选 1–64、0 表示无限制。后台打开立即占位，首次选中才加载。调低容量不强关已有页，容量与并发开关分开。
- 返回优先处理模态、编辑和页内详情。底栏一级页先回首页再处理 Android 退出确认。精选先关详情，再恢复手动隐藏的底栏。桌面独立播放窗按窗口管理焦点、位置、尺寸和最大化状态，弹窗与文件选择绑定发起操作的视图。
- `WorkspaceActivity` 只表达可见性。隐藏页停止绘制、自动分页、焦点竞争和快捷键，移除媒体 surface。关闭页取消所属请求并释放对应资源。系统后台、切页、播放权转移和关闭分别处理。

### 共享交互与输入

- Material 控件从 `package:material_ui/material_ui.dart` 导入。复用 `lib/shared/ui` 的卡片、网格、`PagingTabStrip`、对话框和通知。按可用宽度布局，核对宽窄屏、大字体、明暗主题和触屏／鼠标。播放器弹层沿用控件主题，简介折叠与信息区显隐各自管理。视频和动态评论复用 `lib/features/comments`，以 `CommentTarget(oid, type)` 隔离。
- 列表保留懒加载、稳定键、滚动位置和缓存上限。图片走 `AppNetworkImage` 等共享入口，已缓存帧避免闪回占位图。`NetworkAvatar` 在首帧前留固定尺寸空白，无 URL 或失败时显示后备内容。
- 快捷键和侧键复用 [AppInputHost](lib/core/presentation/app_input_host.dart) 与 `lib/core/input`，保留编辑保护、模态隔离及普通／全屏同一播放所有者。Windows IME 由宿主与 [原生窗口](windows/runner/window_ime_context.h) 协调，编辑时保留或恢复关联，非编辑时解除，重新激活后复核，不缓存跨输入法切换的借用 HIMC。
- 桌面滚轮由 [SmoothScrollBehavior](lib/shared/ui/smooth_scroll_behavior.dart) 和 `SmoothScrollScope` 管理。保留信号仲裁、嵌套边界交接、Shift 换轴、减弱动画和触控板路径。精选翻页要覆盖动画中快速反向滚动，避免全局滚动再次接管同一信号。

### Android TV

- 电视与手机共用 Android 工程、入口和业务状态。[AndroidInterfaceHost](lib/app/android_interface_host.dart) 综合设备能力和手动选择，页面读 `TelevisionScope`。不要用分辨率或横屏推断电视。保留切回标准界面的路径，安全边距只应用一次，内存压力触发的临时节省措施不写回用户偏好。
- 电视功能要能仅用方向键、确认和返回完成。复用 [TelevisionWorkspace](lib/app/television_workspace.dart) 和[网格焦点](lib/core/presentation/television_grid_focus.dart)。只跟踪已挂载节点，隐藏频道及工具不可抢焦点。按内容身份和出现次序恢复原卡，检查跨页、刷新、删除和返回。聚焦剧集不切集，长按菜单不再触发短按。

### 持久化与迁移

1. 核对 `AppSettings`（构造、defaults、copyWith）、`SettingsController`、[SqliteSettingsRepository](lib/features/settings/data/sqlite_settings_repository.dart)、设置界面和运行时使用方。平台默认值集中在 [platform_defaults.dart](lib/app/platform_defaults.dart)，由组合根注入。保存成功立即应用，失败回退已保存值。
2. `preferences.v1` 是快照键。改结构时同步读写、`_snapshotVersion` 和相关版本断言，保留旧版 fixture。缺失、非法、越界和恢复默认遵循同一规则。保留合法值，包括关闭、空集合和有特殊含义的 0。一次性迁移按旧版本判断，不能覆盖升级后用户重新选择的值。
3. 覆盖旧快照、异常字段、保存重载、恢复默认、保存失败和实际生效。区分运行期共享值、页面快照与持久偏好。[AppDatabase](lib/core/storage/app_database.dart) 独立管理数据库版本，表结构变更要有增量迁移和旧库测试，不靠清空数据升级。

## 协议、账号与数据安全

- 在 API 文档登记端点的 profile、host、method、鉴权、签名、编码、响应、分页和重试。按契约区分 Web Cookie／WBI／CSRF、App 签名、TV 取流、HTTP Protobuf 和 gRPC，避免重复编码。
- 全平台登录入口为扫码、密码和短信。官网登录及浏览器 Cookie 导入已移除，极验使用隔离 WebView。[SessionRepository](lib/features/auth/data/session_repository.dart) 核对 `/x/web-interface/nav` 的 MID 与 App 凭据，安全保存后提交会话。兼容仅有 Cookie 的旧会话，不强制退出或自动换取 token。网络超时与凭据失效分别处理。
- 发送前按账号、MID、有效期和失效标记选择通道。App 手机端复用 `AndroidPhoneProfile` 和匹配的设备身份，扫码遵循专用签名。Web 和 App 凭据不混发。[ApiRequests](lib/core/network/api_requests.dart) 绑定账号代次与取消。缓存按账号隔离，登出取消请求、上报和长连接，清理凭据与私有缓存。
- 私信按有效 App 身份选择 gRPC 或 Web，收藏读取沿用 Web。消息 RPC 限定主机和方法，校验帧、压缩前后大小和最终 `grpc-status`，发出后不自动重试或转 Web。身份变化后刷新列表，禁止跨协议复用游标。自动已读用实际显示的正文序号。
- 可重试读取共享总次数和 deadline，密钥及账号刷新分别单飞。避免 transport、Repository 和 Provider 叠加重试。分页失败保留内容和原游标，限制重复游标、连续空页和并发数。限流遵守冷却和 `Retry-After`，需验证时走服务端流程。
- **按副作用判断写入，含使用 GET 的反馈。** 点赞、投币、收藏、删除、发送等须用户明确触发并防重复。结果不明不得自动重放或换协议补发。可核对的先只读刷新，不可核对的发送提示风险，用户确认后再单独操作。不能让一次超时把入口永久锁死。
- 区分 Web、桌面、App、精选和 Story 的刷新语义与分页锚点。App 推荐切换请求列数时重新加载，切换封面比例时保留列表。按设置、可见性、内容和账号代次上报。曝光、点击、移动心跳、云端历史和本地续播分别验证，确认云端进度要读回历史。
- 通过 `CredentialStore` 使用系统安全存储，失败不退回明文。凭据不写普通 JSON、SQLite、fixture、设置导出或源码。Cookie 遵守域、路径、secure 和有效期，重定向不泄漏凭据，保留系统 TLS 验证。短链解析、第三方空降服务和更新检查走隔离的无凭据请求。

## 播放、弹幕与投屏

### 会话、输出和恢复

- 视频、影视、课程、直播和离线共用 [PlaybackManager](lib/features/playback/application/playback_manager.dart) 与 [PlaybackSession](lib/features/playback/application/playback_session.dart)。每个播放标签一个会话、一个活动引擎，通过 `PlayerEngine`、`VideoOutput`、`VideoSurface` 接入。全屏、小窗、布局和 surface 切换不能产生第二路音频。预览和预载独立限额，不触发正式播放上报。
- 只有多标签且开启 `allowConcurrentPlayback` 才允许并发播放。互斥时先等旧会话暂停再允许目标播放。导航暂停保留源、位置和用户意图，手动暂停不得自动恢复。账号变化停止全部会话，退出等待正在释放的原生资源。后台连播不能依赖下一帧或可见页面的回调。
- DASH 验证音视频配对、两轨就绪与实际推进。原生请求不经 Dio，单独核对 headers、Range 和重定向。seek、换 P、切画质、切引擎及刷新地址要隔离旧事件，按操作语义保留用户意图。区分请求目标、引擎确认位置和实际呈现帧，音频有进度不能证明画面正常。
- 正常播放和短时断供交给 mpv 缓冲与续读。明确错误、持续欠载或反复停滞才触发应用恢复。在线点播同一次故障的首开失败、读错、换线和地址刷新共用一次自动恢复机会，越过原卡点持续推进后才重置。核对两轨有效期及拒绝信号，刷新保留内容、选轨、倍速、音量与确认位置，不按定时器重开媒体，不改写签名 URL。
- 直播断流先核对房间状态，区分下播、重连和同画质／协议／编码换线，遵守手选线路。离线不走在线恢复。修改恢复逻辑同时验证正常播放、短断供原线恢复、故障触发、次数耗尽及暂停／换源时取消。
- HDR、杜比视界、JOC 和硬解核对片源、实际后端、解码、输出与接收端。Android 注意 mpv 与 Media3 的选路和回退。同内容、画质、编码、驱动和输出设备下分别看解码掉帧、画面呈现和 Flutter 合成，避免为单设备问题改全局默认值。

### 弹幕和队列

- 点播以确认位置决定加载和触发，独立动画时钟控制滚动与停留。暂停／缓冲冻结，确认 seek 后重建。按倍速换算预取时间，从有序分段连续追加半开区间。空区间和过滤后为空的区间也推进游标。隐藏时停读并释放绘制资源，恢复时按确认位置重建。
- 分别限制响应、解压、保留内存、绘制和离线文件。**不要恢复点播每段或待调度队列的固定条数截断。** 调度过载只对到期积压采样。覆盖密集连续播放、跨段、倍速、回看、去重和碰撞。直播按单调到达时间调度，聊天和待显示消息有界。复杂解码交给受限 isolate，绘制留在 UI isolate，保留随刷新率运行的 Ticker。
- 稍后再看、收藏、订阅合集和 UP 投稿共用[队列控制器](lib/features/video/application/playback_queue_controller.dart)和 [VideoQueueSequence](lib/features/video/domain/video_queue_order.dart)。顺序、倒序、随机仅作用于当前队列，保留当前项、进度和分 P 顺序。列表、选集、上一项／下一项、连播与投屏顺序一致。随机只打乱已加载范围，按需接续分页。

### 投屏

- [CastingController](lib/features/playback/application/casting_controller.dart) 绑定发起播放页。区分通用 DLNA、设备声明的 Nirvana 扩展和 NVA 控制，校验设备、控制地址与当前媒体身份，保留原始签名地址。画质依据本次 TV 取流的可播结果与实际协商档位，不照搬本地档位或 `accept_quality`。
- 起播参数、命令应答和电视实际进度分开。按协议转换秒／毫秒，未知时间保留未知。seek 待确认时隔离旧进度与旧完播事件，切集后旧轮询不得改新状态。由 BiliSail 推进队列，凭当前节目有效片尾证据续播，避免提前切集或重复推进。模拟接收端测试和真实电视验收分别记录。

## 下载、封装与离线

- 队列归进程级仓储，关页不停止，账号变化暂停旧任务，重启等用户显式继续。批量选择精确到分 P 或剧集，任务去重还要区分画质、编码、音质和保存格式。选项来自当前分 P 或剧集实际返回的 DASH 轨道，入队后逐项解析。单项和提供选项的当前分集严格匹配所选画质与编码。批量中的其他项取不高于所选画质的最高可用档位，同档优先所选编码。缺首选音质按优先级回退。
- 断点续传核对 206、Content-Range、长度、ETag 和刷新前后的资源身份，带签名的 URL 和凭据不落盘。临时文件关闭、原子改名、manifest 和 SQLite 更新按可恢复顺序提交。校验目录归属、文件名、符号链接和删除边界。普通缓存清理不触碰离线媒体。
- 封装在 worker isolate 中执行，仓储负责取消、超时、临时文件和发布。兼容旧任务、音视频分轨、MP4 和 MKV，支持的 AAC、FLAC、E-AC-3 音轨原样复制。使用包内固定源码配方，不借用系统 FFmpeg，不提交预构建二进制，分发保留许可和可重建材料。
- 离线播放使用本地文件、字幕、弹幕和元数据。打开、刷新或启动不重算整文件哈希，不按历史大小或修改时间拒播。区分分轨缺失和已合并单文件，播放失败不删除任务。已完成项的归组不改变任务身份，显式“在线观看”才进入对应在线分 P 或剧集。

## 构建与设备操作

[发行脚本](tool/build-release.ps1) 覆盖 Windows x64／ARM64、Android arm64／ARMv7、macOS arm64／x64、iOS arm64（未签名 IPA）和 Linux x64（Flatpak、AppImage、DEB）。按主机和架构准备原生资产。单独 Flutter 构建前先准备 mux，例如 `./tool/build-download-mux.ps1 -Target windows-x64`。发行脚本已包含此步骤。Windows x64 入口为 `build/windows/x64/runner/Release/bilisail.exe`，保留整个 Release 目录。

### Android 本地测试

- 手机、平板、电视共用同一架构的 APK。Debug、Profile、Release 开发包统一使用 **`dev.bilisail.bilisail.test`（BiliSail 测试版）**，普通入口 `lib/main.dart`。仅按明确要求进行正式包 `dev.bilisail.bilisail` 的安装或升级验收。不复制正式包凭据，不卸载或迁移历史 `.primaryswitch` 包。
- 使用 [开发构建脚本](tool/build-android-development.ps1)，默认 Release、`android-arm64`，包含对应 mux。按[目标映射](tool/android-targets.json)和设备实际 ABI 选包，优先 arm64，其次 ARMv7。`android-x64` 仅供开发模拟器。共用包 minSdk 24，电视首批验收从 API 28 起，低版本注意原生 Vulkan 符号风险。
- 仅构建时不安装。要求安装时须指定设备，脚本覆盖安装并启动。APK、SHA-256 和元信息位于 `build/development/<Target>/`，默认文件名 `BiliSail-test-arm64-release.apk`。

```powershell
# 默认开发 Release
./tool/build-android-development.ps1

# 指定测试目标和设备时替换设备 ID
./tool/build-android-development.ps1 -Target android-arm64 -Mode Release -Install -DeviceId '<device-id>'
```

- 开发构建传 `--android-project-arg=bilisailDevelopmentBuild=true`，正式构建不传。开发 APK 构建不要加 `--no-pub`，避免切换模式时残留开发插件注册，不手改 GeneratedPluginRegistrant。开发 Release 使用本地开发签名，不上传为正式包。
- 三种模式共用原有 debug keystore（默认 `%USERPROFILE%/.android/debug.keystore`），保留证书指纹。安装前核对设备 ID、API、ABI、APK 名称、包名、版本、原生库与签名，Release 须不可调试。用 `adb install -r` 覆盖，失败先查签名和版本，禁止自动卸载、清数据、强制降级或换密钥。
- `flutter drive` 使用测试身份并带 `--keep-app-running`。fixture 测试前保留本次普通入口开发 Release，结束在 `finally` 中覆盖恢复并还原临时设备设置，参考[底栏基准](tool/test-android-primary-switch.ps1)。[电视导航脚本](tool/test-android-tv-navigation.ps1) 会重启测试进程，只在指定的空闲 Leanback 模拟器与普通测试包上运行。模拟器、ARMv7／arm64 实机、实体遥控和手机回归分别记录。

## 检查与排障

- **纯文档**检查相对链接、源码路径、命令、术语和 `git diff --check`，无需整套 Flutter 检查或构建。
- **代码**先跑定向检查，再从根目录用 PowerShell 7 运行 [check.ps1](tool/check.ps1)，以下按依赖情况选一。普通 CI 不使用真实账号或执行线上账户写入。协议、竞态、播放状态机和迁移补行为测试，优先 fake clock、transport、Repository、player 和脱敏 fixture。低风险样式按需补测。

```powershell
./tool/check.ps1                     # 常规检查
./tool/check.ps1 -SkipPub            # 根应用和四包均已解析且依赖未变
./tool/check.ps1 -EnforceLockfile    # 验证锁文件及可复现解析
```

- `-Stage Lint` 含打包边界、格式和覆盖子包的根分析。`-Stage RootTests` 与 `-Stage PackageTests` 分别检查根应用与独立包。同一工作区宜串行。单跑时 `bili_api` 用 `dart analyze`／`dart test`，根应用和其他包用 `flutter analyze`／`flutter test`。定向测试和分片只报告对应范围。
- 未配置 `BILI_MUX_LIBRARY` 时原生封装用例会跳过，完整验证按包说明配置该库与 `BILI_MUX_FFPROBE`。原生播放改动在受影响目标构建、运行和验证。Windows 按改动运行[媒体](tool/test-windows-media.ps1)或 [PGC／直播](tool/test-windows-content.ps1)回归。改原生释放或 IME 时分别补跑[资源释放](tool/test-windows-video-dispose.ps1)或[输入法](tool/test-windows-ime.ps1)回归。公开在线烟测显式加 `-Online`，真实账号操作须另有授权。
- 性能用 Profile／Release 和可比负载，记录平台、版本、构建模式、样本和测量口径。分开报告离线检查、构建、安装启动、原生播放、线上读写、性能和远端 CI。按键注入不能代替真实输入法候选、中文提交或遥控手感验收，视觉效果需运行确认。
- 排障按版本、时间、PID、会话与源代次串联日志。区分退出方式与根因，单凭 SIGKILL 或日志中断不能判定 OOM。沿用[本地日志](lib/core/logging)和[主动导出](lib/features/settings/data/diagnostic_log_export_repository.dart)，限制体积和频率，尽量保留重启后可查的证据。过滤 Cookie、token、二维码 key、URL 查询串、私信正文和原生敏感输出，不新增自动遥测。

## README 与发布

- [README](README.md) 面向访客，保留品牌开头、功能、截图、下载、使用声明、许可和 Star 趋势。保留唯一一对 `release-downloads:start`／`release-downloads:end` 注释及平台行，下载链接由[生成器](tool/update-readme-downloads.cjs)按实际附件更新。涉及下载表或生成器时运行 `node --test tool/test-readme-downloads.cjs`。
- [CI](.github/workflows/ci.yml) 产物按提交、完整版本和目标复用，核对校验值、签名与来源。分支触发的 [Release 工作流](.github/workflows/release.yml) 在草稿、附件和保留数量校验成功后单独回写版本。核对打包 SHA 和完整版本号（含构建号），不要从当前 `pubspec.yaml` 推断已发布版本。
- Release 附件包括安装包、Windows 公钥证书、汇总 ZIP 和第三方说明。各平台的 SHA-256、构建元信息与 mux 源码归档在 Actions 产物和汇总 ZIP 中核对，不单独附到 Release。
- 撰写发布说明时，核对从用户指定基线到实际打包 SHA 的变更，沿用中文格式和指定的重要提醒。更新对应草稿，仅在明确要求时公开发布。写入后按 Release ID 复核 tag、目标提交、正文、草稿／预发布状态及附件，公开发布后另查下载表更新结果。

