# 账号菜单与消息验证

2026-12-12 起，有效 App 登录优先使用消息 gRPC。Web 登录仍保留下面的 WBI 私信路径。系统通知现用 `query_notify_list` 按游标翻页。当前端点和验证范围见[消息 gRPC 与收藏夹读取](grpc-messages-and-favorites.md)，下文保留历史记录。

日期：2026-10-06。环境：Windows x64，Flutter 3.47.6 / Dart 3.13.5。按用户要求参考相邻 UWP 客户端和 C# API 内核提前接入，不代表完整阶段或三端验收。

2026-11-14：下文“不需要 WBI”、私信每页 30 条及刷新取消旧读取为当时实现。当前会话列表／聊天记录改为 WBI 签名、聊天每页 20 条，用户刷新在已有读取结束前不重复发起；请求上下文、风控分析与本轮验证见[私信风控修复](message-risk-control-2026-11-14.md)。

## 交互与范围

已登录时点击右上头像，打开从右侧滑入的全高账号面板。面板占屏幕宽度的 80%，上限 360 逻辑像素；内容避开系统安全区，关闭按钮固定在顶部，资料和入口可滚动。点击遮罩、关闭按钮、系统返回或 Esc 可关闭。显示头像、昵称、等级/经验、会员标签、硬币、关注/粉丝/动态数量；最高等级的 `next_exp="--"` 显示“已满级”，缺失资料显示占位并提供重试。未登录沿用登录窗口。

| 按钮/信息 | 当前行为 |
| --- | --- |
| 个人中心 | 打开自己的独立用户标签 |
| 关注、粉丝、动态统计 | 打开自己的用户页并选中对应列表 |
| 我的消息 | 打开可复用的消息标签，头像和菜单仅显示普通私信、回复、提及、赞与系统通知的合计 |
| 历史记录、稍后再看、我的收藏 | 跳转“我的”页对应内容标签，复用已保留的列表与筛选状态 |
| 直播中心 | 跳转现有直播“我的关注”；未扩展 UWP 的装扮/签到能力 |
| 退出登录 | 复用现有凭据清理与账号任务取消 |

消息页包含私信、回复我的、@我的、收到的赞和系统通知。消息页属于独立页面，不显示顶部推荐、热门等首页频道；内部五类消息采用与搜索、设置分类一致的文字按钮、主题色和选中下划线，保留未读数量，支持横向拖动和桌面鼠标滚轮。宽窗口使用会话/正文双栏，窄窗口在列表与会话间切换；作者可打开用户页，支持的视频、番剧、直播、用户主页和动态链接在应用内打开，其他允许的 B 站链接交由系统浏览器。

私信支持会话列表分页、加载更早消息、文本发送和独立的“标为已读”按钮。打开未读会话并成功显示正文后自动提交已读回执，具体条件见下方 2026-10-25 补充记录。发送限 1–1000 个 Unicode 字符，失败保留草稿；网络/超时导致结果不明时提示刷新核对，不自动重发。系统/群组会话关闭文本发送。图片消息可阅读；撤回内容不解析或展示，暂不支持的富消息显示类型提示。系统通知实测没有可用翻页游标，当前仅显示最近 20 条，并提供官方消息页入口。

## 动态通知跳转（2026-11-18）

“回复我的”“@我的”和“收到的赞”里的动态链接通过工作区打开对应的动态详情。链接带评论地址时，详情页使用动态接口返回的评论目标定位主评论或子回复。详情页的返回按钮可回到原消息分类。旧版图文资源链接使用 `rid` 查询详情，动态互动继续使用接口返回的动态 ID。

参考 PiliPlus 提交 `217fb54f51f6764176319bbdedab2a7522d75401` 的动态链接、折叠通知和评论定位规则，独立接入 BiliSail 的工作区、动态详情和共享评论。[通知入口](https://github.com/bggRGjQaUbCoE/PiliPlus/blob/217fb54f51f6764176319bbdedab2a7522d75401/lib/pages/msg_feed_top/reply_me/view.dart#L111) · [链接解析](https://github.com/bggRGjQaUbCoE/PiliPlus/blob/217fb54f51f6764176319bbdedab2a7522d75401/lib/utils/app_scheme.dart#L231) · [详情请求](https://github.com/bggRGjQaUbCoE/PiliPlus/blob/217fb54f51f6764176319bbdedab2a7522d75401/lib/http/dynamics.dart)

离线回归覆盖单、双、多标签下的消息入口、动态定位和原消息页恢复。公开动态详情接口返回成功，真实账号通知及实机操作未验收。

## 端点登记

均使用 Web Cookie profile；以下读取不需要 WBI。所有 JSON 经协议包映射为不可变领域模型，页面不解析响应。

| host | method / path | 参数、响应与分页 |
| --- | --- | --- |
| `api.bilibili.com` | GET `/x/web-interface/nav`、`/x/web-interface/nav/stat` | 校验 `isLogin` 和当前 MID；读取 `level_info`、`vip_label`、`money`、`wallet.bcoin_balance` 与三类统计 |
| `api.bilibili.com` | GET `/x/msgfeed/unread` | 仅读取 `reply/at/like/sys_msg`，忽略 `chat` 和全局总数 |
| `api.vc.bilibili.com` | GET `/session_svr/v1/session_svr/single_unread` | 仅累加 `follow_unread` 和 `unfollow_unread`，详见[头像计数规则](grpc-messages-and-favorites.md#头像消息页和折叠入口) |
| `api.vc.bilibili.com` | GET `/session_svr/v1/session_svr/get_sessions` | `session_type=1`、折叠和排序参数；`session_list/has_more`，`end_ts` 为十进制微秒游标 |
| `api.bilibili.com` | GET `/x/polymer/pc-electron/v1/user/cards` | `uids` 为逗号分隔十进制 ID；读取按 MID 键控的资料对象，兼容列表形态 |
| `api.vc.bilibili.com` | GET `/svr_sync/v1/svr_sync/fetch_session_msgs` | `talker_id/session_type/size=30`；`messages/has_more`，`end_seqno` 为十进制序号 |
| `api.bilibili.com` | GET `/x/msgfeed/reply`、`/at`、`/like` | `id` 与 `reply_time/at_time/like_time`；`cursor.is_end`，点赞合并 `latest/total` 并去重 |
| `message.bilibili.com` | GET `/x/sys-msg/query_user_notify` | `page_size=20/build=0/mobi_app=web`；`system_notify_list`，`time_at` 可为日期字符串；空 `data` 是有效空列表 |
| `api.vc.bilibili.com` | POST `/web_im/v1/web_im/send_msg` | 单人文本私信；原始 JSON 文本交传输层编码一次，携带 `csrf` 和 `csrf_token`；仅显式发送触发 |
| `api.vc.bilibili.com` | POST `/session_svr/v1/session_svr/update_ack` | `talker_id/session_type/ack_seqno`；确认已显示的最新序号，携带 CSRF；打开未读会话后自动触发，也保留显式按钮 |

VC 写入口只允许上述两个固定路径，Cookie 按目标 host/domain/path/secure/expiry 筛选，Origin/Referer 使用消息站点，保留系统 TLS 验证。GET 沿用共享协议层最多 3 次尝试、单次 12 秒超时及 Repository 总计 25 秒 deadline；消息 Feature 不叠加重试。POST 单次尝试，不自动重放。

## 状态、容量与隐私

`auth` 负责账号摘要与菜单，`messages` 负责收件箱和线程，组合根注入未读指示端口，两个 Feature 不循环依赖。网络操作携带账号 scope/session epoch；控制器另校验列表和线程请求代次。切类别、换会话、刷新会取消旧读取；账号变化和销毁取消读写并拒绝旧响应。登出清除私信草稿。

每个收件箱/线程最多 500 条，线程保留最新 500 条；游标不前进或空页停止加载。草稿最多保留 500 个会话。序号和游标一直使用十进制字符串/BigInt，不经过浮点数；线程使用序号去重，避免上游系统消息重复 `msg_key=0` 丢失内容。

私信、草稿不写 SQLite 或普通文件。私信图片使用临时内存图像，在销毁时驱逐解码缓存，不进入公开图片磁盘缓存；图片请求不附带账号凭据。没有新增自动遥测、消息 WS、后台轮询或桌面推送。未读数在登录后的首次读取、头像菜单打开、消息手动刷新，以及有未读消息的列表读取／已读回执成功后更新；切换已读分类不更新计数，不能视作实时推送。系统通知自动已读行为见下方 2026-10-25 补充记录。

## 行为与本机验证

测试使用 fake transport/repository 与虚构数据，不访问真实账号写接口。协议测试覆盖超出 JavaScript 精确整数范围的 ID/序号、游标停止、列表/键控用户资料、点赞合并、撤回隐藏、未知/损坏消息、空系统通知、中文及特殊字符编码、CSRF/目标 Cookie scope、写请求不重试与取消。

控制器测试覆盖账号/epoch/类别/会话旧响应、销毁取消、未知写结果、重复发送保护、只确认已显示的序号、500 条容量。Widget/路由测试覆盖所有菜单入口、对应用户页子列表、直播关注初始频道、消息标签复用与未关闭会话保留、失败草稿、发送期间换会话后成功清除草稿、登出清理及 360/375 像素窗口两倍文字大小。

Windows 原生只读测试 [windows_messages_test.dart](../../integration_test/windows_messages_test.dart) 直接读取系统安全存储中的已有 Web 会话，仅在内存恢复 Cookie，不更改安全存储、不发送消息、不写已读。日志只输出字段名/类型、条数和分页状态，不记录账号 ID、消息内容、Cookie 或 URL query。已验证结果：

- 账号摘要等级 6，关注/粉丝/动态三类统计均存在；未读响应包含五类。
- 私信会话首/次页各 20 条，线程首/次页各 30 条。
- 回复首/次页各 20 条，@列表 2 条，点赞首/次页各 20 条。
- 系统通知读取 20 条；不承诺历史翻页。

本轮最终验证结果：

| 检查 | 结果 |
| --- | --- |
| `tool/check.ps1 -SkipPub` | 根应用与三个包格式/静态分析通过；根应用 514、API 170、播放器 16、弹幕 10 项测试通过 |
| Windows 原生已有会话只读测试 | 1 项通过，上述五类响应与分页均实测；未执行写请求 |
| 菜单及宽/窄消息界面渲染 | 6 项通过，人工查看使用虚构数据的 PNG；中文字体、菜单入口和消息气泡正常 |
| 最终 `flutter analyze --no-pub` | 通过，包含同时保留的工作区图片查看器修改 |
| 独立源码快照 `flutter build windows --release --no-pub` | Windows x64 Release 构建通过；可执行文件、Flutter/SQLite/播放器运行库、AOT 和资源文件复制后哈希核对通过 |
| 文档相对链接/源码路径、`git diff --check` | 通过 |

当前正在运行的原发布版没有被停止或覆盖。新发布包位于本机忽略目录 `artifacts/bili-lite-account-messages-windows-x64/`，入口为 `bili_lite.exe`；请保持整目录一起使用。构建使用 `artifacts/account-messages-build/` 的当前源码快照，保留工作区已有及并行修改。初次原生资产下载受网络影响失败后，按锁定插件的 MD5/SHA-256 校验本机缓存的 mpv、ANGLE 与 SQLite，再复用到预览构建缓存；没有关闭 TLS 或跳过校验。独立构建的安装目录显式设置为预览 Release 目录。

界面 PNG 和脱敏日志保存于本机忽略目录 `artifacts/message-ui-preview/`：`account-menu.png`、`messages-wide.png`、`messages-narrow.png`、`check.log`、`windows-message-read.log` 和 `windows-release-build.log`。预览消息是虚构数据。

## 2026-10-07：账号右侧面板

头像账号菜单由锚定弹窗改为右侧滑入面板，菜单项触控高度至少 48 像素。面板关闭后才触发已有导航；账号变化关闭面板，未读刷新及所有账户入口沿用原有控制器。减少动画偏好下直接显示面板。没有新增依赖、协议或存储变更。

- 账号菜单及登录窗口针对性测试共 17 项通过，覆盖滑入方向/全高、关闭按钮/遮罩/Esc/系统返回、资料与跳转、账号变化、退出登录，以及 320/360 像素竖屏和 740×360 横屏两倍字号。360 像素用例另验证顶部/底部安全区和滚动后关闭按钮可用。
- `tool/check.ps1 -SkipPub` 通过：根应用和三个包格式、静态分析通过，根应用 954、API 282、播放器 22、弹幕 32 项测试通过。
- 人工查看 390×844 与 900×720 的虚构账号渲染 PNG，分别保存为 `artifacts/account-panel-preview/account-panel-390.png` 和 `account-panel-900.png`；完整检查日志为同目录 `check.log`。
- 本次仅验证 Flutter 布局与交互，未执行真实账号写操作，未构建，也未做 Android/macOS/Windows 原生设备运行验收。

## 2026-10-07：窄屏账号入口修复

原工具栏在宽度小于 760 时，用固定“账号”图标替代注入的 `AccountButton`，点击后把真正的按钮放进底部弹层。这个外层入口没有读取登录状态，造成游客看到“账号”提示，并且需要再点击一次才能打开登录窗口。

首页和搜索页工具栏改为在所有宽度直接使用同一个 `AccountButton`：游客入口提示“登录”，一次点击打开登录窗口；已登录入口显示头像和未读数，一次点击打开右侧账号面板。窗口宽度只调整工具栏的行布局，不再改变账号入口或增加底部弹层。

[工具栏回归测试](../../test/app/shell_account_test.dart)覆盖单标签页/多标签页、首页/搜索页、1200→760→759→400→320→1200 宽度变化、320 像素两倍字号，以及游客→登录→退出的入口更新和面板关闭。与现有登录窗口、账号面板及工具栏布局测试合计 26 项通过。本次使用虚构会话，没有执行真实登录或账户写操作；Android/macOS/Windows 原生设备运行未验证。

`tool/check.ps1 -SkipPub` 完整检查通过：根应用与三个包格式、静态分析通过，当前工作区根应用 965、API 282、播放器 22、弹幕 32 项测试通过，共 1301 项。文档相对链接和本次差异检查通过；日志位于本机忽略目录 `artifacts/narrow-account-entry/check.log`。本次未构建。

## 消息页导航与样式调整（2026-10-07）

11 项消息页与外壳定向 Widget 测试通过，覆盖单／多标签模式、Android／Windows 平台显示策略、320–1200px 窗口往返、隐藏频道后无空白占位、320px 双倍字号下鼠标滚轮切换和未读数量保留。消息分类切换未触发发送或已读写操作，既有会话、草稿和登出回归通过。

`tool/check.ps1 -SkipPub` 全量通过：根应用 1172、API 307、播放器 22、弹幕 52 项测试，共 1553 项；四处格式与静态分析通过。日志为 `build/messages-navigation-check.log`。本轮未运行平台构建或真实设备界面验收。

## 2026-10-25：系统通知自动已读与共享未读数刷新

系统通知页面可见且列表成功呈现后，使用本次列表中最大的 `cursor` 自动确认已读。列表读取失败、空列表、缺失游标、工作区页面隐藏或请求已过期时不提交。游标独立于消息 ID、时间和分页字段，始终使用十进制字符串／BigInt，避免纳秒级数值丢失精度；仍沿用最近 20 条用户系统通知的读取范围。

补充端点：Web Cookie GET `message.bilibili.com/x/sys-msg/update_cursor`，参数为 `cursor/has_up=0/build=0/mobi_app=web` 与目标域 Cookie 中的 `csrf/csrf_token`，Referer 为消息站点。它虽使用 GET，仍按写操作仅发起一次，不自动重放网络失败／超时；沿用 deadline、取消、scope/session epoch 和重定向凭据保护。成功只校验响应业务码，允许空 `data`。失败保留未读数并提示刷新核对；同一列表的重建、角标刷新和隐藏后恢复都不重复提交，用户重新加载列表后才可再次确认。

回复我的、@我的、收到的赞仅在读取前该分类存在未读消息、列表非空且读取成功时刷新共享 `unreadMessagesProvider`；系统通知仅在原先存在未读消息且回执成功后刷新。私信显式已读成功时，仅原会话有未读消息才刷新计数，单纯发送消息不刷新。头像、账号菜单与消息分类数量共用此状态，无需再点击头像；切换已读分类不刷新计数。用户主动点击刷新按钮仍会重新核对未读数，私信仍保留显式“标为已读”按钮。

协议依据为 2026-10-25 读取的[官方消息中心](https://message.bilibili.com/)及其[公开脚本](https://s1.hdslb.com/bfs/static/2233-monorepo/message-pc/static/js/index.beee4580.js)中系统通知的 `handleItem/fetchList`：保留条目 `cursor`，首屏读取后向 `update_cursor` 提交最新游标。仅核对请求与字段语义，独立实现 Dart/Flutter，没有复制网站或参考客户端源码、资源；未执行真实账号写请求。

定向离线验证：消息控制器／Widget 36 项、协议客户端 17 项通过。覆盖精确大游标、目标域 Cookie／CSRF、GET 写入不重试、嵌套页面作用域同步头像角标、三类互动通知读取刷新、系统通知可见后提交、失败不循环重放和账号切换隔离。当前没有可连接的 Flutter 调试应用，未执行热重载或真实账号界面验收；本轮不涉及原生播放修改，未构建安装包。

`tool/check.ps1 -SkipPub` 完整通过：根应用和四个包格式、静态分析及打包边界检查通过；根应用 2042、API 437、播放器 81、弹幕 93、封装包 2 项离线测试通过，共 2655 项。封装包另有 10 项原生用例因未配置 `BILI_MUX_LIBRARY` 跳过，不能计为原生验证通过。日志为本机忽略文件 `build/message-read-check.log`。文档相对链接与 `git diff --check` 通过。

同日按用户反馈收紧自动刷新条件：读取开始时保存共享未读快照，读取成功后按分类检查未读数，不因每次切换子标签刷新头像。初始计数尚未返回时，列表照常显示，待原计数返回后再决定是否刷新；计数读取失败不阻塞列表，也不触发循环重试。同一分类消费同一个未读快照只刷新一次，避免快速切换重复请求；后续出现新的未读快照仍可再次刷新。快照记录按五种分类有界保存，账号变化时清理，旧账号迟到结果不能刷新当前账号。

本次消息控制器／Widget 定向测试 43 项通过，新增已读分类反复切换不请求计数、初始计数延迟、快速切换去重、新未读到达、空列表／失败保持计数、发送和已读会话不刷新等回归。未构建，也未执行真实账号界面验收。

本次 `tool/check.ps1 -SkipPub` 完整通过：根应用 2049、API 437、播放器 81、弹幕 93、封装包 2 项测试通过，共 2662 项；格式、静态分析及打包边界检查通过。封装包 10 项原生测试仍因未配置 `BILI_MUX_LIBRARY` 跳过。日志为 `build/message-unread-refresh-check.log`；当前没有可连接的 Flutter 调试进程，未执行热重载。

## 2026-10-25：收到的赞已读与头像同步

以下描述纯 Web 会话。App 的新版赞、回复、入口气泡和新增粉丝详情见[查看消息和确认已读](grpc-messages-and-favorites.md#查看消息和确认已读)。

收到的赞列表加载成功后，将共享未读状态中的点赞数置为 0，其他分类数量保留；分类角标、左上头像与账号菜单立即使用同一份更新后的计数。成功返回空列表也视为已经查看，加载失败不清除未读。已读分类反复切换不重复查询未读数；初始计数迟到时仍能完成同步，账号／epoch 变化后的旧响应不能清除新账号计数。

共享 `unreadMessagesProvider` 改由异步控制器持有，可在读取点赞列表成功后直接提交不可变的计数快照，不依赖随后另一次未读请求恰好已经反映已读结果。头像菜单打开或用户主动刷新仍从服务端重新核对全部分类，后续新点赞计数可以再次被读取并清除。回复、@、系统通知和私信保留各自既有的刷新／回执条件。

协议核对沿用上方官方消息中心公开脚本：点赞页面打开时本地清除 `love` 未读计数，并通过 GET `/x/msgfeed/like` 加载列表，没有另行调用点赞已读接口。本次只参考请求和状态语义，未复制网站实现，也未发起真实账号请求。

消息控制器／Widget 定向测试 50 项通过，新增服务端计数尚未变化时的本地已读、成功空列表、失败保留计数、嵌套页面作用域同步头像、手动刷新后的头像变化、初始计数延迟、新点赞再次已读和账号切换隔离回归。本轮未构建或执行真实账号界面验收。

`tool/check.ps1 -SkipPub` 全量通过：根应用 2202、API 446、播放器 81、弹幕 93、封装包 2 项离线测试，共 2824 项；根应用与四个包格式、静态分析及打包边界检查通过。封装包另有 10 项原生测试因未配置 `BILI_MUX_LIBRARY` 跳过。日志为 `build/message-likes-read-check.log`。文档相对链接与差异检查通过；已尝试发现调试应用并执行热重载，但当前没有可连接的 Flutter 调试进程，热重载未执行。

## 2026-10-25：私信会话与 Android 返回

私信选中用户后，系统返回和工作区返回先取消会话选择，继续停留在消息页：窄屏回到会话列表，宽屏恢复“选择一个会话查看消息”。复用 `PageBackHandler` 和控制器已有的关闭方法，取消未完成的线程读取并隔离迟到响应；草稿保留，再次打开同一会话可以继续输入。只有当前可见且已选中会话的私信页会消费这一步返回，隐藏页和其他消息分类不消费返回；弹窗、评论详情等现有页内层级仍优先。

Android 消息页在没有选中会话时，返回本次进入消息前的页面。工作区只保留一份有界的入口快照，包含原标签、浏览槽、根页面的频道／子分类和既有访问历史；消息收件人参数消费不会覆盖入口。恢复已有页面及其状态，不新增根标签；入口标签已关闭时只恢复原根页面，不重新创建已关闭的页面。从播放页进入消息后，返回仍保留原来的浏览槽和媒体历史；从消息打开用户主页再发起私信，也不会在主页与消息之间循环返回。Windows/macOS 沿用既有根页面切换规则。

Android 在当前页面没有可返回层级时显示“退出哔帆？”确认框，点击“退出”才调用系统退出；“取消”、遮罩和再次系统返回只关闭确认框。确认框未关闭时不重复创建；消息入口、临时页面和页内返回优先于退出确认。双／多标签都适用，移动端行为按平台判断，不随横竖屏或窗口宽度改变。

离线回归使用 fake repository 与 Widget 平台变体，覆盖宽／窄私信返回和草稿、在途读取取消、模态优先级、隐藏页隔离、根频道参数恢复、用户主页／搜索状态保留、关闭入口回退、播放槽／历史保留，以及取消／系统返回关闭确认框和显式确认退出。对应源码和测试：[消息界面](../../lib/features/messages/presentation/messages_screen.dart)、[工作区模型](../../lib/app/workspace_tabs.dart)、[返回与退出外壳](../../lib/app/shell.dart)、[消息 Widget 测试](../../test/features/messages/messages_screen_test.dart)、[路由测试](../../test/app/workspace_router_test.dart)、[外壳测试](../../test/app/workspace_shell_test.dart)、[模型测试](../../test/app/workspace_tabs_test.dart)与[布局测试](../../test/app/shell_layout_test.dart)。

`tool/check.ps1 -SkipPub` 全量通过：根应用 2274、API 446、播放器 81、弹幕 93、封装包 2 项离线测试，共 2896 项；格式、静态分析和打包边界检查通过。封装包另有 10 项原生测试因未配置 `BILI_MUX_LIBRARY` 跳过。完整日志为本机忽略文件 `build/message-back-check.log`；文档相对链接与 `git diff --check` 通过。

本轮没有连接的 Android 设备，也没有可连接的 Flutter 调试进程，未做设备返回键／手势、真实账号界面或热重载验收；未构建安装包。没有新增依赖、协议请求或数据库迁移。

## 2026-10-25：打开私信对话自动已读

点击私信会话后，当前可见页面成功显示非空正文才自动提交已有的 `update_ack` 回执；用户主页进入已有未读会话也复用该行为。仅确认实际加载的最新消息序号，不使用会话列表中尚未读取的 `lastSequence`。已读会话、新建空会话、加载失败和隐藏页面不自动提交；页面重新可见后再处理已加载的未读会话。

回执成功后沿用会话列表和共享未读数刷新，私信分类、头像及账号面板同步更新。自动成功不额外显示提示；失败保留未读并显示刷新核对提示，同一正文快照不因界面重建或未读数变化重复提交。用户刷新正文或重新打开会话后可以再次尝试，也保留手动“标为已读”按钮。账号 scope/session epoch、线程代次与当前会话共同隔离旧响应，离开会话前尚未完成的读取不能触发迟到回执。没有新增协议端点、后台轮询、依赖或存储迁移。

消息控制器／Widget 定向测试 64 项、工作区路由测试 49 项通过，覆盖宽窄屏打开会话、成功后会话及头像角标更新、其他消息分类计数保留、隐藏页面恢复、快速切换对话、在途回执串行、失败不重放及刷新重试、空正文／加载失败、账号及 epoch 隔离。全部使用 fake repository，没有执行真实账号已读或发送；未构建或进行原生设备界面验收。已尝试发现调试进程并执行热重载，当前没有可连接的 Flutter 调试应用，热重载未执行。

工作区保留状态测试另有 8 项通过。共享工作区全量检查曾遇到同期键盘底栏修改的中间状态，以及运行中测试缓存文件消失；最终将当前源码复制到独立快照，核对本次修改的源码哈希后完成 `tool/check.ps1 -SkipPub`，根应用 2301、API 456、播放器 81、弹幕 93、封装包 2 项离线测试通过，共 2933 项。格式、静态分析和打包边界检查通过；封装包另有 10 项原生测试因未配置 `BILI_MUX_LIBRARY` 跳过。此前已用 `-EnforceLockfile` 完成五份锁文件的解析校验。独立快照初次下载 SQLite 原生资产受网络中断影响，核对包内固定 SHA-256 后复用同版本本机缓存，仍由原生 hook 再次校验，未修改依赖或绕过哈希检查。最终日志为本机忽略文件 `artifacts/message-private-read-validation/check.log`。

## 2026-10-25：我的页 B 币余额

我的页顶部将硬币、B 币余额分为两行，普通字号下与右侧关注统计保持相同的 48 逻辑像素高度；窄屏沿用原有资料分行，大字体允许自然增高。零余额显示 `0`，钱包或余额字段缺失／类型异常时显示 `—`；游客不展示余额，切换账号时清除旧账号余额并丢弃迟到响应。

复用账号摘要现有的 Web Cookie GET `api.bilibili.com/x/web-interface/nav`，以 `money` 读取硬币、`wallet.bcoin_balance` 读取 B 币，不增加请求、不与 `coupon_balance` 相加。JSON 无分页、不需要 WBI，沿用既有取消、账号 epoch、25 秒 deadline 和有界读重试；API DTO、领域模型和 Repository 分别传递可空数值，页面不解析协议。

2026-10-25 从 [B 站首页](https://www.bilibili.com/) 引用的[官方页面脚本](https://s1.hdslb.com/bfs/static/shanks/laputa-home/assets/index-84fb5632.js)核对到 B 币读取 `userInfo.wallet.bcoin_balance`。另只读参考 MIT 许可的 [bili-kernel Mine 模型](../../../bili-kernel/src/Services/Services.User/Core/Models/Mine.cs)中硬币与 B 币分开的语义；仅参考协议与职责，未复制源码或资源。官网游客请求返回 `code=-101`，没有执行真实登录账号余额查询。

账号／消息协议定向回归 27 项、我的页 Widget 回归 25 项通过：覆盖整数、小数、零值、缺失／异常钱包和余额、优惠券独立、MID 不匹配、两行位置、与关注区的高度和垂直对齐、宽窄屏、双倍字体、游客／登出及账号切换隔离。已检查亮／暗色宽屏、窄屏与双倍字体的 Widget 渲染预览，预览使用虚构余额。

`tool/check.ps1 -SkipPub` 已执行，根格式、静态分析与打包边界检查通过；根测试重跑时，工作区同期新增的 8 条 Android 键盘隐藏底栏断言失败（`test/app/shell_layout_test.dart`，期望底栏消失但仍存在），因此不能报告全量通过。四个子包另行完成格式、分析和测试：API 456、播放器 81、弹幕 93、封装 2 项通过；封装另有 10 项原生用例因未配置 `BILI_MUX_LIBRARY` 跳过。保留同期修改，没有调整这些无关的导航行为。日志为本机忽略文件 `build/account-bcoin-check-final.log`、`build/account-bcoin-packages-check.log`。

未发现可连接的 DTD／Flutter 调试进程，热重载未执行。本轮未构建安装包，真实账号余额与三端运行界面尚未验收。

## 2026-10-25：硬币与 B 币名称对齐

我的页两行余额共用首字、“币”字和数值三列：“B”与“硬”左对齐，两个“币”字上下对齐，金额从同一位置左对齐。列宽按字体和内容自然计算，保留原有行距、普通字号 48 逻辑像素最小高度及垂直居中，大字体仍自然增高；辅助阅读仍使用完整的“硬币”和“B币”名称。

现有我的页 25 项 Widget 测试通过，补充普通／双倍字号、320／390／600／1200 宽度的字形位置和金额起点断言，并检查宽屏及 320 双倍字号的离线渲染预览。本次两文件静态分析通过；`tool/check.ps1 -SkipPub` 的打包边界和格式检查通过，全量分析被同期 `test/app/predictive_back_test.dart:271`、`test/support/system_back_gesture.dart:23` 的两处 `curly_braces_in_flow_control_structures` 提示阻塞，脚本尚未运行到根测试及子包检查。没有调整这些无关代码。日志为 `build/account-balance-alignment-tests.log` 和 `build/account-balance-alignment-check.log`。本轮未构建或实机验收；未发现可连接的 Flutter 调试应用，热重载未执行。

追加首字左对齐要求后，更新既有几何断言并通过全部 25 项我的页 Widget 测试，检查亮／暗色宽屏、390 窄屏和 320 双倍字号预览。此次 `tool/check.ps1 -SkipPub` 的打包边界、格式、静态分析和离线测试通过：根应用 2606、API 456、播放器 81、弹幕 93、封装包 2 项，共 3238 项；封装另有 10 项原生用例因未配置 `BILI_MUX_LIBRARY` 跳过。日志为本机忽略文件 `build/account-balance-character-alignment-tests.log` 和 `build/account-balance-character-alignment-check.log`。未构建或实机验收；已尝试发现调试进程并热重载，当前没有可连接的 Flutter 调试应用，热重载未执行。

## 2026-10-25：头像菜单定位我的页内容标签

头像侧边栏的历史记录、稍后再看、我的收藏分别导航到 `/me?section=history`、`/me?section=watchLater`、`/me?section=favorites`。“我的”固定根分支接收路由参数，首次只加载指定内容；已有页面按新参数切换标签，保留各列表、滚动与筛选状态，不新增可关闭的工作区标签。直接点击一级“我的”仍恢复上次内容标签。页内点击或滑动切换标签同步更新路由，避免下次菜单跳转时选中状态与目标不一致。

自动回归覆盖双／多标签、390／1200 宽度的真实头像按钮和抽屉入口、首次及重复打开、已打开页面的路由切换、筛选保留与四个内容标签的懒加载。没有新增协议、依赖或存储迁移。本轮没有构建或进行三端运行界面验收；尝试发现调试进程和热重载，但没有可连接的 Flutter 调试应用，热重载未执行。

根检查脚本首轮因同期独立播放窗口集成测试的两处非空断言静态警告中断；同期代码更新后全量静态分析复查通过。已完成脚本要求的打包边界检查、根应用与四个包的格式、分析及离线测试：根应用 2332、API 456、播放器 81、弹幕 93、封装包 2 项通过，共 2964 项；封装包另有 10 项原生用例因未配置 `BILI_MUX_LIBRARY` 跳过。日志为本机忽略文件 `build/account-menu-navigation-check.log`、`build/account-menu-navigation-analysis-final.log`、`build/account-menu-navigation-root-tests.log` 和 `build/account-menu-navigation-package-check.log`。

将菜单跳转和余额对齐一并提交前，重新完成四个相关测试文件的 61 项回归及本次八个 Dart 文件的静态分析，均通过；`git diff --check` 通过。回归日志为 `build/account-fixes-precommit-tests.log`。

## 重新进入历史记录、稍后再看和我的收藏（2026-12-13）

只读核对本机哔哩哔哩 Windows 客户端 `1.13.0.3194` 的 `render/assets/biliapp.c9829843.js`。外层“我的”可以保留，内部在三个页面间切换时会重新创建目标页。历史从初始游标读取，稍后再看读取第一页，收藏按当前账号和收藏夹读取列表。收藏内部部分视图在同次访问期间保留。本次只核对客户端调用路径，未抓取登录流量，未验证其他平台或网络层缓存。

哔帆保留已访问的列表。切回工作区、内容标签或子标签时，仅为重新选中的历史查询、稍后再看分类或收藏列表请求第一页，保留当前关键词、筛选和已打开的收藏夹。首次加载和正在进行的刷新不重复发起，普通重建和返回手势预览不触发刷新。刷新期间可继续查看原内容，成功后用新第一页和分页信息替换旧结果，失败保留原列表和游标。不主动跳到顶部，若新内容较短，滚动范围会随之缩小。

## 2026-10-29：消息分类左右滑动

消息页此前只有分类按钮和单个内容区，没有内容分页容器。现在复用 `RetainedTabView<InboxSection>`，私信、回复、我的、收到的赞、系统通知支持同层双向触摸／触控板分页，顶部分类条使用消息页独立持有的 `TabPagingProgress` 同步指示线和颜色；不接管首页的分页进度。点击分类继续支持过渡，分类读取仍在滑动落定后交给现有控制器，短拖动回弹、指针取消和隐藏页面中断不会读取另一个分类。

保留的分类列表和分页尾部只接收自身分类的状态快照，避免拖动返回时显示另一分类的内容；隐藏分类停用动画。沿用现有请求取消、已读、会话返回和草稿规则，不新增协议、依赖或存储迁移。

消息控制器／界面／列表重建与共享分页定向测试 109 项通过，覆盖 390／1280 宽度五分类双向切换、边界、拖动中的进度与内容隔离、短拖动／取消、隐藏中断、私信草稿，以及原有已读、返回、账号清理和鼠标滚轮行为。日志为本机忽略文件 `build/message-swipe-tests.log`。本轮未构建或操作真实账号／设备，Android、Windows 和 macOS 实际触摸／触控板手感仍待验证。

`tool/check.ps1 -SkipPub` 全量通过：根应用 3367、bili_api 492、bili_player 96、bili_danmaku 118、bili_mux 5 项，共 4078 项测试通过；格式、静态分析和打包边界检查通过。另有 13 项根应用测试因 Windows 符号链接权限跳过，10 项 mux 原生测试因未配置 `BILI_MUX_LIBRARY` 跳过。日志为本机忽略文件 `build/message-swipe-check.log`；本文 13 个本地链接与 `git diff --check` 通过。

## 2026-10-30：消息页窄屏顶栏

消息页原先由工作区单独绘制一行返回按钮，页面再绘制标题与刷新／官方消息页按钮，因此窄屏出现两行顶栏。现在工作区通过共享 `PageToolbarLeading` 将原返回按钮交给页面的 `PageToolbar`，与标题和两项操作同排；返回仍走工作区原来的页内返回、会话关闭和入口恢复流程，桌面原生标题栏已有返回按钮时不在页面重复显示。未登录时保留标题和已有返回入口。

顶栏按实际可用宽度布局，标题保持单行并在不足时省略，按钮点击区域至少 48×48 逻辑像素。低于三项按钮与最小标题宽度时，顶栏允许横向滚动，避免压缩点击区域或溢出；文字缩放沿用 `MediaQuery`，不缩小系统字号。消息分类分页、私信草稿及已读规则保持原有所有者。

定向回归覆盖 Android／Windows、单／双／多标签模式、240／280／320／390／1280 宽度往返、正常／双倍字号、刷新和官方页入口、私信顶栏返回与草稿恢复、登出后返回。共享顶栏另验证 160–390 宽度、最高三倍字号与各按钮点击。最终共享工作区定向复测 74 项通过，相关六文件静态分析通过；日志为本机忽略文件 `build/message-header-final-targeted.log`。

共享工作区首次执行 `tool/check.ps1 -SkipPub` 时，格式检查被同期新增的 `test/features/feed/favorite_playback_queue_test.dart` 阻塞；未修改该文件。随后从 `8396b88` 创建本机隔离副本 `build/message-header-validation`，仅应用本任务源码及测试，相关五个完整文件与共享工作区逐字节核对一致，工作区顶栏则只应用本任务的三个改动块。两次全量脚本均完成打包边界、五处格式与静态分析；两次测试启动分别遇到 SQLite／media-kit 原生资产下载的 TLS 握手失败，按固定依赖清单核对 SHA-256 后复用本机缓存，保留原钩子的校验与解包流程。

之后按脚本分阶段完成验证：根应用 `-Stage RootTests` 为 3406 项通过、13 项 Windows 符号链接权限跳过、8 项失败，失败均为未修改的 `sqlite_download_repository_test.dart` 中 5 秒状态等待超时；四包 `-Stage PackageTests` 为 API 496、播放器 96、弹幕 118、封装 5 项通过，共 715 项，另有 10 项封装原生测试因未配置 `BILI_MUX_LIBRARY` 跳过。下载仓储文件单独复测为 30 项通过、1 项权限跳过、3 项同类超时，其中两项此前全量通过；该文件只加载下载／存储实现，不依赖本次消息顶栏。未修改无关下载代码，不将全量检查记为通过。日志为 `build/message-header-check.log`、`build/message-header-isolated-check-final.log`、`build/message-header-isolated-root-tests.log`、`build/message-header-isolated-package-tests.log` 和 `build/message-header-download-retest.log`。

本轮未构建或安装设备包，未操作真实账号，也未做 Android／Windows／macOS 运行界面验收。尝试发现调试应用并热重载，但当前没有可连接的 Flutter 调试进程，热重载未执行。

## 2026-10-31：私信图片共用查看器

私信正文中的图片支持点击打开[共用图片查看器](../../lib/shared/ui/image_viewer.dart)，查看当前图片的原图，复用缩放、适应窗口、保存与复制等已有能力。入口提供“查看私信图片”按钮语义；关闭查看器回到原会话，保留草稿和已有消息状态。

沿用原图仓储的显式加载、大小与超时限制、账号会话隔离及关闭取消机制。原图不附带账号凭据、不写入公开图片磁盘缓存，只有用户明确点击保存或复制时才调用已有系统导出能力。

[私信图片 Widget 测试](../../test/features/messages/messages_image_viewer_test.dart)新增 4 项离线回归，覆盖 390／1280 宽度点击打开与缩放、关闭后会话和草稿保留、加载中关闭取消并忽略迟到结果，以及原图失败后的显式重试。测试使用 fake repository 与生成的图片，不操作真实账号。

`tool/check.ps1 -SkipPub` 全量通过：根应用 3756、bili_api 499、bili_player 105、bili_danmaku 145、bili_mux 5 项，共 4510 项测试通过，格式、静态分析及打包边界检查通过。另有 13 项根应用测试因 Windows 符号链接权限不足跳过，10 项 mux 原生测试因未配置 `BILI_MUX_LIBRARY` 跳过。日志为本机忽略文件 `build/validation/private-message-image-check-2026-10-31.log`；本文 15 个本地链接及 `git diff --check` 通过。

本轮未构建安装包，Android、Windows、macOS 真实私信图片与系统保存／复制仍待设备验收。已尝试发现调试进程并热重载，当前没有可连接的 Flutter 调试应用，热重载未执行。

## 2026-10-31：私信原图 CDN 白名单修复

在已登录的 Windows Release 中复现：私信缩略图正常，点击后立即显示“原图无法读取，请重试”。原图仓储复用公开图片传输的 URL 校验，而校验只接受 `hdslb.com`、`bilibili.com` 及其子域；本次会话的三张图片来自 `message.biliimg.com`，因此在发起下载前抛出 `FormatException`。使用现有安全存储中的会话进行只读定位，三张图片不带账号凭据直接请求均返回 HTTP 200、JPEG；没有保存真实图片 URL、账号凭据或聊天内容为 fixture。

[图片 URL 校验](../../lib/core/storage/image_byte_cache.dart)增加精确主机 `message.biliimg.com`，保留 HTTPS、无 URL 内嵌凭据及每次重定向校验。[原图仓储](../../lib/features/image_viewer/data/network_original_image_repository.dart)继续只在内存读取，不经过公开图片磁盘缓存；超时、体积／像素限制、关闭取消和账号隔离沿用原实现。

[仓储回归](../../test/features/image_viewer/original_image_repository_test.dart)新增两项：新 CDN 原图加载与 HTTP 升级 HTTPS 时保留路径／查询参数，以及拒绝伪装后缀、未接入子域、根域、内嵌凭据和非 HTTP(S) 地址。使用生成的 PNG；第一项在修复前以相同 `FormatException` 失败，修复后通过。原图仓储／控制器／查看器、私信图片入口、图片传输与缓存定向测试共 50 项通过。Windows Debug 只读复测中，同一会话的三张原图均成功下载并解析为 1280×960，未执行消息发送或系统导出。

正常 `lib/main.dart` 入口的 Windows Debug 构建与热重载通过；从“我的消息”进入原会话，点击图片后原图正常显示，放大后可关闭并回到原会话，运行时错误工具未发现异常。Release 仅用于修复前复现，本轮未重建 Release；Android／macOS 设备和系统保存／复制本轮未验收。本机诊断入口与日志保留在忽略目录 `build/validation/`，Debug 构建已恢复普通应用入口。

`tool/check.ps1 -SkipPub` 全量通过：根应用 3856、bili_api 536、bili_player 105、bili_danmaku 145、bili_mux 5 项，共 4647 项通过，格式、静态分析和打包边界检查通过。根应用另有 13 项 Windows 符号链接权限相关用例跳过，mux 另有 10 项因未配置 `BILI_MUX_LIBRARY` 跳过，未计为原生集成通过。日志为 `build/validation/private-image-check-2026-10-31.log`；本文 18 个本地链接及 `git diff --check` 通过。

## 未验证或未实现

真实文本发送、真实已读写操作没有在线执行，仅模拟验证协议/行为；Android/macOS 原生构建和设备运行本轮未验证。图片上传、表情选择、完整富消息渲染和后台推送未实现；系统历史超过最近 20 条使用官方消息页。没有新增依赖或数据库 migration，也没有修改原生播放实现。

2026-10-07 已接入用户主页的私信入口：复用“我的消息”页并选中目标用户，尚无会话的用户也能打开聊天和发送栏。新建空会话只创建内存状态和读取历史；已有未读会话沿用上方自动已读规则，发送仍由明确按钮触发。既有聊天入口、草稿与账号隔离保持，验证与前序未测项见 [用户主页记录](user-profile.md#2026-10-07关注与私信按钮)。

菜单/协议参考源及许可范围见 [参考记录](../references.md#账号菜单与消息补充参考)。本轮读取的相邻仓库快照：UWP `baf7e7591e8dc2fe012cf1e7ba54a056dec7f3b0`，内核 `e26f6dbd071e20d4220806fcff7bd675f3c29fc5`；独立实现，没有新增复制上游代码、schema 或资源。
