# App 登录凭据自动续期

2026-12-12。扫码、密码和短信登录共用 [SessionRepository](../../lib/features/auth/data/session_repository.dart)。已有安全快照包含同账号 App access token、refresh token 和设备标识时，升级即可使用续期。只有 Web Cookie 的旧会话仍能恢复，缺少 refresh token 的会话需要重新登录才能取得续期凭据。已明确标记失效的凭据不会自动启用。

## 参考来源

只读核对[哔哩哔哩官方下载中心](https://app.bilibili.com/)的 Android 国内版 `tv.danmaku.bili` 9.22.0（9220300），APK SHA-256 为 `9854cba7f7a3450a8e41eb7ca3c47259d76685a424d4f45d316a3a64b5e07e10`。核对签名和包信息后，静态检查账号模块中的调用关系、协议字段和异常处理。项目独立实现这些行为，未引入官方代码、资源、二进制或额外依赖。

- `BiliAuthService` 登记四个 Passport 接口。`BiliAccounts.callVerifyToken` 进入 `h11.callVerifyToken`，按 `OAuthInfo.refresh` 决定是否请求服务器时间和新授权。`AccountException.isTokenInvalid` 对应授权检查业务码 61000。
- `wpy1.j` 保存新授权，随后 `com.bilibili.lib.accounts.l.a` 读取新 Cookie 中的用户 ID 与会话，调用 `delayRevoke` 确认撤销旧凭据。确认失败不会撤销新授权。
- 从 `BiliPreferencesActivity.onActivityResult` 和 `SSOActivity.onPostCreate` 可确认部分调用点。未从这份样本确认固定轮询周期。下面的检查频率由 BiliSail 选择。
- BiliSail 保留现有 Android 手机版签名配置和登录设备标识。时间接口失败时延后检查。官方样本在部分异常分支还会尝试使用 `sts=-1`。BiliSail 另行核对 Web 账号，App 授权明确失效时可继续使用独立有效的 Web 会话。

## 端点登记

[AppPassportClient](../../packages/bili_api/lib/src/clients/app_passport_client.dart) 经 [BiliApiClient](../../packages/bili_api/lib/src/api_client.dart) 的路径白名单访问 `https://passport.bilibili.com`。四个端点均使用手机版 App 签名、JSON 响应，无分页，不携带 Web Cookie，不跟随重定向。GET 最多两次传输尝试，POST 使用表单且每次操作只提交一次。一次检查的网络步骤共用 25 秒截止时间和取消信号。

| 方法与路径 | 参数和返回值 | 提交条件 |
| --- | --- | --- |
| GET `/x/passport-login/oauth2/info` | 当前 `access_key`。核对 `mid` 和可选的 `access_token`，读取 `refresh` | 已恢复的同账号授权，具有可用的刷新凭据 |
| GET `/x/passport-login/timestamp` | 读取 `data.timestamp` 作为 `sts` | 服务端要求刷新 |
| POST `/x/passport-login/oauth2/refresh_token` | 旧 `access_key`、旧 `refresh_token`、`sts`。解析新授权、`expires_in` 和 `cookie_info.cookies` | 已持久化待确认状态 |
| POST `/x/passport-login/confirm/refresh` | 旧授权对、新 Cookie 的 `mid` 和 `session`、新 `from_access_key`、同一 `sts` 和 `revoke_api=REFRESH_CONFIRM_REVOKE` | 新凭据已经校验、安全保存并启用 |

## 检查与提交

[会话续期实现](../../lib/features/auth/data/app_session_refresh.dart) 在启动恢复并通过 Web 验证后异步检查。新登录从下一次定时检查开始。通常每 6 小时检查一次，剩余有效期在 24 小时内时每小时检查一次，接近到期时提前唤醒。回到前台补做已到时间的检查。消息 gRPC 和 App 推荐列表返回鉴权失败时可以提前检查，最短间隔 5 分钟。旧 token 的迟到错误不影响新授权。并发触发共享同一次操作，业务读写都不自动重放。

有效期按每次登录或续期响应的 `expires_in` 秒计算。到期后立即停止把旧凭据用于 App 业务请求。有刷新凭据时仍可向 Passport 查询续期资格。只有服务端要求刷新才提交刷新表单。查询失败或刷新被明确拒绝时保留原会话，通常 15 分钟后再查，并遵守服务端较长的冷却时间。授权检查返回 61000 时仅标记 App 凭据失效，在账号菜单和账号页提示重新登录。

刷新前经同一凭据队列将 `app.refreshPending` 写入系统安全存储的 version 2 快照。新 Cookie 在隔离的客户端中校验作用域、有效期、`SESSDATA`、`bili_jct` 和 `DedeUserID`，再用已有的 `GET https://api.bilibili.com/x/web-interface/nav` 确认账号。新旧授权和 Web 账号必须一致。安全快照写入成功后，同步替换内存中的 Cookie 和 App 凭据。续期不推进账号 epoch，也不执行换号清理。退出、换号、设备标识变化或销毁会取消旧操作。

刷新 POST 结果未知、新凭据无法验证或保存时，保留此前的凭据和待确认标记，提示重新登录。重启后也不会自动重发这次刷新。只有确认旧授权的请求失败时，继续使用已经生效的新凭据，不回滚、不补发。安全存储中缺少新增标记时按正常会话处理。SQLite、设置、日志与普通缓存不保存凭据。

## 验证

- [协议测试](../../packages/bili_api/test/app_session_refresh_test.dart)覆盖方法、签名、主机、表单、异常响应、风控、重定向和写入次数。[gRPC 测试](../../packages/bili_api/test/grpc_transport_test.dart)核对鉴权错误通知及终止语义。
- [续期测试](../../test/features/auth/app_session_refresh_test.dart)覆盖并发、定时检查、过期恢复、持久化顺序、错误分支、重启、换号和退出竞态。[统一登录测试](../../test/features/auth/unified_login_test.dart)覆盖已有安全快照、仅 Cookie 的旧会话和推荐身份。
- Windows 上运行 `tool/check.ps1 -SkipPub` 通过。根应用 6748 项、bili_api 1179 项、bili_player 325 项、bili_danmaku 171 项、bili_mux 5 项通过，共 8428 项。另有 37 项跳过，涉及平台限制、Windows 符号链接、原生 mpv、音频专项与未设置 `BILI_MUX_LIBRARY` 的原生 mux 测试。bili_api 独立执行 `dart analyze` 通过。
- 仅使用模拟网络、模拟安全存储和离线检查。未使用真实账号发起刷新或撤销，也未在设备上验证后台唤醒和跨进程安全存储。
