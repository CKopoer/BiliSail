# 消息 gRPC 与收藏夹读取

2026-12-12。PiliPlus 的私信会话、正文和部分管理操作使用 App gRPC。回复、提及、点赞、系统通知和收藏夹使用 Web HTTP。BiliSail 采用 PiliPlus 的消息分类、首页计数和查看流程。现有证据可以确认请求路径和数量变化，无法确定用户遇到风控的唯一原因或实际发生率。

## 来源与依赖

只读核对 PiliPlus `217fb54f51f6764176319bbdedab2a7522d75401` 的 [IM 调用](https://github.com/bggRGjQaUbCoE/PiliPlus/blob/217fb54f51f6764176319bbdedab2a7522d75401/lib/grpc/im.dart)、[服务路径](https://github.com/bggRGjQaUbCoE/PiliPlus/blob/217fb54f51f6764176319bbdedab2a7522d75401/lib/grpc/url.dart)、[Web 消息](https://github.com/bggRGjQaUbCoE/PiliPlus/blob/217fb54f51f6764176319bbdedab2a7522d75401/lib/http/msg.dart)、[收藏请求](https://github.com/bggRGjQaUbCoE/PiliPlus/blob/217fb54f51f6764176319bbdedab2a7522d75401/lib/http/fav.dart)、`lib/pages/whisper*`、`lib/utils/accounts`、`lib/grpc/grpc_req.dart`、对应生成模型、依赖覆盖及锁文件。交叉核对 bilibili-API-collect `c8bb8c9df0992e0db9e2ba2f26b3ec45e96795db` 的 [App 会话](https://github.com/Goooler/bilibili-API-collect/blob/c8bb8c9df0992e0db9e2ba2f26b3ec45e96795db/proto/bilibili/app/im/v1.proto)和[私信](https://github.com/Goooler/bilibili-API-collect/blob/c8bb8c9df0992e0db9e2ba2f26b3ec45e96795db/proto/bilibili/im/interfaces/v1.proto)字段。BiliSail 仅使用协议事实，未复制 PiliPlus 的 GPLv3 应用代码、schema、生成物或资源。未修改相邻仓库。

参考客户端使用 Dio 和自行组装的消息帧。BiliSail 的[传输层](../../packages/bili_api/lib/src/grpc/transport.dart)直接使用 [http2 3.2.0](https://pub.dev/packages/http2/versions/3.2.0)（BSD-3-Clause，纯 Dart），无需原生二进制或代码生成。按 [gRPC HTTP/2 协议](https://github.com/grpc/grpc/blob/master/doc/PROTOCOL-HTTP2.md)和 [Protobuf 编码](https://protobuf.dev/programming-guides/encoding/)独立实现[一元调用帧](../../packages/bili_api/lib/src/grpc/codec.dart)与[所用字段子集](../../packages/bili_api/lib/src/grpc/proto.dart)。仅支持一个请求和一个响应，检查 5 字节前缀、32 位大端长度、压缩标记和最终状态。发送未压缩消息，接收原文或 gzip，压缩前后分别限制 4 MiB。读取响应头或尾部的 `grpc-status` 和二进制业务错误，缺失状态、帧损坏或多帧均按协议错误处理。

## 账号和传输

- [组合根](../../lib/app/dependencies.dart)按请求提供当前账号的 App 登录信息。仅在账号匹配且 App 凭据有效、未过期时启用。复用 Android 手机 profile、登录设备 BUVID、`authorization` 和二进制 metadata，无 Web Cookie、WBI 或表单 CSRF。凭据沿用现有安全存储，不写入日志或消息缓存。
- Web 登录、缺失或本地已失效的 App 凭据在请求前选择原有 Web 路径，详见 [Web 私信](message-risk-control-2026-11-14.md)。App 会话游标只能在相应的 App 列表中使用，失去该身份时须刷新列表。已发出的 RPC 无自动重试或跨协议重放。未读数 Provider 也关闭框架自动重试。
- 所有 RPC 均为 HTTPS POST `app.bilibili.com`、TLS ALPN `h2`、`application/grpc`。固定主机和[方法白名单](../../packages/bili_api/lib/src/grpc/client.dart)，使用系统证书校验，不跟随重定向。并发流复用连接，空闲 30 秒后关闭。连接超时 10 秒，应用层沿用整个操作 25 秒的 deadline，绑定请求取消与账号 epoch，在发出前和响应后核对身份。
- 触发 HTTP 412/429、服务端风控业务码或 gRPC 资源耗尽时，按账号会话和方法冷却。HTTP 遵循有效的 `Retry-After`，默认 30 秒。需要验证时交给用户处理。写入结果不明时由用户刷新核对。

## 已接入的 12 个方法

下表中 `im` 代表 `/bilibili.app.im.v1.im/`，`ImInterface` 代表 `/bilibili.im.interface.v1.ImInterface/`。

| 服务 | 方法 | 调用与分页 |
| --- | --- | --- |
| ImInterface | `GetTotalUnread` | 请求字段 1 为 `unread_type=2`、2 为 `show_unfollow_list=1`。从响应字段 2 的 `msg_feed_unread.unread` 映射读取四类通知，键为字符串，值为 int64，无分页 |
| im | `SessionMain` | 首页直接读取昵称、头像、摘要及助手入口，省去批量资料请求。保留各分区的普通和置顶偏移。纯菜单页最多连续读取 3 个有进展的页面 |
| im | `SessionSecondary` | 按页类型和独立游标读取未关注人 2、陌生人 3、垃圾箱 4、粉丝团 5、AI 7、客服 8。折叠入口不能充当聊天 UID |
| ImInterface | `SessionDetail` | 手动标记单聊时传字段 1 的对方 UID、字段 2 的会话类型 1。核对响应的对象和类型后，取字段 9 的 `ack_seqno`，无分页 |
| ImInterface | `SyncFetchSessionMsgs` | 单聊和群聊按 `end_seqno` 向前读取，每页 20 条，保留 64 位序号、表情及撤回语义 |
| ImInterface | `SendMsg` | 显式发送单人文本、图片、分享卡片或撤回自己的消息。校验发送方身份，图片先走已有 Web 上传 |
| im | `PinSession`、`UnpinSession` | 单个私聊置顶或取消置顶，检查置顶回复内的业务状态 |
| im | `ClearUnread` | 用户确认整页已读后仅传字段 1 的 `page_type`，主列表为 1，二级列表沿用对应 `SessionSecondary` 类型 |
| im | `KeywordBlockingList`、`KeywordBlockingAdd`、`KeywordBlockingDelete` | 读取完整屏蔽词列表，显式增删，无分页 |

## 视频分享与私信撤回

[需求 #271](https://github.com/CKopoer/BiliSail/issues/271) 对照 PiliPlus `217fb54f` 的[视频分享菜单](https://github.com/bggRGjQaUbCoE/PiliPlus/blob/217fb54f51f6764176319bbdedab2a7522d75401/lib/pages/video/introduction/ugc/controller.dart)、[收件人面板](https://github.com/bggRGjQaUbCoE/PiliPlus/blob/217fb54f51f6764176319bbdedab2a7522d75401/lib/pages/share/view.dart)和[发送顺序](https://github.com/bggRGjQaUbCoE/PiliPlus/blob/217fb54f51f6764176319bbdedab2a7522d75401/lib/utils/request_utils.dart)。撤回对照[官方消息站公开脚本](https://s1.hdslb.com/bfs/static/2233-monorepo/message-pc/static/js/index.f9c057f6.js)中的时间检查、单聊目标、撤回内容和成功后的气泡与列表更新。

- 普通视频与精选共用分享菜单。`V` 直接复制链接。分享链接保留当前分 P，精确复制另加已播放的整秒数。站内卡片和动态指向完整投稿。公开链接、带标题复制、二维码和外部打开允许游客使用。
- Android 使用系统发送选择器，iOS 使用活动面板，Windows 和 macOS 按发起操作的 Flutter 视图定位窗口，分别使用系统分享面板和服务选择器。只交给系统标题、作者和公开链接。目标应用由系统提供，打开面板不表示已发送。Linux 可复制或扫码转交。
- 选人复用私信会话首屏和 Web 用户搜索 `GET api.bilibili.com/x/polymer/web-dynamic/v1/mention/search`，Web Cookie、可选 `keyword`、JSON 分组、无游标，沿用有界读取。只展示可发送的个人会话，不打开聊天正文或触发已读。多选按 UID 去重，跨搜索保留选择。
- 分享卡片和撤回复用上表 `SendMsg` 或 [Web 发送](../api-design.md) 的 `POST api.vc.bilibili.com/web_im/v1/web_im/send_msg`。后者使用 Web Cookie、WBI 查询签名、表单 CSRF、JSON 响应。均无分页，单次提交，发出后不跨协议重试。视频卡片使用 `msg_type=7`、`source=5` 和字符串稿件 ID，带标题、封面和作者信息。逐人确认卡片成功后才发送可选文本附言。部分失败按人展示，重试跳过已送达的卡片，未知结果需先核对对应会话。
- 视频转动态使用 Web Cookie 和查询 CSRF，`POST api.bilibili.com/x/dynamic/feed/create/dyn`，JSON 的 `dyn_req.scene=5`，`web_repost_src.revs_id` 携带 `dyn_type=8` 和数值 `rid=aid`。成功读取 `dyn_id_str`，无分页，不自动重试。转发已有动态仍使用场景 4。
- 可发送的单聊内，自己的有效消息在两分钟内可通过撤回按钮、长按或右键确认撤回。消息键来自 Web `msg_key` 或 gRPC `Msg` 字段 11。撤回发 `msg_type=5`，内容是原键的十进制文本，保留有符号 64 位精度。缺失、零值、浮点值均不可用，不以分页或已读序号代替。确认后清除原文、图片、卡片和链接，更新最新摘要。超时保留原显示并提示刷新核对。

协议和交互测试使用模拟数据，见[视频分享](../../test/features/video/video_share_test.dart)、[私信控制器](../../test/features/messages/messages_controller_test.dart)、[私信界面](../../test/features/messages/messages_screen_test.dart)和[消息 RPC](../../packages/bili_api/test/message_thread_grpc_test.dart)。未以真实账号发送、发布或撤回，未验证外部聊天应用实际接收。

## 头像、消息页和折叠入口

对照 PiliPlus `b361d3e80baaa4471d06229574159303a4929a19` 的[首页计数](https://github.com/bggRGjQaUbCoE/PiliPlus/blob/b361d3e80baaa4471d06229574159303a4929a19/lib/pages/main/controller.dart)、[消息页](https://github.com/bggRGjQaUbCoE/PiliPlus/blob/b361d3e80baaa4471d06229574159303a4929a19/lib/pages/whisper/controller.dart)和[消息请求](https://github.com/bggRGjQaUbCoE/PiliPlus/blob/b361d3e80baaa4471d06229574159303a4929a19/lib/http/msg.dart)。采用默认的私信、回复、提及、赞、系统通知五类。

- 首页头像和账号菜单并行读取两份 Web 明细，即使账号有 App 凭据也使用相同口径。私信小计为已关注、未关注、两类业务消息、未关注推送和客服之和，另加四类通知。忽略垃圾箱、`chat`、未分类汇总和未知字段。负数按零处理。单组暂时不可用时仅显示成功组的小计。总和为零时隐藏，超过 99 显示 `99+`。
- [消息控制器](../../lib/features/messages/application/messages_controller.dart)将首页提示与页内未读分开。消息页首次可见或从后台标签切回时，清除本账号的首页提示。返回首页、在首页恢复前台或打开账号菜单时，距离上次检查或进入消息页满五分钟才重新查询。这个本地动作没有清除服务器上的未读，重新登录、重启或下一次查询仍以服务端为准。
- 消息页展示四类通知的数字和各会话自己的数字或红点。首次加载和手动刷新未读数时，使用 App 身份只查一次 [GetTotalUnread](../../packages/bili_api/lib/src/clients/grpc_unread.dart)，纯 Cookie 会话只读 `/x/msgfeed/unread`。没有私信总数占位、花火入口或新增粉丝角标。新增粉丝按钮打开应用内的官方 H5 页面，在没有网页打开回调的界面保留原生详情。
- 切回保留的消息页时，如果上次进入后头像查到了未读，复用同一账号、同一会话代次的最新分类明细。每份明细只用一次，只有私信小计时保留原通知角标。仅在私信有未读且当前显示私信时更新会话首屏，保留已加载的后续行和草稿。已有列表或未读请求继续执行，不重复发起。
- 切回时不重读通知列表或聊天正文。已选分类或会话出现新角标后，可以再次点击查看。群聊是否可自动确认取决于打开正文时的未读状态，后来的列表角标不能触发旧正文的回执。宽窄屏、请求并发和账号代次的离线回归见[消息页组件测试](../../test/features/messages/messages_screen_test.dart)。
- [会话列表](../../packages/bili_api/lib/src/clients/grpc_sessions.dart)中，折叠类型 2/3、4、5、6、7/10、9 分别打开粉丝团、未关注人、陌生人、垃圾箱、客服、AI。系统类型 8 进入系统通知。免打扰和只有网页的条目不展示会话角标。已有店铺网页可继续访问，店铺 ID、系统 ID、折叠类型均不能用作私信 UID。
- 创作助手、社区中心等会话随 `SessionMain` 的列表行展示。`SessionId` 字段 7 的子字段 1 是会话 UID，子字段 2 区分助手类型。只用有效 UID 打开只读单聊，沿用服务端的名称、头像、摘要、置顶和未读样式。“UP 助手”菜单按同一 UID 合并快捷入口与列表行，纯菜单入口不插入私信主列表。
- 诊断事件 `messageUnread` 和 `messageSessionPage` 记录请求用途、分类数量及跳过的会话行数，不记录用户、店铺、私信正文、链接或登录凭据。

## 查看消息和确认已读

参考 PiliPlus [会话行](https://github.com/bggRGjQaUbCoE/PiliPlus/blob/b361d3e80baaa4471d06229574159303a4929a19/lib/pages/whisper/widgets/item.dart)、[会话正文](https://github.com/bggRGjQaUbCoE/PiliPlus/blob/b361d3e80baaa4471d06229574159303a4929a19/lib/pages/whisper_detail/controller.dart)和[整页已读操作](https://github.com/bggRGjQaUbCoE/PiliPlus/blob/b361d3e80baaa4471d06229574159303a4929a19/lib/pages/common/common_whisper_controller.dart)。

| 操作 | 本地提示和服务端请求 |
| --- | --- |
| 打开回复、提及、赞 | 点击时隐藏当前分类的数字，用 Web 首屏读取推进查看状态。失败时仅恢复同一次访问、同一份计数中的对应分类。后续新快照优先 |
| 打开系统通知 | 点击时隐藏系统提示，首屏成功显示后用最新有效游标提交 `update_cursor`。请求失败显示错误并恢复原提示，翻页和重绘不重发 |
| 打开私聊或助手会话 | 点击时消除该行的本地提示。有真实 UID 的助手优先显示原生会话，即使列表带有网页链接。正文可见后用最新实际序号发送一次 `update_ack`，会话没有角标时也能确认。单条 `msg_type=18` 且 `msg_source=18` 的聊天限制提示不触发回执。群聊沿用有未读时的序号回执 |
| 打开折叠列表或纯网页 | 折叠行只清本地提示，子会话独立确认。没有真实会话身份的网页不合成回执。助手正文内的卡片仍可进入 WebView |
| 手动标记单个私聊 | 在主列表或折叠列表长按、右键或通过会话菜单选择“标为已读”。App 会话先读取 `SessionDetail` 的 `ack_seqno`，Web 会话沿用已知消息序号，随后仅对该会话提交一次 `update_ack`。成功后隐藏该行提示，结果不明时保留提示。无需打开正文 |
| 手动一键已读 | 仅在首屏菜单包含 `THREE_DOT_ITEM_TYPE_READ_ALL`（类型 1）时提供整页确认。确认框说明会影响未加载会话及处理时到达的新消息。App 列表未提供此操作时不显示批量入口。仅纯 Cookie 模式保留已加载私聊的逐条确认。UP 助手菜单不能继承主列表的整页权限 |

不请求 `GetQuickLinkUnread`、`MsgFeedMsgList` 或 `ClearBubbleMsg`。消息数据不新增持久化，提醒刷新、加载旧消息、表情更新、网页返回都不会重放私信回执。请求结果不明时可以刷新核对。

## 助手网页

创作助手等消息支持通知按钮、图片卡片、子卡片和单层 `bilibili://browser/?url=…`。能识别的视频、动态、评论等优先进入原生工作区。其余受支持的 B 站 HTTPS 地址使用[应用内 WebView](../../lib/core/platform/bilibili_webview.dart)，按页面白名单限制首跳及后续导航，不把短链或任意外站放进登录会话。官方网页自行处理站内业务请求，应用不拦截正文或代发操作。

WebView 使用独立临时会话，Android 与极验共用互斥锁，打开前和关闭后清理共享站点存储。只向原生 Cookie 管理器传递未过期、域为 `.bilibili.com`、路径为根的 Web 登录 Cookie 白名单，强制 Secure，`SESSDATA` 强制 HttpOnly。无 App token、脚本桥或 Cookie 回写。切换账号或重登时关闭网页。返回时保留当前会话，网页关闭不触发额外的未读查询或已读操作。

自动已读仍使用正文中实际显示的序号提交 Web 回执。`Session.sequence_number` 不能作为最后一条正文的序号。既有免打扰、删除、联系人和举报保留 Web 路径。PiliPlus 的 `GetImSettings` 和 `SetImSettings` 依赖服务端下发的嵌套开关、选项和跳转项，当前页面的七个 Web 设置缺少可靠的一一映射，继续用原设置接口，避免误写。

## Web 请求调整

- `api.bilibili.com` GET `/x/relation/followers/Unread/detail` 大小写固定。沿用 Web Cookie，无查询参数、签名或分页，来源页为 `https://www.bilibili.com/h5/follow/newFans`。按 `prior_unread`、`normal_unread`、`has_read` 顺序展示 JSON 结果，按 MID 保留首条。此请求和下列互动列表首屏可能改变已读时间，单次发送，不自动重试。
- Web Cookie GET `api.vc.bilibili.com/session_svr/v1/session_svr/single_unread` 和 `api.bilibili.com/x/msgfeed/unread` 均传 `build=0`、`mobi_app=web`、`web_location=333.1365`，私信另传 `unread_type=0`。无签名和分页。前者读取 JSON 的 `follow_unread`、`unfollow_unread`、`biz_msg_follow_unread`、`biz_msg_unfollow_unread`、`unfollow_push_msg`、`custom_unread`，后者读取 `reply`、`at`、`like`、`sys_msg`。
- 纯 Cookie 会话的私信列表和助手菜单共用 `get_sessions` 行角标规则。按官方 Web 消息页的处理，`biz_msg_unread_count` 为正时显示红点，否则显示 `unread_count` 的正数。免打扰隐藏角标。头像仍按首页明细计数。
- `api.vc.bilibili.com` GET `/session_svr/v1/session_svr/update_ack` 使用 Web Cookie 和 WBI 查询签名，字段为 `talker_id`、`session_type`、`ack_seqno`、`build=0`、`mobi_app=web`、`csrf` 和 `csrf_token`，十进制序号不经过浮点数。签名密钥就绪后复核账号代次，读取 JSON 业务码，无分页。实际写入只发送一次。
- `message.bilibili.com` GET `/x/sys-msg/update_cursor` 携带 Web Cookie、`cursor` 和 `csrf`。不使用 WBI，无分页，校验 JSON 业务码，不重放。
- `api.bilibili.com` GET `/x/msgfeed/reply`、`/x/msgfeed/at`、`/x/msgfeed/like` 继续使用项目 ID 和时间翻页，补齐 `web_location=333.40164`。
- `message.bilibili.com` GET `/x/sys-msg/query_notify_list` 替换 `query_user_notify`，每页 20 条，携带 `build=0`、`mobi_app=web`、`web_location=333.40164`。读取 JSON 列表，尾项的十进制 `cursor` 必须向前推进。追加旧页不会重复提交最新已读游标。
- 收藏读取使用 `api.bilibili.com` 的 Web Cookie GET，具体参数见[收藏夹登记](favorites-tabs.md)。标记完整时，“我创建的收藏夹”首屏由两次请求降为一次。编辑和归属校验仅读取 `folder/info`。视频的点赞、投币、收藏状态通过 `/x/web-interface/archive/relation` 一次读取，保留原有写操作。
- 以上 Web 读取均为 JSON，沿用 Web Cookie 与现有请求期限和取消机制。仅允许共享管线对可重试读错误额外尝试两次，风控不重试。

## 验证边界

2026-12-21 在 Windows 上只读核对同一账号的 Web 未读明细、会话列表和 App `SessionMain`。首屏 30 行中有 3 条使用字段 7，子字段 1 与 Web 会话 UID、App 聊天链接中的目标一致。修复前只解析 27 行，修复后保留全部 30 行。首次排查时，Web 的两条业务未读对应 App 会话的一枚红点。修复后复查时线上未读已归零，红点、未读筛选及查看正文后只确认一次由[协议测试](../../packages/bili_api/test/message_sessions_grpc_test.dart)和[宽窄屏组件测试](../../test/features/messages/private_message_layout_navigation_test.dart)覆盖。未打开真实私信正文或提交线上回执。

本轮离线回归使用 [gRPC 合成响应](../../packages/bili_api/test/message_management_grpc_test.dart)、[会话测试](../../packages/bili_api/test/message_sessions_grpc_test.dart)、[卡片测试](../../packages/bili_api/test/message_content_test.dart)、[工作区路由](../../test/app/account_workspace_test.dart)和[模拟 WebView](../../test/core/platform/message_webview_test.dart)。上线前需在真实账号核对客服与 AI 二级列表、创作中心登录态、网页已读同步和重启后角标。没有把模拟测试作为线上验收。

2026-12-12 在 Windows 上运行 `tool/check.ps1 -EnforceLockfile` 通过。根应用 6721 项通过、14 项跳过，bili_api 1175 项通过，bili_player 312 项通过、9 项跳过，bili_danmaku 171 项通过，bili_mux 5 项通过、14 项跳过。跳过项涉及 Windows 符号链接权限、原生播放、HTTP 音频和未配置的 `BILI_MUX_LIBRARY`。收紧设备标识校验、压缩格式和系统通知空值处理后，另跑静态分析、53 项协议测试和 244 项 Flutter 定向测试，均通过。没有运行中的 Flutter 调试实例，未热重载、构建或安装。

[传输测试](../../packages/bili_api/test/grpc_transport_test.dart)使用本地 HTTP/2 双端和合成响应，覆盖复用、分片、状态尾部、压缩、取消、超时及身份变化。[会话](../../packages/bili_api/test/message_sessions_grpc_test.dart)、[正文与发送](../../packages/bili_api/test/message_thread_grpc_test.dart)、[管理](../../packages/bili_api/test/message_management_grpc_test.dart)和[收藏夹](../../packages/bili_api/test/favorites_client_test.dart)测试使用替身，Flutter 测试覆盖仓储、分页、已读和折叠入口。

此前匿名只读检查中，`SessionMain` 和 `ImInterface/GetTotalUnread` 返回 HTTP 200、`application/grpc`、`grpc-status=2`，分别解析出业务码 `-101` 和 `-6`。这只验证路由、传输及错误处理。公开收藏夹的 `folder/info` 可解析，`created/list` 首屏 20 项和 `created/list-all` 的 39 项均带 `attr`，样本中没有可见的默认夹标记。未读取真实账号消息或私有收藏夹，未执行线上写入。登录态响应、实际风控频率和各端交互仍待验收。
