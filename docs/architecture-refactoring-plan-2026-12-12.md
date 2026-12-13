# BiliSail 仓库结构评估与等价重构方案

2026-12-12 · 设计提案，尚未实施 · 以 `master` 的 `4fd19158` 为统计基线，另对照前一提交 `2a02065c`。

## 1. 建议先做什么

**保留一个 Flutter 应用、四个独立包、按功能分层的目录和现有 Riverpod／go_router 体系。** 各端已经在复用业务和播放会话。维护成本主要来自几处互相依赖的业务功能、共享界面反向组装具体页面，以及同一个状态对象同时处理多组异步任务。

推荐第一次交付只处理三个文件级循环，补足行为测试，并试提取点播弹幕输入控件。第二次交付集中处理离线来源、上报身份、队列分页与精选数据。播放内核、原生输出、协议重试均可保持原样。后续拆大文件时，以一次需求需要改动的职责为单位，每次都可单独回退。

| 优先级 | 要解决的问题 | 判断完成的依据 |
| --- | --- | --- |
| P0 | 依赖规则靠人工维护，文件间已有 3 组循环 | 建立可复测的依赖基线，逐组降到 0，输入、分享、系统媒体回归等价 |
| P1 | 7 个功能互相可达，改来源容易牵动播放、投屏和列表 | 迁移 4 个依赖方向，按功能聚合后无环，同一队列在各入口给出相同顺序 |
| P1 | 共享界面同时容纳基础控件和业务容器，部分能力重复判断 | 基础控件可脱离具体业务构建，两种设置入口与两种弹幕输入保持原行为 |
| P2 | 组合根、路由、设置、API 和下载仓储集中了多类变更 | 保持对外接口及所有者，先独立测试编解码、策略和视图，再移动调用方 |
| P3 | 播放、投屏和原生呈现对事件时序敏感 | 在录制的等价输入下比较事件序列，并通过受影响平台的原生回归后再替换 |

本方案不改变页面样式、操作路径、联网策略、设置默认值、数据库格式、依赖版本、原生二进制或发行目标。每项拆分都应能独立带来可验证的好处。无需先把 16 个功能拆成 16 个包。

## 2. 仓库实况

### 2.1 范围和方法

- 以 Git 跟踪的 `lib/**/*.dart`、`packages/*/lib/**/*.dart` 为生产源码，按物理行统计，含注释、空行与 `part` 文件。另复核了工作区未忽略的新文件。根应用、四包以外的原生宿主、第三方源码、测试、构建脚本和资源另看，不混入 Dart 行数。
- 基线共 **721 个文件、177,559 行**。前一提交共 720 个文件、177,016 行。本次登录刷新合入前后的跨功能关系、文件循环及下述四个方向一致。
- 按相对路径和本仓库 `package:` 地址解析行首 `import`、`export`，同一对有向文件去重，`part` 归属原库，不视作独立反向依赖。基线有 3,465 对内部引用。分别对文件图和直接跨功能图计算强连通分量，即组内任意两点都能沿箭头到达对方。后者只统计两端都在不同 `lib/features/<name>` 下的引用。分析不推断动态调用、Provider 覆盖、原生通道或运行时先后关系。
- 核读入口、接口、所有权和代表性调用链。文件数量、行数、引用次数用于确定检查顺序，不能推导缺陷率、帧率、启动耗时、内存或测试覆盖率。

### 2.2 各层实际承担的工作

| 范围 | Dart 文件 | 行数 | 评估与处理 |
| --- | ---: | ---: | --- |
| [主入口](../lib/main.dart) 与 [app](../lib/app) | 19 | 8,934 | 组合根明确。把创建资源、绑定 Provider、工作区路由和视图组装分组，保留一个退出顺序 |
| [core](../lib/core) | 61 | 10,239 | 平台、存储、输入、网络和日志集中。只需整理跨层引用和能力探测 |
| [公共领域](../lib/domain) | 35 | 2,196 | 共用 ID、值对象、取消和错误合理。限制上移范围，避免把业务控制器放进来 |
| [shared](../lib/shared) | 125 | 25,083 | 120 个 UI 文件占 24,772 行。区分无业务依赖的控件和多个入口共用的业务组件 |
| [16 个功能](../lib/features) | 352 | 98,160 | 按需分层有效。页面、应用编排、数据、领域分别为 50,800、23,798、15,595、7,967 行 |
| [bili_api](../packages/bili_api/lib) | 78 | 21,490 | 纯 Dart，传输与业务端点共处的主客户端仍可细分 |
| [bili_player](../packages/bili_player/lib) | 40 | 9,113 | 命令、引擎、输出、合成都有独立入口。实际运行仍需要宿主和定制媒体后端配合 |
| [bili_danmaku](../packages/bili_danmaku/lib) | 8 | 2,136 | 调度和绘制归属清楚，适合独立演进。内容读取与过滤策略仍归应用 |
| [bili_mux](../packages/bili_mux) | 3 | 208 | Dart 仅为 FFI 入口，另有 C++／C ABI 及构建配方。继续与播放器和网络隔离 |

静态扫描未发现四包反向导入主应用、包之间互引或主应用直接使用四包的私有 `src/`。功能之间 129 对文件引用形成 38 个方向，目标为领域层 53 对、应用层 76 对，直接指向其他功能的数据层或展示层均为 0。值得注意的是，76 对中有 38 对指向账号控制器文件，调用方读取账号状态。应保留单一事实来源，逐步只暴露调用方需要的读取面。

[总体架构](architecture.md)第 3、4 节仍有“三个包”的历史描述，目录树已经列出四包。[检查脚本](../tool/check.ps1)、[根依赖](../pubspec.yaml)及实际源码均按四包工作。旧文档的设置版本、目标目录和早期平台状态也不宜直接用作验收条件。

### 2.3 构建、宿主与第三方目录

| 范围 | 现状和调整原则 |
| --- | --- |
| [android](../android)、[windows](../windows)、[macos](../macos)、[ios](../ios)、[linux](../linux)、[apple](../apple) | 宿主处理资源所有权、原生调用和系统事件。Apple 两端已共用部分画面层。后续按通道拆宿主处理器，保留各系统的线程与窗口约束 |
| [tool](../tool) 与 [工作流](../.github/workflows) | 脚本覆盖构建、打包、验证和测试。先增加按任务查找的索引。若按平台归目录，保留已被 CI 和本地命令使用的入口，逐个迁移调用方 |
| [媒体源码处理](../tool/media_kit_sources.py) 和 [补丁目录](../tool/media-kit-patches) | 运行时依赖还包括构建时补丁。基线[根锁文件](../pubspec.lock)和[播放器锁文件](../packages/bili_player/pubspec.lock)中的两个 media-kit 包都解析到 `679e6c07ae560a1cafde48f1a671de99b29d3891`。不要把依赖升级混入等价重构 |
| [third_party](../third_party) 与 [assets](../assets) | [Markdown](../third_party/flutter_markdown_plus/UPSTREAM.md) 和 [滚轮适配](../third_party/smooth_scroll_multiplatform/UPSTREAM.md) 是带来源记录的本地移植。与自有功能分开统计，保留上游差异、字体资源及[第三方说明](../THIRD_PARTY_NOTICES.md) |
| [单元与组件测试](../test)、[集成测试](../integration_test)、各包 test | 按业务行为和公开入口组织。移动实现时，优先保留已有回归场景和真实调用顺序，避免只修改测试去适配新实现 |

### 2.4 哪些大文件值得先拆

以 `git log -100 --no-merges --name-only --pretty=format: 4fd19158` 统计同路径出现的提交次数，含文档等非代码提交作为样本，不跨重命名追溯。

| 文件 | 基线行数 | 最近 100 个非合并提交中涉及次数 | 首个可独立验证的提取点 |
| --- | ---: | ---: | --- |
| [api_client.dart](../packages/bili_api/lib/src/api_client.dart) | 4,461 | 13 | 弹幕二进制解码、评论映射及异常分类 |
| [casting_controller.dart](../lib/features/playback/application/casting_controller.dart) | 1,648 | 11 | 远端状态归约和片尾判定，保留单一轮询与命令入口 |
| [playback_session.dart](../lib/features/playback/application/playback_session.dart) | 4,101 | 9 | 字幕选择、辅助元数据、弹幕窗口，最后才动打开与恢复 |
| [playback_panel.dart](../lib/features/playback/presentation/playback_panel.dart) | 4,797 | 8 | 底部布局、工具栏、控制显隐和指针输入 |
| [settings_screen.dart](../lib/features/settings/presentation/settings_screen.dart) | 1,579 | 8 | 按设置分组拆视图，和播放器弹层共享选项定义 |
| [dependencies.dart](../lib/app/dependencies.dart) | 965 | 8 | 按生命周期分组组装，保留一个 ProviderScope 和关闭流程 |

面板另有两个电视 `part` 共 1,141 行，会话另有精选准备 `part` 858 行。这些文件共享库内私有状态。继续增加 `part` 可以改善定位，却无法独立测试某个状态机。优先提取只依赖明确输入与输出的逻辑。

## 3. 现有复用链路与职责

```mermaid
flowchart TB
  Root["main / AppDependencies"] --> Host["BiliApp · Shell · Router"]
  Root --> Services["账号 · API · 下载 · 数据库 · 日志"]
  Host --> Page["按窗口、账号和标签装配页面"]
  Page --> UIs["视频 · 影视/课程 · 直播 · 离线 · 精选"]
  Page --> Lists["首页 · 搜索 · 动态 · 空间 · 历史"]
  Lists --> Cards["共享卡片、网格、图像、焦点"]
  UIs --> Panel["PlaybackPanel 与内容专属插槽"]
  Root --> Mgr["PlaybackManager"]
  Page --> |按需 acquire / release| Mgr
  Mgr --> Session["PlaybackSession"]
  Panel --> Session
  Session --> Repo["在线 / 离线播放仓储"]
  Repo --> API["bili_api"]
  Repo --> Off["本地媒体与附属数据"]
  Session --> Player["bili_player · 控制与输出"]
  Session --> Danmaku["bili_danmaku · 时钟与绘制"]
  Services --> Mux["bili_mux · 本地封装"]
  Player --> Native["宿主通道与媒体库"]
```

上图表示运行时装配和调用关系。应用中的仓储实现、包和平台服务由组合根注入。原生解码器自行向 CDN 取流，API 客户端的请求头、重试或取消策略不会自动覆盖这条路径。

| 组件组 | 应继续共用 | 应保留的差异或改进 |
| --- | --- | --- |
| `feed / search / library / profile` | 卡片、懒加载网格、图片缓存、滚动和焦点 | 各自持有游标、过滤、点击来源、菜单与恢复位置。收藏首屏捕获与播放页后续分页分开 |
| `dynamic / article / comments / image_viewer` | 富文本、评论面板、图片查看、草稿输入和弹窗 | 内容身份、可执行的写操作、打开文章的路由归属保持明确。评论按 `(oid, type)` 隔离 |
| `auth / messages` | 账号代次和受控的凭据选择、通用输入能力 | 消息通道选择、游标、已读依据和发送结果归消息模块。登录状态变化不能补发旧写入 |
| `video / pgc / live / playback` | 播放会话、画面、控制、布局、焦点、投屏入口 | 视频分 P 和互动节点、影视剧集与跳过区间、直播线路和聊天各自管理 |
| `downloads` | 任务调度、断点、封装、离线数据，接入相同播放器 | 本地播放不走云端上报或在线恢复。移动后台、公共目录和相册权限是平台差异 |
| `settings` | 默认值、保存队列、快照与可复用的设置项 | 设置页和播放器弹层各自决定排版。临时播放状态、窗口几何和电视内存降级独立管理 |

**生命周期优先于目录。** [路由](../lib/app/router.dart)中 `_WorkspacePageScope` 通过账号信息和 epoch 隔离页面，按需 `acquire(tab.id)`，销毁时用原会话 `release`。根页精选另有只在前台工作的所有者。应保持以下边界。

| 所有者 | 可持有 | 不应随着什么变化而重复创建 |
| --- | --- | --- |
| 进程 | 数据库、网络、下载、日志、共享图片缓存、播放管理器 | 路由切换、窗口开关、设备旋转 |
| 账号会话 | 凭据、请求取消域、私有缓存有效性、上报身份 | 单页重建。相同 MID 重新登录也要隔离旧响应 |
| 窗口／视图 | 焦点、窗口状态、弹窗归属、输入路由、布局参数 | 同一窗口的页面切换。不能用全局最后活动窗口替代调用者 |
| 播放标签 | 播放会话、离线适配器、恢复预算和选轨 | 普通／全屏／小窗切换、侧栏与宽窄布局切换 |
| 播放源 | 本次加载的请求、确认位置、字幕、弹幕窗口、恢复证据 | 控件显隐。换源后旧回调不得落回新源 |
| 页面与控件 | 查询、局部草稿、滚动、焦点、动画与订阅 | 高频位置变化。隐藏与销毁有不同的清理责任 |

## 4. 先解除真实循环，再缩小跨功能接口

### 4.1 三组文件循环可以独立修复

| 现有引用链 | 建议改法 | 必须保留 |
| --- | --- | --- |
| [AppInputHost](../lib/core/presentation/app_input_host.dart) ↔ [InputScope](../lib/core/presentation/input_scope.dart) | 把 `InputRouteObserver`、私有路由账本及直接依赖的路由标记放在同一小库，两端共同引用。旧入口可临时导出新声明 | 根与子 Navigator 共享一本账，弹窗、原生编辑、快捷键、全屏归属和 IME 保护一致 |
| [PlaybackManager](../lib/features/playback/application/playback_manager.dart) ↔ [PlaybackSystemMediaController](../lib/features/playback/application/playback_system_media_controller.dart) | 定义管理器实现的窄接口，提供监听、`sessions`、`selectedSession` 和 `stop()`。媒体控制器只依赖此接口 | 仍由管理器创建与关闭媒体控制器，选中会话优先、远端投屏抑制、停止范围和释放时序不变 |
| [动态详情](../lib/shared/ui/dynamic_post_interactions.dart) → [专栏页](../lib/features/article/presentation/article_screen.dart) → 阅读布局 → [专栏操作栏](../lib/features/article/presentation/article_action_bar.dart) → 动态详情 | 先独立提取 `showDynamicShareDialog` 和私有分享视图，操作栏只引入分享入口。随后由 app 注入文章阅读器 builder，解除共享组件对具体页面的反向组装 | 原弹窗内外返回方式、评论定位、原 Provider 容器、账号切换清稿、发送忙碌与未知结果保护 |

这三组是编译引用关系。它们没有证明内存泄漏、死锁或重复播放。修复时无需增加事件总线或二次缓存。

### 4.2 七个功能如何解开

将直接跨功能引用按目录聚合，会出现一个由 `feed、video、profile、live、pgc、playback、downloads` 构成的强连通分量。其中有 15 个内部方向，4 对双向关系。文件级的三个循环全部消除后，这个功能级问题仍可能原样存在。

组内共有 56 对有向文件引用。对 7 个功能枚举 7! = 5,040 个排列。每个排列要求引用只沿一个方向前进，以违反这个顺序的文件对数为代价。4 对双向关系分别至少需要移走 1、1、2、9 对引用。下表方案正好达到 13 对的下界，同时消除所有更长的环。例如按 `downloads → feed → profile → pgc → video → live → playback` 排列，保留下来的内部引用都从前指向后。排列仅用于证明没有环，不表示相邻模块必须互相调用。

| 顺序 | 要调整的方向 | 文件对数 | 迁移后职责 | 剩余互相可达的功能数 |
| --- | --- | ---: | --- | ---: |
| A | `playback → downloads` 和 `playback → feed` | 1 + 1 | 下载侧实现离线适配器，推荐身份改为按上报所需字段提供 | 3 |
| B | `video → profile` | 2 | 空间侧提供分页适配，播放队列只管理窗口与顺序 | 2 |
| C | `video → feed` | 9 | 收藏来源、稍后再看操作、精选数据通过小接口注入 | 0 |

这里是**静态图模拟**，假定替代接口没有引入新的反向边。13 对引用分布在 7 个引用方文件内，不等于只改 7 个文件。它也不衡量实现工时，不能以删除 import、换成汇总导出或把所有代码挪入 shared 作为验收。

为什么选择让视频侧停止直接依赖首页？反向调整也能解环，但需处理首页对视频的 12 对引用，合计 16 对。更重要的是，队列本身已负责处理来自不同页面的内容。让首页、空间各自提供来源适配器，下次新增一种队列就不需要再把新来源的页面控制器引入视频模块。

#### A. 两个播放来源边界

1. [OfflinePlaybackRepository](../lib/features/playback/data/offline_playback_repository.dart) 读取 `DownloadTask`、轨道和本地附属文件，同时实现播放领域的多个接口。可先完整移到 `downloads/data`，继续只依赖播放公开的领域类型，在原 `createSession` 中按会话创建。应用内当前只有组合根直接引用，可一次改完导入，避免留下一条反向导出。后续再分离附属数据解码。禁止把含 `_offline` 和 `_extras` 的实例提升到进程级。
2. [历史上报实现](../lib/features/playback/data/api_playback_history_repository.dart) 仅为 `AppRecommendationRequestIdentity` 类型引用 [首页身份契约](../lib/features/feed/domain/app_recommendation_identity_repository.dart)。已有 `loadAppIdentity` 回调可复用。将请求用的记录类型收敛到仅数据实现可见的公共契约，或在 app 将其投影成上报专用结果。身份存储、刷新和 revision 校验仍有唯一所有者。不得将 token 放进页面状态、日志、设置或队列快照。

两条边需一起完成才能把 7 个功能缩到 3 个。保留其一仍可能通过其他来源绕回播放。两项可分别回退。

#### B. 让来源提供数据，让播放页决定顺序

[PlaybackQueueController](../lib/features/video/application/playback_queue_controller.dart) 的 `build`、`_loadPage`、`_readPage` 当前直接使用空间和首页 Provider、仓储及转换函数。先在视频领域定义“根据来源和页码读取一页”的小接口，保留已有 `PlaybackQueuePage`，通过组合根绑定具体实现。

- 输入为不可变来源描述、页码、已有游标、过滤与取消信号。空间端保留用户、投稿或收藏、排序、关键词及目录 ID。供应者读取当前 scope 和 epoch，发起前及返回后都校验。
- 来源适配器负责把 `HomeEntry` 或空间条目转换成队列项，保留失效项过滤和 ID 语义。首屏捕获仍由浏览侧负责。持续分页不能依赖浏览页保持挂载。
- 控制器保留当前项、加载去重、倒序重启、窗口裁剪、空页限制、重试方向与取消。[VideoQueueSequence](../lib/features/video/domain/video_queue_order.dart) 仍是列表、本地连播与投屏共用的顺序规则。随机顺序只作用于已加载项，同一队列的序列不能因重建重新生成。

#### C. 首页剩余 9 对引用逐项处理

| 视频侧引用方 | 对数 | 具体改法 |
| --- | ---: | --- |
| [队列控制器](../lib/features/video/application/playback_queue_controller.dart) | 3 | 复用 B 的接口，在首页适配器调用现有收藏过滤与映射逻辑 |
| [队列模型](../lib/features/video/domain/watch_later_queue.dart) | 1 | 以收藏来源值替换 `HomeQuery`，保留范围、分区、目录、游标、标题及过滤。首页负责与原查询互转 |
| [视频详情](../lib/features/video/presentation/video_screen.dart) | 3 | 只读取已移除项、待处理状态和当前账号，按稳定视频标识发起删除。由原控制器适配成 `HomeEntry` 并执行一次写入 |
| [投屏选集](../lib/features/video/presentation/video_casting_episodes.dart) | 1 | 与本地使用同一份删除状态和队列快照，继续区分监听与即时读取 |
| [精选页](../lib/features/video/presentation/featured_video_screen.dart) | 1 | 已有 `createController` 工厂，改为返回精选列表所需的窄接口。保留首页的加载去重、筛选和分页，以及观看页的手势、预载与销毁 |

建议保留原有 `watchLaterRemovalProvider`、`watchLaterQueueRegistryProvider` 和 `playbackQueueProvider` 各自的单一状态源。适配接口不能建立并行缓存。收藏和稍后再看的删除权限不同，队列的原有名称可以等导入稳定后再单独评估。

### 4.3 几个低成本的边界修正

- [会话代次](../lib/core/network/api_requests.dart)中的 `sessionEpochProvider` 被 21 个功能应用层、展示层或共享 UI 文件通过网络文件引用。这些文件读取的是代次。可将 Provider 声明提取到独立会话绑定文件，继续由原组合根注入读取函数，避免复制一个会漂移的计数器。
- [搜索发现控制器](../lib/features/search/application/search_discovery_controller.dart) 默认创建数据层的 `MemorySearchDiscoveryRepository`。正式组合根已覆盖为 SQLite 实现。逐一核对测试、预览和未覆盖入口，改由对应装配点提供内存实现，保持访客体验和防抖取消。
- [投屏选集](../lib/features/video/presentation/video_casting_episodes.dart)直接导入 `bili_api` 仅用于 `VideoIdentifiers.bvidFromAid`，没有据此判定页面直接联网。建议把该转换作为数据适配函数注入，保留合法 BV、已知 aid、换算 aid、唯一 cid 的匹配优先级，避免复制算法。
- [验证码适配器](../lib/core/platform/passport_captcha.dart)是 core 直接引用 shared 的一处入口。可把弹窗外壳移到共享业务界面，WebView 环境、释放确认等待、超时、取消与焦点保护继续集中管理，供登录和投币共用。

## 5. 跨平台复用评估

### 5.1 业务、布局、输入与系统能力分开判断

**业务层复用程度高，原生适配有明确边界，业务组件和平台能力的组织还可以改善。** 以下按源码入口判断可用范围，不代表逐台设备验收通过。

| 端 | 当前共用机制 | 必须独立处理的能力与等价验收 |
| --- | --- | --- |
| Android 手机／平板 | 同一工作区、会话、播放面板、下载仓储 | [音频焦点](../lib/core/platform/playback_audio_focus.dart)、媒体服务、预测返回、方向、亮度、系统画中画、公共目录、Media3 杜比候选与 mpv 回退。区分设备能力和系统版本 |
| Android TV／盒子 | 与手机共用 Android 工程、查询、账号、播放和下载 | [AndroidInterfaceHost](../lib/app/android_interface_host.dart) 按偏好与设备能力决定界面。[TelevisionWorkspace](../lib/app/television_workspace.dart) 和网格负责遥控。验证焦点恢复、长短按互斥、无触摸输入、返回、一次安全边距和内存压力恢复 |
| iOS | 移动单标签默认值、音频焦点、共享媒体和 Apple 画面层 | 手势返回、后台传输、可选相册导出、原生视图销毁。当前 [DLNA 能力开关](../lib/core/platform/casting_support.dart) 排除 iOS，不能借共享 UI 意外开放 |
| Windows | 桌面导航、滚轮、键鼠、播放器和窗口策略 | 独立视图、IME、系统媒体键、按 view ID 选图、D3D／HDR、关闭释放。x64 与 ARM64 分开验收 |
| macOS | 桌面工作区、共享选图和 [AppleVideoSurface](../apple/AppleVideoSurface.swift) | 独立窗须等宿主就绪，按视图绑定原生 sheet，保留触控板返回、Dock、Metal／EDR 和音频路由 |
| Linux | 桌面导航、键鼠、同一播放引擎和下载规则 | [MPRIS 接入](../lib/core/platform/audio_service_media_controls.dart)、系统文件选择与 Wayland 输出。保留不支持独立播放窗时的应用内路径，按打包格式验证插件与原生库 |

复用应分别回答四个问题。

1. **产品默认值**中，各平台共用的单标签默认值由 [AppSettings](../lib/features/settings/domain/app_settings.dart) 定义，按平台区分的偏好由 [platform_defaults.dart](../lib/app/platform_defaults.dart) 提供。已保存的有效偏好优先。
2. **布局**取决于可用尺寸、字号与 [响应式设置](../lib/shared/ui/responsive_layout_scope.dart)。主窗口和独立播放窗使用相同策略，各自读取约束。宽屏手机不自动变成电视或桌面。
3. **交互**由输入设备和当前界面决定。鼠标悬停、触摸、触控板与遥控器可共用同一个动作，保留各自触发和焦点规则。现有 99 个生产 Dart 文件使用 `TelevisionScope`，适合逐步收敛重复的控件选择。不要为降低出现次数集中重建页面。
4. **系统能力**由小型平台适配器报告。进程级能力、窗口能力和当前媒体轨道能力各有生命周期。保留“未就绪、不可用、可用、调用失败”的差别，不能把运行时探测永久缓存成操作系统布尔值。

例如 [独立播放窗](../lib/core/platform/detached_playback_window.dart) 在 Windows 开放、macOS 等就绪、其他端走原路径。[系统画中画](../lib/core/platform/picture_in_picture_service.dart) 还要查询 Android 宿主。应用内小窗、独立桌面窗、系统画中画分别维护状态，三者仅共享同一播放会话。

### 5.2 值得保留和继续提取的组件

| 组件 | 现状证据 | 可落地的调整 |
| --- | --- | --- |
| 卡片、列表、图片 | [VideoCard](../lib/shared/ui/video_card.dart) 有 25 个直接文件引用方，[AppNetworkImage](../lib/shared/ui/app_network_image.dart) 有 21 个。[共享网格](../lib/shared/ui/responsive_card_grid.dart)用于多个功能 | 保留封面、计数、已缓存帧、惰性布局和稳定键。历史进度、作者菜单、推荐反馈、稍后再看各自以回调或插槽接入 |
| 播放详情布局 | [PlaybackLayoutBuilder](../lib/shared/ui/playback_layout_builder.dart) 被视频、影视、直播、离线复用，只取布局所需的状态 | 继续复用分栏、折叠、侧栏开关和画面容器。各页的剧集、聊天、互动图、下载任务保持独立。避免把整个会话快照传给最外层布局 |
| 弹幕发送 | [视频](../lib/features/video/presentation/video_danmaku_composer.dart) 与 [影视](../lib/features/pgc/presentation/pgc_danmaku_composer.dart) 已共享草稿与样式能力，还有相同的输入框、电视编辑入口和忙碌展示 | 提取受控输入栏，以 controller、可见状态、样式、提交和确认回调驱动。视频校验 aid、cid、源代次并回显，影视按剧集目标处理，直播保持独立 |
| Android 音频设置 | [全局设置](../lib/features/settings/presentation/settings_screen.dart) 与 [播放器弹层](../lib/features/playback/presentation/player_settings_dialog.dart) 都判断 Android，已有 [说明与控件](../lib/shared/ui/android_audio_output_settings.dart) | 共用可用性、枚举、说明和变更映射。两种展示保留现有字号、间距、保存反馈与弹层主题。预测返回和 Android 视频输出同样由有明确含义的能力值决定 |
| 评论、动态和专栏 | [CommentsPanel](../lib/shared/ui/comments_panel.dart) 和动态交互都在 shared 中连接业务控制器 | 按功能域整理共享业务组件，提取纯展示叶子。由嵌入方提供导航与操作，不用共享基础控件直接创建其他页面 |

对两份点播弹幕输入源码去除空行、行首尾空白、导入导出和整行注释，用逐行序列匹配统计长度至少 8 行的相同块，共匹配 80 行。两份文件保留行分别为 198 和 162。这个局部样本说明输入栏适合先拆，不能据此合并两个发送控制器。

### 5.3 原生宿主的隐含契约

[MediaKitEngine](../packages/bili_player/lib/src/media_kit_engine.dart) 使用共享引擎调度，Android 可先尝试专用杜比后端。包已有 [控制入口](../packages/bili_player/lib/bili_player_control.dart)、[输出与合成接口](../packages/bili_player/lib/src/video_composition.dart)。默认 Flutter 合成和部分源的原生画面呈现可以共存，不能从控件树或硬解标记推断实际输出路径。

- [AndroidMediaLeases](../packages/bili_player/lib/src/android_media_leases.dart) 与 [下载存储适配器](../lib/features/downloads/data/android_public_download_storage.dart) 共用 `dev.bilisail/download_storage`，由 [Kotlin 宿主](../android/app/src/main/kotlin/dev/bilisail/bilisail/DownloadStorageHandler.kt) 实现。在已有[租约模拟测试](../packages/bili_player/test/android_media_leases_test.dart)基础上补充跨宿主的 `openMedia/closeMedia` 契约验证，再抽出可替换的描述符租约实现。权限和 URI 归属校验在宿主，双轨结束与未完成打开排空后才释放。维持通道名和消息格式。
- [原生 HDR](../packages/bili_player/lib/src/native_hdr_output.dart)、[媒体后端](../packages/bili_player/lib/src/media_kit_backend.dart) 和 [视频输出](../packages/bili_player/lib/src/media_kit_video_output.dart) 都有平台选择。先把判定整理成可单测的输入与决策表，保留原生资源的创建、绑定、首帧确认与销毁顺序。不要把选择策略复制到页面或给五端分别维护一套播放器。
- 下载的后台执行、Android 公共存储、iOS 相册三处 MethodChannel 位于 `downloads/data`。专用适配器留在功能内有明确理由。只把复用的操作系统原语或跨包契约抽出来，避免 core 同时认识下载任务、相册导出和播放策略。
- 继续保留 [根应用](../pubspec.yaml) 与 [播放器包](../packages/bili_player/pubspec.yaml) 相同的 media-kit Git 版本、overrides 和锁文件。宿主通道、定制 mpv 属性、原生配方、补丁和平台测试要一起复核。四个包可独立做 Dart／Flutter 测试，完整设备能力还需要宿主集成。

## 6. 目标结构和拆分顺序

以下是可逐步到达的目录示意，保留现有入口与未列出的文件。新增目录应随实际提取产生，不安排全仓搬家。只有组件已能独立测试、拥有稳定接口，并且确有外部调用方、独立构建需求或原生依赖隔离收益时，才值得再拆包。就当前关系看，工作区、视频队列和账号策略继续放在主应用维护成本更低。

```text
lib/
  app/
    dependencies.dart              统一创建、注入和退出
    bindings/                      账号、内容、播放、下载、平台的装配函数
    workspace/                     路由解析、页面工厂、窗口与导航视图
  core/
    platform/                      能力接口、宿主通道、平台适配
    input/  presentation/          输入分发、焦点、活动性和路由账本
    network/  storage/  logging/   基础设施
  domain/                          跨功能使用的纯 Dart 值与规则
  shared/
    ui/                            无具体功能依赖的控件、布局、滚动与主题
    components/                    多入口的业务组件，按 comments、dynamic 等归组
    application/  data/            共享绑定、跨来源转换
  features/
    video/
      domain/                      队列值、顺序与来源接口
      application/                 单一队列控制器和注册表
      presentation/                视频、精选、投屏选集
    downloads/data/                本地任务、文件、平台保存、离线播放适配
    playback/
      application/                 会话、播放权、进度、元数据、恢复与投屏
      presentation/                播放宿主、画面层、控件和输入
    ...                            其余功能继续按需分层
packages/
  bili_api/  bili_player/  bili_danmaku/  bili_mux/
```

### 6.1 共享组件按实际依赖分层

当前 shared 的 35 个文件对 10 个功能有 65 对引用，其中 24 对指向动态、13 对指向评论、1 对直达专栏页面。反过来，许多功能又依赖 shared。仅看跨功能的 0 条展示层引用会漏掉这层间接耦合。

- 纯展示控件接收值、事件和局部 Listenable，不读具体功能的 Repository 或控制器。优先保留 [对话框](../lib/shared/ui/app_dialog.dart)、状态视图、布局、图片、输入和滚动基础设施在原位置。
- 含业务的共享组件可以依赖明确的领域对象及小型读取接口。按领域逐步移到 `shared/components/<area>`，基础 UI 不反向导入。只有单一功能调用的组件回到原功能。需要组装两个完整页面时由 app 提供 builder。
- 不强制通用卡片承载所有菜单和元数据。为第二个真实调用者提取稳定交集。若只有颜色或标题相同，保留独立渲染的自由。插件相关工具、第三方修改与产品组件保持分开。

### 6.2 组合根、导航和设置

1. [AppDependencies](../lib/app/dependencies.dart) 基线有 69 处 `overrideWith*` 调用。先拆无状态装配函数，传入已建实例，仍在同一 ProviderScope 展开，保留 override 身份、惰性和原有作用域。后拆创建阶段。关闭流程先保留原实现，覆盖并发关闭、局部失败和延迟释放后再简化。正常关闭须在账号代次失效前排空最后的播放上报，原生窗口和数据库在其使用者结束后释放。
2. [WorkspaceTabs](../lib/app/workspace_tabs.dart) 继续管理历史、容量、选中项和播放槽。[Shell](../lib/app/shell.dart) 先提取无状态的侧栏、底栏、标签条，再分离返回与焦点协调。[Router](../lib/app/router.dart) 先按根分支和媒体类型拆页面工厂，保留 URI、参数、页面 Key、ProviderScope 创建位置与 `onDispose`。复用主窗、独立窗的布局与滚动配置，保持每视图独立的焦点和弹窗归属。
3. [AppSettings](../lib/features/settings/domain/app_settings.dart) 先保持构造与 `copyWith` 不变，按导航、外观、播放、弹幕等提取只读投影与编解码小函数。[SettingsController](../lib/features/settings/application/settings_controller.dart) 保留单写队列、成功后生效和失败回退。按确实影响组件的值局部订阅，不能只监听 MID 而忽略同账号重登。
4. [设置快照](../lib/features/settings/data/sqlite_settings_repository.dart) 当前为 `preferences.v1` 版本 76，[数据库](../lib/core/storage/app_database.dart) 为版本 4。等价拆分保持两者不变。既有 62 以前的字体迁移只执行原来的规则，保留后来手动选择、合法的 false、0 和空集合。若调整存储格式，另立迁移任务。

### 6.3 API、消息、下载

- **协议包**先把 `decodeDanmakuSegment`、读缓冲与单项解析从主客户端抽出，再按已有 [clients](../packages/bili_api/lib/src/clients) 组织评论、推荐、视频取流等端点。保留 `BiliApiClient` 原调用面及共享传输、Cookie、WBI 单飞、风控、总时限与重试次数。不要让每个子客户端自行再试一次。反馈即使使用 GET 也按写入处理。
- **账号和消息**应分开读取账号状态与执行登录命令的依赖，保留会话仓储作为凭据唯一持有方。对 [MessagesController](../lib/features/messages/application/messages_controller.dart) 先提取收件箱和正文分页的纯合并逻辑，再拆会话管理和发送状态。保留协议切换后重新读取、已读水位和不确定写入禁止重放。以[登录刷新](validation/app-session-refresh-2026-12-12.md)合入后的行为建立身份变更测试，区分凭据轮换、会话失效与账号切换。
- **下载**从 [SqliteDownloadRepository](../lib/features/downloads/data/sqlite_download_repository.dart) 末尾的任务编解码开始，再拆启动对账、单任务传输与最终发布。进程级仓储保留并发预算、取消、账号切换、排队和状态广播。复用现有 [文件存储](../lib/features/downloads/data/download_file_store.dart)、[传输](../lib/features/downloads/data/http_download_transfer.dart) 与 [封装适配](../lib/features/downloads/data/native_download_muxer.dart)。每次提取都在临时文件、原子改名、manifest 和 SQLite 之间注入中断，比较重启结果。
- **列表**只共享取消、防重复请求、空页限制、失效响应丢弃等可复用机制。推荐刷新锚点、消息协议游标、评论楼层、云历史游标与队列双向窗口分别保留自己的终止和回退规则。无需引入统一的万能分页控制器。

### 6.4 播放和投屏最后拆

| 对象 | 第一轮可分离 | 最后处理的关键约束 |
| --- | --- | --- |
| [播放面板](../lib/features/playback/presentation/playback_panel.dart) | `_BottomPlayerLayout`、`_ControlBar`、顶部工具栏和指针显隐。复用同一动作集合，电视有独立焦点编排 | 全屏转场、方向、小窗和前后台由一个宿主串行协调，保持视频、弹幕、字幕、控件层级及命中顺序。不能增加第二个 surface 所有者 |
| [播放会话](../lib/features/playback/application/playback_session.dart) | 复用现有 [命令泵](../lib/features/playback/application/media_command_pump.dart)、[进度上报](../lib/features/playback/application/playback_history_reporter.dart)、[选源](../lib/features/playback/application/playback_source_selection.dart) 和 [线路健康](../lib/features/playback/application/vod_route_health.dart)。分离字幕、故事板、高能、空降、弹幕事件转换 | `_open`、`_onSnapshot`、播放权、音频焦点和恢复共同依赖源代次与确认位置。先固定事件轨迹，再抽纯决策，执行及 finally 清理留在同一所有者 |
| [投屏控制器](../lib/features/playback/application/casting_controller.dart) | 将 `_applyStatus` 内的进度采信、命令确认、片尾证据判断提取为可输入假时钟的规则 | 每次交接只有一份媒体身份与待确认命令。旧轮询、旧 seek 应答或切集前完播不能推进新节目。电视实际位置与本地请求目标分开 |
| 通用引擎与弹幕包 | 仅用命令的调用方评估改用较窄的控制入口。按实际调用确认类型再迁移 | 继续分开播放位置、渲染时钟和呈现帧。隐藏释放绘制资源，恢复按确认位置重建。不引入点播固定条数截断，不改变直播有界策略 |

提取时，旧入口继续接收同样的参数，新逻辑先返回值或待执行动作。会话统一检查账号、源代次和取消状态后执行。对比期间只允许纯计算读取同一份输入，不能同时运行两套播放器、两份下载、两个轮询器或双发上报。

## 7. 按可回退的变更交付

| 批次 | 可独立交付的改动 | 代表性现有测试与需补场景 |
| --- | --- | --- |
| 0 | 固定依赖图、典型请求和事件序列，给 CI 增加防回退检查 | 扫描相对导入、包地址、export、条件导入、part 和包私有路径。记录现存例外，先拦新增，修复一条删除一条 |
| 1 | 输入路由账本、动态分享、系统媒体窄接口，各自一项变更 | [输入](../test/core/presentation/app_input_host_test.dart)、[文章](../test/features/article/article_reader_test.dart)、[动态](../test/features/dynamic/interactive_dynamic_post_card_test.dart)、[系统媒体](../test/features/playback/playback_system_media_controller_test.dart)。覆盖子路由、切账号与关闭中来命令 |
| 2 | 点播弹幕输入、Android 设置项、能力判断，分开提交 | [视频](../test/features/video/video_danmaku_composer_test.dart)、[影视](../test/features/pgc/pgc_danmaku_test.dart)、[电视输入](../test/shared/ui/television_editing_test.dart)。每种入口比对普通与大字、窄宽、深浅色、键鼠、触控和遥控 |
| 3 | 按第 4 节 A、B、C 逐个替换依赖方向，每步复算图 | [离线](../test/features/playback/offline_playback_repository_test.dart)、[上报](../test/features/playback/api_playback_history_repository_test.dart)、[空间](../test/features/profile/profile_playback_queue_test.dart)、[收藏](../test/features/feed/favorite_playback_queue_test.dart)、[投屏选集](../test/features/video/video_casting_episodes_test.dart)。补来源页关闭、删除进行中、双向翻页、随机切换、同账号重登 |
| 4 | 拆装配函数、导航视图、设置编解码，然后按功能拆 API、消息与下载 | [历史](../test/app/workspace_tabs_test.dart)、[设置](../test/features/settings/sqlite_settings_repository_test.dart)、[消息](../test/features/messages/messages_controller_test.dart)、[下载](../test/features/downloads/sqlite_download_repository_test.dart)、[协议测试](../packages/bili_api/test)。比对旧快照、错误和取消、无重复写入 |
| 5 | 分离播放面板叶子、会话辅助读取、投屏判定。涉及原生时单独立项 | [面板](../test/features/playback/playback_panel_test.dart)、[会话](../test/features/playback/playback_session_test.dart)、[投屏](../test/features/playback/casting_controller_test.dart)、[引擎](../packages/bili_player/test/shared_player_engine_test.dart)、[租约](../packages/bili_player/test/android_media_leases_test.dart)和受影响端的实际输出 |

### 行为对照清单

- **导航**应验证单标签 A → 空间 → B 后依次返回空间和 A。单／双标签历史不按条数截断，常驻页面仍受 16 页约束。多标签最近 64 次访问、播放容量与并发分开。后台打开不提前取流，窗口切换不丢页面身份。见[单／双标签](validation/single-page-navigation.md)和[多标签](validation/multi-tab-playback.md)。
- **账号和协议**使用脱敏输入与假传输，比较每次调用的 profile、方法、参数、鉴权类型、总次数、取消结果及可见状态。相同 MID 重登和旧请求迟到都必须覆盖。私信、投币、点赞、删除和上报只比较模拟调用，不在线双写。
- **队列和播放**使用同一随机种子和事件输入，比较分 P、上一项、下一项、顺序切换、翻页和投屏。比较播放源代次、seek 请求与确认、双轨就绪、播放意图、暂停与恢复、打开次数、音频所有者和释放次数。进度采样允许按原测试时钟容差比较。见[队列](validation/favorite-playback-queue.md)、[短断供与恢复](validation/native-route-recovery-2026-12-05.md)和[原生输出](validation/player-startup-and-output-2026-12-12.md)。
- **存储和发布**应验证旧版设置、数据库、下载清单可读回，重启不自动恢复旧任务，不更改用户保存位置，不扫描整部媒体做完整性门禁。校验文件写入、封装取消和失败后能按原规则恢复。见[下载](downloads.md)和[封装包](../packages/bili_mux/README.md)。
- **性能与设备**对照使用相同设备、素材、画质、显示刷新率与操作序列，固定为同一 Profile 或 Release 模式。分别记录页面重建、Flutter 帧时间分布、解码丢帧、实际呈现帧、活动引擎／订阅数和内存。没有对照数据时只报告结构改变，不承诺性能提升。模拟遥控器、模拟通道和物理设备分开记录。

### 执行和回退

每次先给原行为补定向测试，再通过原入口委托新实现，最后移除冗余代码。每项变更保持可单独撤回。纯移动和策略调整分开，保持 Git 历史可追踪。若行为轨迹出现差异，回退该项委托，保留测试和原数据。

代码实施时，按 [.flutter-version](../.flutter-version) 核对 SDK，先跑相关测试，再按现有 [检查脚本](../tool/check.ps1) 与 [CI](../.github/workflows/ci.yml) 复核根应用和四包。依赖已解析且未改动时可用 `./tool/check.ps1 -SkipPub`。基线有根应用 438、独立包 136、集成目录 60 个 `*_test.dart` 文件。文件数不代表用例数、通过数或覆盖率。集成脚本、配置原生库的 mux 测试、真实设备和远端 CI 单独报告。

本次已完成静态扫描、调用链抽查和依赖方向模拟。以上均为后续验收安排，尚未实施重构或运行 Flutter、设备、原生媒体、线上账号与远端 CI 验证。
