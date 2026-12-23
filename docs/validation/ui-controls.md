# 界面控件与设置验证

日期：2026-10-05。本文记录本轮实现与验证，不能据此推导 Android/macOS 原生支持或真实账号写操作已经通过。

## 实现范围

- 设置页按外观、播放、弹幕、字幕、空降助手分组，采用自有 Flutter 控件，参考 UWP 设置项职责与分组，不复制 XAML、图标或资源。
- 播放设置包含自动播放、本地续播、优先清晰度、默认倍速和音量。弹幕设置包含开关、不透明度、字号、区域、速度、每秒上限、滚动/顶部/底部模式和有界关键词屏蔽。字幕设置包含默认开启、字号、背景和底部距离。
- 播放器新增独立设置弹窗和空降入口；会话消费设置，并保持单一原生引擎。视频操作包括点赞、投币、收藏、稍后再看和发送弹幕，写操作由用户明确点击触发，应用组合根已接入，公共 transport 的 POST 分支单次执行。
- 视频动态此阶段采用独立信息卡片，增加作者头像、名称、发布时间、封面、时长及播放/弹幕数；后续已统一为 [共享视频卡片](shared-video-cards.md)。直播采用房间卡片，展示主播、分区、人气和封面；分区选择支持父分区、子分区、横向滚动及展开。直播房间入口仍需按现有浏览器打开路径理解，不能称为已实现直播播放器。

## 操作反馈提示调整（2026-10-05）

点赞、投币、收藏、稍后再看、复制链接和发送弹幕的结果，以及登录提醒、设置保存失败、浏览器打开失败和标签数量限制，统一使用 `lib/shared/ui/app_notice.dart` 的轻量提示。提示水平居中，位于可用页面中间偏下（约三分之二高度），宽度随文字收缩、最大 320 逻辑像素，并在 1.5 秒后自动消失。新消息替换当前提示并重新计时；提示不拦截页面点击，避开安全区和软键盘。根应用通过 `MaterialApp.builder` 挂载提示宿主，弹窗与全屏共用同一展示层。

新增组件验证覆盖自动消失、连续提示替换、点击穿透、定时器释放，以及 320/800/1920 宽度下双倍字号和软键盘避让；点赞反馈另有 fake repository 交互验证。没有执行真实账号写操作。

本次 `tool/check.ps1 -SkipPub` 完整通过：根应用 228 项、bili_api 76 项、bili_player 16 项、bili_danmaku 5 项，共 325 项；四处格式检查与静态分析均通过。本次未重新构建安装包或进行各平台真机界面验证。

## 设置快照升级

SQLite 的 `settings` 表和数据库版本仍为 1。本轮仅扩展 `preferences.v1` 中的 JSON，写入 `schemaVersion: 2`。旧的主题、弹幕开关、不透明度和字号保留；新增字段缺失时使用默认值，不清空数据。

主要默认值：自动播放和续播开启，清晰度 80，倍速 1，音量 100，弹幕区域 0.75、速度 1、每秒 20 条，字幕默认关闭。空降助手默认关闭，默认类别为 `sponsor`。

2026-10-24 默认值调整：空降助手改为“手动提示”，默认选中赞助广告、片头、片尾、自我推广、互动提醒和预告全部六类。普通构造、常量默认配置及设置仓储的缺失／非法字段回退保持一致；有效的已保存模式与类别（包括关闭和空选择）保留。沿用既有快照字段，无需升级 JSON 或 SQLite schema；设置页与播放器弹窗继续消费共享设置。

本次设置／播放会话定向回归 218 项通过，验证默认查询全部类别、仅提示且点击后才跳过、显式关闭不查询及旧配置保留。`tool/check.ps1 -SkipPub` 通过根应用与四个包的格式、静态分析、打包边界检查及 2,605 项测试；10 项 mux 原生测试因未配置 `BILI_MUX_LIBRARY` 跳过。日志为 `build/sponsor-default-check-2026-10-24.log`；未构建、在线查询或实机验证，未发现可连接的 Flutter 调试实例。

边界归一化：清晰度限于明确列表；倍速 0.25–3，音量 0–100，弹幕不透明度 0.2–1、字号 0.2–1.5（2026-10-08 下限由 0.7 调整为 0.2）、区域 0.25–1、速度 0.5–2、每秒 1–100 条；关键词去空白、去重，最多 200 项，每项 100 字；字幕字号 0.5–2、背景 0–1、底部距离 0–120。非有限数恢复默认值，未知类别被过滤。

全局设置与播放器弹窗共用字号缩放范围。点播和直播的文本布局允许缩放后小于 12 逻辑像素的字号，轨道高度继续按实际文字高度加设置行距计算；新下限可在原设置快照中直接保存与重载，无需升级 SQLite 表结构。

2026-10-08 字号下限调整验证：设置入口／归一化／重载和点播／直播／影视桥接共 125 项测试通过；三个独立包的格式、静态分析及 416 项测试通过，本次根应用文件的静态分析通过。`tool/check.ps1 -SkipPub` 因其他并行修改文件的静态分析问题中断，日志为 `artifacts/danmaku-font-scale-check.log`；本轮未构建安装包或进行实机界面验收。

控制器公开各字段更新和组合 `update`，串行写入并保留最新可见状态；最新保存失败回滚到最近已持久化快照，页面提示失败。设置页滑条在保存结束后清除编辑草稿，让回滚值重新显示。

## 空降跳过按钮底部距离（2026-11-12）

手动提示的右下角跳过按钮原先在控件隐藏／显示时分别距播放器底部 40／120 逻辑像素。现在参照[字幕定位](subtitles-translated-audio.md#7-字幕底部距离与控件避让2026-10-11)，按按钮底边到播放器底边的距离定位，默认 120，避免鼠标移入后控件出现导致按钮再次移动。

全局设置和播放器设置的“空降助手”页均新增“跳过按钮底部距离”，范围 0–240 逻辑像素，保存后立即应用。共享底部布局测量当前控制栏，只有“可见控制栏实际高度 + 8”超过设置值时才抬高按钮；未遮挡时不改变位置。普通／全屏采用同一规则，小画面中限制按钮留在画面内。手动／自动跳过的会话逻辑保持原有行为。

新增 `sponsorBlockBottomPadding` 字段，`preferences.v1` 写入版本为 46，SQLite 表结构及数据库版本不变。旧快照缺少字段、字段类型错误或数值非有限时回退 120；有限数值限制在 0–240，有效旧设置保留，恢复默认及保存失败回滚沿用设置控制器。

回归覆盖宽／窄画面、普通／全屏、控件显隐、不遮挡时位置保持、低距离时避让、240 距离的画面内定位、鼠标移入原位置点击跳过，以及两处设置入口保存／重载、SQLite 兼容和恢复默认。按用户要求不构建、不运行设备或原生播放验证；未发现可热重载的 Flutter 调试实例，实机视觉与点击手感由用户后续验收。

本次 `tool/check.ps1 -SkipPub` 通过格式、静态分析、打包边界检查及根应用 5,160 项、bili_api 886 项、bili_player 375 项、bili_danmaku 161 项、bili_mux 5 项测试。根应用另有 13 项按配置跳过；mux 的 10 项原生用例因未配置 `BILI_MUX_LIBRARY` 跳过，不能视为原生集成通过。完整日志为 `build/sponsor-button-check-2026-11-12.log`。

## 端点与第三方边界

- 动态：`api.bilibili.com/x/polymer/web-dynamic/v1/feed/all`，沿用 Web 会话与 cursor 分页，增加现有响应中的展示字段，不添加账号写操作。
- 推荐直播（未选分区）：Web profile、游客可用的 HTTPS GET `api.live.bilibili.com/xlive/web-interface/v1/index/getList?platform=web`，无签名；合并 `recommend_room_list` 与 `room_list[].list`，按房间 ID 去重并排除明确广告/非房间卡；该端点没有分页游标，`hasMore=false`。沿用只读总 deadline 和最多 2 次额外网络/指定 5xx 重试；风控不重试、不自动改端点。
- 直播分区：`api.live.bilibili.com/room/v1/Area/getList`；分区房间列表：`api.live.bilibili.com/xlive/web-interface/v1/second/getList`，父/子分区分别传 `parent_area_id` / `area_id`，按页请求。选中父区/子区后仍使用该分页端点，不将推荐首页数据冒充筛选结果。
- 空降助手默认对 `https://bsb.prts.cc/api/skipSegments` 发起单次 HTTPS GET，传递 BV、CID 和类别，8 秒超时。响应是 JSON 片段列表，无分页，404 视为无片段。独立无凭据传输仅读取片段。类别为 `sponsor/intro/outro/selfpromo/interaction/preview`。工作模式提供关闭、手动提示和自动跳过。
- 全局设置和播放器设置的「空降助手」页均可填写兼容服务器的 HTTP／HTTPS 基地址。支持端口和路径前缀，客户端在基地址后追加 `/api/skipSegments`。留空恢复默认服务器，账号信息、查询参数和片段标识不可用于基地址。设置存入 `preferences.v1`（版本 74），旧快照或无效地址使用默认服务器。切换服务器会取消正在进行的查询，当前视频重新获取社区片段。
- 空降响应限制 512 KiB / 512 段，验证 CID、动作、类别、时间范围与视频时长；异步结果需在当前源和取消令牌仍有效时应用。自动跳过通过播放位置驱动，手动回看已跳过片段不应循环跳转。已补 source generation、取消和微任务执行时的播放状态复核。

2026-10-05 发布版复查：原 `second/getList` 推荐路径存在 `-352` 风控，已有记录见 [首页子频道](home-subtabs.md)。只读参考 UWP `Models/Requests/Api/Home/LiveAPI.cs` 的 `LiveHomeItems` 定位独立 Web 首页端点；本机无凭据单次 GET `index/getList` 返回 `code=0`，核对 `recommend_room_list`（5 条）与 `room_list`（11 个模块）及房间/主播/分区字段。未读取真实账号或复制源码/响应资源，未执行写请求；分区分页端点的风控限制仍保留。推荐首页结构和房间去重用手写 fixture 验证。

## 设置针对性验证

已执行：

```text
dart format lib/features/settings test/features/settings
flutter test test/features/settings
flutter analyze lib/features/settings test/features/settings
```

结果：设置相关 10 项测试通过；针对性静态分析无问题。覆盖快速连续保存、前序保存失败不阻塞后续、最新保存失败回滚、公开组合更新与重新加载、旧快照兼容、全部字段保存/读取、非法值归一化、非法快照错误、窄宽大字号主题选择和页面失败反馈。测试使用 fake repository 与内存 SQLite，不使用真实账号。

## 全量与交互验证

最终运行 `tool/check.ps1 -SkipPub`：根应用125项、bili_api 43项、bili_player 8项、bili_danmaku 5项，共181项全部通过；根应用及三个包的格式、静态分析均通过。设置新增构造列表快照测试，确保调用者修改原列表不会改变公开设置对象；`AppSettings.defaults()` 保留常量默认值。

- 播放范围 37 项：字幕显式关闭在换清晰度后保持、空降暂停/seek/切源/换 owner/账号变化竞态，普通/全屏复用同一引擎，320/800 宽及大字号设置弹窗。
- 新互动控制器 8 项、API 10 项：写请求不重试、CSRF/域路径/epoch、表单仅编码一次、禁止重定向、取消释放忙碌状态、未知结果只读核对与晚响应隔离。
- 操作栏与弹幕输入 12 项：320/800/1920 宽、2 倍字号、游客登录入口、投币确认、收藏差集、发送去空白/防重复/成功清空/失败保留。大字号真实溢出已修复。
- 头像 API 1 项、组件 3 项：字段映射、HTTPS/无凭据请求及空值/加载失败回退。
- 空降 API 3 项、弹幕包 5 项：响应容量/字段验证、播放时钟冻结/seek重建、区域和速度设置生效。

Windows 已运行 `tool/test-windows-media.ps1`：4 项本地实测通过，另一个在线用例在未传 `-Online` 时提前返回，不能计为已完成在线验证。原生验证确认320×180视频和48kHz单声道音轨均解码、独立 Range/Referer/重定向、seek/倍速、全屏/Esc单播放源、标签切换恢复与隔离安全存储探针。

Windows 发布版已实机查看原有会话恢复后的用户头像、三列视频动态卡片和作者头像；用户截图同一视频已显示1080P画面/弹幕、UP信息、操作栏及播放/弹幕/空降配置弹窗。全局设置页也已查看。最终便携版直播推荐已显示真实房间封面、主播、人气与分区；1266宽三列、1920宽五列均实机查看。没有更改登录信息或启用空降服务。

原默认服务器 `bsbsb.top` 曾使用独立游客客户端做只读烟测。公开视频首 P 详情和无凭据的空降查询均成功，返回 0 条有效片段。2026-12-10 对新默认服务器 `bsb.prts.cc` 的无凭据查询返回 HTTP 200 和空片段列表。跳过行为和字段边界以 fixture 和 fake 测试为依据。

以上初版测试未使用真实账号点赞、投币、收藏或发送弹幕，未测量性能。后续 App 三连验证见[一键三连](#一键三连)。

## 新增 Web 互动端点

除表中标明的 App 端点外，均使用 api.bilibili.com 和 Web Cookie。Web POST 使用 application/x-www-form-urlencoded，csrf 从目标域/path 有效的 bili_jct Cookie 获取，并要求 SESSDATA。字段在 transport 只编码一次。不跟随重定向，不打印请求正文或凭据。Web 写请求总次数=1，deadline 与单次 12 秒上限取较小值。账号退出取消在途请求，晚回不提交页面状态。只读 GET 沿用总 deadline，网络或指定 5xx 错误最多额外重试 2 次，认证、风控和协议错误不重试。

| 能力 | 方法 / Path | 参数 / 响应 / 分页 |
| --- | --- | --- |
| 点赞、已投币数和视频收藏状态 | GET /x/web-interface/archive/relation | `aid`、`bvid`，一次读取 `data.like`、`data.coin` 和 `data.favorite`，无分页 |
| 收藏夹选择 | GET /x/v3/fav/folder/created/list-all | up_mid、rid=aid、type=2；data.list[].id/title/fav_state；无分页，最多1000个 |
| App 点赞／取消点赞 | POST app.bilibili.com/x/v2/view/like | Android 手机端签名，表单 aid、like=0/1、access_key、appkey、ts、sign。JSON code=0 确认成功 |
| Web 点赞／取消点赞 | POST /x/web-interface/archive/like | bvid、like=1/2、csrf。JSON code=0 确认成功 |
| App 一键三连 | POST app.bilibili.com/x/v2/view/like/triple | 同账号有效 App 授权，Android 手机端签名，表单 aid、access_key、appkey、ts、sign。JSON code=0 后分别读取 data.like、coin、fav、multiply，无分页 |
| Web 一键三连 | POST /x/web-interface/archive/like/triple | 没有同账号有效 App 授权时选择。Web Cookie、csrf、aid、source=web_normal、ga=1、spmid、statistics，Referer 指向当前 BV 视频页。响应同 App 三连 |
| App 投币 | POST app.bilibili.com/x/v2/view/coin/add | 同账号有效 App 授权，Android 手机端签名，表单 aid、multiply=1/2、select_like=0、access_key、appkey、ts、sign；JSON code=0 确认成功 |
| Web 投币 | POST api.bilibili.com/x/web-interface/coin/add | 仅在没有同账号有效 App 授权时选择。Web Cookie 和 CSRF；aid、multiply=1/2、select_like=0、cross_domain=true、source=web_normal、ga=1 |
| 投币验证 | POST /x/gaia-vgate/v1/register、/x/gaia-vgate/v1/validate | Web Cookie 和 CSRF；注册传 `-401` 的 `ga_data` 作为 `json_payload`，校验传极验的 challenge／validate／seccode 与注册 token；仅在 `is_valid=1` 后提交确认过的投币 |
| App 视频收藏变更 | POST api.bilibili.com/x/v3/fav/resource/batch-deal | Android 手机端签名，表单 resources=aid:2、非空的 add_media_ids/del_media_ids、access_key、appkey、ts、sign。JSON code=0 确认成功 |
| Web 视频收藏变更 | POST /x/v3/fav/resource/deal | rid=aid、type=2、add_media_ids/del_media_ids、csrf。JSON code=0 确认成功 |
| 稍后再看 | POST /x/v2/history/toview/add | bvid、csrf；成功后按钮标记已加入 |
| 发送弹幕 | POST /x/v2/dm/post | bvid、oid=cid、type=1、msg、progress毫秒、mode=1/4/5、color、fontsize=25、pool=0、plat=1、rnd秒、csrf；最多100字符 |

### 视频点赞和收藏

2026-12-23 普通视频和精选的单独点赞、取消点赞与视频收藏变更改为和投币、三连共用授权选择。App 授权须属于当前账号、令牌非空、未过期且未作废，否则沿用 Web。收藏对比原始勾选和最终勾选，用逗号分隔每组收藏夹 ID，一次提交增删差集，没有变化时跳过。收藏夹选择、互动状态读取、收藏页的移除和文件夹管理沿用原有接口。

对照 [PiliPlus 点赞](https://github.com/bggRGjQaUbCoE/PiliPlus/blob/217fb54f51f6764176319bbdedab2a7522d75401/lib/http/video.dart#L519-L533)、[bili-kernel 请求参数](https://github.com/Richasy/bili-kernel/blob/e26f6dbd071e20d4220806fcff7bd675f3c29fc5/src/Services/Services.Media/Core/PlayerClient.cs#L261-L313)和[端点](https://github.com/Richasy/bili-kernel/blob/e26f6dbd071e20d4220806fcff7bd675f3c29fc5/src/BiliKernel.Abstractions/Bili/BiliApis.cs#L642-L652)。App 收藏使用 `api.bilibili.com`，与 Web 共用主机，凭据分开。发送后不切换协议或自动重试。点赞、收藏、读取收藏夹和读取互动状态遇到 `-403`、`-404` 时提示对应操作被拒绝及业务码。播放权限提示保持原样。

离线测试覆盖点赞与取消的不同取值、多收藏夹增删、签名与凭据隔离、切换账号取消、业务拒绝、超时及 Web 兼容。未用真实账号单独点赞或收藏，未构建或实机验收。

### 一键三连

普通视频与精选的横排、竖排操作栏共用点赞手势。短按点赞按钮或点赞快捷键（默认 `Q`）切换点赞。用触屏、鼠标主键或键盘长按，识别长按后再保持一秒，三个进度环走满后提交一次。全屏下使用快捷键会显示松开取消的提示。中途松开、移出按钮、切换视频、离开页面或应用失去活动状态都会取消蓄力。减少动画设置不会缩短长按时间。键盘和遥控器也可以从“更多”选择“一键三连”，核对视频标题和最多投入的硬币数后确认。游客先登录，登录后需重新操作。

已点赞、已投至少一枚硬币且已收藏时，长按仅提示已完成。服务端决定本次投币数与收藏目标。只在 `coin=true` 时累加 `multiply`，保留先前已完成的项，部分成功时提示尚未完成的项。账号互动状态与页面公共计数分别记录，避免重复增加已有的点赞或收藏。超时、响应不完整或累计币数超过稿件上限时，下一次投币或三连只读核对互动状态。Web 三连与单独 Web 投币共用 Gaia 流程，关闭验证、切换账号或取消操作后停止提交。

2026-12-23 核对 Windows Release 1.3.4+2 的三连失败。旧版固定提交到 Web，三连接口的业务码 `-403`、`-404` 会误用观看权限提示。旧日志只记录了 `permission` 分类，无法追溯具体业务码和服务端拒绝条件。对照 [bili-kernel 的 TripleAsync](https://github.com/Richasy/bili-kernel/blob/e26f6dbd071e20d4220806fcff7bd675f3c29fc5/src/Services/Services.Media/Core/PlayerClient.cs#L315-L325) 和 [biliuwp-lite 的 Triple](https://github.com/ywmoyue/biliuwp-lite/blob/baf7e7591e8dc2fe012cf1e7ba54a056dec7f3b0/src/BiliLite.UWP/Models/Requests/Api/VideoAPI.cs#L142-L152)，改为发送前与投币共用授权选择。提交后不切换协议。两个三连接口遇到 `-403`、`-404` 时均提示三连被拒绝并显示业务码。

经授权用修复后的仓储提交一次 App 三连。核对 Web 和 App 身份一致，提交前已投满两枚、未点赞和收藏。服务端返回 `code=0`，`like/coin/fav` 均为真且 `multiply=0`。关系接口及三个独立接口均回读到已点赞、已收藏、仍为两枚。未重放旧版 Web 写入，未构建或实机验收长按手势。

只读核对[官方 macOS 客户端](https://dl.hdslb.com/mobile/fixed/pc_electron_mac/bili_mac.dmg) 1.21.2.5348（安装包 SHA-256 `319f5824a9b3e8183e9b593d42928a3a5c5d9b3553f09daec7d7015b9931a219`）。`render/assets/index.cc3c747a.js` 的 `VideoToolBar` 处理登录、已三连判断和蓄力取消，`index.f25ab9b9.js` 的 `setTriple` 区分普通稿件与影视、处理验证挑战和分项计数，`lib/core.js` 列出长按 `Q` 的操作。哔帆沿用普通视频已有的点赞绑定和输入分发，不新增默认键位。未引入客户端代码或资源，未运行该安装包。

移动端交互参考[哔哩哔哩创作中心对移动端三连的说明](https://www.bilibili.com/opus/762095209073868801)和 PiliPlus 的[长按手势](https://github.com/bggRGjQaUbCoE/PiliPlus/blob/b361d3e80baaa4471d06229574159303a4929a19/lib/pages/video/introduction/ugc/widgets/triple_mixin.dart)。对照 [PiliPlus 的 ugcTriple](https://github.com/bggRGjQaUbCoE/PiliPlus/blob/b361d3e80baaa4471d06229574159303a4929a19/lib/http/video.dart) 和[官网视频页脚本](https://s1.hdslb.com/bfs/static/jinkela/video/video.1c844672f6c28a9d90567bb0d4993ae0069bda16.js)中的 `startCombo`、`cancelCombo`、`comboFinish`，独立实现请求、进度环与结果反馈。离线测试使用模拟账号、仓储和传输，未在真实账号上投币或验证移动端实机手感。

### 视频互动状态读取

2026-12-12 对照 PiliPlus 的[视频关系请求](https://github.com/bggRGjQaUbCoE/PiliPlus/blob/217fb54f51f6764176319bbdedab2a7522d75401/lib/http/video.dart#L389-L402)、[状态读取](https://github.com/bggRGjQaUbCoE/PiliPlus/blob/217fb54f51f6764176319bbdedab2a7522d75401/lib/pages/video/introduction/ugc/controller.dart#L214-L228)与[已投币数判断](https://github.com/bggRGjQaUbCoE/PiliPlus/blob/217fb54f51f6764176319bbdedab2a7522d75401/lib/pages/video/introduction/ugc/widgets/triple_mixin.dart#L29-L58)，将视频收藏状态及同次加载的点赞、投币信息从三次并发读取合并为一次。游客仍不请求。两项布尔状态和非负整数币数必须齐全，读取不完整时保留投币结果待核对状态。合集订阅仍独立读取 `season_fav`。本次通过离线测试核对请求次数和响应映射，未验证真实账号读写或风控频率。

协议定位参考相邻 UWP 的 PlayerAPI.cs、User/WatchLaterAPI.cs、User/FavoriteAPI.cs 和 VideoAPI.cs 中的读取接口；其中 App 写入不能直接用于 Web 会话，本次 Web 参数独立实现并以 fixture 验证。补充核对 [Web like/favorite 源码](https://github.com/SmallPeaches/BiliCheater/blob/main/videoapi.py)、[Web coin 调用源码](https://github.com/Dawnnnnnn/bilibili-tools/blob/master/main.py)，没有复制其实现或重试策略。空降字段依据 [BilibiliSponsorBlock API](https://github.com/hanydd/BilibiliSponsorBlock/wiki/API)，无源码复制。

账号头像来自 nav.face，UP头像来自 view.owner.face / 动态作者字段，保留在类型化模型直至 NetworkAvatar；图片加载失败显示姓名首个完整字素。可选头像字段兼容旧安全会话快照。账号识别在页面作用域加入 mid，避免同名账号之间混用状态。

2026-11-29 核对官网视频页投币逻辑后，Android 与 Windows 共用的 Web 写入改用详情返回的 `aid`。投币总上限按详情 `copyright` 计算，`1` 或 `3` 为两枚，其他已知值为一枚，缺失时沿用两枚。弹窗根据已投枚数限制选项，提交前再次核对。服务端业务拒绝显示对应原因，未识别的错误显示业务码。离线测试覆盖参数、枚数上限及单次写入，Android 原始失败的业务码与真实账号投币仍待实机核实。 [官网视频页脚本](https://s1.hdslb.com/bfs/static/jinkela/video/video.1c844672f6c28a9d90567bb0d4993ae0069bda16.js)

2026-11-30 在 Android 16 的现装正式版 1.3.1+2 上，用已登录账号向普通视频提交一枚硬币，界面显示业务码 `-401`，已投状态未变化。官网视频页通过安全验证码模块处理 `-401`，并用用户完成验证后取得的凭证提交。确切的服务端触发条件未取得。Android、iOS、Windows、macOS 和 Linux 共用 Web 投币接口，设备标识按安装单独保存，设备初始化携带实际操作系统。

投币收到带 Gaia v1 极验挑战的 `-401` 后，哔帆复用隔离的验证码弹窗。应用 Cookie 仅随原生 API 请求发送，弹窗只接收验证码配置。验证成功后带 `token`、`gaia_vtoken` 和表单 `tk` 提交一次原稿件与枚数，按服务器确认更新已投状态。关闭弹窗、换页、账号切换、缺失或不支持的挑战均结束本次流程，写入结果不明时仍走状态核对。移除了投币专用官网跳转及返回刷新。离线测试覆盖成功、取消、旧账号、拒绝和结果不明，修复版实机验证待完成。 [官网视频页脚本](https://s1.hdslb.com/bfs/static/jinkela/video/video.1c844672f6c28a9d90567bb0d4993ae0069bda16.js) · [Gaia 验证脚本](https://s1.hdslb.com/bfs/static/jinkela/risk-captcha-sdk/CaptchaLoader.logic.d883af7c.js)

2026-11-30 对照 PiliPlus `217fb54f51f6764176319bbdedab2a7522d75401` 的 `VideoHttp.coinVideo` 与账号请求拦截器，在提交前优先选择同账号有效 App 授权。端点和投币字段参考 PiliPlus，签名沿用哔帆现有的 Android 手机端 profile。请求复用 App 设备标识和账号信息，保留 Web-only 会话的应用内 Gaia 流程。App POST 单次提交，App 拒绝、风控和结果不明都结束本次操作。回读仍用现有 Web 已投币状态。离线替身覆盖签名、Web Cookie 隔离、过期／异账号凭据、切换账号取消和写入无重放，App 端点未做登录态线上写入验收。 [PiliPlus 投币接口迁移](https://github.com/bggRGjQaUbCoE/PiliPlus/commit/4aba65c90)

## 本地产物与平台范围

- `flutter build windows --release --no-pub` 成功；便携目录 `artifacts/Bili-Lite-0.1.0-windows-x64` 与对应ZIP已更新并验证ZIP完整性。
- `flutter build apk --debug --target-platform android-arm64 --no-pub` 成功；调试APK已复制到 `artifacts/Bili-Lite-0.1.0-android-arm64-debug.apk`。
- 两个归档的SHA-256已写入 `artifacts/SHA256SUMS.txt`；没有提交源码、发布或签名。
- Windows已做本机播放和界面检查；Android未连接设备，macOS不能在当前Windows主机构建/运行，均未宣称原生验收通过。
