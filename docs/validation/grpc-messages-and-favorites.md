# 消息 gRPC 与收藏夹读取

2026-12-12。PiliPlus 的私信会话、正文和部分管理操作使用 App gRPC。回复、提及、点赞、系统通知和收藏夹使用 Web HTTP。BiliSail 在此基础上按官方 Android 客户端的入口类型区分新版和旧版互动列表。现有证据可以确认请求路径和数量变化，无法确定用户遇到风控的唯一原因或实际发生率。

## 来源与依赖

只读核对 PiliPlus `217fb54f51f6764176319bbdedab2a7522d75401` 的 [IM 调用](https://github.com/bggRGjQaUbCoE/PiliPlus/blob/217fb54f51f6764176319bbdedab2a7522d75401/lib/grpc/im.dart)、[服务路径](https://github.com/bggRGjQaUbCoE/PiliPlus/blob/217fb54f51f6764176319bbdedab2a7522d75401/lib/grpc/url.dart)、[Web 消息](https://github.com/bggRGjQaUbCoE/PiliPlus/blob/217fb54f51f6764176319bbdedab2a7522d75401/lib/http/msg.dart)、[收藏请求](https://github.com/bggRGjQaUbCoE/PiliPlus/blob/217fb54f51f6764176319bbdedab2a7522d75401/lib/http/fav.dart)、`lib/pages/whisper*`、`lib/utils/accounts`、`lib/grpc/grpc_req.dart`、对应生成模型、依赖覆盖及锁文件。交叉核对 bilibili-API-collect `c8bb8c9df0992e0db9e2ba2f26b3ec45e96795db` 的 [App 会话](https://github.com/Goooler/bilibili-API-collect/blob/c8bb8c9df0992e0db9e2ba2f26b3ec45e96795db/proto/bilibili/app/im/v1.proto)和[私信](https://github.com/Goooler/bilibili-API-collect/blob/c8bb8c9df0992e0db9e2ba2f26b3ec45e96795db/proto/bilibili/im/interfaces/v1.proto)字段。BiliSail 仅使用协议事实，未复制 PiliPlus 的 GPLv3 应用代码、schema、生成物或资源。未修改相邻仓库。

参考客户端使用 Dio 和自行组装的消息帧。BiliSail 的[传输层](../../packages/bili_api/lib/src/grpc/transport.dart)直接使用 [http2 3.2.0](https://pub.dev/packages/http2/versions/3.2.0)（BSD-3-Clause，纯 Dart），无需原生二进制或代码生成。按 [gRPC HTTP/2 协议](https://github.com/grpc/grpc/blob/master/doc/PROTOCOL-HTTP2.md)和 [Protobuf 编码](https://protobuf.dev/programming-guides/encoding/)独立实现[一元调用帧](../../packages/bili_api/lib/src/grpc/codec.dart)与[所用字段子集](../../packages/bili_api/lib/src/grpc/proto.dart)。仅支持一个请求和一个响应，检查 5 字节前缀、32 位大端长度、压缩标记和最终状态。发送未压缩消息，接收原文或 gzip，压缩前后分别限制 4 MiB。读取响应头或尾部的 `grpc-status` 和二进制业务错误，缺失状态、帧损坏或多帧均按协议错误处理。

## 账号和传输

- [组合根](../../lib/app/dependencies.dart)按请求提供当前账号的 App 登录信息。仅在账号匹配且 App 凭据有效、未过期时启用。复用 Android 手机 profile、登录设备 BUVID、`authorization` 和二进制 metadata，无 Web Cookie、WBI 或表单 CSRF。凭据沿用现有安全存储，不写入日志或消息缓存。
- Web 登录、缺失或本地已失效的 App 凭据在请求前选择原有 Web 路径，详见 [Web 私信](message-risk-control-2026-11-14.md)。App 会话游标只能在相应的 App 列表中使用，失去该身份时须刷新列表。已发出的 RPC 无自动重试或跨协议重放。未读数 Provider 也关闭框架自动重试。
- 所有 RPC 均为 HTTPS POST `app.bilibili.com`、TLS ALPN `h2`、`application/grpc`。固定主机和[方法白名单](../../packages/bili_api/lib/src/grpc/client.dart)，使用系统证书校验，不跟随重定向。并发流复用连接，空闲 30 秒后关闭。连接超时 10 秒，应用层沿用整个操作 25 秒的 deadline，绑定请求取消与账号 epoch，在发出前和响应后核对身份。
- 触发 HTTP 412/429、服务端风控业务码或 gRPC 资源耗尽时，按账号会话和方法冷却。HTTP 遵循有效的 `Retry-After`，默认 30 秒。需要验证时交给用户处理。写入结果不明时由用户刷新核对。

## 已接入的 14 个方法

下表中 `im` 代表 `/bilibili.app.im.v1.im/`，`ImInterface` 代表 `/bilibili.im.interface.v1.ImInterface/`。另有 `ImGatewayApi`，服务路径是 `/bilibili.im.gateway.interface.v1.ImGatewayApi/`。两处路径都使用单数 `interface`。

| 服务 | 方法 | 调用与分页 |
| --- | --- | --- |
| ImInterface | `GetTotalUnread` | 请求字段 1 为 `unread_type=2`、2 为 `show_unfollow_list=1`。只读取回复字段 1 中的未关注人和已关注人未读数（字段 1、2），无分页 |
| im | `GetQuickLinkUnread` | 空请求，回复字段 1 为重复的 `QuickLinkUnreadItem`，含入口类型和各自的 `Unread`，无分页 |
| ImGatewayApi | `MsgFeedMsgList` | 回复 100、赞 101。请求字段 2 为页大小 20，3 为入口类型，首屏不传游标。续页将回复字段 1 的 ID、时间和回复消息 ID 原样放入请求字段 1。首屏合并置顶卡和普通卡，按卡片类型及消息 ID 去重 |
| ImGatewayApi | `ClearBubbleMsg` | 对应入口的 `MsgTabType` 放入字段 1，无分页，空回复。只确认入口气泡，不代替列表读取、系统游标或私信回执 |
| im | `SessionMain` | 首页直接读取昵称、头像、摘要及助手入口，省去批量资料请求。保留各分区的普通和置顶偏移。纯菜单页最多连续读取 3 个有进展的页面 |
| im | `SessionSecondary` | 按页类型和独立游标读取未关注人 2、陌生人 3、垃圾箱 4、粉丝团 5、花火 6、AI 7、客服 8。折叠入口不能充当聊天 UID |
| ImInterface | `SyncFetchSessionMsgs` | 单聊和群聊按 `end_seqno` 向前读取，每页 20 条，保留 64 位序号、表情及撤回语义 |
| ImInterface | `SendMsg` | 显式发送单人文本、图片或分享卡片。校验发送方身份，图片先走已有 Web 上传 |
| im | `PinSession`、`UnpinSession` | 单个私聊置顶或取消置顶，检查置顶回复内的业务状态 |
| im | `ClearUnread` | 用户确认后仅对已加载且符合条件的私聊逐个提交会话 ID。以服务端处理时的会话未读为准，不清空整页或其他会话 |
| im | `KeywordBlockingList`、`KeywordBlockingAdd`、`KeywordBlockingDelete` | 读取完整屏蔽词列表，显式增删，无分页 |

## 头像、消息页和折叠入口

首页头像、账号菜单和消息页共用一份[未读状态](../../lib/features/messages/domain/message_repository.dart)。头像和菜单只加总普通私信、回复我的、@我的、收到的赞和系统通知。新增粉丝、花火、网页助手和店铺客服保留各自的入口提示。未知入口、服务端汇总值和未分类差额都不会变成私信数或头像红点。

参考 PiliPlus `b361d3e80baaa4471d06229574159303a4929a19` 的[首页计数](https://github.com/bggRGjQaUbCoE/PiliPlus/blob/b361d3e80baaa4471d06229574159303a4929a19/lib/pages/main/controller.dart)和[消息请求](https://github.com/bggRGjQaUbCoE/PiliPlus/blob/b361d3e80baaa4471d06229574159303a4929a19/lib/http/msg.dart)。PiliPlus 的私信小计包含业务消息、推送和客服。BiliSail 仅使用已关注和未关注的普通会话计数，网页打开或关闭不能证明这些附加分类已读。

- [App 未读解码](../../packages/bili_api/lib/src/clients/grpc_unread.dart)读取 `ImInterface/GetTotalUnread` 内的私信明细。互动提醒使用官方 Android 9.24.0 的 `im/GetQuickLinkUnread` 分类。`Unread.style` 为 0 时隐藏，1 显示红点，2 使用 `number`。回复和赞分别优先使用新入口 100、101，缺失时取 2、1。提及、系统、花火、新增粉丝分别使用 3、4、5、6。红点不折算成数字，五类数字合计为零且其中有红点时头像才显示红点。
- [Web 未读解码](../../packages/bili_api/lib/src/clients/message_client.dart)分别读取 `single_unread` 的普通私信和 `/x/msgfeed/unread` 的四类通知。忽略 `chat` 和其他汇总字段，避免重复计数或混入页面不能确认的提醒。
- 每种登录方式均在同一账号、取消信号和期限下并行请求两组明细。单组暂时失败时仅展示成功组的分类和小计，并在消息页提供重试按钮。两组均失败、身份失效、请求取消或协议错误时不展示旧数据。重试未读查询不会打开正文或发送已读回执。
- [会话读取](../../packages/bili_api/lib/src/clients/grpc_sessions.dart) 区分单聊、群聊、折叠、系统和店铺身份。折叠类型 2/3、4、5、6、7/10、9 分别打开粉丝团、未关注人、陌生人、垃圾箱、客服、AI。系统类型 8 进入系统通知。店铺没有可用网页链接时，按官方消息站的 `#/whisper/customer/shop{shopId}` 路由打开。系统、店铺和折叠入口不生成私信 UID 或回执。App 身份有效时“更多消息操作”也提供分类入口。私信有提醒但已加载列表无未读会话时，可直接查看网页版消息中心。
- 诊断事件 `messageUnread` 和 `messageSessionPage` 只记聚合数量、提醒样式及主列表跳过的行数与其中未读行数，不记用户、店铺、消息正文、链接或登录凭据。

## 查看消息和确认已读

旧实现使用 App 入口统计，却始终打开 Web 的赞和回复列表，点赞还会直接把本地计数置零。重拉未读时服务端仍可能返回原值。新增粉丝此前访问普通粉丝列表，没有打开新增粉丝详情。这些差异来自代码对照，尚无反馈账号的线上读回数据。

对照 Android 9.24.0（9240300）的 `INStateHolder`、`IMSessionStateMachine` 和 `ImGatewayApi`，以及 PiliPlus `b361d3e80baaa4471d06229574159303a4929a19` 的[新增粉丝入口](https://github.com/bggRGjQaUbCoE/PiliPlus/blob/b361d3e80baaa4471d06229574159303a4929a19/lib/pages/whisper/view.dart)和[官方新增粉丝页](https://www.bilibili.com/h5/follow/newFans)的 `relationship-h5/assets/index.db6d4516.js`。入口 ID 和气泡类型是两套枚举，保留当前未读响应实际选中的版本。

| 页面 | 入口 ID → 气泡类型 | 查看时的操作 |
| --- | --- | --- |
| 收到的赞 | 101 → 101，旧版 1 → 0 | 新版读取 App 互动列表，保留赞、投币、收藏。旧版读取 Web 点赞列表 |
| 回复我的 | 100 → 100，旧版 2 → 1 | 新版读取 App 互动列表，旧版读取 Web 回复列表。保留评论定位和回复目标 |
| @我的 | 3 → 2 | 读取 Web 提及列表 |
| 系统通知 | 4 → 3 | 显示有效游标后先提交 `update_cursor`，成功后再处理入口气泡 |
| 花火 | 5 → 4 | 显示二级列表后处理入口气泡，子会话逐条按正文确认 |
| 新增粉丝 | 6 → 5 | 显示官方未读详情后处理入口气泡，包括成功返回的空列表 |

App 在对应未读入口的首屏成功显示后，按查看前的快照发一次气泡请求，完成后重查分类并重新加总。若加载期间已取得更新的快照，只刷新计数。翻页、重绘、后台标签、失效账号和加载失败不触发额外气泡请求。首屏读取本身可能推进服务端的查看时间，不能撤销已发出的请求。气泡请求结果不明时只重查未读，不自动补发。纯 Cookie 会话没有 App 气泡协议，仍按官方 Web 列表行为处理。

普通私信、群聊和折叠列表中可读取正文的会话，均在可见正文加载后按实际最新序号提交 `update_ack`。打开未关注人、陌生人、垃圾箱、粉丝团、AI 或客服列表不会将未查看的子会话批量标为已读。只有网页入口的客服或助手由官方页处理自身状态，正常返回后刷新未读和私信列表。网页返回不证明其已读成功。

用[互动协议测试](../../packages/bili_api/test/message_feed_grpc_test.dart)、[粉丝详情测试](../../packages/bili_api/test/message_center_client_test.dart)、[消息页测试](../../test/features/messages/messages_screen_test.dart)和[弹窗测试](../../test/features/messages/message_center_ui_test.dart)检查各版本入口、翻页、首屏失败、关闭弹窗、账号切换及较新提醒。真机验收还需逐类准备未读，在打开该页后核对头像和分类，重新打开账号菜单并重启，确认其余分类及新到消息仍保留。

## 助手网页

创作助手等消息支持通知按钮、图片卡片、子卡片和单层 `bilibili://browser/?url=…`。能识别的视频、动态、评论等优先进入原生工作区。其余受支持的 B 站 HTTPS 地址使用[应用内 WebView](../../lib/core/platform/message_webview.dart)，按页面白名单限制首跳及后续导航，不把短链或任意外站放进登录会话。官方网页自行处理站内业务请求，应用不拦截正文或代发操作。

WebView 使用独立临时会话，Android 与极验共用互斥锁，打开前和关闭后清理共享站点存储。只向原生 Cookie 管理器传递未过期、域为 `.bilibili.com`、路径为根的 Web 登录 Cookie 白名单，强制 Secure，`SESSDATA` 强制 HttpOnly。无 App token、脚本桥或 Cookie 回写。切换账号或重登时关闭网页。正常返回后重新读取未读状态及当前私信列表，不自动确认未显示的消息。

自动已读仍使用正文中实际显示的序号提交 Web 回执。`Session.sequence_number` 不能作为最后一条正文的序号。既有免打扰、删除、联系人和举报保留 Web 路径。PiliPlus 的 `GetImSettings` 和 `SetImSettings` 依赖服务端下发的嵌套开关、选项和跳转项，当前页面的七个 Web 设置缺少可靠的一一映射，继续用原设置接口，避免误写。

## Web 请求调整

- `api.bilibili.com` GET `/x/relation/followers/Unread/detail` 大小写固定。沿用 Web Cookie，无查询参数、签名或分页，来源页为 `https://www.bilibili.com/h5/follow/newFans`。按 `prior_unread`、`normal_unread`、`has_read` 顺序展示 JSON 结果，按 MID 保留首条。此请求和下列互动列表首屏可能改变已读时间，单次发送，不自动重试。
- Web Cookie GET `api.vc.bilibili.com/session_svr/v1/session_svr/single_unread` 和 `api.bilibili.com/x/msgfeed/unread` 均传 `build=0`、`mobi_app=web`、`web_location=333.1365`，私信另传 `unread_type=0`。无签名和分页。读取 JSON 的 `follow_unread/unfollow_unread` 及 `reply/at/like/sys_msg`。
- `api.bilibili.com` GET `/x/msgfeed/reply`、`/x/msgfeed/at`、`/x/msgfeed/like` 继续使用项目 ID 和时间翻页，补齐 `web_location=333.40164`。
- `message.bilibili.com` GET `/x/sys-msg/query_notify_list` 替换 `query_user_notify`，每页 20 条，携带 `build=0`、`mobi_app=web`、`web_location=333.40164`。读取 JSON 列表，尾项的十进制 `cursor` 必须向前推进。追加旧页不会重复提交最新已读游标。
- 收藏读取使用 `api.bilibili.com` 的 Web Cookie GET，具体参数见[收藏夹登记](favorites-tabs.md)。标记完整时，“我创建的收藏夹”首屏由两次请求降为一次。编辑和归属校验仅读取 `folder/info`。视频的点赞、投币、收藏状态通过 `/x/web-interface/archive/relation` 一次读取，保留原有写操作。
- 以上 Web 读取均为 JSON，沿用 Web Cookie 与现有请求期限和取消机制。仅允许共享管线对可重试读错误额外尝试两次，风控不重试。

## 验证边界

本轮离线回归使用 [gRPC 合成响应](../../packages/bili_api/test/message_management_grpc_test.dart)、[会话测试](../../packages/bili_api/test/message_sessions_grpc_test.dart)、[卡片测试](../../packages/bili_api/test/message_content_test.dart)、[工作区路由](../../test/app/account_workspace_test.dart)和[模拟 WebView](../../test/core/platform/message_webview_test.dart)。上线前需在真实账号核对客服与 AI 二级列表、创作中心登录态、网页已读同步和重启后角标。没有把模拟测试作为线上验收。

2026-12-12 在 Windows 上运行 `tool/check.ps1 -EnforceLockfile` 通过。根应用 6721 项通过、14 项跳过，bili_api 1175 项通过，bili_player 312 项通过、9 项跳过，bili_danmaku 171 项通过，bili_mux 5 项通过、14 项跳过。跳过项涉及 Windows 符号链接权限、原生播放、HTTP 音频和未配置的 `BILI_MUX_LIBRARY`。收紧设备标识校验、压缩格式和系统通知空值处理后，另跑静态分析、53 项协议测试和 244 项 Flutter 定向测试，均通过。没有运行中的 Flutter 调试实例，未热重载、构建或安装。

[传输测试](../../packages/bili_api/test/grpc_transport_test.dart)使用本地 HTTP/2 双端和合成响应，覆盖复用、分片、状态尾部、压缩、取消、超时及身份变化。[会话](../../packages/bili_api/test/message_sessions_grpc_test.dart)、[正文与发送](../../packages/bili_api/test/message_thread_grpc_test.dart)、[管理](../../packages/bili_api/test/message_management_grpc_test.dart)和[收藏夹](../../packages/bili_api/test/favorites_client_test.dart)测试使用替身，Flutter 测试覆盖仓储、分页、已读和折叠入口。

此前匿名只读检查中，`SessionMain` 和 `ImInterface/GetTotalUnread` 返回 HTTP 200、`application/grpc`、`grpc-status=2`，分别解析出业务码 `-101` 和 `-6`。这只验证路由、传输及错误处理。公开收藏夹的 `folder/info` 可解析，`created/list` 首屏 20 项和 `created/list-all` 的 39 项均带 `attr`，样本中没有可见的默认夹标记。未读取真实账号消息或私有收藏夹，未执行线上写入。登录态响应、实际风控频率和各端交互仍待验收。
