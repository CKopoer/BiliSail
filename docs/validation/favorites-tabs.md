# 我的收藏子标签与收藏视频卡片

日期：2026-10-06。工具链沿用 Flutter 3.47.6 / Dart 3.13.5。

2026-10-30 打开的收藏夹和默认收藏夹新增“播放全部”，收藏视频进入播放页时携带收藏列表，独立分页和验证边界见[收藏夹播放全部](favorite-playback-queue.md)。

本日后续已为“我的收藏与订阅”增加卡片菜单与取消前确认，写接口及竞态验证另见 [收藏与订阅取消操作](favorites-unsubscribe.md)。下文读端点更新至 2026-12-12，文末保留早期验证快照。

## 页面行为

“我的收藏”按用户提供的已安装哔哩哔哩截图分为“默认收藏夹”“我创建的收藏夹”“我的收藏与订阅”“我的追番”“我的追剧”。默认收藏夹直接显示内容；创建列表按服务端默认收藏夹 ID 排除它，不依赖名称或位置。“我的收藏与订阅”保留普通收藏夹与 UGC 合集的不同类型，封面显示叠层、内容数量和收藏夹/合集标识；播放数仅在该订阅列表且服务端提供时显示。

“我创建的收藏夹”显示内容数量和公开或私密状态。私密收藏夹名称前加锁图标，下方显示本地日期 `创建于YYYY-MM-DD`，不显示播放量。`attr & 1` 非零表示私密，`ctime` 按秒解析。可选字段缺失时不猜测状态或日期。右侧菜单“编辑信息”可修改名称、简介和公开或私密状态。打开编辑框先读取完整信息和所属账号，关键字段缺失或账号非拥有者时不能保存。取消不会提交，成功后刷新创建列表。

我的收藏中的有效视频和个人主页收藏夹内的视频共用 [VideoCard](../../lib/shared/ui/video_card.dart)，统一 16:9 封面、播放/弹幕数量、时长、标题、作者和发布时间。收藏资源的 `upper`、`duration`、`cnt_info`、`pubtime` 在 API/Repository 边界映射；失效资源保留提示并禁止播放，不因一个失效视频使整页失败。个人主页投稿继续沿用现有投稿卡片。

[ResponsiveCardGrid](../../lib/shared/ui/responsive_card_grid.dart) 与新增 Sliver 版本共用列数、宽度和间距计算；个人主页按行懒加载，卡片自然高度适配大字体。工作区子标签分别保留列表与路径，普通收藏夹与合集的查询/滚动键分开。每个收藏查询最多保留 500 条内容，超限显示刷新提示；每个子标签沿用父列表与最近 19 个子查询的容量限制。账号 scope、请求取消、generation 和 session epoch 沿用现有管线。

## 视频快速收藏（[#265](https://github.com/CKopoer/BiliSail/issues/265)）

普通视频和精选共用「设置 → 播放界面与手势 → 快速收藏」。Android 手机、平板和 iOS 默认开启，桌面端和 Android 电视设备默认关闭。偏好保存在 `preferences.v1` 快照版本 84 中。字段缺失、值非法或恢复默认时使用平台默认值。

- 开启后，点按「收藏」将视频加入服务端标记的默认收藏夹。成功后可在 4 秒内点提示中的「修改」，将视频移到其他夹或同时保存在多个夹。手动选择只影响当前视频，下次快速收藏仍使用默认夹。
- 长按「收藏」、点按「已收藏」或使用收藏快捷键都会打开「收藏到」弹窗。关闭快速收藏或无法识别默认夹时，点按「收藏」也打开弹窗。
- 「收藏到」弹窗有多个收藏夹且列表可用宽度达到 560 个逻辑像素时显示两列，其余情况显示单列。双列时按原顺序逐行排列，每行从左到右放两个收藏夹，数量为奇数时最后一个放在末行左侧。两列一起滚动，调整窗口大小时保留勾选（[#306](https://github.com/CKopoer/BiliSail/issues/306)）。
- 弹窗勾选视频实际所在的收藏夹。首次收藏时预选服务端标记的默认夹，缺少标记时留给用户手动选择。点击「保存」只提交有变化的收藏夹，点击「取消」保留之前已保存的结果。

[普通视频](../../test/features/video/video_actions_bar_test.dart)和[精选](../../test/features/video/featured_video_overlay_test.dart)的离线测试覆盖点按、长按、修改、重复提交保护和旧提示隔离。未使用真实账号写入，移动端实机手感待验证。

## 新建收藏夹

视频的「收藏到」弹窗和「我的 → 我的收藏 → 我创建的收藏夹」共用[收藏夹表单](../../lib/shared/ui/favorite_folder_edit_dialog.dart)。名称去除首尾空白后不能为空，简介可选，默认公开，可切换为私密。创建列表在末页最后一张卡片后提供「新建收藏夹」，没有自建夹时也可创建。成功后从第一页刷新。夹内视频、订阅和 UP 主主页不显示这张卡片。

在「收藏到」里点「创建」即提交新夹。返回后新夹显示在列表顶部并勾选，其他勾选不变。点「保存」才提交视频收藏差集，取消不会删除已创建的夹。

协议对照 PiliPlus 的[创建请求](https://github.com/bggRGjQaUbCoE/PiliPlus/blob/217fb54f51f6764176319bbdedab2a7522d75401/lib/http/fav.dart#L512-L538)和[收藏面板](https://github.com/bggRGjQaUbCoE/PiliPlus/blob/217fb54f51f6764176319bbdedab2a7522d75401/lib/pages/fav_panel/view.dart#L148-L163)。`POST https://api.bilibili.com/x/v3/fav/folder/add` 使用 Web Cookie 和 `application/x-www-form-urlencoded`，提交 `title`、`intro`、`privacy`（0 公开，1 私密）、空 `cover` 和 Cookie 中的 `csrf`。无 `media_id`、WBI、App 签名或分页。JSON 成功响应从 `data` 读取收藏夹 ID、标题、简介和 `attr`，校验拥有者与当前账号一致。兼容[响应示例](https://github.com/Goooler/bilibili-API-collect/blob/c8bb8c9df0992e0db9e2ba2f26b3ec45e96795db/docs/fav/action.md#新建收藏夹)中 `upper.mid=0` 且顶层 `mid` 有效的情况。

请求绑定账号和会话代次，遵守 25 秒总期限，不自动重放。结果不明时提示先刷新创建列表核对，避免按同名误认新夹。离线测试覆盖表单、归属校验、并发、分页、空列表和视频勾选。未使用真实账号创建收藏夹。

## 端点登记

以下读端点为 `api.bilibili.com`、Web profile、HTTPS GET、JSON，使用已有 Web Cookie 和收藏夹权限，无 App token、签名或 CSRF。共享总 deadline 与读请求最多额外两次网络/5xx 重试；权限/风控/协议错误不切换备用接口。

| 能力 | Path | 参数、分页与解析 |
| --- | --- | --- |
| 默认收藏夹识别 | `/x/v3/fav/folder/created/list-all` | `up_mid`，按 `attr` 识别，刷新重新识别，后续页在查询游标内保留该 ID |
| 默认夹兼容查询 | `/x/v3/fav/folder/space/v2` | `up_mid`，仅目录成功但没有默认标记时读取 `default_folder.folder_detail.id`（兼容 `info.id`） |
| 创建的收藏夹 | `/x/v3/fav/folder/created/list` | `up_mid`、`pn`、`ps=20`。过滤默认 ID，按 `has_more` 分页，缺省时按 `count` |
| 收藏与订阅 | `/x/v3/fav/folder/collected/list` | `up_mid`、`pn`、`ps=20`、`platform=web`。`type=21` 为 UGC 合集，其余保留普通收藏夹类型 |
| 视频收藏夹选择 | `/x/v3/fav/folder/created/list-all` | `up_mid`、`rid=aid`、`type=2`，按 `fav_state` 读取已有收藏，按 `attr` 识别默认夹，无分页 |
| 编辑信息和操作前的归属校验 | `/x/v3/fav/folder/info` | `media_id`，直接解析 `data` 中的元信息，无分页 |
| 收藏夹视频 | `/x/v3/fav/resource/list` | `media_id`、`pn`、`ps=20`、`platform=web`；`medias`、`has_more`/`info.media_count` |
| 订阅合集视频 | `/x/space/fav/season/list` | `season_id`、`pn`、`ps=20`。按 `medias`、`info.media_count` 判断是否已取得整个合集，达到总数时停止分页 |
| 追番/追剧 | `/x/space/bangumi/follow/list` | `vmid`、`type=1/2`、`pn`、`ps=20`；`list`、`total`；保留 season ID 和更新集数，进入现有影视页 |

个人主页收藏夹沿用原 `ProfileClient` 每页 30 条读取，补齐统计/发布时间映射及失效判断。缺失关键字段为协议错误；明确零总数下的 null 列表为空状态。

编辑元信息读取 `id`、`mid` 或 `upper.mid`、`title`、`intro`、`attr`，与当前账号核对。两个拥有者 ID 同时存在时必须一致。写接口为 `api.bilibili.com`、HTTPS POST `/x/v3/fav/folder/edit`，Web Cookie/CSRF、JSON，表单 `media_id`、`title`、`intro`、`privacy=1/0`（私密/公开），`csrf` 从当前 Cookie 提取；无 WBI/App 签名。字符串只在传输层编码一次，写操作不自动重试。控制器绑定 scope、session epoch 和 generation，关闭/账号切换取消请求，提交中禁止重复提交。网络/超时/HTTP/协议异常使结果进入待核对状态；用户“重新读取”后，若服务器值与此次提交一致则视为已保存，否则展示服务端信息，允许用户再次明确保存。原草稿在失败时保留。

## 收藏夹读取对照（2026-12-12）

PiliPlus 的[收藏请求](https://github.com/bggRGjQaUbCoE/PiliPlus/blob/217fb54f51f6764176319bbdedab2a7522d75401/lib/http/fav.dart)、[订阅列表](https://github.com/bggRGjQaUbCoE/PiliPlus/blob/217fb54f51f6764176319bbdedab2a7522d75401/lib/http/user.dart#L311-L329)和[账号拦截器](https://github.com/bggRGjQaUbCoE/PiliPlus/blob/217fb54f51f6764176319bbdedab2a7522d75401/lib/utils/accounts/account_manager/account_mgr.dart#L43-L109)均表明这些请求走 Web Cookie 和 JSON，无需 gRPC。BiliSail 继续使用自身的 Web 请求头、Cookie 作用域和风控处理。

依据 [PiliPlus 属性判断](https://github.com/bggRGjQaUbCoE/PiliPlus/blob/217fb54f51f6764176319bbdedab2a7522d75401/lib/utils/bili_utils.dart#L5-L21)和[收藏夹字段说明](https://github.com/Goooler/bilibili-API-collect/blob/c8bb8c9df0992e0db9e2ba2f26b3ec45e96795db/docs/fav/info.md)，自建夹列表按 `attr & 2 == 0` 识别默认夹。标记完整时首屏只需一次列表请求。仅当成功返回的列表缺少有效标记且尚无默认夹 ID 时，才用 `created/list-all` 确认。单独的“默认收藏夹”页直接从该目录识别 ID。标记指向不同默认夹时报告协议错误。兼容查询不会在请求被拒绝时触发。

2026-10-06 的在线只读验证覆盖旧列表参数与 `resource/list` 中的 `info`。2026-12-12 的[匿名只读检查](grpc-messages-and-favorites.md)覆盖公开收藏夹的 `folder/info`、`created/list` 和 `created/list-all`，未使用真实账号验证默认夹、风控触发频率或写入结果。

## 收藏夹搜索与排序（2026-11-20）

「我的 → 我的收藏」与本人／其他 UP 主主页的收藏夹内，使用同一套搜索栏和排序菜单，支持按最近收藏、最多播放、最近投稿查看。默认收藏夹可通过搜索框左侧的范围菜单切换当前夹或我的全部视频收藏。搜索词和排序交给服务端，切换条件从第一页开始，清除搜索后回到夹内列表。播放全部和点开单个视频沿用当前条件，播放页继续分页时保留进入时的搜索词和排序。

只读参考 PiliPlus 提交 `217fb54f51f6764176319bbdedab2a7522d75401` 的 [收藏入口](https://github.com/bggRGjQaUbCoE/PiliPlus/blob/217fb54f51f6764176319bbdedab2a7522d75401/lib/pages/fav/view.dart)、[收藏详情](https://github.com/bggRGjQaUbCoE/PiliPlus/blob/217fb54f51f6764176319bbdedab2a7522d75401/lib/pages/fav_detail/view.dart)和[请求参数](https://github.com/bggRGjQaUbCoE/PiliPlus/blob/217fb54f51f6764176319bbdedab2a7522d75401/lib/http/fav.dart)，独立实现哔帆的工具栏和分页状态。主页继续检查收藏可见性，取消收藏操作绑定具体的自有收藏夹。离线验证覆盖参数编码、无结果、旧请求取消、窄屏及放大文字、本人和 UP 主主页及播放队列翻页。待用真实登录会话和客户端窗口确认。

## 来源与采用范围

视觉依据为用户本轮截图。只读查看相邻 UWP 的 [FavoriteAPI.cs](../../../biliuwp-lite/src/BiliLite.UWP/Models/Requests/Api/User/FavoriteAPI.cs)、[FollowAPI.cs](../../../biliuwp-lite/src/BiliLite.UWP/Models/Requests/Api/User/FollowAPI.cs)、[FavoriteDetailViewModel.cs](../../../biliuwp-lite/src/BiliLite.UWP/ViewModels/Favourites/FavoriteDetailViewModel.cs)，以及 kernel 的 [MyClient.cs](../../../bili-kernel/src/Services/Services.User/Core/MyClient.cs)、[VideoFavoriteGalleryResponse.cs](../../../bili-kernel/src/Services/Services.User/Core/Models/VideoFavoriteGalleryResponse.cs)、[FavoriteAdapter.cs](../../../bili-kernel/src/Services/Services.User/Core/Adapters/FavoriteAdapter.cs)。快照及许可边界见 [参考文档](../references.md)。仅借鉴协议、类型和交互职责，独立编写 Dart/Flutter；未复制新增源码/schema/资源，未修改相邻仓库。参考 App 追番/追剧方法未迁入，使用已有 Web 追番端点的两种类型。

## 验证与边界

补充编辑验证：协议测试覆盖大 ID、完整简介、私密 bit 与 `privacy` 参数、Cookie/CSRF、错误和取消后不重放；Repository/控制器测试覆盖所属账号、scope/epoch、重复提交、未知结果核对、关闭和账号切换；Widget 覆盖菜单与打开收藏夹的独立点击、完整预填、空名称、取消、保存刷新、360 像素与双倍字体。Windows 已有会话只读确认 7 个自建收藏夹均提供状态和日期，样本 `info` 可解析且拥有者正确，未提交真实修改。

编辑补充后的 `tool/check.ps1 -SkipPub` 通过根应用与三个包的格式、静态分析和测试：根应用 588、API 206、播放器 16、弹幕 19，共 829 项（同时包含工作区其他并行改动的当前快照）。Windows 只读集成测试与最终 `flutter build windows --release --no-pub` 通过。无新增依赖和原生播放改动。新增日志为 `build/folder-edit-check.log`、`build/folder-edit-windows-read.log` 和 `build/folder-edit-windows-build-final.log`；普通检查脚本仍不运行真实账号写操作。

界面补充渲染为 1735 像素五列和 360 像素双倍字体自建收藏夹列表，使用占位封面；视检状态标记、锁图标、日期和菜单。实际 Android/macOS 视觉操作和真实收藏夹修改仍未验收。

- 离线协议测试覆盖默认 ID/改名与创建列表过滤、跨页游标、同 ID 不同类型、合集整页响应、追番/追剧分类、视频元数据、失效资源、权限错误、取消后不继续链式请求与无账号拒绝。
- Widget 回归覆盖五个标签、合集进入/返回和切换保留、公共卡片、作者/视频点击、窄窗口/双倍字体、宽屏铺满与个人主页懒加载；收藏容量测试覆盖去重和停止分页。
- 显式 [Windows 只读集成入口](../../integration_test/windows_favorites_test.dart) 使用系统安全存储中的已有会话；凭据和私有内容只在内存中使用，日志只输出数量/分页状态/失败分类。实测默认收藏前两页各 20 条；创建列表 7 项，样本夹 9 个有效视频；收藏与订阅 12 项，样本合集一次返回 38 个有效视频且停止分页；追番 20 项、追剧 4 项；个人主页样本夹返回 30 个有效视频。
- Windows Debug 构建与上述只读集成测试通过。此次只读读取不代表所有账号、隐私设置和会员/地区权限已验证；未执行收藏/取消订阅等账户写操作。Android/macOS 和真实客户端窗口视觉操作未验收，未修改原生播放。

`tool/check.ps1 -SkipPub` 通过根应用和三个包的格式、静态分析与测试：根应用 537、API 包 183、播放器包 16、弹幕包 10 项，共 746 项（本次工作区快照）。未新增依赖，使用已有解析结果。另完成三个离线 Flutter 渲染快照：1735 像素默认夹/订阅列表与 360 像素双倍字体列表；封面为占位样本，视检五列布局、叠层、公共视频元数据和可横滚标签。子标签字体改为继承应用主题，避免显式字号覆盖配置字体。日志位于 `build/favorites-*.log`，快照位于 `build/favorites-preview/`。

字体修正后再次全应用静态分析通过、首页 84 项回归通过；`flutter build windows --release --no-pub` 成功，产物为 `build/windows/x64/runner/Release/bili_lite.exe` 及配套目录。未替换或关闭用户已有客户端进程。登录只读验证可显式执行 `flutter test integration_test/windows_favorites_test.dart -d windows --no-pub`，需要本机安全存储中已有会话；普通检查脚本不运行此集成入口。
