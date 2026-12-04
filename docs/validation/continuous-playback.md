# 连续播放与下一集

日期：2026-10-11。

## Android 后台起播（2026-12-04）

Android 换源时，mpv 可以在后台解码下一项。此时 Flutter 的光栅线程不会消费新的视频纹理，而起播流程等待纹理消费回调，导致连播卡在首帧确认。现在应用处于 `hidden`／`paused` 时，播放器在确认解码和音轨就绪后即可起播。若等待首帧期间退到后台，起播也会继续。画面遮罩仍等到 Flutter 实际消费当前源的纹理后才移除，回前台沿用已在播放的会话。

[播放器回归](../../packages/bili_player/test/media_kit_video_output_test.dart)覆盖已退后台后起播、等待首帧时退后台，以及回前台收到纹理消费信号后显示画面。

`tool/check.ps1 -EnforceLockfile` 分阶段运行通过，包含格式、静态分析、打包边界检查和 7,907 项测试。另有 29 项按环境条件跳过，其中 14 项为未配置 `BILI_MUX_LIBRARY` 的原生 mux 测试。专项连播和播放器回归共 175 项通过。

## 移动端后台接续（2026-11-21）

Flutter 在 Android／iOS 进入 `hidden` 或 `paused` 后暂停正常帧。播放器仍能收到完播事件，但下一项先更新分 P、剧集或工作区路由，再由页面重建后打开媒体。跨视频接续还要等详情结果触发重建。即使新源已交给播放器，固定版本的 media_kit 也从帧末回调初始化新视频控制器。这些等待会让下一项直到回前台才起播。

移动端在后台完成接续命令、收到下一视频详情结果或绑定新视频控制器时，按需请求 Flutter warm-up frame，继续处理页面和控制器的待办工作。正常帧调度仍遵循应用生命周期。关闭“后台播放”时，后台完播事件不触发接续；原有队列边界、账号和源代次检查继续生效。

[连播测试](../../test/features/playback/continuous_playback_test.dart)和[工作区测试](../../test/app/continuous_fullscreen_test.dart)覆盖正常帧停发后的分 P、合集、收藏队列、相关视频、影视下一集、异步详情、重复完播、零点起播、返回前台不重复打开和关闭后台播放。[播放器测试](../../packages/bili_player/test/media_kit_video_output_test.dart)验证新控制器在系统后台进入初始化。按用户要求未构建应用或执行实机测试。

`tool/check.ps1 -SkipPub` 通过，格式、静态分析和打包边界检查通过，根应用和四个包共 7,364 项测试通过，34 项按既有条件跳过，其中 10 项 mux 原生测试需要 `BILI_MUX_LIBRARY`。

## Android 连播保留全屏（2026-11-16）

Android 工作区为返回预览按 URL 路径保留页面；原地接续合集、相关视频、播放队列或 `/pgc/episode/:id` 下一集时，路径改变会替换缓存视图，销毁旧 `PlaybackPanel`，进而移除全屏路由并调用平台退出全屏。分 P 与 `/pgc/season/:id?ep=…` 的路径不变，因此不触发这条问题路径。Windows、macOS、Linux、iOS 使用稳定的工作区槽位，源码及离线组件回归未发现同类重建。

工作区现在将 Android 缓存视图身份与路径索引分开：通过 `WorkspacePageNavigation` 原地替换内容时，将原视图身份交给新路径，保留页面、播放器 owner、PageStorage 和全屏路由。普通导航仍保留独立历史视图；路径索引随现有有界页面缓存、关闭及账号变化清理，不扩大页面或历史上限。闭页和旧地址回调仍经原有位置校验拒绝。

新增 [工作区连播全屏测试](../../test/app/continuous_fullscreen_test.dart) 81 项通过：五个平台 × 单／双／多标签 × 合集／相关视频／收藏队列／影视 episode 路径／影视 season 路径，共 75 项，覆盖分 P、重复 EOF、下一视频详情加载间隙、原播放器及全屏路由身份、零点播放和主动退出；另 6 项检查 Android 普通历史返回、接续到历史已有路径及迟到旧导航回调。新增合集用例在修复前确认旧播放器已销毁，修复后保留同一实例。

`tool/check.ps1 -SkipPub` 在当前工作区通过：格式、全量静态分析与打包边界检查通过；根应用 5,773、`bili_api` 1,021、`bili_player` 373、`bili_danmaku` 161、`bili_mux` 5，共 7,333 项通过。根应用 13 项、播放器 3 项按现有条件跳过；未配置 `BILI_MUX_LIBRARY`，10 项 mux 原生用例跳过，不计为原生集成通过。日志为 `build/validation/continuous-fullscreen-2026-11-16/check-final.log`，专项 81 项日志为同目录 `matrix-final.log`。

本次提交只包含修复、专项测试和本文记录，保留工作区已有 Flutter 升级改动。按用户要求未构建、未连接或操作设备；平台窗口服务使用 fake，Android 系统栏、方向切换与各平台原生全屏仍需用户后续构建实机确认。

## 关闭当前播放列表（2026-11-14）

稍后再看、收藏和 UP 投稿等显式播放队列的标题栏右侧增加叉号，展开和折叠时均可用。点击后显示“关闭播放列表？”确认框，取消或关闭弹窗保留列表；确认后从当前播放页面地址移除 `queue`，保留当前视频和分 P，并沿用原页面与播放会话、播放位置和暂停意图。

关闭后直接复用普通视频行为：上下集、连续播放和列表循环只考虑视频本身的分 P／合集，不再访问原队列；单视频的列表循环按现有规则重播自身，相关视频连续播放恢复普通视频的设置规则。释放队列保留和分页订阅，取消未完成的分页请求，迟到结果不能继续推进。此操作只解除当前播放页的队列关联，不修改收藏夹、稍后再看或其他播放页的列表，不新增设置或数据库字段。

新增 12 项离线回归通过：覆盖宽窄布局、稍后再看／收藏、展开／折叠、确认／取消、单视频／多 P、连续播放／列表循环、保留暂停与进度、原页面命令回调、单／双／多标签路由清除、后续切 P 不恢复队列，以及 EOF 分页取消与旧响应隔离。测试见 [continuous_playback_test.dart](../../test/features/playback/continuous_playback_test.dart)、[video_screen_test.dart](../../test/features/video/video_screen_test.dart) 和 [workspace_router_test.dart](../../test/app/workspace_router_test.dart)。

首轮主工作区检查遇到同期直播预览修改：`packages/bili_api/lib/src/clients/live_client.dart:348/429` 将非恒定的 `endpoint` 传给 `const ApiFailure`，多组测试编译失败，随后中止该轮，没有记为通过。保留同期修改，以干净提交 `6fac13dd` 创建隔离工作区 `build/validation/playlist-close/`，仅复制本任务的 8 个文件后执行 `tool/check.ps1 -EnforceLockfile`，完整通过：根应用 5,415 项、`bili_api` 920 项、`bili_player` 280 项、`bili_danmaku` 161 项、`bili_mux` 5 项，共 6,781 项。格式、静态分析、打包边界和五份锁文件复现解析通过；交付前核对本任务 7 个 Dart 文件与隔离验证内容的 SHA-256 一致。主日志为 `build/playlist-close-isolated-check.log`，定向与预览日志为 `build/playlist-close-targeted.log`、`build/playlist-close-paging.log` 和 `build/playlist-close-preview.log`。

根应用 13 项及播放器 3 项按现有条件跳过；未配置 `BILI_MUX_LIBRARY`，10 项 mux 原生用例跳过，不计为原生集成通过。另复核 360 像素宽、两倍字号预览，标题完整显示“稍后再看”，叉号位于标题栏右侧，无布局溢出；本任务文档链接与 `git diff --check` 通过。

提交前在已合入同期修改的主工作区复跑上述播放页、队列、连续播放和路由四组测试，247 项全部通过；7 个相关 Dart 文件定向静态分析通过。日志为 `build/playlist-close-precommit-tests.log` 和 `build/playlist-close-precommit-analysis.log`。

本轮没有运行中的 Flutter 调试应用可执行热重载；未构建安装包、执行平台实机验收或性能测量。未修改原生媒体实现、依赖或锁文件。

## 四种播放模式（2026-11-06）

设置“播放”与播放器“播放配置”增加统一的播放模式：播完暂停、连续播放、列表循环、单集循环，默认播完暂停。连续播放保留现有分 P、合集、稍后再看、收藏／UP 播放队列、影视与相关视频策略；“连续播放相关视频”继续作为连续模式的细分偏好保存。单集循环从当前 P／剧集零点重播，列表循环先依序播放剩余分 P，再推进外层队列／合集，末尾回到该列表首项；没有列表和单文件离线播放按单项列表重播。影视只在当前正片／SP 分组内循环，已知不可播放的相邻／回绕剧集仍是停止点。直播不适用。

`preferences.v1` 快照版本增加到 39，SQLite 表版本保持 3。旧快照的两个连续播放开关任一个开启时迁移为连续模式，同时保留各自原值，包含仅开启相关视频连播的旧行为；显式选择连续模式后启用分 P／列表顺序推进。新字段存在但值非法时回退播完暂停；已有有效模式、其他设置、保存失败回退及恢复默认沿用现有仓储流程。

分页队列在真正末页回绕时重新请求第一页，不将最多 999 项的内存窗口首项误作列表开头。请求失败保留可点击的重试入口，只有用户明确重试后才再次请求；失败期间切源、切模式再切回、账号变化或定时到期均不能让旧完播任务恢复。普通及全屏共用完播分发，单项反复循环使用原播放会话，不新增播放器或网络协议。

自动重播在 seek 前后核对源 generation、账号、播放许可、模式 revision 与定时期限。手动暂停／seek／播放会取消正在等待确认的自动重播，seek 失败保留错误并停止，不能继续发送 play；自动循环不会像手动播放一样确认并清除已到期定时。

行为参考只读核对 PiliPlus 提交 `265f879fa85973b4bf885bde2562f1007f1013b8` 的 [UGC 序列](https://github.com/bggRGjQaUbCoE/PiliPlus/blob/265f879fa85973b4bf885bde2562f1007f1013b8/lib/pages/video/introduction/ugc/controller.dart)、[PGC 序列](https://github.com/bggRGjQaUbCoE/PiliPlus/blob/265f879fa85973b4bf885bde2562f1007f1013b8/lib/pages/video/introduction/pgc/controller.dart)、`lib/plugin/pl_player/models/play_repeat.dart`、`lib/pages/video/view.dart`、`lib/pages/audio/controller.dart` 与本地离线序列。同步核对其 pubspec overrides／锁文件：核心／库插件锁定 `My-Responsitories/media-kit` 的 `73771ec38176be2d984a3049c28177bce23b54a0`，视频插件锁定 `bggRGjQaUbCoE/media-kit` 的 `85f0a69ea66b100882b27a3375c72e5155375343`；本任务不更新本项目依赖。仅参考外层序列末尾回绕及单项重播职责，独立编写实现与测试，未复制 GPLv3 应用代码／资源，未修改相邻仓库；应用与 media-kit 分支的许可分别处理。

定向自动回归覆盖模式默认／迁移／保存／重载／重置、设置页与播放配置失败回退、视频／听视频的分 P／合集／队列／单项循环、影视分组、离线单项、重复 EOF、定时到期和暂停／seek／换源／许可／模式／账号竞态，以及分页回绕失败后显式重试。构建及 Android／iOS／Windows／macOS 实机验收按用户要求留给用户，本轮不执行原生构建、设备操作或性能测量。集成后的根检查由主会话统一记录。

## 行为与边界

设置的“播放”分类新增“连续播放”，默认关闭，与“自动播放”（打开内容后是否立即播放）分别保存。设置快照 `preferences.v1` 的 schemaVersion 升至 17，旧快照缺失或非布尔值按关闭处理，不修改 SQLite 表结构或清空用户数据。

开启后，普通视频先播放剩余分 P，再进入合集原始顺序中的下一个视频；从稍后再看进入的播放页仍优先沿用原队列。影视按当前正片/SP 分组的原始顺序播放下一集，不受选集面板倒序显示影响。末尾停止且不循环，下一集已知不可播放时停止；播放接口返回权限/网络错误时沿用现有错误提示和显式重试。相关视频默认不接续；2026-10-30 新增的独立开关见下节。电影、直播与离线文件不会自动跳到推荐内容。

## 相关视频接续（2026-10-30）

设置“播放”分类增加“连续播放相关视频”，默认关闭，独立于“自动播放”和原有“连续播放”保存。`preferences.v1` 快照版本升至 33；缺失／非法值回退关闭，恢复默认同样关闭，不修改 SQLite schema。

普通视频当前分 P 和合集已无下一项时，开启该设置可自动接续经过现有推荐过滤的首个其他相关视频，从零点开始。只开启此项不会跳过尚未播放的分 P／合集；这些内容仍由原有“连续播放”控制。稍后再看、UP 播放列表等显式队列保持末尾停止，影视／直播／离线不接入相关视频。

相关列表正在加载时最多等待 25 秒，失败显示提示并停止；空列表停在末尾。等待期间关闭设置、暂停、切源、账号变化或页面销毁会拒绝旧结果。同源重复 EOF 只触发一次，原播放页原地推进，不抢走隐藏标签的焦点。

2026-11-08 起，手动听视频使用本次运行期间的全局选择，分 P、合集、队列、影视和相关视频接续，以及其他新播放页均读取最新选择；旧页面检查点不再保存独立模式。手动返回视频同样全局生效，应用重启恢复视频模式，见[运行期全局模式](listen-video.md#运行期全局模式2026-11-08)。系统后台策略与手动模式仍分别处理，沿用当前的[后台保留播放源](listen-video.md#移动端后台保留播放源2026-10-31)行为。

播放/暂停按钮右侧新增“下一集”：宽屏与窄屏均位于底部控件栏左侧，展开弹幕输入时仍保留。连续播放关闭时仍可手动使用，没有下一项时禁用；直播与单文件离线播放不显示。手动切换保留播放/暂停意图，已结束时切换继续播放。自动切换从下一项零点开始，不读取该项本地或云端续播位置。

## fvp 结束状态与重播时钟（2026-11-07）

本轮排查“完播后点击播放又回到末尾”的反馈。共享会话已经在手动重播时取消云端续播，并对同一引擎先 seek 零点再发送 play；未发现这条路径重新查询云端进度。新增会话回归验证：云端响应在完播重播后才返回时，不得覆盖零点或再次读取历史。

原生跟踪确认，MDK 完播后处于停止状态，直接 seek 零点失败；失败后的自动恢复以仍停在末尾的确认位置重新打开视频，随即再次结束。这条路径不需要云端历史也能复现。现在原生端保留完播标记，不先把停止状态切成暂停；重播先重新 prepare，使用新的 prepared／paused 信号等待本轮准备，再 seek 确认目标画面，最后由会话按用户意图恢复播放。复用同一个 native player 和纹理，不重新解析媒体或读取历史；stop／换源仍取消旧等待。固定 MDK SDK 的 `Player.h` 同样要求停止后通过 `prepare(ms)` 从指定位置重新播放，且零点 prepare 回调只确认加载，不能省略画面屏障。

另外补齐两个可独立复现的生命周期问题：结束后的缓冲通知会把 `ended` 改回 `paused`，使共享会话跳过重播分支；结束时取消的进度采样定时器也没有在 seek／play 后恢复。现在结束状态保留到显式 seek／play，暂停命令同样保留结束状态；重播恢复采样，已有活动定时器不重复创建，结束时清除缓冲和 seeking 标志。

验证入口：[fvp 引擎测试](../../packages/bili_player/test/fvp_engine_test.dart)、[播放会话测试](../../test/features/playback/playback_session_test.dart)及[双后端原生重播](../../integration_test/playback_replay_test.dart)。后者使用本地 DASH 音视频分轨和 fake 历史端口，分别覆盖无续播、本地续播、云端续播后的实际完播、零点重播与普通暂停恢复，不访问真实账号或提交线上历史。

修改前两项新增引擎用例及三项 fvp 原生重播用例失败；修复后双后端六项通过，fvp 每项包含连续两轮完播，分别验证按钮与系统播放入口。原生跟踪确认重播不再进入失败恢复，engine generation 保持不变。`tool/test-windows-fvp.ps1` 另有 9 项原生回归通过，覆盖 FLV／HLS、音频、后端切换、双轨 seek 准备、暂停、stop 与改目标。

最终隔离源码执行 `tool/check.ps1 -SkipPub` 通过：根应用 4568、API 678、播放器 211、弹幕 161、mux 5，共 5623 项；格式、静态分析与打包边界检查通过。五份锁文件此前经 `-EnforceLockfile` 校验且未改动。13 项符号链接用例因本机权限跳过，10 项 mux 原生用例因未配置 `BILI_MUX_LIBRARY` 跳过，不计为通过。日志位于本地 `build/validation/replay-progress/build/` 的 `replay-check-final.log`、`native-final.log` 和 `fvp-regression-final.log`。

验证使用 `d777e06` 加本补丁的隔离源码，避免混入主工作区同期的跳转取消修改；主工作区合并后定向分析无问题，16 项 fvp 引擎测试及迟到云端重播用例也通过。Windows 验证为 Debug／零音量，不提供性能或人工音画同步结论；Android／macOS 实机和真实账号云端流程未验证，未修改用户安装包或账号数据。

同一隔离源码的本地分轨 fixture 完成 Windows Debug 热重载；DTD 未发现运行时错误。验证后先等待引擎释放，再退出测试进程。

## 完播后手动重播（2026-10-31）

点播结束后，再次点击播放按钮或收到系统播放命令时，先跳转到零点，等后端确认位置后明确发送播放命令。复用当前媒体源和播放器，保留倍速、音量与清晰度；普通暂停后继续仍从暂停位置播放。重播等待期间的手动暂停和播放许可撤销仍然生效。

播放阶段和 `desiredPlaying` 是独立状态。结束后跳转可能保留旧的播放意图，不能仅根据该标记跳过播放命令。会话回归覆盖结束时意图标记的两种取值、按钮／系统播放入口，以及跳转期间的暂停和许可撤销；原生回归入口为 [playback_replay_test.dart](../../integration_test/playback_replay_test.dart)，使用本地 DASH 音视频分轨检查实际完播、零点重播、双轨解码和普通暂停恢复。

本轮 `tool/check.ps1 -SkipPub` 在执行时的工作区快照通过：根应用 3677、API 497、播放器 101、弹幕 136、mux 5，共 4416 项；13 项符号链接用例和 10 项未配置 `BILI_MUX_LIBRARY` 的原生 mux 用例跳过。追加的重播竞态定向回归和受影响文件静态分析通过，日志为 `build/replay-check.log`、`build/replay-race-tests.log`、`build/replay-target-analysis.log`。

Windows 在独立源码副本重新编译并通过上述原生完播／重播用例，播放会话源码与本次提交暂存内容一致，日志为 `build/replay-native-after.log`；普通 Windows EOF 原路径可重播，保留旧意图的边界由 fake engine 回归覆盖。Android/macOS 实机与人工音画同步未验证；没有活动 DTD/debug 会话可供热重载，原生验证使用重新编译的测试进程。

Windows 受控媒体回归的基础播放、重播、诊断、启动、就绪、听视频、系统媒体控制、断流、预览、音量均衡和缓冲组最终均通过，未开启公网烟测。主脚本在音量均衡组启动前因 Flutter 临时报告 `Could not determine engine revision` 退出，确认固定 SDK 正常后单独续跑最后两组通过；日志为 `build/replay-snapshot-windows-media.log` 和 `build/replay-windows-media-remaining.log`。

## 实现

`video_playback_sequence.dart`、`pgc_playback_sequence.dart` 为纯 Dart 顺序规则，页面提供共享 `PlaybackPageCommands`。`PlaybackPanel` 订阅确认结束状态，延后至当前事件结束再执行，并核对播放 owner、source generation、当前媒体身份与最新设置；同源重复结束事件只推进一次。`PlaybackSession.prepareNextVideo` 记录播放意图、起始位置及账号 scope/session epoch，换源时检查并消费。合集加载下一视频详情期间保留当前播放器 owner；标签路由原地更新，隐藏播放标签推进不抢焦点。

普通与全屏视图共享一个会话和最新页面命令通知器，切换内容后全屏下一集状态与回调同步更新。高频播放位置不重建内容页面，无新增原生库、网络端点或账号写入。

## 验证

自动化覆盖旧设置兼容、保存/重载、分 P 优先、合集及稍后再看顺序、影视分组/权限边界、关闭时不推进、手动下一集、重复 EOF、零点开始、暂停意图及账号 epoch 拒绝。组件覆盖 390/1400 像素、普通/全屏及隐藏影视页，并模拟下个视频详情加载间隙。

`tool/check.ps1 -SkipPub` 通过：根应用 1708 项、bili_api 379 项、bili_player 34 项、bili_danmaku 84 项、bili_mux 2 项，共 2207 项通过；7 项需外部 `BILI_MUX_LIBRARY` 的测试按既有配置跳过。根与各包格式、静态分析通过，日志为 `build/continuous-playback-check.log`。

Windows 本机原生回归通过：`tool/test-windows-media.ps1` 的基础播放 8 项、失败诊断 1 项、启动 4 项、预览缓冲 1 项、普通播放缓冲 1 项；`tool/test-windows-content.ps1` 的影视/直播 2 项；`windows_watch_later_queue_test.dart` 的连续队列 1 项。队列以本地分轨夹具验证暂停意图、隐藏播放页 A1→A2→B、详情加载间隙同一播放器与末尾停止。日志分别为 `build/continuous-playback-native-media.log`、`build/continuous-playback-native-content.log` 和 `build/continuous-playback-native-queue.log`。

原生控件回归最初在固定等待 400 毫秒后检查淡出完成时失败，诊断时淡出透明度仍为 0.5。测试改为沿用已有有界等待，直到实际渲染移除控件，再检查普通/全屏显隐；生产淡出与隐藏计时未调整。修正后上述原生回归完整通过。

`flutter build windows --release --no-pub` 成功（47.1 秒），产物为 `build/windows/x64/runner/Release/bilisail.exe`，日志为 `build/continuous-playback-windows-release.log`。既有 WebView 插件 CMake CMP0175 开发警告不阻断构建。文档相对链接与 `git diff --check` 通过。

Android/macOS 与真实账号连续播放尚未验证；本轮未启用在线 smoke，没有自动执行账号写操作。
