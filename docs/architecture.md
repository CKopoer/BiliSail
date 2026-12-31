# 整体系统架构

日期：2026-10-05。状态：本文件描述完整目标架构；0.1.0 已实现 Windows 预览闭环，逐项证据见 [M0 实测记录](validation/m0-results.md)。其他平台和长期稳定性仍待验。

## 1. 目标与范围

BiliSail（哔帆）是一个专注观看体验的跨平台 Bilibili 第三方客户端，以视频和直播为中心。首要目标是播放稳定、弹幕流畅、移动与桌面交互自然，以及 API 变化时可以局部修复。

首批交付 Android arm64、Windows x64、macOS arm64。Windows 先作为本地调试入口，但 Android 和 macOS 从 M0 就必须进入验证矩阵。2026-10-26 增加 iOS arm64（iOS 15+）和 Linux x64 的工程与 CI：前者输出未签名 IPA，后者输出 Flatpak／AppImage，2026-12-12 增加 DEB。两端的构建和设备验收状态见[扩展记录](validation/ios-linux.md)。2026-10-29 增加 macOS Intel x64 的 CI 与独立 DMG 打包配置，最低 macOS 13（Native Assets 迁移后）；CI #221 的两种 macOS 架构均通过构建、启动与合成 Keychain 验证，设备安装升级和音画验收仍待完成，见 [CI/CD](validation/ci-cd.md#macos-dmg-安装)。Android x64 用于模拟器；2026-11-07 加入 Windows ARM64 的独立 CI 和安装器配置，Windows 11 ARM64 为目标下限；构建与设备验收边界见 [CI/CD](validation/ci-cd.md#windows-arm64-构建)。Web 不列入本轮范围，其 CORS、Cookie、解码器和后台能力需要单独方案。

初始最低系统为 Android API 24、Windows 10、macOS 12；2026-10-29 的 Native Assets 迁移将 macOS 应用部署下限提高到 13，见[切换方案](predidit-media-migration.md)。M0 选择具体 Flutter SDK 和插件版本后，按它们支持范围的交集锁定最终下限和 ABI，不引用某个播放器包的较低系统要求代替 Flutter 的要求。[Flutter 支持平台](https://docs.flutter.dev/reference/supported-platforms)

### 功能层次

| 阶段 | 纳入能力 |
| --- | --- |
| 核心 MVP（M2） | 游客浏览、扫码登录、首页、搜索、视频详情/分 P、UGC 点播、普通弹幕、字幕、清晰度/倍速、全屏、设置、本地续播 |
| 日常使用（M3） | 直播观看与弹幕、动态只读、UP 主空间、收藏/稍后再看/云历史、评论阅读、用户显式触发的点赞/投币/收藏 |
| 完整版本（M4） | 下载与离线播放、PGC 番剧/影视、媒体键、平台支持时的后台音频/PiP、体验完善 |
| 后续扩展 | 评论/弹幕发送、私信、发动态、多账号切换、多窗口、高级弹幕、更多系统 |

不在初期实现服务端账号代理、视频转码服务、插件市场、广告系统、付费权限替代或完整复刻 UWP 的全部功能。PGC 权限、地区、账号状态按服务端结果展示。

按用户本轮需求已提前接入番剧/国创/放映厅的影视页和直播房间页，三类播放页面共用 `PlaybackSession` 契约，各播放标签持有独立实例。多标签可按播放设置允许并发，单／双标签或关闭并发开关时由 `PlaybackManager` 协调互斥。这只完成这些模块的内置观看闭环，不代表完整 M3/M4 或三端 M0 验收；实际协议、历史迁移与未测项见 [影视与直播内置播放](validation/content-playback.md) 和 [多标签并发播放](validation/multi-tab-playback.md)。

## 2. 技术栈与决策

按用户要求提前实现头像账号菜单与 Web 消息收件箱，见 [账号菜单与消息](validation/account-messages.md)。`auth` 负责账号摘要和菜单，`messages` 的纯 Dart Repository 契约与应用控制器负责读取、私信发送和已读回执；`app` 通过账号消息指示端口注入未读数，避免两个 Feature 循环依赖。账号 scope、session epoch、请求代次共同隔离旧响应；私信与草稿只在有界内存中保留。此项不代表完整 M3/M4 或三端验收。

2026-11-05 消息重构沿用 Web Cookie 边界，增加不可变的富消息卡片/详情/链接及可选会话管理端口；协议包解析，Repository 映射，页面仅渲染领域数据。窄屏以四类通知入口和私信列表组织，宽屏分类、会话与正文分栏，按内容区可用宽度适配。支持的公开视频、影视、直播和用户链接由组合根映射到既有工作区页面，其他目标沿用外链限制。方案、参考许可、单次写入与验收记录见[消息中心重构](validation/messages-redesign-2026-11-05.md)。

单栏布局下，打开私信会话后由聊天详情占用底栏空间，滚动正文时保持该布局，返回会话列表后恢复工作区底栏。宽屏分栏沿用工作区导航设置。

同日第二轮增加可选私信发送与消息中心管理端口，表情／图片、服务器消息设置和聊天管理继续与普通应用偏好分离；图片只保留有界内存，显式发送才上传。通知的直接回复以独立评论控制器实例和共享发送框完成，保持评论目标、root/parent 与账号隔离，避免修改已打开视频页的回复目标。界面、协议与验证见[消息表情、发送与管理入口](validation/messages-rich-composition-2026-11-05.md)。

| 层面 | 方案 | 理由与限制 |
| --- | --- | --- |
| UI | Flutter stable + Dart，Material 3 为基础的自有主题 | 共用组件与状态，按窗口和输入方式调整布局 |
| 状态与注入 | `flutter_riverpod`，Notifier/AsyncNotifier | Provider 负责组装和生命周期；不再叠加全局 service locator |
| 路由 | `go_router` | 声明式路由、导航栈、深链入口 |
| API | 纯 Dart `bili_api` + `dio` | 便于单测和协议调整；HTTP 客户端不泄漏到界面 |
| 数据模型 | Dart 不可变类型；复杂联合状态按需用 `freezed`，JSON 按需生成 | Domain 不依赖 JSON/Protobuf 字段；避免为简单类型强制生成 |
| 播放 | `bili_player` 封装 `media_kit`、`media_kit_video` 和视频原生库 | 仅保留 media_kit；已删除或未识别的历史后端设置回退，见[清理记录](validation/fvp-removal-2026-11-12.md)；逐平台 DASH、请求头和输出验收分别记录 |
| 下载合并 | `bili_mux` 的精简原生 MP4 封装与 Dart FFI | 只读写已下载的本地文件，不访问播放器内部 ABI；三端验证见[合并记录](validation/download-muxing-results.md) |
| 弹幕 | `bili_danmaku`：Dart 调度 + `canvas_danmaku` 绘制适配 | 保留确认媒体／到达时钟、布局、字体效果和有界缓存；上游负责批量 Canvas 合成，见[迁移](predidit-media-migration.md) |
| 持久化 | Drift/SQLite、安全存储、文件缓存 | 结构化数据、凭据、媒体文件分别管理 |
| 并发 | Dart async + 有界任务队列；重解析放 isolate | 不把异步网络请求等同于 CPU 并行 |
| 原生系统能力 | Flutter 插件，缺口才写 Kotlin/Swift/C++ 适配 | 仅平台层接触系统 API |
| Rust | 暂不作为 MVP 必需依赖 | 通过性能数据或明确的跨语言复用需求决定是否引入 FRB |

UI/数据分离与 Repository 边界参考 [Flutter 架构建议](https://docs.flutter.dev/app-architecture/recommendations)。选 Riverpod、按功能组织目录和下面的包边界是本项目决定。包版本在 M0 实际解析、构建后锁定，设计阶段不写猜测版本。

## 3. 系统上下文与依赖

应用默认直接连接 Bilibili 的 API、媒体 CDN 与直播消息服务，不部署中间服务。账号凭据保存在本机；UI 不直接发协议请求。

```mermaid
flowchart TB
  User[用户] --> UI[Flutter 页面与自适应导航]
  UI --> App[应用控制器与业务用例]
  App --> Repos[领域 Repository 接口]
  Data[Repository 数据实现] -. 实现 .-> Repos
  Data --> API[bili_api：HTTP / Protobuf / WebSocket]
  Data --> Storage[SQLite / 文件 / 安全存储]
  API --> Bili[Bilibili API 与直播消息服务]
  App --> Session[PlaybackSession 播放编排]
  Session --> Player[bili_player 后端适配]
  Player --> Native[media_kit 原生播放器]
  Native --> CDN[媒体 CDN / 本地媒体]
  Session --> DM[bili_danmaku 调度与渲染]
  Session --> Platform[PlatformServices 系统能力]
```

注意：原生播放器自己访问 CDN，Dart 的 Dio 拦截器不会自动作用于它。媒体请求头、重定向、范围请求和 URL 更新必须由播放适配层单独处理。

### 编译依赖规则

1. `presentation` 依赖本功能 `application`、领域模型及共享 UI；允许使用 bili_player/bili_danmaku 的公开视图和渲染接口，不引用 API DTO、数据库行或具体播放器后端。
2. `application` 编排 Repository 接口和播放/平台端口；简单读列表可直接调用 Repository，无须为每个方法创建 UseCase。
3. `domain` 只包含 Dart 模型、规则、Repository/端口契约，不依赖 Flutter、Riverpod、Dio、SQLite 或原生插件。
4. `data` 实现 Repository，转换远端模型和数据库记录，决定缓存策略。
5. `app` 是组合根，可以引用各实现并注入；禁止在其他层任意查找全局实例。
6. Feature 间可依赖对方公开的领域契约；禁止依赖对方 presentation/data，禁止形成环。真正共用的标识和结果类型才提到 `lib/domain`。
7. `core` 只容纳通用基础能力，不依赖 Feature；三个独立包不反向引用主应用，也不互相持有业务状态。

## 4. 代码组织

当前使用一个 Flutter 应用和三个可独立测试的包；不为每个业务页面创建 package。下面的树仍包括未实施阶段的目标目录，实际目录以仓库文件为准。

```text
bilisail/                         # 工程名；本地检出目录目前仍为 bili-lite
├── AGENTS.md
├── docs/
├── pubspec.yaml                   # 根 Flutter 应用；初始化时创建
├── pubspec.lock                   # 应用依赖锁文件，提交
├── analysis_options.yaml
├── lib/
│   ├── main.dart
│   ├── app/                       # bootstrap、依赖组装、router、theme、shell
│   ├── core/                      # storage、platform、logging、clock、通用工具
│   ├── domain/                    # AccountScope、VideoId、PlaybackTarget、Result
│   ├── shared/ui/                 # 卡片、空态、错误态、分页、焦点、设计 token
│   └── features/
│       ├── auth/
│       ├── feed/
│       ├── search/
│       ├── video/
│       ├── playback/
│       ├── live/
│       ├── library/               # 收藏、历史、稍后再看
│       ├── profile/
│       ├── dynamic/
│       ├── comments/
│       ├── downloads/
│       ├── pgc/
│       └── settings/
│           ├── domain/            # models、repositories
│           ├── data/              # repositories、mappers、local sources
│           ├── application/       # controllers、必要的 use cases
│           └── presentation/      # screens、widgets
├── packages/
│   ├── bili_api/                  # 纯 Dart：传输、鉴权策略、端点、API 模型、解码
│   │   ├── lib/bili_api.dart      # 显式公共 API，不暴露 src/*
│   │   ├── lib/src/
│   │   ├── proto/                 # 仅采用的 schema 及来源记录
│   │   └── test/fixtures/
│   ├── bili_player/               # 通用 source/engine 契约、media_kit、video surface
│   ├── bili_danmaku/              # 不含网络的事件、调度、轨道布局、Flutter painter
│   └── bili_mux/                  # 本地 MP4 文件封装、精简 FFmpeg 和独立 C ABI
├── test/                         # 镜像根应用的目录
├── integration_test/
├── tool/                         # 可复现检查、生成与基准脚本
├── android/
├── windows/
└── macos/
```

以上为目标布局；每个 Feature 按需使用示例中 settings 下的四层目录，只在对应阶段创建需要的文件。根应用使用本地 path 依赖，M0 不要求 Melos。每个 package 独立声明直接依赖，检查命令必须覆盖各包。

### 独立包的职责

- `bili_api`：返回稳定的远端类型，如 `ApiVideoDetail`、`ApiPlayInfo`；把不同协议 DTO 收敛成这些类型。它不知道 Flutter 页面、用户 UI 设置、SQLite 或离线策略。通过注入的会话提供器、时钟、传输获取所需上下文。
- 主应用的 Repository：将 API 类型映射成产品领域模型，合并本地续播、用户偏好和缓存。无需对完全相同的简单值重复包装，DTO 的缺省语义必须在边界处理。
- `bili_player`：只认识媒体源、轨道、控制命令、事件和播放面板，不认识 bvid、cid、扫码或 Bilibili API。
- 2026-10-23 播放控制、视频输出与合成分别由纯 Dart `PlayerEngine`、`VideoOutput` 和 Flutter `VideoCompositionAdapter` 表达。当前 `MediaKitVideoOutput` 继续提供原 media-kit 画面，应用根注入默认 Flutter 合成，原弹幕与控件保持不变；设计、所有权与验证见[输出与合成拆分](player-output-composition-design.md)。这项拆分不代表原生平台独立合成已实现或性能已提升。
- `bili_danmaku`：只接受时间戳事件和时钟，不发 HTTP，不读取账号或直接订阅某个播放器库。
- `bili_mux`：只接受本地媒体路径、取消和进度，不认识 bvid/cid、账号、下载队列或播放器；任务持久化和原子提交由下载仓储负责。

## 5. 业务模块边界

| 模块 | 主要职责 | 关键协作 |
| --- | --- | --- |
| auth | 扫码、密码和短信登录、会话恢复/失效、退出 | SessionStore、CredentialStore、ApiSessionProvider |
| feed / search | 推荐、热门、关键词与过滤、分页 | CatalogRepository、SearchRepository |
| video | 详情、分 P、合集、关联视频、互动状态 | VideoRepository，输出 PlaybackTarget |
| playback | 内容解析、轨道决策、播放队列、续播/上报 | PlaybackResolver、PlaybackSession、PlayerEngine |
| live | 直播分类/房间、直播状态、消息连接管理 | LiveRepository、LiveChatSession、共享播放器 |
| library | 收藏、稍后再看、历史、本地与云记录 | LibraryRepository、PlaybackProgressStore |
| comments / dynamic / profile | 评论和动态阅读、用户资料 | 各自 Repository，不向全局状态塞原始响应 |

2026-10-07 动态交互已提前接入：`features/comments` 统一管理视频和动态的评论领域、协议映射、排序/分页、楼中楼、点赞、回复与表情；`shared/ui` 提供共用评论区和动态交互组件，页面只消费控制器与领域状态。`CommentTarget(oid, type)` 区分服务端评论身份。视频页只包装播放时间跳转，动态页不依赖视频的 data/presentation。`features/dynamic` 持有按动态 ID、账号会话隔离的点赞/转发操作，首页与空间动态使用同一套交互；基础动态卡片只接收动作回调。旧视频 application/domain 入口和富评论组件保留薄导出用于现有调用。具体协议与验证边界见 [动态交互](validation/dynamic-interactions.md)。
| downloads | 队列、断点、任务落盘、离线媒体索引 | DownloadRepository、TransferEngine、PlaybackResolver |
| pgc | season/episode、权限与选集 | PgcRepository，共用 PlaybackSession |
| settings | 播放、弹幕、主题、缓存与网络偏好 | SettingsRepository、类型化设置迁移 |

`video` 负责内容页面，`playback` 负责“正在播放什么及如何播放”。离开详情页、全屏切换或宽度变化不会无条件重建播放器。

## 6. 状态、生命周期与并发

2026-11-11 动态管理使用独立领域端口、按动态 ID 隔离的控制器，以及账号／epoch 隔离的有界覆盖和写入锁；列表在自然高度计算前合并、过滤。编辑器用局部 ProviderScope 保留既有内容，独立于新动态草稿。投票由独立 Repository／控制器处理，卡片和行内链接共用应用内对话框，不在页面解析协议或直接写账号。详见[动态操作菜单与投票](validation/dynamic-operations-and-voting-2026-11-11.md)。

2026-11-11 新动态发布沿用进程内一份账号／epoch隔离草稿，纯Dart领域模型持有标题、富文本范围、发布设置、投票和预约；application编排上传、附件创建及最终投稿，data映射协议。所有写入由总表单的显式提交触发，已确认附件在重试中复用，结果不明锁定重复写入。自适应编辑器和子表单复用共享主题／对话框，未增加持久化设置或平台依赖；具体边界见[动态发布能力](validation/dynamic-publishing-parity-2026-11-11.md)。

### 三类状态

| 类型 | 生命周期 | 示例 |
| --- | --- | --- |
| 进程级服务 | bootstrap 到退出 | DB、SettingsRepository、SessionStore、日志、播放管理器、下载队列 |
| 页面/查询状态 | 打开的工作区页面及其带参数 provider | 搜索关键词、分页、评论展开、详情请求；切换保留，关闭标签、单页出栈或账号变化释放 |
| 高频运行状态 | 播放会话/Canvas 内部 | position、弹幕帧、缓冲更新；局部 Stream/Listenable，不驱动全页 rebuild |

Riverpod 负责状态订阅和注入，不承担弹幕逐帧广播。路由 provider 用销毁回调取消请求和订阅；有意跨页面存活的服务必须显式管理，不能因自动释放误停播放。[Riverpod 自动释放](https://riverpod.dev/docs/concepts2/auto_dispose)

播放倍速和音量各有一份应用运行期间的共享内存记录，由 app 创建并注入各播放会话。播放页明确调整后，后续新源继承最近成功选择；已有播放源保持自己的速度和音量，重启回到持久化设置中的默认值。倍速仅用于点播，长按临时加速不写入；音量也覆盖直播。状态归属和验证见 [应用会话内继承倍速与音量](validation/session-playback-rate.md)。

2026-11-08 听视频改为本次应用运行期间的全局选择，由组合根创建 `PlaybackListeningMode` 并注入全部正式播放会话。手动切换同步已有点播会话，后续新视频、分 P／剧集、连续播放和返回历史页均使用最新选择；进度与播放／暂停意图仍由各会话持有。停止、关闭播放页和账号清理不清除此选择，应用重启恢复视频模式；不落盘，不受旧页面模式检查点覆盖。直播保持原播放源并保留全局选择，独立音轨限制及验证见[听视频](validation/listen-video.md#运行期全局模式2026-11-08)。

### 身份与旧请求隔离

`AccountScope = guest | user(mid)`，`SessionEpoch` 在登录、退出和切换账号时递增。请求和持久化写入携带发起时的 scope/epoch：返回后若不匹配则丢弃。不能把 A 账号的异步响应写入 B 账号缓存。

搜索和分页还有 `QueryGeneration`；换关键词即取消旧请求，列表按稳定 ID 去重，cursor 原样保留，不能统一假设所有接口都用页码。

2026-10-11 首页频道按工作区 controller 的独立状态订阅；分页使用 ID 索引与 128 项分块不可变快照，保留完整已加载列表，不改服务端游标。该索引随条目增长，不能把减少合并复制解释为列表内存已有界。结构计数和取舍见[P2 优化结果](validation/performance-p2-results-2026-10-11.md)。

`PlaybackManager` 管理打开页面的 `PlaybackSession`，每个播放标签拥有一个独立会话和一台前台引擎，按需创建。单、双标签在同一个播放标签内换源，多标签可独立打开多个播放标签。精选会话可为上一条保留一台暂停静音的引擎，进程另共享一台相邻视频预加载引擎。仅前台引擎有播放权。只有多标签且 `AppSettings.allowConcurrentPlayback` 开启时允许多个会话同时播放；单／双标签或关闭并发开关时，切换播放页先完成旧会话暂停，再允许新会话播放。解析、恢复和播放命令均受会话播放许可约束，避免隐藏页迟到解析造成并发。会话以 generation 隔离异步解析和后端事件。每次 seek 另带 operation ID。退出会话时取消请求、Ticker、流订阅和心跳，并等待 native dispose。

当前工作区将页面可见性与播放所有权分开：未关闭页面持续挂载，隐藏页面移除媒体 surface、绘制和快捷键响应；`WorkspaceActivity` 只改变页面可见性。各标签的 ProviderScope 注入自己的会话，刷新与弹幕发送读取本标签的播放源和确认位置。允许并发时切到其他视频或普通页面，旧视频继续播放；互斥时进入另一播放页会暂停旧会话，切到普通页面保留最近播放会话。导航暂停保留媒体源、精确位置、播放选项与用户意图，返回或恢复允许并发时沿用原源；手动暂停保持暂停。关闭标签只释放自己的会话；账号变化取消全部会话与请求，应用退出等待全部原生资源和已开始的释放操作。Android 系统后台按各媒体 owner 自动切到独立音轨，回前台恢复原模式；其他移动平台仍暂停，不依赖页面是否可见。后台临时模式不写入页面检查点，系统媒体服务保留到停止／关闭；设备验收边界见[Android 后台听视频](validation/android-background-playback.md)。标签/播放状态仅在进程内保留。

工作区导航支持单／双／多标签，设置保存在既有 preferences 快照。各平台默认单标签，已保存的有效单／双／多标签选择优先。三种模式共用页面身份、访问历史和 PageStorage；切换模式不重建页面。单标签按实际访问顺序返回视频及普通页面，连续打开不同视频共用播放会话，返回时按历史重新打开对应的源并恢复进度和播放偏好，详见[单标签记录](validation/single-page-navigation.md)。双标签在 Windows/macOS 将浏览与播放分别展示在主窗口与唯一独立播放窗口，Android 在应用内切换两个页面；新媒体复用播放会话，桌面两个 view 共享同一 engine 和进程级依赖。macOS 原生入口先启动 headless engine，再由 Dart 创建明确的主窗口，主窗口服务按 view 注入，不经 window_manager 的 implicit 控制器路径；播放窗口沿用共享适配。原生预检与验证边界见[专项记录](validation/macos-dual-playback-crash.md)。播放窗内返回会恢复历史媒体和播放选项，关闭播放窗回到原浏览页。只有多标签且并发开关开启时允许多个播放会话同时播放。

顶部／系统返回优先处理页内详情，然后按访问顺序或双标签媒体历史回退，不把频道、设置分类、分 P 或选集的同页更新写成新记录。首页、动态、直播、我的共用固定根标签，一级切换不写入返回历史；首页和我的各自保留列表与筛选状态。双标签返回会关闭离开的临时浏览页；媒体返回历史为空时关闭播放窗口。多标签不显示左上角返回按钮，未关闭页面继续保留。关闭页面取消请求并清理播放 owner。单、双标签取消访问历史和媒体历史的固定条数上限，页面缓存仍为 16 页，超出缓存的普通页面按路由重建。多标签保留最近 64 次访问，浏览标签最多 16 个（含固定根页），播放标签单独计数，默认 16 个，在「设置 → 播放」中可选择 1–64 个或将容量设为 0 以解除播放标签数量限制。桌面播放窗通过原生标题栏返回与关闭，不增加内容区工具行；激活已最大化的 Windows 播放窗不还原其尺寸。“我的”由账号功能提供标签容器，组合根注入历史、稍后再看、收藏、下载页面；各标签独立保留滚动与控制器，隐藏时不自动分页或接收快捷键。当前实现见[晴湾和双标签实施](ui-redesign/implementation.md)，单标签恢复与历史见[验证记录](validation/single-page-navigation.md)。

评论、动态、消息和专栏正文共用 B 站链接解析。UP 主空间、专栏／文集、动态／图文、视频、影视、课程、直播与话题等受支持的链接进入已有工作区路由。视频分 P、时间点和评论定位由目标页接收。已知内容的直链本地解析，`b23.tv` 短链使用独立无凭据请求读取跳转地址，未支持的网页按来源页面原有规则交给浏览器。

单标签下通过访问历史返回来源页。双标签下，播放链接进入播放槽，空间及专栏等页面进入浏览槽。桌面独立播放窗打开浏览页面时会激活主窗口。多标签下，普通点击打开或切换到目标标签，正文链接可用鼠标中键在后台打开。显式的「在浏览器打开」入口继续打开网页。

2026-10-25 晴湾第五轮将消息、下载、设置也纳入固定根导航。组合根按需保留频道、账号、消息、下载、设置五个分支，各自保留滚动、筛选和刷新目标；接收消息收件人等新导航意图时更新对应分支，其他隐藏分支不参与分页/快捷键。进程级下载、账号监听和账号 epoch 清理边界保持，见[第五轮方案](ui-redesign/fifth-round-plan.md)。

同日第六轮恢复动态页头像和搜索；按后续用户要求，首次从一级导航进入动态时默认选择“动态”子标签，后续保留当前会话的分类选择与显式频道链接。热门采用与番剧等内容筛选相同的左对齐纯文字子标签，和一级页面标签分层。桌面独立播放窗新增应用会话内的正常位置、尺寸及最大化状态记忆，关闭后重开仍恢复；正常矩形与最大化标志分开保存，最小化和全屏不覆盖，应用退出后清除。不进入偏好存储，不改变主窗口和已有播放会话所有权。设计与验证边界见[第六轮方案](ui-redesign/sixth-round-plan.md)。

2026-11-05 针对 #66 增加“外观 → 动态页默认标签”，可选“动态／视频动态”，缺失或非法值继续回退“动态”。偏好跨启动保存，首次进入使用该值，本次运行内仍保留手动切换与显式频道链接；修改偏好后，下次从一级导航进入应用新默认值，不重建工作区或已有页面。持久化与验证见[动态页默认标签](validation/default-dynamic-tab-2026-11-05.md)。

同日第七轮将设置分类栏归入设置页面，按标题、分类栏、内容的顺序展示，并保留路由与分页进度同步。Windows 播放窗最大化恢复移至 SDK 首次原生显示之后，避免首帧 `SW_SHOWNORMAL` 覆盖；一次恢复完成即解除处理，用户主动还原继续更新会话记忆，见[第七轮方案](ui-redesign/seventh-round-plan.md)。

### 启动与退出

1. 初始化 Flutter binding、必要原生插件与脱敏日志。
2. 打开数据库并迁移，读取设置和安全凭据；安全存储失败进入可解释的游客态，不降级为明文存储。
3. 组装容器并显示 AppShell；网络会话验证异步进行，离线不强迫清空有效本地数据。
4. 会话验证通过后刷新账号功能；失败按错误类型处理，网络超时不等于账号失效。
5. 深链解析为类型化 route，恢复播放进度先询问页面策略，不自动执行账户写操作。
6. 后台/退出时提交本地进度和任务断点；强杀时依靠周期性持久化，不依赖最后一次 dispose 一定执行。

macOS 使用 headless engine 后再创建明确的主窗口；主窗挂接完成后通过公开原生生命周期接口同步实际可见性和激活状态，避免激活早于窗口创建时保留禁帧状态。普通启动不强制激活；发布 smoke 在无窗口引擎回放激活生命周期、确认禁帧后，再验证主窗创建与首帧后的正常刷新，见[前台冷启动修复](validation/macos-foreground-startup-2026-11-10.md)。

## 7. 存储与缓存

密码／短信入口采用 App Passport，支持 RSA、极验与绑定手机号验证，成功后复用 SessionRepository 的 nav／UID 校验、双凭据安全提交和回滚。全平台移除官网登录和网页 Cookie 导入，保留已有 Web-only 快照恢复。推荐设置已移除来源说明与 App 身份摘要。协议与验证见[密码／短信 App 登录](validation/password-sms-app-login-2026-11-15.md)。以下推荐接入段落保留 2026-10-27 当时状态。

2026-10-27 推荐流设置以独立 `RecommendationSettings` 嵌入 `AppSettings`，沿用偏好快照、串行保存及失败回退。查询级过滤在应用层执行，普通分页只筛选新响应，调整规则重筛已加载索引，相关视频复用原始远端 Provider；关闭过滤复用原分块快照。刷新可保留最多 200 条旧推荐。App 来源通过 `AppRecommendationFeedRepository` 能力端口接入；身份仓储管理 buvid 和旧授权兼容读取；SessionRepository 统一保存 Cookie 及可选 App token，HD 扫码取得两种凭据，内嵌官网密码/短信仅保存 Web 会话，不再执行 Cookie 换 token 或提供推荐专属扫码。无 App 凭据时仍可使用游客 App 推荐，设置只显示当前推荐身份，设备标识保留内部自动管理。来源/身份版本变更只取消并清空推荐查询及反馈上下文，其他频道、播放器继续保留；隐藏推荐不发起刷新。API 包负责签名、DTO 和 aid 本地转换，不持有产品偏好。设计与验证见[推荐流设置](recommendation-settings-design.md)、[App 推荐](app-recommendation-design.md)、[统一登录](unified-login-design.md)。

2026-10-07 已接入下载与离线播放：进程级 `SqliteDownloadRepository` 持有有界队列，SQLite schema 3 的 `download_tasks` 用一份任务记录事务保存内容身份与双轨断点；实际未创建下表目标设计中的 `download_tracks/download_ranges`。音视频文件、无 URL 的 manifest、字幕/弹幕正文和封面独立落盘，下载设置用 `downloads.v1` 保存。每个 PlaybackSession 注入独立本地/在线适配器，离线标签复用现有管理器与控件，关闭云端进度和空降助手查询，继续保存本地进度。方案、恢复规则及实测见 [下载与离线播放](downloads.md)。

使用 Drift/SQLite 保存结构化记录，重查询通过数据库 isolate 执行；原生平台支持情况见 [Drift 平台文档](https://drift.simonbinder.eu/platforms/)。凭据经 `CredentialStore` 使用 [flutter_secure_storage](https://pub.dev/packages/flutter_secure_storage)，由 M0 验证各系统安装和权限要求。

| 数据 | 位置与所有者 | 清理/恢复规则 |
| --- | --- | --- |
| Cookie、refresh token、可用时的 app token | 安全存储；SessionStore | 不进 SQLite/日志/设置导出；退出删除账号凭据 |
| 主题、音量、弹幕、窗口尺寸 | SQLite settings；SettingsRepository | 类型、默认值、schema version；全局/账号设置区分 |
| 视频详情与列表缓存 | SQLite api_cache；各 Repository | key 含 schema、端点、参数、scope；TTL + stale 标记 |
| 播放进度 | SQLite playback_progress | `(scope, contentKind, contentId, cid)` 唯一键；毫秒、updatedAt、syncState |
| 下载任务/轨道/分段 | SQLite downloads / download_tracks / download_ranges | 事务更新；恢复时核对文件，不能仅信任 DB 的完成标记 |
| 离线媒体/字幕/弹幕 | 应用文件目录与 manifest | 用户删除任务时明确是否删除文件；不由普通缓存清理移除 |
| 封面、临时元数据、弹幕分段 | 有配额的文件缓存 | LRU；当前播放 pin；离线文件独立目录 |

初始缓存策略：动态列表 1 分钟、详情 10 分钟、本地续播实时写入节流 5 秒；它们都是可调整的产品默认值。权限信息和播放 URL 必须重新确认，不把永久 URL 当作资源标识。URL 中的签名参数属于敏感数据，原样持久化时须有实际必要并受保护；默认下载只存内容/轨道标识，恢复时重新解析。

当前图片缓存已实现：app 组合根注入共享公开图片提供器，独立解码 LRU 与账号隔离文件缓存各自限额，设置“缓存图片”默认开启。文件仅保存 URL/scope 摘要、数字时间和图片数据；退出/换账号清理旧私有缓存并阻止迟到响应回写。具体容量、有效期、开关语义与平台验证见 [首页刷新、自动分页与图片缓存](validation/feed-scroll-image-cache.md)。上文其他 API 缓存 TTL 仍是目标设计，不由图片缓存的实现推导为已实现。

2026-10-11 图片缓存所有者持有默认 6 个公共连接 lane，成功的同来源读取复用连接；取消、失败、跨来源重定向和账号边界清理对应资源，继续禁止凭据并保留 TLS 验证。影视详情 Repository 另实现当前 scope／epoch 内最多 8 季、2 分钟 TTL／LRU、同 key 消费者单飞及最多 8 个在途读取，显式刷新绕过旧缓存。此为影视详情的具体策略，不代表表中通用 API 缓存已全部实现；详情缓存不延长播放 URL 的有效期。

2026-10-11 图片交付与可选持久化分离：网络返回后释放传输名额，写入队列限制为 16 项／16 MiB，目录只在初始化扫描一次，后续按索引维护 64 MiB／512 文件配额。图片需求通过消费者租约传递，同 URL 共享、零消费者取消、视口优先于预取；已解码帧保留独立于下载需求。账号与清理代次仍约束回写，关闭服务排空已接纳写入。影视系列使用 Sliver 懒创建，直播和共享播放器按实际字段局部订阅；实现、竞态测试和未测平台见[性能热点第一批结果](validation/performance-hotspots-results-2026-10-11.md)。

数据库迁移按版本递增，提交 schema 和迁移测试；不能用删除数据库解决升级。SQLite 与安全存储之间不能原子提交，SessionStore 使用版本化凭据快照：先写完整安全快照，再切换当前引用；中断时回退最近完整版本。

开启“记住播放进度”后，登录点播优先使用取流响应中匹配当前分 P 或剧集的云端进度。普通视频并行请求播放器信息，复用字幕和章节响应中的进度。原生打开不等待额外的网络请求。补读期间暂缓保存和上报。云端读取失败时保留本地起点，实际播放推进到新的整秒、手动定位成功或完播后恢复上报。游客和离线播放仅使用本地记录。登录点播串行上报最新观察，队列有界且按 scope/epoch 隔离，结果不明时不重放。详见[云端播放进度](validation/cloud-playback-progress.md)。

2026-10-07 按用户要求，观看历史页面与本地续播存储分开：`LibraryRepository` 的页面实现改为 `ApiLibraryRepository`，读取当前账号云端历史并按游标分页，不以本地记录降级替代；SQLite 继续保存续播位置。观看进度和日期显示见 [云端观看历史](validation/cloud-watch-history.md)。

## 8. 平台能力与交互

2026-10-31 视频／影视接入 DLNA 投屏。协议端点在 `bili_api`，内容／凭据映射、设备适配、应用控制器和主题弹窗留在主应用 playback feature，不下沉到通用播放器；局域网设备直接拉流，成功交接后暂停本地会话。来源、平台 capability、取消与验收边界见 [DLNA 投屏](validation/dlna-casting.md)。

2026-11-13 在相同边界内增加直播和 B站接收端分流：纯领域模型表达点播／直播身份与设备服务能力，应用层选择接收端自取或普通媒体地址，data 层编码 UPnP 扩展。电视使用自己的账号；原本地播放器、弹幕和平台能力边界不变，见同一投屏记录。

2026-11-14 修正自动能力分流：设备声明服务不能证明身份投屏已兼容，所有设备默认交接完整媒体地址。实验模式必须由用户在当前面板主动开启，并通过 `CastMedia` 的显式模式传至适配器；切换模式不直接写设备，重投仍由用户触发。回归原因与验证见[云视听加载失败修复](validation/casting-compatibility-regression-2026-11-14.md)。

2026-12-07 起，所有投屏设备接收完整媒体地址。设备在自己的 MediaRenderer 上声明同主机 Nirvana 服务时，交接同时附带电视弹幕和内容身份，遥控器可直接切换弹幕。点播播放模式与下一集统一由 BiliSail 决定。[投屏遥控与连播](validation/casting-remote-player.md)

页面排版按可用宽度调整；各平台工作区默认使用单标签页，用户可在「设置 → 导航与布局」中选择页面导航模式。模式不随窗口宽度或横竖屏变化。默认按安全区内可用宽度选择导航位置，小于 600 逻辑像素使用底栏，达到 600 使用侧栏。侧栏默认采用图标在上、文字在下的样式。直播归属只按宽度判断：所有平台小于 600 时均归入首页子标签，600 及以上作为独立一级入口，直接显示推荐直播、我的关注、观看记录，并保留头像/搜索；影视频道留在首页。热门包含综合热门、每周必看、入站必刷和排行榜，旧独立排行榜链接归并到热门。工具与分类按内容区可用宽度同排或分行；频道、子标签与工作区标签继续支持横向拖动及桌面普通鼠标滚轮。视频卡片、懒加载网格和播放详情分栏继续使用既有组件与局部宽度约束，见决策 D44。共享网格允许约 160 逻辑像素宽的三列卡片，较宽区域按 260 的常规参考卡宽增加到四列或更多，默认字号下三列切四列的网格可用宽度为 1100；文字放大时提高参考卡宽。平板阈值与验收边界见[共享视频卡片](validation/shared-video-cards.md)。播放器保持宽高比，窄窗口也能完整操作。

设置页按「界面与浏览」「视频与直播」「系统与工具」组织分类。标准界面按内容区可用宽度选择目录与详情并排或单栏逐级进入，文字放大时提高分栏阈值。移动端先从详情返回目录，再沿工作区原路径返回。电视保留独立的方向键分类和步进控件。旧分类链接和偏好兼容规则见 [D104](decisions.md#d104设置目录与详情)。

2026-11-14 外观设置增加共享视频网格逐列阈值、导航栏两级自动切换宽度和视频／影视页左右布局宽度，默认保留现有算法与 600／1600／1000 断点。导航设置在同一个弹窗分别调整底栏／侧边栏位置和完整侧栏展开阈值，手机小屏保护与手动导航样式保留。配置通过 `AppSettings` 与共享布局 Scope 注入主窗口和独立播放窗口，多滑块编辑器支持触摸、鼠标、键盘和精确输入；快照版本 49、数据库版本仍为 3。2026-11-19 起直播间也使用同一播放阈值，见[响应式布局阈值设置](validation/responsive-layout-settings-2026-11-14.md)。

2026-10-07 首页视频频道、其他首页子标签、观看历史和搜索结果已改用按视口懒创建的 Sliver 列表；共享视频网格使用 `SliverVideoGrid` / `SliverResponsiveCardGrid`，按行保留自然高度与原有响应式列数。行委托只在数据、动作或横向布局改变时更新，滚动位置变化不替换委托；分页尾部和回顶部按钮单独更新。页面的领域列表仍完整保留，稍后再看队列使用完整列表；屏幕外卡片释放自己的悬停预览资源，隐藏子标签保留列表滚动位置。具体性能证据和平台边界见 [列表滚动性能修复](validation/feed-scroll-performance.md)。

2026-10-31 共享卡片 Sliver 额外保留最多 512 行已测量高度，仅用于长距离反向滚动时跳过不可见中间行的重复创建和布局；缺失测量时沿用框架定位，内容、字体和布局变化使旧测量失效。缓存不持有卡片或媒体资源，自然高度、视口缓存范围及原回顶动画保持，见[长列表回到顶部](validation/scroll-to-top-performance-2026-10-31.md)。

2026-11-18 收紧共享列表与保活标签的更新范围：行高缓存只记录即将从开头回收的行；滚动分页只在活动且可分页、无在途请求并接近尾部时调度；稍后再看状态流只由显示操作的活动卡片订阅。共享加载状态在指示器叶子暂停隐藏动画，热门页在列表数据未变时复用网格委托，继续保留组件状态、独立滚动位置、隐藏页 Provider 更新和原业务所有权。定位、回归与平台验证边界见[视频卡列表与标签生命周期](validation/feed-tab-lifecycle-2026-11-18.md)。

2026-10-27 增加导航栏模式与侧栏偏好：设置可选择自动／底栏／侧边栏，默认自动沿用 600 逻辑像素断点；手动模式固定位置，不随宽度切换。侧栏可选择随窗口宽度、完整侧栏或图标文字上下，默认使用图标文字上下。选择随窗口宽度时，达到展开阈值（默认 1600 逻辑像素）后使用完整侧栏。侧栏布局的窗口顶部提供常驻收起／展开按钮，完全收起时内容区同步扩展；导航栏模式、样式和收起状态经设置仓储保存。使用底栏时保留侧栏偏好，直播归组继续按页面宽度判断。动效、状态保留与验证边界见[侧栏与导航栏模式](validation/wide-sidebar.md)。

同日宽屏顶部增加“回到播放页”：浏览其他页面时显示在侧栏开关旁，配色与侧栏开关一致，没有保留的播放页时以灰色禁用状态显示，侧栏收起后仍保留。单／双／多标签共用最近访问且未关闭的播放页选择，桌面双标签唤回已有独立播放窗口；不重建页面或播放会话。工作区按开放页面去重保留媒体访问顺序，独立于有界返回历史，关闭当前目标后回退到上一个保留的播放页。行为与验证见[宽屏返回播放页](validation/wide-sidebar.md#宽屏返回播放页2026-10-27)。

Android 工作区预测式返回动画随根页面导航栏布局启停：底栏布局启用，侧栏布局仅执行普通返回。自动模式按安全区内可用宽度 600 逻辑像素断点切换，手动模式随用户选择。窗口缩放、横竖屏和分屏后自动更新，页面导航模式与缓存页面状态保持；实现与验证见 [Android 预测式返回](validation/android-predictive-back.md)。

桌面提供 hover、右键、滚轮、可见焦点、快捷键和窗口尺寸恢复；移动提供返回栈、横竖屏、触控手势和安全区。文本缩放、屏幕阅读器和键盘访问在共享组件层处理。

2026-10-31 主窗口和独立播放窗口分别持久保存普通大小、位置和最大化，跨账号共用，跨启动恢复；最小化／全屏不覆盖普通状态。原生平台适配在业务数据库和首次显示之前恢复本机呈现记录，不作为产品设置或账号数据；平台范围和验证见[桌面窗口状态持久化](validation/window-geometry-persistence.md)。

iOS 工作区使用触摸拖动驱动页面预览。起始边缘负责导航，普通正文参与手势竞争，横向分页和播放控件保留内容区优先权。确认返回时才切换页面和播放所有权。页内详情、搜索和全屏各自处理最上层返回，见 [iOS 跟手返回](validation/single-page-navigation.md#ios-跟手返回2026-11-23)。

macOS 内容区触控板向右滑动可通过工作区原有返回入口回退页面或视频历史；左侧箭头随拖动反馈，达到距离阈值后松手确认。共享识别器参与 Flutter 手势竞争，保留内层横向列表及播放器进度条的优先权，模态层阻止底层返回。实现和平台验收边界见 [macOS 触控板滑动返回](validation/macos-trackpad-back.md)。

`PlatformServices` 分成小接口：`WindowService`、`AudioSessionService`、`PowerService`、`MediaControlsService`、`PipService`、`FileAccessService`、`ExternalLinkService`。通过 capability 返回支持状态，页面不散落 `Platform.isWindows`。

2026-11-18 Windows 本地图片选择通过共享平台入口接收调用方的 Flutter view ID；runner 解析该视图的顶层窗口，在独立 STA 中创建、显示、取消和释放系统对话框，结果仅在平台线程返回。进程同时只允许一个选择器，调用窗口关闭后取消并丢弃结果；评论、动态和私信复用这一入口。图片读取／格式／容量校验仍在共享 Dart 适配器，草稿与账号隔离仍由原控制器和组件持有，见[Windows 评论选图与窗口归属](validation/windows-comment-image-picker-2026-11-18.md)。

同日 macOS 也沿用显式 view ID 的共享选图入口：runner 在当前 engine 的窗口中匹配视图，用 AppKit 主线程异步 sheet 绑定调用窗口，不依赖隐式视图或应用级同步模态。窗口关闭／应用退出取消选择，迟到回调按请求身份丢弃；图片限制和草稿账号边界沿用共享实现，见[macOS 评论选图与窗口归属](validation/macos-comment-image-picker-2026-11-18.md)。

| 能力 | Android | Windows | macOS |
| --- | --- | --- | --- |
| 前台播放/全屏 | 横屏、音频焦点、耳机断开、系统栏 | 窗口全屏、显示缩放、多显示器 | 原生全屏、Retina、音频路由 |
| 生命周期 | 后台/锁屏/进程回收需单测与真机 | 最小化、休眠、恢复、设备切换 | 最小化、休眠、窗口关闭语义 |
| 媒体键/后台音频 | M4：系统媒体会话及必要服务 | M4：系统媒体控制适配 | M4：Now Playing/媒体键适配 |
| PiP | M4 能力探测与独立适配 | M4 可先实现应用内小窗，系统 PiP 不承诺 | M4 验证原生能力与插件接口 |
| 文件导出 | 系统文件选择/授权 | 用户目录/文件选择 | 沙盒授权/书签，按分发方式验证 |

Android 已接入后台媒体服务，当前 Android／iOS 退后台保留原播放源。设置中的“后台播放”默认开启；关闭后，移动端播放 owner 在 `hidden`／`paused` 自动暂停，返回前台后需手动继续，桌面窗口不受该开关影响。策略、历史自动听视频行为与设备验收边界见[后台播放记录](validation/android-background-playback.md#后台播放开关2026-11-09)。PiP 等能力按实际平台 capability 显示，不从插件支持列表推导设备已验收。

快捷键由 MaterialApp builder 中、根 Navigator 外层的 `AppInputHost` 接收，整个窗口保留一个业务 early key handler 和一个侧键全局 pointer route。`core/input` 为纯 Dart 泛型分发器；公共 domain 持有命令目录；app 组合根编译设置和注册工作区，页面与 PlaybackPanel 注册各自能力。根与 Shell Navigator observer 共用路由账本，普通弹窗隔离底层，全屏标记为播放呈现。普通／全屏视图共享同一播放快捷键 owner，隐藏页不响应。设置保持原 JSON 格式，详细行为和实测边界见[快捷键重构实施记录](shortcut-system/implementation-results.md)。

Windows 的输入法关联由同一宿主按可编辑焦点同步，并由原生 view 的实际焦点约束。原生端在 `WM_KILLFOCUS` 进入 Flutter／系统窗口过程前解除关联；下一次编辑激活直接创建并关联独立的应用所有 HIMC，不经过临时激活线程默认上下文的中间步骤。同一输入法 profile 的打开／转换模式按值保留，新 profile 的模式从现有 TSF 线程状态读取；关联期间 profile 改变时不回写旧模式。重复同步不替换正在编辑的上下文。释放只处理应用创建的 HIMC，不缓存跨输入法切换的借用句柄。非编辑焦点解除 Flutter view 的 IME 关联，以便标点键进入快捷键层。实现、销毁适配器时恢复默认关联及第三方输入法验收边界见[快捷键重构实施记录](shortcut-system/implementation-results.md)。

## 9. 可观测性和故障边界

统一 `AppFailure`：网络、超时、取消、会话失效、访问受限、风控/限流、协议变化、解码、磁盘、未知。保留脱敏的操作 ID、端点名、业务码、阶段和是否可重试。错误解释与恢复动作由应用层映射到 UI。

日志只保留端点名、耗时、状态、重试次数、codec、分辨率、后端版本和非敏感计数；过滤 Cookie、token、二维码 key、URL query、聊天原文及 native player 输出中的 URL。默认本地滚动日志，无自动上传。设置页允许用户主动导出脱敏诊断。

API、播放、弹幕、下载分别设故障边界：弹幕失败不关闭视频，评论失败不让详情整页崩溃，播放失败不删除本地任务。对本地资源、队列、文件句柄与 isolate 都设置有界生命周期。

测试与性能目标见 [实施与验收](implementation-plan.md)；播放细节见 [播放、直播与弹幕](playback-and-danmaku.md)。

