# 内嵌密码／短信登录与 Android 登录窗口

日期：2026-10-06。Flutter 3.47.6 / Dart 3.13.5，Windows x64 开发主机。真实账号与设备运行需要独立验收。

2026-11-15：密码／短信按钮改为 App Passport 表单，取得 Cookie 和 App token，支持极验和绑定手机号验证；当时保留的“官网登录”现已移除。当前入口见[统一登录](../unified-login-design.md)，表单实现见[密码／短信 App 登录](password-sms-app-login-2026-11-15.md)，下文为历史记录。

2026-11-14：现已统一迁移到 `webview_all 1.5.0`，补齐 Linux 官网登录，Apple Cookie 原生适配和旧 Windows profile 管理已移除。当前实现与验证见[全平台 WebView 迁移](webview-all-linux-2026-11-14.md)，下文保留各日期的历史实现与验收记录。

## 2026-10-28 统一凭据调整

密码/短信继续使用内嵌官网，读取隔离 Cookie 并经 nav 校验后直接安全保存 Web 会话；按用户要求删除实测失败的 Cookie 换取 App token 流程，不再让兑换失败阻止网页登录。正常扫码使用一次返回 Cookie/token 的 HD 路径。两种方式都可切换 App 推荐；没有 App 凭据时为游客推荐，有效同账号凭据才用于账号推荐。旧 Web 会话保留，没有“更新登录”入口。以下为原实现历史，当前设计与验证以[统一登录](../unified-login-design.md)为准。

## 最终实现

- 原生扫码入口保留；“密码 / 短信登录”打开应用内的 [官网登录页](https://passport.bilibili.com/login)。密码、短信发送／倒计时、极验和额外安全认证由网站处理。按用户的精简要求，移除自维护的 RSA、短信 key 和验证码表单协议及 PointyCastle 依赖。
- WebView 使用隐私模式，不注入主应用 Cookie，禁用密码保存、自动填充、检查入口和插件事件日志。主 frame 只允许 Bilibili HTTPS 页面；验证码子 frame 由官网加载。没有自动填表、发送短信或跳系统浏览器。
- 只读取适用于 `https://api.bilibili.com/` 的 Cookie，保留 domain/path/secure/expiry。取得非空 SESSDATA 后进入隔离 Cookie jar，由 nav 校验账号，再写系统安全存储、清理旧账号任务、升级主会话。应用不接收网页中的密码／手机号／短信 code。
- Cookie 数量／长度受限，换行、NUL、分号注入、错误域／路径、过期会话被拒绝。安全写入、清理与升级在一个凭据队列操作中完成；取消时先回滚旧凭据，再允许新登录保存，避免旧回滚删除新账号。
- 网页等待最多 10 分钟，账号验证 deadline 为 25 秒。允许切到短信应用；后台期间不提取 Cookie，返回后恢复。关闭／销毁／登出使旧 attempt 失效；账号提交和 QR 轮询期间进入后台取消请求。验证失败保留可重试提示。
- Android 登录窗口由固定宽度、不可滚动的 AlertDialog 内容改为 Dialog + Flexible + SingleChildScrollView，受路由可用宽高约束；二维码最大 220，随内容宽度缩小。标题／关闭按钮独立于滚动区，内容随键盘避让，小屏、横屏和放大文字下可滚动到操作按钮。

## 协议边界

| 所属 | Host / Method / Path | 鉴权、重试与边界 |
| --- | --- | --- |
| 官方网页 | `passport.bilibili.com` HTTPS `/login` | 网站负责密码、短信、极验及额外认证；表单 POST 不由 bili_api 实现或自动重放 |
| 应用账号校验 | `api.bilibili.com` GET `/x/web-interface/nav` | 隔离 Web Cookie；无签名、JSON、无分页；复用有界读重试和 cancellation；有效账号且安全落盘后才启用会话 |
| 原生扫码 | `passport.bilibili.com` GET `/x/passport-login/web/qrcode/generate`、`/poll` | 保留原实现，共用安全提交；取消、过期和迟到结果受 generation 约束 |

不增加 App／TV token，不把 Cookie 写入普通 JSON、日志、测试 fixture 或设置导出。测试中的会话均为假的 fixture 值。

## 参考来源

- bili-kernel 提交 `e26f6dbd071e20d4220806fcff7bd675f3c29fc5`：[BiliApis](../../../bili-kernel/src/BiliKernel.Abstractions/Bili/BiliApis.cs) 有密码公钥和 App OAuth 常量，没有完整密码／短信客户端调用；[TVAuthorizeClient](../../../bili-kernel/src/Authorizers/Authorizers.Tv/Core/TvAuthorizeClient.cs) 提供 TV 扫码实现。
- biliuwp-lite 提交 `baf7e7591e8dc2fe012cf1e7ba54a056dec7f3b0`：[AccountApi](../../../biliuwp-lite/src/BiliLite.UWP/Models/Requests/Api/AccountApi.cs)、[LoginVM](../../../biliuwp-lite/src/BiliLite.UWP/Modules/User/LoginVM.cs)、[LoginDialog](../../../biliuwp-lite/src/BiliLite.UWP/Controls/Dialogs/LoginDialog.xaml)、[bili_gt.html](../../../biliuwp-lite/src/BiliLite.UWP/Assets/GeeTest/bili_gt.html) 包含密码／短信／极验的 App 协议和交互。只读参考职责，不迁入 App token 链，不复制源码、22/33 图或 gt.js。
- dart_simple_live dev 提交 `bccd2ba2e77bc34b3e3a0897f1cb5e0b402afd2b`：[web_login_page.dart](https://github.com/xiaoyaocz/dart_simple_live/blob/bccd2ba2e77bc34b3e3a0897f1cb5e0b402afd2b/simple_live_app/lib/modules/mine/account/bilibili/web_login_page.dart)、[web_login_controller.dart](https://github.com/xiaoyaocz/dart_simple_live/blob/bccd2ba2e77bc34b3e3a0897f1cb5e0b402afd2b/simple_live_app/lib/modules/mine/account/bilibili/web_login_controller.dart)、[account_controller.dart](https://github.com/xiaoyaocz/dart_simple_live/blob/bccd2ba2e77bc34b3e3a0897f1cb5e0b402afd2b/simple_live_app/lib/modules/mine/account/account_controller.dart)。同样用 flutter_inappwebview 承载官网并读取 Cookie，但入口只对 Android/iOS 开放，桌面提供扫码／手动 Cookie。本工程独立编写适配和安全提交，不复制 GPL-3.0 源码，也不采用参考中的明文 Cookie 保存与日志。

## 原生依赖

固定 [flutter_inappwebview 6.2.0-beta.3](https://pub.dev/packages/flutter_inappwebview/versions/6.2.0-beta.3)，Apache-2.0。稳定版 6.1.5 的旧 ProGuard 配置无法通过本工程 AGP 9.1.0；[维护方 beta.3 更新记录](https://pub.dev/packages/flutter_inappwebview/versions/6.2.0-beta.3/changelog)包含 AGP 9 修正。实际解析版本提交到根锁文件。

- Android 使用系统 WebView，要求支持 `GET_COOKIE_INFO`，以读取完整 Cookie 元数据；不支持时提示更新系统 WebView 或改用扫码，不能凭空扩大 Cookie 作用域。
- iOS／macOS 使用 WKWebView；临时 Cookie 存储读取适配与未验收项见文末的 2026-10-28 修复记录。
- Windows 使用 WebView2 Runtime，缺失时显示安装／扫码提示。保留 Loader 是内嵌网页所需的原生加载依赖，不因把极验交给官网而消失。
- Windows 构建使用 NuGet；本机把官方 NuGet CLI 6.14.0 加入构建进程临时 PATH，没有修改全局 PATH。插件固定 WebView2 SDK `1.0.3650.58`、WIL `1.0.250325.1`、CppWinRT `2.0.250303.1` 和 nlohmann.json `3.12.0`。
- 工程显式安装插件导入的 WebView2Loader.dll，补齐此 beta 包遗漏的 bundled-libraries 声明。WebView2 Microsoft BSD 类许可、WIL／CppWinRT 的 MIT 和 WIL notices 从对应 NuGet 包随产物复制；nlohmann.json 的 MIT 来源见 [第三方声明](../../THIRD_PARTY_NOTICES.md)。它们位于 Windows 产物 `data/licenses/webview`，不能用插件 Apache-2.0 替代。
- 固定 Windows 平台包 `0.7.0-beta.3` 的 CookieManager 直接返回 CDP 的秒级 expires，应用适配器将它转换为毫秒；Android／WKWebView 保留原毫秒语义。升级插件时需要重新核对该边界，[平台测试](https://github.com/CKopoer/BiliSail/blob/aac870eeada22cd95ac9c3ab39fe78b2719ddf48/test/core/platform/passport_web_login_test.dart)覆盖两种单位、会话 Cookie 和元数据缺失。

## 验证

- [会话测试](https://github.com/CKopoer/BiliSail/blob/aac870eeada22cd95ac9c3ab39fe78b2719ddf48/test/features/auth/web_login_test.dart) 覆盖 Cookie 作用域与有效期、伪造／过期 attempt、迟到 nav、账号拒绝、安全存储部分写入、登出时落盘回滚，以及清理旧账号时取消后再登录。保留 [原扫码与恢复测试](../../test/features/auth/session_repository_test.dart)。
- Widget 测试验证网页登录结果进入安全提交、关闭后迟到结果被丢弃、查看短信后返回、失败提示保留，以及 `320×568` / `640×360`、两倍文字、0／220 像素键盘占位下按钮可滚动到达。它们不执行真实网页表单。
- `tool/check.ps1 -SkipPub` 通过：根应用 781 项、bili_api 249 项、bili_player 16 项、bili_danmaku 32 项，共 1078 项；四处格式检查和静态分析通过。最后增加超时后拒绝迟到 Cookie 的保护后，登录与平台相关 40 项测试及局部静态分析再次通过。总数包含工作区其他同期改动的测试。
- 使用工程字体／主题渲染查看 `320×568` 的入口与二维码、`640×360` 两倍文字横屏，关闭按钮可见，横屏内容可滚动；这属于 Widget 渲染，不替代设备验收。8 份修改文档的相对文件链接和 `git diff --check` 通过。
- `flutter build apk --release --target-platform android-arm64 --split-per-abi` 通过，`build/app/outputs/flutter-apk/app-arm64-v8a-release.apk` 为 77,858,620 字节；ZIP 的 native library 目录仅含 arm64-v8a。保留现有 CupertinoIcons 字体提示，不影响本次构建成功。
- Windows x64 Release 通过。默认 EXE 被正在运行的应用占用，未关闭它；临时 CMake runtime/install 路径将新产物置于 `build/qa/auth-windows-release`，随后恢复默认生成配置。该目录核对 EXE、网页插件、WebView2Loader、Flutter／Dart 产物、资产与五份原生许可齐全。Flutter 成功消息仍显示默认路径，实际新产物以独立目录为准。上游 CMake 警告仍存在，构建成功不代表网页／验证码已实测。
- 本机没有连接 Android 设备。真实扫码／密码／短信登录、Windows 官方网页与验证码交互、Android 真机软键盘／WebView／安全存储、macOS 构建和运行均未验收。官网为具体账号展示何种额外验证，由网站行为决定，不能由 fixture 或构建成功推断。

## 2026-10-07 Windows 登录窗口初始化修复

- 用户报告开发版点击密码／短信登录立即显示“无法打开网页登录”。此提示来自 `_initialize` 的异常分支，发生于网页创建前，不是密码、短信或官网验证码拒绝。现场确认开发版进程以管理员权限运行；用户关闭并用普通权限启动同一产物后，确认可以打开。普通权限原生复现也能打开和关闭重开。当前已确认提权启动与故障的关系，原异常被吞掉，没有取得该次 WebView2 的 HRESULT，因此不把具体目录拒绝码写成现场事实。
- WebView2 的浏览器可能降权运行；管理员／系统临时路径、跨账号权限可使环境创建失败。维护方相关问题见 [WebView2 #932](https://github.com/MicrosoftEdge/WebView2Feedback/issues/932) 和 [#3128](https://github.com/MicrosoftEdge/WebView2Feedback/issues/3128)。应用选择 [自定义用户数据目录](https://inappwebview.dev/docs/webview/in-app-webview/)，改用 `getApplicationSupportDirectory()` 下每次登录独立创建的 `passport-webview/login-*`，不再共用固定 TEMP 配置目录。此改动避免继承启动器的管理员临时路径和多实例配置冲突，不代表所有提权／跨账号启动均受 WebView2 支持；初始化失败的提示补充普通权限重启的处理方式。
- 同时修复确定的环境绑定缺陷：`CookieManager.instance(webViewEnvironment: ...)` 与网页登录窗口使用同一环境，避免插件另外创建默认环境并写入 EXE 所在目录。该参数要求见 [维护方 CookieManager 文档](https://inappwebview.dev/docs/cookie-manager/)。仍通过当前 WebView controller 读取隐私模式 Cookie，不注入主会话。
- [Windows 环境所有者](https://github.com/CKopoer/BiliSail/blob/aac870eeada22cd95ac9c3ab39fe78b2719ddf48/lib/core/platform/passport_webview_environment.dart) 独立分配配置目录；创建失败时仅清理本次目录，关闭后先移除原生视图，再释放环境并有界重试清理目录。没有关闭沙盒、修改系统／其他应用目录权限或迁移既有用户数据。隐私模式与安全账号提交规则保留。
- [环境回归测试](https://github.com/CKopoer/BiliSail/blob/aac870eeada22cd95ac9c3ab39fe78b2719ddf48/test/core/platform/passport_webview_environment_test.dart) 覆盖多次登录目录隔离、重复释放、初始化失败清理／异常保留及关闭失败清理。[Windows 原生测试](https://github.com/CKopoer/BiliSail/blob/aac870eeada22cd95ac9c3ab39fe78b2719ddf48/integration_test/windows_passport_web_login_test.dart) 验证真实 WebView2 隐私 Cookie 的写读与新配置隔离、官网登录窗口关闭重开和配置目录释放；测试 Cookie 是本地无鉴权的假值，不提交密码、发送短信或执行真实账号登录。
- 修复后 `tool/check.ps1 -SkipPub` 通过：根应用 965 项、bili_api 282 项、bili_player 22 项、bili_danmaku 32 项，共 1301 项；根应用与三个包的格式／静态分析全部通过。数量包含工作区其他同期改动。登录相关 28 项局部测试、普通权限下 2 项 Windows 原生测试、本文相对文件链接检查通过。Android／macOS 设备和真实密码／短信账号提交仍需独立验收。
- Windows x64 Release 构建通过，独立产物为 `build/qa/passport-windows-release`。已核对 EXE、Flutter／Dart 运行文件、资产、网页登录插件、WebView2Loader 和五份原生许可；没有覆盖运行中的默认 Release，构建后恢复默认 CMake 输出／安装配置。Flutter 的成功消息仍显示默认路径，以此独立目录为准。保留上游 WebView 插件的 CMake 开发警告。
- 用户随后使用上述修复版以管理员权限启动，确认“管理员权限下也可以打开”。本机普通权限原生测试与用户管理员权限复验均已通过，原登录窗口无法打开的问题已解决；此确认仅覆盖窗口打开，不推导为真实密码／短信账号提交或所有跨账号提权场景完成验收。

## 2026-10-07 登录成功后页面加载失败修复

- 用户报告密码／短信验证成功后显示“登录页面加载失败，请检查网络后重试”。已确认原代码对所有主 frame `onReceivedError` 直接设置终止错误，随后停止 Cookie 读取并移除原生视图；因此成功登录后的跳转一旦报告错误，已生成的会话也不能交给应用验证。没有采集用户该次原生错误码，不把具体跳转地址或取消码写成现场实测事实。
- 固定 Windows 插件把 WebView2 非成功导航映射到该回调，其中操作取消映射为 `WebResourceErrorType.CANCELLED`；[Microsoft 的导航完成文档](https://learn.microsoft.com/en-us/microsoft-edge/webview2/reference/win32/icorewebview2navigationcompletedeventargs?view=webview2-1.0.4022.49)说明提前跳转、应用取消也能产生非成功导航，必须结合错误类型判断。现在取消导航只检查 Cookie，不显示加载失败；验证码等子 frame 错误继续不影响主登录流程。
- 主 frame 跳转决策、开始／完成、访问历史变化和加载错误均触发 Cookie 检查。并发检查共用正在执行的 Future；真正的加载失败先等该检查完成，有 SESSDATA 时返回会话，没有时显示可重试提示。提示覆盖网页但保留同一 WebView、平台 delegate、controller 和隐私配置，2 秒轮询继续接收稍晚生成的 Cookie；新导航代次使旧错误处理结果失效。
- “重新打开登录页”仍使用当前隐私视图，但只对初始官网登录地址发起显式 GET，避免 reload 重放密码／短信表单 POST。窗口被 pop 后立即拒绝结果，不等关闭动画结束；网页总时限仍为 10 分钟，单次原生 Cookie 读取增加 10 秒 deadline，超时／关闭后的迟到结果被丢弃。
- 取得 Cookie 只完成平台交接，仍由既有 SessionRepository 校验 Cookie 作用域／有效期、调用隔离 nav 校验账号、写入系统安全存储后升级会话；没有放宽页面 HTTPS／域限制，也没有新增官网登录表单协议。
- [导航回归测试](https://github.com/CKopoer/BiliSail/blob/aac870eeada22cd95ac9c3ab39fe78b2719ddf48/test/core/platform/passport_web_login_navigation_test.dart)覆盖取消后成功、已生成 Cookie 的失败跳转、等待并发读取、错误覆盖层下的迟到 Cookie、WebView／平台实例保留、新导航隔离、子 frame 错误、GET 重试、关闭动画竞态、总超时及原生读取 deadline。使用假的 Cookie 和平台回调，不提交真实账号表单；真实密码／短信提交、Android／macOS 设备回归仍需独立验收。
- 最终应用代码运行 `tool/check.ps1 -SkipPub` 通过：根应用 980 项、bili_api 282 项、bili_player 22 项、bili_danmaku 32 项，共 1316 项，四处格式和静态分析通过。随后补充“跳转目标尚未加载即提取 Cookie”的测试，最终 11 项导航回归及局部静态分析通过；本文相对文件链接和 `git diff --check` 通过。最终代码另通过 2 项 Windows 原生测试，覆盖真实 WebView2 Cookie 读写／隔离、官网登录窗口打开／重开和环境清理，不等同于真实账号登录后跳转验收。
- Windows x64 Release 构建通过，产物为 `build/windows/x64/runner/Release/bilisail.exe`；同目录的 Flutter／Dart 运行文件、资产、网页登录插件、WebView2Loader 和五份原生许可已核对齐全。保留上游 WebView 插件的 CMake `CMP0175` 开发警告，构建退出码为 0。运行和分发须保留完整 Release 目录。

## 2026-10-28 iPhone 网页已登录但应用仍未登录

用户报告 iPhone 在官网完成密码／短信登录后，网页登录窗口不自动关闭，手动关闭后应用仍为游客；另用其他设备扫码可以登录。本次未取得设备日志，不把现场具体 Cookie 值或网页跳转地址作为已确认事实。

当前锁定的 Apple 平台插件 `1.2.0-beta.3` 存在明确的存储错配：iOS／macOS 的 `InAppWebView.swift` 在 `incognito=true` 时为视图创建 `WKWebsiteDataStore.nonPersistent()`；`MyCookieManager.swift` 却固定读取 `WKWebsiteDataStore.default().httpCookieStore`。Dart 的 `getCookies(webViewController: ...)` 在这两个平台没有把 controller 传给原生 Cookie 接口。因此原有两秒轮询即使传入当前 controller，也读不到临时视图中的 SESSDATA，无法返回网页登录结果。网页显示已登录只说明网页自己的存储有效，手动关闭仍按取消处理。Apple 对 [websiteDataStore](https://developer.apple.com/documentation/webkit/wkwebviewconfiguration/websitedatastore) 的说明也将 Cookie 所属绑定到视图配置的存储。

- 新增共享 [Apple 原生适配](https://github.com/CKopoer/BiliSail/blob/71ec0b6d8e3e1841000b673f9842556492514c89/apple/PassportWebCookies.swift)和 [Dart Cookie 读取器](https://github.com/CKopoer/BiliSail/blob/aac870eeada22cd95ac9c3ab39fe78b2719ddf48/lib/core/platform/passport_web_cookies.dart)，iOS／macOS 都从当前登录 WKWebView 的 `configuration.websiteDataStore.httpCookieStore` 读取，包括 HttpOnly Cookie。继续使用临时存储，未启用默认存储、Cookie 同步或 JavaScript `document.cookie` 回退，也不修改 Pub 缓存或升级依赖。
- 插件未公开按 ID 获取 WKWebView 的接口，适配器在系统默认 UA 后追加每次登录独立的随机标记，通过 `customUserAgent` 只匹配当前已挂载的原生视图；该标记不是凭据，会出现在 UA。未使用插件的 `applicationNameForUserAgent`：它只在系统默认应用名非空时追加，而 [WebKit 的 macOS 默认值为空](https://github.com/WebKit/WebKit/blob/main/Source/WebKit/UIProcess/API/Cocoa/WKWebViewConfiguration.mm)，会导致 macOS 标记丢失。系统 UA 获取期限为 10 秒，失败时关闭本次初始化；找不到视图时等待下一轮，重名或持久化视图直接拒绝，不读取其他窗口或默认存储。iOS 在隐式 engine 注册回调绑定 channel，macOS 绑定现有 engine，两个 Xcode 工程引用同一份 Swift 源码。
- 原生只回传适用于 API 根地址的有效 Cookie，保留 domain/path/secure/HttpOnly/session/毫秒有效期，最多 128 项。Dart 严格检查元数据；原有 10 秒读取期限、10 分钟总期限、后台暂停／返回继续、关闭取消和迟到结果隔离继续适用。取得 Cookie 后自动关闭网页，再沿用 SessionRepository 的 nav 验证和系统安全保存，不要求 App token。
- 复查锁定插件的其他平台：Windows 原生按传入的 `webViewId` 调用当前 WebView2 的 `Network.getCookies`，且应用已传入同一 environment；Android WebView 和 `CookieManagerCompat.getCookieInfo` 使用同一系统 CookieManager，继续要求 `GET_COOKIE_INFO`。未发现这两者有 Apple 式的默认／临时存储错配。Linux 仍隐藏网页登录入口，仅提供扫码；本次没有扩展其 WebView 能力。这些为源码结论，不替代各端真实官网提交验收。

[读取器测试](https://github.com/CKopoer/BiliSail/blob/aac870eeada22cd95ac9c3ab39fe78b2719ddf48/test/core/platform/passport_web_cookies_test.dart)覆盖 Apple channel、独立标记、元数据、空视图、原生错误和超量拒绝；[窗口回归](https://github.com/CKopoer/BiliSail/blob/aac870eeada22cd95ac9c3ab39fe78b2719ddf48/test/core/platform/passport_web_login_navigation_test.dart)增加 iOS／macOS 临时存储成功后自动关闭、毫秒时间戳及关闭后的迟到结果。[共享原生 XCTest](https://github.com/CKopoer/BiliSail/blob/71ec0b6d8e3e1841000b673f9842556492514c89/apple/PassportWebCookiesTests.swift)接入两个 RunnerTests target，使用假会话在非持久化 WKWebView 中验证 HttpOnly、视图隔离、作用域和拒绝持久化存储。

最终登录相关 62 项定向测试及四个相关 Dart 文件的静态分析通过。根检查按 `-Stage Lint -SkipPub` 和 `-Stage RootTests -SkipPub` 收尾：全仓格式、静态分析、打包边界检查通过，根应用 3266 项离线测试通过，13 项 Windows 符号链接用例按环境条件跳过；日志分别为 `build/passport-web-login-lint.log` 与 `build/passport-web-login-root-tests.log`。四个包在本轮完整 `tool/check.ps1 -SkipPub` 中通过 bili_api 492、bili_player 83、bili_danmaku 116、bili_mux 5 项测试；未配置 `BILI_MUX_LIBRARY` 的 10 项 mux 原生用例跳过，不计为原生通过。测试总数包含同期其他任务的改动，不代表本次新增数量。文档相对链接、共享 Swift 源码引用、Xcode 对象标识唯一性和 `git diff --check` 通过；五份锁文件未修改。

本机为 Windows，未执行 iOS／macOS 构建、上述 XCTest 或 iPhone 真实密码／短信登录。仍需 Xcode 主机构建与原生测试，以及设备上确认自动关闭、账号状态、重启恢复、切换短信应用和取消重开；用户已确认的扫码成功不推导为网页登录修复已实机通过。

## 2026-11-08 Windows 网页无法点击

在真实 WebView2 中用本地无账号按钮复现：网页单独显示可点击，放入 `showAppDialog` 和应用的 `AppInputHost` 后只收到 `mousedown`，没有 `mouseup`／`click`。焦点事件显示点击使 Flutter view 失焦并进入 `inactive`，同时 `document.hasFocus()` 为真。原因是网页正常取得原生焦点后，输入宿主的失焦清理调用 `GestureBinding.cancelPointer`，中断了插件继续转发鼠标抬起的路径；没有发现网页刷新调用主窗口 `activate` 的证据。[WebView2 合成控制器契约](https://learn.microsoft.com/en-us/microsoft-edge/webview2/reference/win32/icorewebview2compositioncontroller)也分别规定了宿主的指针转发与焦点管理职责。

- [输入宿主](../../lib/core/presentation/app_input_host.dart)新增显式 `NativeInputRegion`，只保留从原生区域开始的鼠标序列，让原生控件处理焦点交接。普通 Flutter 控件仍在失焦／停用时取消；快捷键、按键状态和侧键状态仍按原规则清理。隐藏、暂停、设备移除、区域卸载或宿主释放会清理保留的鼠标序列。
- [登录窗口](https://github.com/CKopoer/BiliSail/blob/aac870eeada22cd95ac9c3ab39fe78b2719ddf48/lib/core/platform/passport_web_login.dart)只给 WebView 加此区域，不覆盖标题栏与关闭按钮。Windows 的可见 `inactive` 状态继续提取登录 Cookie，避免修好点击后仍因原生焦点导致轮询停止；隐藏／暂停／销毁继续停止读取，迟到结果仍被拒绝。其他平台的 Cookie 生命周期规则不变。
- [输入回归](../../test/core/presentation/app_input_host_test.dart)覆盖 view 失焦和 `inactive` 后仍收到 Up、主应用快捷键继续停用、隐藏后取消；原有普通按钮丢失 Up、跨窗口和输入法回归继续执行。[导航回归](https://github.com/CKopoer/BiliSail/blob/aac870eeada22cd95ac9c3ab39fe78b2719ddf48/test/core/platform/passport_web_login_navigation_test.dart)验证实际登录 WebView 处于保护区域，以及 Windows `inactive` 时继续轮询并完成交接。
- [Windows 原生测试](https://github.com/CKopoer/BiliSail/blob/aac870eeada22cd95ac9c3ab39fe78b2719ddf48/integration_test/windows_passport_web_login_test.dart)使用真实隐私 WebView2、本地按钮与输入框，经过相同输入宿主和 Material 弹窗验证鼠标点击、编辑焦点及重新加载后的交互；保留隐私 Cookie 隔离、官网登录窗口打开／重开和配置目录释放测试。使用测试指针驱动插件转发，不输入真实密码或发送短信，不等同于真实账号、验证码和系统中文输入法验收。

本次五个 Dart 文件的格式与专项静态分析、文档相对链接和 `git diff --check` 通过。隔离副本以 `72f7ce25` 加本次五个代码／测试文件执行根应用离线回归，4729 项通过、13 项 Windows 符号链接用例因权限跳过。原工作区四个包分别通过 bili_api 719、bili_player 350、bili_danmaku 161、bili_mux 5 项；未配置 `BILI_MUX_LIBRARY` 的 10 项 mux 原生用例跳过。根全量检查在同期 `windows_fvp_seek_synchronization_test.dart` 格式问题处停止，另行分析有 10 项同期播放器 lint，原目录根测试被其他运行实例占用的 `sqlite3.dll` 阻塞；这些无关修改未纳入本提交。

Windows Debug 原生构建成功，隐私 Cookie 隔离、官网登录窗口打开／重开和目录释放两项通过。最终交互专项 1 项通过，覆盖 DOM 按钮点击、编辑元素及重新加载；移除了受同机其他窗口激活影响的 `document.hasFocus()` 断言。Android、iOS、macOS 设备和真实账号／验证码流程未测；按用户要求不扩大验证范围。
