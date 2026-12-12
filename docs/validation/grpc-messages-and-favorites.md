# 消息 gRPC 与收藏夹读取

2026-12-12。PiliPlus 的私信会话、正文和部分管理操作使用 App gRPC。回复、提及、点赞、系统通知和收藏夹使用 Web HTTP。BiliSail 按相同的功能边界接入。现有证据可以确认请求路径和数量变化，无法确定用户遇到风控的唯一原因或实际发生率。

## 来源与依赖

只读核对 PiliPlus `217fb54f51f6764176319bbdedab2a7522d75401` 的 [IM 调用](https://github.com/bggRGjQaUbCoE/PiliPlus/blob/217fb54f51f6764176319bbdedab2a7522d75401/lib/grpc/im.dart)、[服务路径](https://github.com/bggRGjQaUbCoE/PiliPlus/blob/217fb54f51f6764176319bbdedab2a7522d75401/lib/grpc/url.dart)、[Web 消息](https://github.com/bggRGjQaUbCoE/PiliPlus/blob/217fb54f51f6764176319bbdedab2a7522d75401/lib/http/msg.dart)、[收藏请求](https://github.com/bggRGjQaUbCoE/PiliPlus/blob/217fb54f51f6764176319bbdedab2a7522d75401/lib/http/fav.dart)、`lib/pages/whisper*`、`lib/utils/accounts`、`lib/grpc/grpc_req.dart`、对应生成模型、依赖覆盖及锁文件。交叉核对 bilibili-API-collect `c8bb8c9df0992e0db9e2ba2f26b3ec45e96795db` 的 [App 会话](https://github.com/Goooler/bilibili-API-collect/blob/c8bb8c9df0992e0db9e2ba2f26b3ec45e96795db/proto/bilibili/app/im/v1.proto)和[私信](https://github.com/Goooler/bilibili-API-collect/blob/c8bb8c9df0992e0db9e2ba2f26b3ec45e96795db/proto/bilibili/im/interfaces/v1.proto)字段。BiliSail 仅使用协议事实，未复制 PiliPlus 的 GPLv3 应用代码、schema、生成物或资源。未修改相邻仓库。

参考客户端使用 Dio 和自行组装的消息帧。BiliSail 的[传输层](../../packages/bili_api/lib/src/grpc/transport.dart)直接使用 [http2 3.2.0](https://pub.dev/packages/http2/versions/3.2.0)（BSD-3-Clause，纯 Dart），无需原生二进制或代码生成。按 [gRPC HTTP/2 协议](https://github.com/grpc/grpc/blob/master/doc/PROTOCOL-HTTP2.md)和 [Protobuf 编码](https://protobuf.dev/programming-guides/encoding/)独立实现[一元调用帧](../../packages/bili_api/lib/src/grpc/codec.dart)与[所用字段子集](../../packages/bili_api/lib/src/grpc/proto.dart)。仅支持一个请求和一个响应，检查 5 字节前缀、32 位大端长度、压缩标记和最终状态。发送未压缩消息，接收原文或 gzip，压缩前后分别限制 4 MiB。读取响应头或尾部的 `grpc-status` 和二进制业务错误，缺失状态、帧损坏或多帧均按协议错误处理。

## 账号和传输

- [组合根](../../lib/app/dependencies.dart)按请求提供当前账号的 App 登录信息。仅在账号匹配且 App 凭据有效、未过期时启用。复用 Android 手机 profile、登录设备 BUVID、`authorization` 和二进制 metadata，无 Web Cookie、WBI 或表单 CSRF。凭据沿用现有安全存储，不写入日志或消息缓存。
- Web 登录、缺失或本地已失效的 App 凭据在请求前选择原有 Web 路径，详见 [Web 私信](message-risk-control-2026-11-14.md)。App 会话游标只能在相应的 App 列表中使用，失去该身份时须刷新列表。已发出的 RPC 无自动重试或跨协议重放。未读数 Provider 也关闭框架自动重试。
- 所有 RPC 均为 HTTPS POST `app.bilibili.com`、TLS ALPN `h2`、`application/grpc`。固定主机和[方法白名单](../../packages/bili_api/lib/src/grpc/client.dart)，使用系统证书校验，不跟随重定向。并发流复用连接，空闲 30 秒后关闭。连接超时 10 秒，应用层沿用整个操作 25 秒的 deadline，绑定请求取消与账号 epoch，在发出前和响应后核对身份。
- 触发 HTTP 412/429、服务端风控业务码或 gRPC 资源耗尽时，按账号会话和方法冷却。HTTP 遵循有效的 `Retry-After`，默认 30 秒。需要验证时交给用户处理。写入结果不明时由用户刷新核对。

## 已接入的 11 个方法

下表中 `im` 代表 `/bilibili.app.im.v1.im/`，`ImInterface` 代表 `/bilibili.im.interface.v1.ImInterface/`。后者服务路径包含单数 `interface`。

| 服务 | 方法 | 调用与分页 |
| --- | --- | --- |
| ImInterface | `GetTotalUnread` | `unread_type=2`、`show_unfollow_list=1`，分别读取通知分项与私信计数，无分页 |
| im | `SessionMain` | 首页直接读取昵称、头像、摘要及助手入口，省去批量资料请求。保留各分区的普通和置顶偏移。纯菜单页最多连续读取 3 个有进展的页面 |
| im | `SessionSecondary` | 未关注人、陌生人、粉丝团使用各自的页类型及偏移。折叠入口不能充当聊天 UID |
| ImInterface | `SyncFetchSessionMsgs` | 单聊和群聊按 `end_seqno` 向前读取，每页 20 条，保留 64 位序号、表情及撤回语义 |
| ImInterface | `SendMsg` | 显式发送单人文本、图片或分享卡片。校验发送方身份，图片先走已有 Web 上传 |
| im | `PinSession`、`UnpinSession` | 单个私聊置顶或取消置顶，检查置顶回复内的业务状态 |
| im | `ClearUnread` | 用户确认后仅对已加载且符合条件的私聊逐个提交会话 ID。以服务端处理时的会话未读为准，不清空整页或其他会话 |
| im | `KeywordBlockingList`、`KeywordBlockingAdd`、`KeywordBlockingDelete` | 读取完整屏蔽词列表，显式增删，无分页 |

PiliPlus 的[消息页](https://github.com/bggRGjQaUbCoE/PiliPlus/blob/217fb54f51f6764176319bbdedab2a7522d75401/lib/pages/whisper/controller.dart)读 `GetTotalUnread`，其[首页角标](https://github.com/bggRGjQaUbCoE/PiliPlus/blob/217fb54f51f6764176319bbdedab2a7522d75401/lib/pages/main/controller.dart)分两次读取 HTTP 接口。BiliSail 的消息页和角标共用一个未读数 Provider，使用同一次 RPC 的私信和通知分项，排除垃圾箱并避免重复加总。

自动已读仍使用正文中实际显示的序号提交 Web 回执。`Session.sequence_number` 不能作为最后一条正文的序号。既有免打扰、删除、联系人和举报保留 Web 路径。PiliPlus 的 `GetImSettings` 和 `SetImSettings` 依赖服务端下发的嵌套开关、选项和跳转项，当前页面的七个 Web 设置缺少可靠的一一映射，继续用原设置接口，避免误写。

## Web 请求调整

- `api.bilibili.com` GET `/x/msgfeed/reply`、`/x/msgfeed/at`、`/x/msgfeed/like` 继续使用项目 ID 和时间翻页，补齐 `web_location=333.40164`。Web 未读数 `/x/msgfeed/unread` 使用 `333.1365`。
- `message.bilibili.com` GET `/x/sys-msg/query_notify_list` 替换 `query_user_notify`，每页 20 条，携带 `build=0`、`mobi_app=web`、`web_location=333.40164`。读取 JSON 列表，尾项的十进制 `cursor` 必须向前推进。追加旧页不会重复提交最新已读游标。
- 收藏读取使用 `api.bilibili.com` 的 Web Cookie GET，具体参数见[收藏夹登记](favorites-tabs.md)。标记完整时，“我创建的收藏夹”首屏由两次请求降为一次。编辑和归属校验仅读取 `folder/info`。视频的点赞、投币、收藏状态通过 `/x/web-interface/archive/relation` 一次读取，保留原有写操作。
- 以上 Web 读取均为 JSON，沿用 Web Cookie 与现有请求期限和取消机制。仅允许共享管线对可重试读错误额外尝试两次，风控不重试。

## 验证边界

2026-12-12 在 Windows 上运行 `tool/check.ps1 -EnforceLockfile` 通过。根应用 6721 项通过、14 项跳过，bili_api 1175 项通过，bili_player 312 项通过、9 项跳过，bili_danmaku 171 项通过，bili_mux 5 项通过、14 项跳过。跳过项涉及 Windows 符号链接权限、原生播放、HTTP 音频和未配置的 `BILI_MUX_LIBRARY`。收紧设备标识校验、压缩格式和系统通知空值处理后，另跑静态分析、53 项协议测试和 244 项 Flutter 定向测试，均通过。没有运行中的 Flutter 调试实例，未热重载、构建或安装。

[传输测试](../../packages/bili_api/test/grpc_transport_test.dart)使用本地 HTTP/2 双端和合成响应，覆盖复用、分片、状态尾部、压缩、取消、超时及身份变化。[会话](../../packages/bili_api/test/message_sessions_grpc_test.dart)、[正文与发送](../../packages/bili_api/test/message_thread_grpc_test.dart)、[管理](../../packages/bili_api/test/message_management_grpc_test.dart)和[收藏夹](../../packages/bili_api/test/favorites_client_test.dart)测试使用替身，Flutter 测试覆盖仓储、分页、已读和折叠入口。

匿名只读检查中，`SessionMain` 和 `GetTotalUnread` 返回 HTTP 200、`application/grpc`、`grpc-status=2`，分别解析出业务码 `-101` 和 `-6`。这只验证路由、传输及错误处理。公开收藏夹的 `folder/info` 可解析，`created/list` 首屏 20 项和 `created/list-all` 的 39 项均带 `attr`，样本中没有可见的默认夹标记。未读取真实账号消息或私有收藏夹，未执行线上写入。登录态响应、实际风控频率和各端交互仍待验收。
