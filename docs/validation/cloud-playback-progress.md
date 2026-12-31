# 云端播放进度上报与跨端续播

## 跨端续播（2026-12-31）

[Issue #305](https://github.com/CKopoer/BiliSail/issues/305) 中，手机的旧记录使播放器跳过了云端续播查询。现在沿用“记住播放进度”，开启时登录用户优先使用云端。升级保留原开关和 SQLite 数据。关闭时跳过自动续播，上报设置独立生效。以下规则取代早期记录中的本地优先策略。

- 新打开在线点播时，[播放会话](../../lib/features/playback/application/playback_session.dart)将取流返回的有效进度直接传给原生播放器。指定时间、工作区已确认位置、手动拖动和同源切换仍优先。游客、离线播放只读本地。直播不参与。
- 普通视频 DASH 和单文件校验 `last_play_cid` 后读取 `last_play_time` 毫秒。影视和课程只采用当前集的 `current_watch_progress` 或 `current_progress` 毫秒。仅按季进入时依次检查云端 `last_ep_id`、本地记录和首个可播放的剧集，跳过不可播放的记录。云端主动回看可以早于本地位置，匹配的零秒、完播和最后 5 秒从头开始。
- 登录用户自动续播普通视频时，取流、播放器信息和本地进度读取并行执行。字幕、章节和进度共用一次 `/x/player/wbi/v2` 请求。取流进度优先，其次使用已经返回的播放器进度。播放器声明了 `login_mid` 时需与当前账号一致，仅在账号匹配时将 `last_play_cid=0` 且 `last_play_time=0` 视为无历史，从零开始。缺少进度字段、非法值、其他分 P 或游客响应不能确认旧进度。
- 取流和本地读取完成后，原生播放器无需等候 `player/v2`。尚无可靠位置时先用本地记录或零秒打开。影视、课程仍按需读取对应季详情并校验集号。异步补读用于定位的等待上限为 3 秒，超时或用户已拖动后不再跳转，字幕和章节仍可接收。换源或账号变化会使旧响应失效。
- 补读和定位期间暂缓保存和上报，同时观察本次实际播放。若补读失败或未取得有效位置，从本地起点播放到新的整秒就恢复上报，等待期间已发生的推进也算在内。仅打开、暂停或关闭，或只发生缓冲、切换画质和自动跳过片段，不会上传旧起点。手动定位成功和完播仍可直接上报。
- 播放中沿用 15 秒间隔，暂停、退出和换视频时主动提交上一播放项的最新进度，重复记录仍去重。补读结束前关闭会取消请求，不在后台补写旧记录。云端读取失败时无法比较其他设备的进度，用户在本机继续观看后，云端记录可能更新为比另一台设备更早的位置。

**验证**　Flutter 3.50.2 stable（`7ba05ddf`）和 Dart 3.14.2。运行 `tool/check.ps1 -SkipPub`，格式和静态检查通过，根应用与四个包共 9,510 项通过、35 项跳过。511 项播放与选集定向测试通过，覆盖补读期间已播放、超时、切换画质和自动跳过片段等场景。模拟从本地第 5 分钟连续播放到第 15 分 2 秒，期间未拖动也未完播，暂停、退出和换视频均提交了原视频的最新位置。

两项 [Windows 原生进度测试](../../integration_test/windows_playback_test.dart)使用本地音视频样片和模拟云端响应。取流位置优先，补读不阻塞播放，定位保留暂停意图。模拟云端读取失败，从本地第 2 秒打开后立即停止没有上报，重新播放至第 3 秒首次上报，第 4 秒暂停时又提交了新位置。未使用真实账号进行跨设备历史读写，未测线上首帧耗时。

## 早期实施与验证记录

日期：2026-10-06。工具链沿用 Flutter 3.47.6 / Dart 3.13.5。

2026-11-09 后续修复番剧入口的剧集记忆：明确指定剧集优先，否则按本地最近观看剧集、云端 `last_ep_id`、首个可播剧集选择。PGC 云端位置改读 `/pgc/view/web/season` 的秒数 `last_time`，核对集号后交给共享会话；普通视频继续使用 WBI 毫秒进度。本地位置（包括零／已完成）优先、关闭记忆不恢复、账号／源隔离及非阻塞云端 seek 规则保留。下文 PGC 使用 `/x/player/wbi/v2` 的描述属于旧实现，当前协议与本轮验证见[番剧续播修复](pgc-resume-2026-11-09.md)。

2026-10-07 后续将观看历史页面接入独立的云端列表读取，见 [云端观看历史](cloud-watch-history.md)。下文“不声称已实现云历史列表浏览”属于本轮进度上报的原验证范围；本地优先续播规则没有改变。

2026-12-06 修复 App 推荐只发播放心跳而缺少云端历史写入的问题。播放设置新增「进度上报接口」，自动按打开视频时的来源选择接口。Windows Release 使用同一已登录账号分别从 App 和 Web 推荐打开普通视频。退出后刷新云端历史，两条视频均有进度。App 样本约 21 秒，对应历史卡片 8%。Web 样本约 24 秒，对应历史卡片 13%。客户端与网页端接口及凭据要求见[客户端观看历史与播放心跳](../api-design.md#客户端观看历史与播放心跳)。

## 行为

开启“记住播放进度”后，打开点播按当前账号、bvid、cid 先查询本地 SQLite；只有本地记录不存在时才读取云端。已有的 0 秒记录和本地已完成记录都优先保留，不能被云端旧进度覆盖。云端只使用与当前 cid 一致的记录，不自动切换分 P；记录缺失则从头播放。沿用结束前 5 秒内重新从头播放的规则，云端完成标记也从头播放。关闭设置后不读取两种历史，首次打开从头播放；工作区内未关闭页面的精确位置和换清晰度的播放意图仍按原有会话规则保留。

2026-10-10 云端读取改为与原生媒体准备并行：本地记录存在时仍直接按本地位置打开；没有本地记录时立即从零打开媒体，云端有效进度返回后，在同一媒体源就绪时 seek，不阻塞打开或创建第二个播放器。等待期间保留当前播放/暂停意图；云端位置不大于已播放位置、接近结尾、缺失或已完成时，不回退或跳转。

独立云端续播取消信号绑定 source generation、账号 scope/session epoch 与续播操作 revision。手动 seek（包括读取本地进度期间）、空降跳过、重播、关闭续播设置、换源、停止和关闭会取消旧操作；设置重新开启也不恢复已取消的结果。提前返回的云端结果等待媒体就绪，打开失败/被替换时释放等待；迟到的读失败不更新已关闭或其他账号/源的提示。等待云端结果期间暂缓本地保存和云端上报，防止从零开始的临时位置覆盖既有云进度；读取结束后恢复正常保存/上报，用户手动 seek 则立即采用用户位置。

登录后的普通视频和具有真实 bvid/cid 的影视剧集，在准备完成后提交当前进度，播放中每 15 秒提交新位置；暂停、seek、换视频/分 P、停止和关闭时补交最新观察，结束使用完成标记。记住播放进度开关只控制续播，上报不随该开关关闭。游客和直播不发点播历史请求。本地写入保持 5 秒节流，并在暂停、seek、结束、停止和关闭时保存。

云端读失败不使播放器进入错误态，显示读取失败提示并从头播放。云端上报失败不阻塞媒体控制和本地保存；提示不包含账号信息或服务端原文。账号作用域、session epoch、源 generation 和取消信号隔离旧响应。换账号取消在途请求、清空待发记录；同账号退出后重新登录也不能复用旧 epoch。

上报仅有一个在途请求，每个分 P 的待发记录保留最新观察，最多 8 个分 P；不取最大进度，因此主动回看可正常覆盖。失败写请求被消费，不自动重放；后续真实位置变化可以提交新观察。认证、权限或协议失败在当前账号 epoch 停止后续自动上报；限流丢弃待发记录并冷却一分钟。队列仅在内存，不持久化未确认写操作，不声称已实现持久化离线同步或云历史列表浏览。关闭时为整个队列最多等待 5 秒，超时取消并保留已保存的本地进度；先处理最后上报，再撤销账号 epoch。

## 端点登记

| 能力 | Host / method / path | Profile、鉴权、签名、格式 | 字段与重试 |
| --- | --- | --- | --- |
| 当前内容云进度 | `api.bilibili.com` GET `/x/player/wbi/v2` | Web Cookie，WBI，JSON，无 CSRF | `bvid`、`cid`，剧集带 `ep_id`/`season_id`；`last_play_time` 毫秒、`last_play_cid` 十进制 ID；0 未开始、-1 完成；无分页。读请求沿用最多额外 2 次网络/5xx 尝试和总 deadline |
| 播放进度上报 | `api.bilibili.com` POST `/x/click-interface/web/heartbeat` | Web Cookie/CSRF，JSON，无 App/WBI 签名 | 表单 `bvid`、`cid`、`played_time` 秒（完成为 -1）、`video_duration` 秒、`type=3/4`；剧集带 `epid`、可用时的 `sid`。单次提交，不重试或重放 |

API 请求沿用现有 Cookie 域/path/secure/expiry、TLS、重定向和 session epoch 管线；读写总 deadline 为 25 秒，单次请求受 API timeout 限制。仅协议包处理 JSON 与表单；主应用领域端口不引用 DTO、SQLite 或播放器实现。`PlaybackProgressStore.read` 改为可空返回以区分缺失记录，没有改变数据库结构，无需 schema migration。

## 参考与采用范围

按用户要求只读参考相邻 UWP 的 [PlayerAPI.cs](../../../biliuwp-lite/src/BiliLite.UWP/Models/Requests/Api/PlayerAPI.cs) 的 `SeasonHistoryReport`/`GetPlayerInfo`、[PlayerVM.cs](../../../biliuwp-lite/src/BiliLite.UWP/Modules/Player/PlayerVM.cs) 的 `ReportHistory`，以及 [PlayerControl.xaml.cs](../../../biliuwp-lite/src/BiliLite.UWP/Controls/PlayerControl.xaml.cs) 的播放/切集/关闭上报职责。源码快照为 `baf7e7591e8dc2fe012cf1e7ba54a056dec7f3b0`；kernel `PlayerClient`/`VideoAdapter.ToPlayerProgress` 快照为 `e26f6dbd071e20d4220806fcff7bd675f3c29fc5`。参考协议字段、单位和调用时机，不复制 C#、schema 或资源，不修改相邻仓库。

UWP 的 `/x/v2/history/report` 使用 App 签名，不能将其凭据假定为本项目的 Web 会话；Web 心跳端点与字段交叉核查 [PiliPlus 自有实现](https://github.com/bggRGjQaUbCoE/PiliPlus/blob/main/lib/http/video.dart) 的 `heartBeat`/`playInfo` 和 [端点声明](https://github.com/bggRGjQaUbCoE/PiliPlus/blob/main/lib/http/api.dart)。本轮只参考协议，自行编写 Dart，不引入上游运行时依赖或复制 GPL 源码。参考实现不等于本项目真实账号已在线验证。

## 验证

离线测试使用 fake repository/player/clock/transport 和脱敏样本，覆盖本地优先（包括 0/已完成）、云端毫秒/完成标记、cid 不一致、开关关闭、游客、暂停/回退/结束/换源、15 秒节流、容量/串行、网络/限流/认证失败、不重放以及账号 epoch/旧源竞态。

Windows 原生回归使用现有本地 DASH 音视频分轨样本与 fake 云历史端口，验证实际播放器从云端样本位置启动、本地优先、开关关闭以及实际位置补报；不使用真实账号，不向 Bilibili 提交历史。

Windows `tool/test-windows-media.ps1` 已通过：播放套件报告 6 项、原生错误诊断 1 项通过；未启用 `BILI_ONLINE_SMOKE`，套件中的线上游客播放用例未执行。新进度测试输出 `NATIVE_PROGRESS cloudFallback=true localPrecedence=true rememberOff=true heartbeat=true`，本地样本两轨实际解码成功。日志为 `build/cloud-progress-windows.log`。普通游客在线 GET 烟测 `dart run tool/playback_history_smoke.dart` 返回 `code=0 hasProgress=false`，核对公开内容的播放器信息无账号进度；脚本不加载凭据、不发 POST。

最终 `tool/check.ps1 -SkipPub` 通过：根应用 668、API 包 225、播放器包 16、弹幕包 21 项，共 930 项；根应用和三个包格式检查、静态分析均通过。新增 API 协议测试 18 项、上报队列测试 8 项、续播/上报会话测试 12 项，以及 SQLite null/0/完成记录区分测试 1 项。日志为 `build/cloud-progress-check.log`。

`flutter build windows --release` 成功，产物为 `build/windows/x64/runner/Release/bilisail.exe`，日志为 `build/cloud-progress-release.log`。文档相对链接与差异检查通过。本轮真实账号云端 GET/POST 及 Android/macOS 实机播放尚未验证。

## 2026-10-10 非阻塞续播与打开耗时检查

本轮使用 Windows / Flutter 3.47.6 Profile、默认 H.264/自动解码，探针直接调用实际 `ApiPlaybackRepository` 和 `MediaKitEngine`；独立分段探针复现同一 native 打开顺序。两段在线视频为游客实际获得的 480P 双轨，不使用保存的凭据，不发账号写请求。原始脱敏结果与可复现入口分别保存于本地 `artifacts/playback-open-analysis/results.jsonl`、`artifacts/playback-open-analysis/main.dart`；它们不进入版本控制。

| 阶段 | 本轮观察 |
| --- | --- |
| 本地双轨原生打开，3 次 | 155–248 ms；实际硬解 `d3d11va-copy` |
| 在线详情，2 个样本 | 77 / 86 ms |
| 在线播放地址解析，4 次 | 37–103 ms；首次包含 44 ms WBI key 读取 |
| 在线实际 engine 打开，4 次 | 512–1490 ms |
| 同路径分段观察 | 视频轨道等待 102–258 ms；`audio-add` 132–2104 ms；最长一轮总计 2465 ms，其中音轨加载占约 85% |
| 原生初始化及缓存配置 | 约 73–78 ms；本地释放约 34–38 ms，在线释放约 38–65 ms |

当前文案同时覆盖解析、原生打开和 buffering，不能仅根据文案判定为 CPU 热点。视频就绪后才 `audio-add` 的串行网络加载，以及自动选出的 `mcdn.bilivideo.cn` 线路长尾，是本轮主要优化方向；原生调用仍须保留两轨就绪与源隔离，不能直接删除等待。下一步可比较同响应内普通 CDN 备选与分阶段回退预算，再评估后端同时调度双轨的适配方案。

普通播放五分钟预读是后台媒体时间窗口，原生读回 `cache-pause-initial=no`、`cache-pause-wait=1`、demuxer 内存容量 32 MiB；没有等待五分钟缓存填满。相同源的 5 秒预读对照分别约 460 / 872 ms，与 300 秒窗口结果相比未出现稳定改善，保持普通播放配置。本轮样本很少、测量顺序与 CDN 热缓存会影响结果，不能作为统计分位数；探针窗口简化，不能代替完整页面的 UI/raster 或真实账号高清播放验收。

新增/更新的会话测试 112 项通过，根应用整套 1604 项通过；API、播放器、弹幕和合并包分别 345 / 32 / 72 / 2 项通过（合并包 7 项因未设置原生库跳过）。本次 3 个 Dart 文件专项分析、格式与差异检查通过。实际 Windows 原生云进度用例输出 `NATIVE_PROGRESS cloudFallback=true nonBlocking=true preservesPause=true localPrecedence=true rememberOff=true heartbeat=true`，验证延后响应、媒体先播放、暂停保持、同播放器 seek、本地优先与关闭续播。

本次代码的 Windows 应用 Profile 构建成功，并已将默认 Profile 输出恢复为 `lib/main.dart` 应用入口；构建日志为 `artifacts/playback-open-analysis/app-profile-build.log`。没有改动生产播放器适配器或五分钟缓冲配置。

完整 `tool/check.ps1 -SkipPub` 本轮被其他并行改动中的两处 `curly_braces_in_flow_control_structures` 提示阻断（`windows_pgc_storyboard_test.dart:52`、`playback_timeline_bar_test.dart:147`）；全部原生播放用例另有控件隐藏断言失败（`windows_playback_test.dart:798`，点击后仍找到 `player-controls`）。该控件用例使用游客和本地进度，不执行云端续播，本轮保留相关实现。未验证真实账号云端 GET/POST、Android/macOS 和其他 CDN/设备；没有提交或发布。
