# 播放页与评论交互

## 评论区开放状态与精选提示

视频页复用 `GET https://api.bilibili.com/x/v2/reply/wbi/main`，使用 Web 可选 Cookie、WBI 签名和 JSON 响应。最热、最新分别传 `mode=3/2`，后续页沿用 `pagination_str` 游标。共享评论区的页码接口和楼中楼也读取返回的控制字段，不额外请求权限，不试发评论。

- 关闭码 `12002`、`12061` 和 `12052` 显示“评论区已关闭”，清空旧列表和楼中楼，保留刷新。网络、登录、风控和其他错误沿用原有处理。
- `config.read_only` 或 `control.input_disable` 为真时可以阅读已有评论和回复，隐藏输入和回复入口，控制器在上传图片和发送前拦截。没有可用提示时显示只读说明。
- `control.web_selection` 为真时主列表标为“精选评论”。允许输入时保留发送入口，说明公开可见的条件。主评论和回复分别读取 `root_input_text`、`child_input_text`。只有文字提示的关注、等级等条件仅作说明，不据此禁止发送。通用的 `answer_guide_text` 和评论数量不参与权限判断。
- 分页和楼中楼缺少控制字段时沿用主列表规则。刷新或换排序后以新首屏为准，旧评论总数不带入新列表。评论区状态不写入设置。

对照[官方网页评论组件](https://s1.hdslb.com/bfs/seed/jinkela/commentpc/bili-comments.js) `d57245cbce` 的关闭码、精选标题和输入禁用逻辑，以及[评论列表](https://incredibleworld.github.io/bilibili-API-collect/docs/comment/list.html)和[写入错误码](https://github.com/bilibili-plugins/bilibili-api-collect/blob/master/docs/comment/action.md)。游客通过项目 WBI 客户端只读核对[测试视频](https://www.bilibili.com/video/BV1cb326FEGH/)，返回空列表和 `web_selection=true`，只读与禁用输入均为假，主评论和回复均提示精选后对所有人可见。普通视频 `av170001` 返回 20 条评论，未启用精选。两个样本都有答题转正引导。

离线定向回归通过协议包 125 项和应用 502 项，覆盖关闭、只读、精选、仅提示条件、普通空列表、刷新、分页、楼中楼和迟到响应。发送结果用模拟请求验证。未执行真实账号写入、应用构建或实机验收。

## 楼中楼排序

每次从评论区打开楼中楼时，标题右侧显示“最热｜最早”，默认选中“最早”，从第一条回复开始阅读。点击“最早”切换为“最新”，再点“最新”切回“最早”。选中“最热”后，时间按钮恢复为“最早”。普通主评论仍提供“最热｜最新”。

切换时只取消和重载当前楼的回复，返回楼顶，保留主评论排序、阅读位置、正在回复的对象和草稿。消息定位先突出目标回复，沿原页码向后读，点选“最早”时退出定位并从第一页开始。排序仅在本次详情中生效，无设置迁移。

只读对照[官方 Android 客户端](https://dl.hdslb.com/mobile/latest/android64/iBiliPlayer-bili.apk) 9.24.0 的 `DetailListReducer.handleSwitchSortMode`、`SortMode` 和排序文案，以及 [PiliPlus 2.2.1 的楼中楼控制器](https://github.com/bggRGjQaUbCoE/PiliPlus/blob/72422c23d816e7d0b227f43f8917b04a1e2c2dd2/lib/pages/video/reply_reply/controller.dart)、`lib/pages/common/reply/reply_controller.dart`、`lib/utils/storage_pref.dart` 和 `lib/grpc/reply.dart`。参考独立选择排序与切换后重置分页的行为。沿用本项目 Web 会话独立实现，无参考源码、资源或依赖引入。

此前核对本机 PiliPlus 2.2.1（`217fb54f`）的 `Pref.reply2SortType` 和 `ReplyGrpc.detailList`，其楼中楼偏好默认按时间排序。

此前游客只读核对公开视频 `av170001` 的根评论 `669376635`，样本有 572 条回复。

- “最热”从 `/x/v2/reply/detail?mode=3` 的 `data.root.replies` 读取服务端排名。下一次请求将 `cursor.pagination_reply.next_offset` 原样放入 `pagination_str` 的 `offset`，按 `cursor.is_end` 停止。
- “最早”使用 `/x/v2/reply/reply`，从 `pn=1` 开始递增页码，保留接口返回顺序。若还有后续页，发送成功时只更新回复数和预览，详情列表随分页读取新回复，避免新回复排在尚未加载的旧回复前面。已读到末页时直接追加。
- “最新”使用同一接口。该接口加 `sort` 或 `mode` 后样本首屏顺序不变，详情接口的 `mode=2` 也是旧回复在前。按预览回复数直接读取末页（本例第 29 页），如首屏 `page.count` 对应的末页不同则校正一次。每页反转，随后向前翻页，无须遍历中间页。

此前使用项目的 Dart 客户端连续读取上述样本，“最热”返回 20、20 条，“最新”返回 12、20 条，各自跨页无重复，“最新”的时间顺序从新到旧。离线定向回归通过 API 153 项、应用 368 项，覆盖过期回复数、游标、切换时的迟到响应、失败重试、消息定位、输入与播放页滚动恢复。用项目字体检查浅色、深色和 320 像素宽双倍字号的 Flutter 离线渲染。未做登录账号或设备验收。

此前时间排序切换的离线定向测试通过应用 347 项、API 75 项。使用三页模拟响应核对正序和倒序的请求页码与页内顺序，覆盖连续点击、旧分页响应、发送后列表顺序、定位退出、草稿和滚动恢复。

默认改为“最早”后，126 项应用定向测试通过，覆盖首次打开和重新打开、切换排序、分页、回复草稿、消息定位和滚动恢复。在 Flutter 测试设备上使用模拟数据，热重启前后均确认切换到“最新”再退出，重新打开楼中楼时恢复“最早”。未构建安装包，未做实机或在线验收。

## 置顶与 UP 主评论标记（2026-11-10）

共享评论区新增四类标记：作者名旁显示主题色 `UP` 徽标和描边“置顶”徽标，正文下方显示“UP 主觉得很赞”“UP 主回复过”。沿用应用浅深色主题、评论徽章字体及小圆角，空间不足时换行并跟随文字缩放。视频、影视和动态评论的主评论、楼中楼预览及完整回复共用实现，保留作者主页、正文链接、文字选择、详情返回和列表滚动行为。

协议沿用现有 Web 评论端点：首屏从 `top_replies`、`upper.top` 和 `top.admin/upper/vote` 识别置顶条目，优先处理置顶副本后按评论 ID 去重；后续分页和楼中楼不重复插入这些条目。单条响应的 `reply_control.is_up_top=true` 同样保留置顶语义。`upper.mid` 与评论作者 UID 按十进制字符串精确比较，身份传递到内嵌回复；`up_action.like/reply` 分别提供 UP 主点赞／回复状态。缺少有效身份或布尔值时不猜测标记，子回复不继承父评论的置顶和互动状态。点赞和加载回复的不可变复制保留全部标记；未新增网络请求、设置或持久化。

只读参考 PiliPlus 提交 `4fce4bb5a35c425aee759ef9263352316a29e355` 的[评论组件](../../../PiliPlus/lib/pages/video/reply/widgets/reply_item_grpc.dart)、[Web 评论模型](../../../PiliPlus/lib/models_new/reply/reply.dart)、[UP 互动字段](../../../PiliPlus/lib/models_new/reply/up_action.dart)和[置顶结构](../../../PiliPlus/lib/models_new/reply/top.dart)。借鉴置顶、UP 身份、互动与回复提示的职责及协议字段，自行编写 Dart／Flutter，不复制 GPLv3 应用源码、样式或资源，不修改相邻仓库。已核对其 overrides 和锁文件，本次不采用其 gRPC 或媒体依赖，沿用本项目 Web Cookie 边界及[许可约定](../references.md#4-许可与来源记录)。

定向验证：API 评论、游标、发送等 58 项回归和新增标记组件 7 项通过，覆盖置顶来源／去重／后续分页、长 UID 与嵌套身份、缺失及畸形字段、仓储映射与复制保留、浅深色／双倍文字，以及视频／动态楼中楼展开和返回。

`tool/check.ps1 -SkipPub` 最终完整通过：根应用 4,980 项，`bili_api` 835 项、`bili_player` 367 项、`bili_danmaku` 161 项、`bili_mux` 5 项，共 6,348 项；格式、全仓静态分析和打包边界检查通过。根应用 13 项按既有条件跳过，mux 的 10 项原生用例因未配置 `BILI_MUX_LIBRARY` 跳过，不能记作原生封装通过。完整日志位于 `build/validation/comment-markers-2026-11-10/check-final.log`。本节相对链接与提交差异检查通过；保留全部同期动态发布／话题页改动，本次仅提交评论标记相关文件和 API 差异块。

按用户要求不构建、不安装；Windows、Android、macOS 等平台的实机显示由用户后续验证。未发现可连接的 Dart／DTD 调试进程，已尝试热重载但无法执行，不启动额外应用构建。

### 名称、UP 徽标与冒号的顺序修正

同日按用户截图反馈，对照上述 PiliPlus 楼中楼组件的相对顺序，将回复预览调整为“名称 UP：”。用户名继续跳转主页，UP 徽标与其后的冒号组成同一组，换行时不拆散；冒号保留昵称原有颜色。主评论和完整回复的 UP 徽标继续位于名称之后。

评论定向回归 70 项通过，颜色保留补充后标记专项 7 项再次通过；覆盖名称／徽标／冒号的实际位置、昵称颜色、主页点击、详情返回及浅深色／双倍文字。修改文件静态分析、格式和差异检查通过。根检查脚本的全仓分析在同期首页的 3 个未使用导入处停止；独立执行根测试得到 4,977 项通过、13 项条件跳过，话题页／话题发布的 4 项旧入口查找用例失败（`ChoiceChip` 排序、`topic-favorite` 和“参与话题”），均位于同期修改的动态测试中。四个包共 1,368 项通过，mux 原生 10 项仍因未配置库跳过。本轮日志位于 `build/validation/comment-up-order-2026-11-10/`，保留全部同期动态／首页改动，只提交评论顺序与对应测试、记录。未构建或进行实机验收；无可连接调试进程，热重载无法执行。

## 评论文字样式与详情返回（2026-11-09）

共享评论补齐详情标题、输入与发布、链接、查看回复、徽章及列表提示的官方客户端样式，已一致的正文、作者、时间、操作和排序基础参数保持原样。新增传递 `member.vip.nickname_color`，主评论与回复按服务端有效 RGB 显示昵称色，并在点赞、回复复制后保留；异常或缺失颜色回退普通作者色。未新增请求或存储。

楼中楼详情移除右上角冗余叉号，保留左侧“返回评论”及原有滚动恢复、返回优先级。具体数值、来源与验证见[官方客户端文字排版对齐](official-client-typography-2026-11-09.md#评论各部分样式与详情返回)。

## 评论 GIF 与按需查看原图（2026-11-08）

游客只读检查用户提供的 [BV1t8nv6wEjc](https://www.bilibili.com/video/BV1t8nv6wEjc)：WBI 主评论返回的 GIF 为 400×225、5,186,335 字节，HTTP 200。原评论缩略图规则跳过 GIF，因而直接下载原图，被共享图片缓存的 4 MiB 单图上限拒绝；`cacheWidth/cacheHeight` 只缩小解码像素，不能减少传输大小。点击后的独立原图仓储允许最多 32 MiB，因此能够显示。这是两条加载路径的额度差异，并非 Flutter 不支持 GIF。

[共享评论正文](../../lib/shared/ui/comment_rich_content.dart)现在显式启用 GIF CDN 缩放，沿用 `@264w_1280h_0e.webp` 的等比缩略图规则，不添加选取单帧的参数。同一示例返回 HTTP 200、264×149、1,425,582 字节，WebP 容器包含 121 个动画帧。缓存的 4 MiB 上限保持不变；签名地址、已有 CDN 变换和其他域名不被改写，其他图片调用点默认仍保留原有 GIF 行为。

按用户追加要求，共享预览改为先加载最大边 1280 像素的 CDN 预览，点击“查看原图”才请求原地址；原图下载及失败时保留已显示的预览，切图重新从预览开始。详情见[共享图片预览记录](feed-scroll-image-cache.md#2026-11-08先预览再查看原图)。

GIF 缩略图回归使用独立生成的两帧动态 WebP，验证实际像素由红变蓝、超过 4 MiB 的原图不会被评论缩略图请求，以及点击预览后仍需明确点击才请求原图；修复前无法得到评论图片帧，修复后通过。评论、图片预览控制器与组件、动态、私信、空间和桌面播放窗口的定向回归共 80 项通过。

`tool/check.ps1 -SkipPub` 分阶段执行：`Lint` 通过格式、全仓静态分析和打包边界检查；`PackageTests` 通过 API 718、player 292、danmaku 161、mux 5 项，共 1,176 项。`RootTests` 通过 4,691 项、失败 1 项：同期修改中的 `test/features/live/live_chat_bubble_test.dart` 的 `medals and levels wrap on narrow screens with large text` 未找到预期的长粉丝牌名称，与本次图片路径无关，未修改该文件。根应用 13 项 Windows 符号链接用例因权限不足跳过；mux 的 10 项实际原生用例因未配置 `BILI_MUX_LIBRARY` 跳过。全量检查基于包含同期修改的共享工作区，不记为全量通过。日志位于本机忽略目录 `build/comment-gif-investigation/` 的 `lint.log`、`root-tests.log`、`package-tests.log` 和 `regression-final.log`；文档本地链接与本次 `git diff --check` 通过。

按用户要求不构建、不进行实机测试；未发现可连接的 Flutter/DTD 调试进程，因此未热重载。在线证据仅来自公开 API/CDN 只读请求，没有使用账号凭据或执行评论等账号写入。

## 滚动到底部自动加载（2026-11-06）

[共用评论面板](../../lib/shared/ui/comments_panel.dart)的主评论和楼中楼在距列表底部不超过 240 逻辑像素时自动请求下一页，覆盖视频、影视和动态入口。首屏或新一页不足以填满视口、窗口放大后露出底部时也继续补页；保留原来的“加载更多”按钮和加载提示。触摸、滚轮与嵌套播放器布局沿用现有滚动控制器，返回主评论仍恢复原位置。

滚动／尺寸通知合并为一次帧后检查，再读取当前目标、账号与详情分支的状态。隐藏页面、进行中的分页或账号写入不触发额外读取；写入结束后重新检查，不为 busy 更新重建整个列表。主评论和回复分别记录读取失败状态，失败后显示“重试加载”，等待显式重试，发送成功提示不会被当作分页失败。楼中楼与主评论都在空页、重复页没有新增条目或达到 500 条上限时停止，继续使用原有游标、取消、账号 epoch 和请求代次隔离。

[自动分页测试](../../test/shared/ui/comments_auto_pagination_test.dart)覆盖视频／动态主评论与回复、触底单次请求、游标传递、在途去重、短页补齐、结束停止、失败重试、隐藏后恢复、窗口放大、回复重复页和关闭详情时的迟到响应。[播放页滚动测试](../../test/shared/ui/playback_comments_scroll_test.dart)补充真实视频／影视嵌套布局自动翻页；与原评论、详情返回和消息回复回归合计 85 项通过。原服务端编辑测试改为显式刷新，因为短列表现在可能已自动读到末页。

`tool/check.ps1 -SkipPub` 完整通过：打包边界、格式和静态分析通过，根应用 4,369、API 652、player 148、danmaku 161、mux 5 项，共 5,335 项测试通过；13 项 Windows 符号链接用例因权限不足、10 项 mux 原生用例因未配置 `BILI_MUX_LIBRARY` 跳过。日志为本机忽略文件 `build/comments-auto-check-2026-11-06.log` 和 `build/comments-auto-regression-2026-11-06.log`。

使用 `flutter --show-test-device run -d flutter-tester --debug --no-pub` 运行离线评论样例，热重载成功；主评论与回复均自动读取第 1–3 页并在末页停止，运行错误查询为空。文档本地链接和 `git diff --check` 通过。此验证为无原生窗口的 Flutter test device；未构建安装包或进行 Windows／Android／macOS 实机触摸、滚轮及真实账号验收，没有发起账号写入。

## 组件重建与生命周期（2026-10-30）

共用评论区已复用未变化行、将 busy/loading 更新限制到操作控件，并在关闭／刷新楼中楼时取消读取和释放详情数据。逐组件分析、结构计数前后对照及验证边界见[评论区性能记录](comments-performance-2026-10-30.md)。

## 桌面评论回车换行（2026-10-27）

共用评论输入框收起时使用 `maxLines=1`，未显式设置输入类型和动作，导致首次原生输入连接被配置为单行文本与 `TextInputAction.done`；回车因此可能结束编辑，失焦后评论框随之收起。现在 [CommentsPanel](../../lib/shared/ui/comments_panel.dart) 始终显式使用 `TextInputType.multiline` 和 `TextInputAction.newline`，显示行数仍按焦点展开／收起。视频、影视和动态共用该修复，评论和楼中楼回复均保留换行与焦点；发布继续由按钮显式触发。

[评论回归测试](../../test/features/video/video_comments_controller_test.dart) 新增 Windows／macOS／Linux 平台配置下的主评论和楼中楼回复共 6 项用例，检查首次连接的多行／换行配置、平台换行动作后的焦点和展开状态、不自动发送，以及收起再进入后的配置与草稿保留。修复前 6 项均因首次动作实际为 `done` 而失败，修复后评论定向测试共 40 项通过，日志为 `build/comment-enter-targeted.log`。

`tool/check.ps1 -SkipPub` 通过根应用与四个包的格式、静态分析和打包边界检查，首次启动根测试因其他 `flutter_tester` 进程占用 `build/native_assets/windows/sqlite3.dll` 而中止。保留该进程，待占用解除后分别通过 `-Stage RootTests` 和 `-Stage PackageTests`：根应用 2,998 项、API 478 项、player 83 项、danmaku 93 项、mux 5 项，共 3,657 项测试通过。根应用 13 项符号链接测试因 Windows 权限不足跳过，mux 10 项原生测试因未配置 `BILI_MUX_LIBRARY` 跳过。日志为 `build/comment-enter-check.log`、`build/comment-enter-root-check.log` 和 `build/comment-enter-package-check.log`；本次文档链接和 `git diff --check` 通过。检查基于包含同期修改的共同工作区。

当前无可连接的 Flutter 调试实例，热重载无法执行；本次未构建或完成 Windows／macOS／Linux 物理键盘及真实输入法验收，平台配置 Widget 测试不等于这些实机验证。

## 评论发送反馈与刷新可见性（2026-10-24）

用户反馈评论发布后本地可见，刷新后消失。经用户授权，使用现有 Release 的系统安全存储会话进行只读核验：在用户指定视频中，新版 `/x/v2/reply/wbi/main` 返回一条当前账号的评论，`state=17`、`invisible=false`；旧 `/x/v2/reply` 的最新列表前五页均未返回该条。游客读取该评论的楼中楼入口返回业务码 `12006`，同一视频正常公开评论的游客对照读取成功。这说明该评论已被服务端接收、当前未向游客公开；不把状态 17 进一步断言为永久删除、封禁或某种确定的审核结论。

此前发送代码丢弃 `reply.state`、`reply.invisible` 和 `success_toast`，把成功响应中的评论直接插入本地并固定提示“已发送”；刷新又使用不能返回上述本人条目的旧列表接口，造成前后表现不一致。本次调整：

- 视频（含使用视频评论身份的影视）主评论改用 Web Cookie 可选、WBI 签名的 GET `api.bilibili.com/x/v2/reply/wbi/main`。参数为 `oid`、`type=1`、`mode=3/2`（最热／最新）、`ps=20`、`plat=1`、`web_location=1315875` 和 `pagination_str={"offset":"…"}`，原样传递服务端 `cursor.pagination_reply.next_offset`，不从页码推算游标。沿用已有 WBI key 单飞、取消、deadline 与 session epoch；排序、刷新和账号变化重置游标。非视频身份和楼中楼保持已有端点。
- 首屏置顶与正文按评论 ID 去重，服务端总数取 `cursor.all_count`；读取不滤掉本人的非零状态评论。在线发现热门分页可以返回相同的 opaque offset 但提供不同条目，因此允许重复游标；若一页未增加任何新评论，则终止后续加载，继续保留 500 条上限。
- 协议模型保留原始状态、不可见标志和提交提示；Repository 映射为普通／受限／未知三种领域状态。非零状态或 `invisible=true` 显示“暂未公开”，发送反馈为“评论／回复已提交，暂未公开，请稍后查看”；普通状态优先显示服务端提交提示，缺少状态和提示时仅说明已提交、需要刷新确认。点赞和替换回复列表保留这些字段。
- 发送仍为单次 POST `/x/v2/reply/add`，正文、root/parent、Cookie/CSRF 和不确定写入保护保持既有规则。已被服务端接收的受限评论清空对应旧草稿，不自动重新发送；输入期间形成的新草稿继续保留。不通过本地持久缓存掩盖服务端后续删除或状态变化。

协议字段参考[评论分页调查](https://github.com/bilibili-plugins/bilibili-api-collect/blob/master/docs/comment/list.md)及本次实际 API 响应，独立实现 Dart 映射，没有复制第三方代码。新生产 API 的登录态只读复验中，最热和最新均返回该本人条目及状态 17，两种排序的第二页各返回 20 条、与首屏没有重复。未新增真实评论、点赞或删除操作，未输出或落盘凭据、账号身份及评论正文。

定向回归 42 项、`bili_api` 完整 434 项通过，覆盖 opaque 游标编码、置顶去重、空页／非法游标、重复游标下的有进展与无进展、刷新／排序重置、受限与未知发送反馈、单次写、草稿保护、刷新后的状态标签以及现有账号与详情导航隔离。其余包检查：`bili_player` 81、`bili_danmaku` 93、`bili_mux` 2 项通过；mux 的 10 项原生用例因未配置 `BILI_MUX_LIBRARY` 跳过。

首次根检查遇到同期播放器任务未完成的格式／语法修改；本次不修改该任务文件。该任务更新后重新运行 `tool/check.ps1 -SkipPub`：打包边界、根格式与根静态分析通过，根测试 2024 项通过、1 项失败。失败为同期修改的 `test/features/playback/playback_session_test.dart:1255` 中 `pause failure after successful audio decode cannot consume a backup`，预期原生打开一次、实际两次；未为消除此失败改动播放器。四个包另行完成上述格式、分析及测试。日志在本机忽略目录 `artifacts/comment-send-check.log`、`comment-send-analyze.log`、`comment-send-root-tests.log`、`comment-send-final-check.log`，定向与 API 日志为 `comment-send-targeted-tests.log`、`comment-send-api-tests.log`。

未重新构建应用或完成 Windows／Android／macOS 实机发送交互验收；当前没有可连接的 Flutter 调试进程，无法热重载已安装的 Release。只读 API 和离线测试不等于公开发布验收。

后续简介侧栏已调整为 UP 统计与关注、一体合集卡片和常驻推荐；当前布局及本次验证以 [播放页简介侧栏](video-sidebar.md) 为准，下面保留前序记录。

日期：2026-10-05。Windows x64、Flutter 3.47.6 / Dart 3.13.5。工作区尚无初始提交，代码包含既有未提交功能；本轮不修改相邻参考仓库。

## 界面与功能

视觉参考为用户截图和本机已打开的官方“哔哩哔哩”桌面客户端，而非 UWP。实际查看了简介、合集内嵌分 P、评论列表及同侧栏楼中楼详情。仅参考信息层次与交互，自行实现 Flutter 控件，没有复制代码、图标、字体或图片。

- 播放信息区仅有简介／评论两页。桌面固定侧栏，窄屏纵向排列；评论、简介与侧栏收起切换保留同一播放器。
- 简介排列为 UP 头像、标题与统计、图标操作栏、可展开正文、可折叠选集／合集和推荐。单 P 视频省略重复选集，多 P 视频保留独立选集。操作图标保留 tooltip 和无障碍标签。
- 稍后再看、重新加载通过右上角三点菜单操作；错误恢复与全屏错误态也通过菜单恢复。重新加载复用 PlaybackSession.retry，保留确认进度、清晰度、倍速、音量和播放意图。
- 合集来自详情中的 `ugc_season`，按视频 ID 去重；条目分 P 不完整时按需请求该视频详情。选择分 P 携带具体 CID，合集展开状态与分 P 展开状态分别维护。
- 评论显示真实头像、用户名、时间、正文、点赞数和回复按钮，附楼中楼预览；详情显示原评论及分页回复，返回保留主列表位置。输入框显示回复对象，失败保留草稿，成功后更新列表。

## 协议与会话

评论端点及参数见 [API 端点验证](api-endpoints.md)。Web Cookie 和 CSRF 仅由协议包处理；图片加载不携带 Cookie。页面只消费应用控制器与领域模型。

列表与楼中楼有独立取消和代次，账号 scope 与 session epoch 隔离旧结果。同一控制器写入期间防止重复提交；POST 总次数为 1，超时、网络中断或无法解析成功结果时显示结果不确定，不在后台重放。评论列表和回复列表各限制 500 条；协议层限制预览深度、数量与合集大小。

## 评论详情布局与返回（2026-10-11）

视频和影视页打开二级评论后，评论详情占用整个信息区，隐藏简介／评论子标签栏及其右侧菜单，暂停该信息区的横向分页。顶部显示“返回评论”按钮、“评论详情”标题和“关闭评论详情”按钮；两种按钮都只退出二级评论。返回后恢复子标签栏、一级评论滚动位置和输入草稿，沿用原来的播放器与评论面板。宽屏侧栏与移动窄屏共用同一逻辑。

`PageBackScope` 为每个工作区标签持有可释放的页面内返回步骤。顶部工作区返回、移动系统返回，以及当前设置中的“关闭当前标签页”快捷键（包括绑定为此操作的鼠标侧键）优先消费活动评论详情；退出详情后，再次操作沿用单页历史返回或多页关闭标签的既有规则。输入框聚焦时继续遵守现有快捷键规则；普通弹窗阻止底层工作区快捷键，隐藏页面／隐藏信息区不拦截当前页返回。工作区标签本身的关闭图标仍为明确关闭该标签的操作。

关闭详情会取消回复读取并递增回复代次，迟到结果不能重新打开详情。已发起的账号写入仍由评论控制器管理，不因返回而重放。独立评论弹窗中的系统返回也先退出二级评论。

`test/app/comment_detail_navigation_test.dart` 使用真实视频／影视页面、评论控制器和工作区，注入离线仓储及播放器占位。覆盖 Android 390px、Windows 1200px 的两类页面、详情顶端覆盖子标签、禁止横向切页、六类返回入口、编辑焦点和草稿、连续返回、播放器元素保留、弹窗隔离、隐藏标签、读取取消及迟到响应。既有评论测试继续覆盖一级列表滚动恢复、账号代次和不确定写入。

验证结果：`tool/check.ps1 -SkipPub` 完整通过，根应用 1,750 项、`bili_api` 379 项、`bili_player` 35 项、`bili_danmaku` 85 项、`bili_mux` 2 项，共 2,251 项测试通过。`bili_mux` 的 7 项实际原生库测试因未设置 `BILI_MUX_LIBRARY` 跳过；各处格式与静态分析通过，日志为 `build/comment-detail-check.log`。本文本地链接和本次差异检查通过。

本次未执行平台构建、Windows 物理侧键或 Android／macOS 实机验收；Widget 注入事件不等于原生设备输入验证。

## 双标签独立播放窗口返回（2026-10-25）

双标签桌面播放窗口原先将“关闭当前标签页”命令直接交给窗口关闭回调，绕过工作区已有的 `PageBackScope`。因此绑定到该命令的鼠标侧键和 `Ctrl+W` 在评论详情中会直接关闭播放窗口；此前仅在单个视图内验证双／多标签返回的测试没有覆盖独立窗口输入宿主。

[WorkspacePlaybackWindow](../../lib/app/workspace_playback_window.dart) 现在将该命令交给工作区统一返回回调：优先退出当前评论详情，再消费双标签媒体历史，历史为空时关闭播放窗口。标题栏的显式关闭操作仍直接关闭播放窗口。

[评论详情导航回归](../../test/app/comment_detail_navigation_test.dart) 新增使用真实第二 Flutter 视图和独立播放窗口输入宿主的离线场景，覆盖视频／影视评论详情、鼠标侧键和键盘返回、弹窗隔离、草稿与播放器元素保留，以及详情 → 上一媒体 → 关闭窗口的连续返回顺序。

验证：`tool/check.ps1 -SkipPub` 完整检查快照通过，根应用 2,218 项、`bili_api` 446 项、`bili_player` 81 项、`bili_danmaku` 93 项、`bili_mux` 2 项，共 2,840 项测试通过，格式、静态分析和打包边界检查通过。mux 的 10 项原生用例因未配置 `BILI_MUX_LIBRARY` 跳过。随后同文件的同期侧键窗口交接改动落地后，补跑评论详情、独立窗口、窗口工作区及侧键交接定向回归 18 项和定向静态分析，均通过。日志为 `build/comment-detail-dual-targeted-2026-10-25.log` 和 `build/comment-detail-dual-check-2026-10-25.log`；本文本地链接和 `git diff --check` 通过。

本轮未重新构建或进行 Windows 物理侧键、Android／macOS 实机验收；未发现可连接的 Flutter 调试进程，无法热重载现有 Release。独立视图的 Widget 回归不等于原生窗口输入验证。

## 回复中被 @ 用户的主页入口（2026-10-08）

Web 评论正文中的被 @ 用户由 `content.at_name_to_mid_str`（用户名 → 十进制 UID 字符串）提供；缺少有效条目时依次使用 `at_name_to_mid` 和 `content.members[].uname/mid`。协议模型 `ApiVideoComment.mentionedUsers` 保留十进制文本，Repository 转换为 `CommentEntry.mentionedUsers` 的 `UserId`，单条评论最多保留 100 个引用。缺失、空白用户名、非法 UID、浮点 UID 或错误类型均忽略，不影响评论正文；点赞与更新回复列表保留映射。

共用 `CommentRichContent` 只把服务端映射中完整匹配的 `@用户名` 显示为可点击文字，通过现有 `onOpenUser` 跳转应用内用户主页。主评论、回复预览和完整二级回复共用此行为；点击预览内用户引用不会展开楼中楼。未知用户和无 UID 的历史评论保留普通文字，不按用户名搜索猜测身份；URL 中的 `@` 保持原链接语义，正文、表情、时间点及选择复制继续保留。

2026-10-08 游客只读请求验证：`BV117BkBsEWw`（aid `115790556692803`）的 `/x/v2/reply/reply` 返回 `回复 @沧濂白羽 :…`，对应 `at_name_to_mid_str.沧濂白羽 = "94184612"`，`members` 同时返回相同 `uname/mid`。另一条 `回复 @涂山16 :…` 返回 UID `2629662`。再通过实际 `BiliApiClient` 与共享正文解析器读取该楼中楼，17 条回复中有 6 条携带 UID，成功解析出 6 个用户引用，并确认上述用户名与 UID 匹配。公开视频 aid `170001` 的部分旧回复虽包含 `回复 @用户名`，但 `members` 为空且不含映射，因此该类评论不会产生主页入口。未使用登录凭据，未执行评论、点赞或其他账号写操作。

本轮定向根应用回归 52 项、协议包 `video_extras_test.dart` 18 项通过，覆盖字段优先级、成员回退、非法数据、UID 精度与容量限制、复制保留、用户名完整匹配、URL／表情／时间点共存、实际文字点击、控件复用后 UID／回调变化，以及主评论／预览／完整回复导航。修正 Repository 的 null-aware collection lint 后，`tool/check.ps1 -SkipPub` 完整通过：根应用 1429 项、`bili_api` 336 项、`bili_player` 32 项、`bili_danmaku` 65 项，共 1862 项，根应用与三个包格式／静态分析均通过。本文及来源文档相对链接与本次差异检查通过。三端真实应用点击验收与构建未执行。

## 验证记录

`tool/check.ps1 -SkipPub` 完整通过：根应用 140 项、bili_api 47 项、bili_player 8 项、bili_danmaku 5 项，共 200 项。根应用与三个包的格式、静态分析均通过。

新增回归覆盖排序／分页和去重、请求取消、同账号新 epoch 的旧响应、楼中楼 root/parent、未知写入结果、防重复点击、发送中修改草稿、320px 双倍字号、返回主列表滚动恢复，以及折叠／窗口宽窄变化保留信息面板和播放器。播放错误菜单重新加载验证了保留 12 秒位置和暂停意图。

`tool/test-windows-media.ps1` 通过：实际执行 4 项本地原生验证，包含 DASH 分轨、headers/重定向/Range、seek、倍速、全屏/Esc 单 surface、工作区双视频切换与进度保留，以及隔离安全存储探针。测试输出显示 5 项，其中公网媒体分支未启用，不能计入在线原生烟测。

`flutter build windows --release --no-pub` 成功。已启动发布版，在 1266px 窗口使用应用已有会话只读查看公开视频：新简介／评论侧栏、图标操作、视频画面和真实头像可见；最热及最新均返回非空列表；楼中楼 14 条回复加载成功，点击二级回复按钮可正确选中对象，返回恢复主列表。三点菜单包含稍后再看与重新加载。没有输入或提交评论，没有点击点赞／稍后再看。

独立游客烟测最热返回 3 条（均有头像）、二级列表 18 条；游客最新在另一视频返回服务端空页，不能据此认定视频没有评论。详情本身存在评论时 UI 显示当前会话未返回可展示评论。随后从旧预览版已打开视频取得公开视频 ID，`BV1GLHE6hEFg` 的游客详情成功解析到非空合集，相关推荐 40 条；便携版实际显示该合集并完成收起／展开复核，推荐独立保留。合集内多 P 条目导航仍以 fixture／widget 测试为证据。端点与边界详见 [API 端点验证](api-endpoints.md)。

`flutter build apk --debug --target-platform android-arm64 --no-pub` 成功，仅为构建检查，没有连接 Android 设备实测。Windows 便携目录和 ZIP、Android 调试 APK 已更新至 `artifacts/`，SHA-256 记录于 `artifacts/SHA256SUMS.txt`；便携 EXE 与 Release 构建哈希一致，ZIP 可打开且包含完整入口，更新后的便携版已重新启动。

未执行真实账号点赞、评论或回复发送。Android/macOS 运行、性能和长期播放仍需对应平台实测；公开游客读接口的成功不代表登录写接口已完成在线验收。

## 评论 IP 属地（2026-10-07）

属地取自评论响应的可选 `reply_control.location`，映射为 `ApiVideoComment.ipLocation` 和 `CommentEntry.ipLocation`。沿用服务端显示文本（例如 `IP属地：广东`），去除首尾空白，不重复添加前缀。缺失、空白或类型异常时省略属地，不影响日期、正文和其他评论信息。主评论及完整二级回复通过既有作者头部在日期后显示，复用当前元数据字体/灰色，间距 8px，宽度不足时换行；点赞和更新回复列表保留属地。

只读参考相邻 `biliuwp-lite` 的 `Models/Requests/Api/CommentApi.cs`、`Models/Common/Comment/CommentItem.cs` 和 `CommentReplyControlModel.cs`，借鉴响应字段语义，独立实现 Dart 映射与 Flutter 展示；未复制代码、样式或资源，不扩大许可采用范围。保持现有 `/x/v2/reply` 和 `/x/v2/reply/reply` 页码契约。

定向测试通过 43 项，覆盖主评论/预览/二级响应映射、Repository 转换、点赞/回复复制、属地缺省/异常降级、日期同行样式及 180/320px 双倍字号布局。游客只读样本 `BV1GLHE6hEFg` 的旧接口返回 3 条主评论、7 条预览及 1 条二级回复，均未携带属地；按参考实现签名请求 WBI main 返回 20 条主评论，同样未携带属地。此结果只说明该游客响应未提供字段，不能推断登录后的响应或其他视频行为。非空属地以脱敏 fixture/widget 测试验证，尚未完成真实登录响应及 Windows/Android/macOS 视觉验收。

`tool/check.ps1 -SkipPub` 完整通过：根应用 994 项、`bili_api` 285 项、`bili_player` 22 项、`bili_danmaku` 32 项，共 1333 项；根应用及三个包的格式、静态分析通过。文档相对文件链接和 `git diff --check` 通过。

## 评论日期年份（2026-10-16）

游客只读检查 `BV14P4y1g75A`（aid `894565084`）的 `/x/v2/reply`，主评论及楼中楼预览均返回完整的秒级 Unix 时间戳 `ctime`。例如主评论的 `1653457764` 对应北京时间 `2022-05-25 13:49:24`，年份没有在接口或模型映射中丢失；原显示组件固定输出月、日。

共用 `CommentAuthorHeader` 继续将 `publishedAt` 转为设备本地时间，再与当前本地年份比较：同年显示 `月-日`，非同年显示 `年-月-日`。视频、影视及动态评论的主评论和完整楼中楼回复共用此规则，缺失时间仍不显示日期。评论组件 14 项测试通过，覆盖同年、过去年份、未来年份，以及 UTC 时间转本地后的年初／年末边界。

`tool/check.ps1 -SkipPub` 完整通过：根应用 1940 项、`bili_api` 426 项、`bili_player` 69 项、`bili_danmaku` 90 项、`bili_mux` 2 项，共 2527 项；根应用及四个包的格式和静态分析通过。另有 10 项 mux 原生测试因未配置 `BILI_MUX_LIBRARY` 条件跳过。文档相对链接及 `git diff --check` 通过。未构建或进行三端实机视觉验收。

## 正文实体、链接与进度（2026-10-07）

评论正文通过共享评论模块的纯 Dart `lib/features/comments/domain/comment_text.dart` 分段。展示前仅解码一遍常用 HTML 实体（`amp/lt/gt/quot/apos/nbsp`）和合法 Unicode 十进制／十六进制字符引用，例如 `30tps -&gt; 50tps` 显示为 `30tps -> 50tps`。未知或非法实体保留原文，编码的标签显示为普通文字；原始 `CommentEntry.message`、编辑草稿和发送内容保持原样。视频原路径转为导出入口，定向测试经过该入口验证共享实现。

主评论、楼中楼预览和完整回复共用 `CommentRichContent`：HTTP/HTTPS 链接以及 `分:秒`、`时:分:秒` 均使用主题链接色和鼠标手形，正文继续支持选择复制、行内表情、换行及图片预览。2026-10-11 起，时间分隔符同时支持英文冒号 `:`、中文全角冒号 `：` 及两者混用，例如 `00：09`、`1：02：03`、`1：02:03`；只在计算进度时统一分隔符，展示和复制保留原时间文本。URL 先整体匹配，路径和查询中的 `00:09` 不会生成进度动作；中文标点、句尾标点和不配对的闭括号留在链接外。秒必须为 00–59，三段时间的分钟也必须为 00–59，非法时间不会部分匹配。

2026-10-11 中文冒号增补验证：55 项评论定向回归通过，覆盖两种冒号及混用、中文标签标点、原文保留、非法时间不部分匹配，以及主评论／预览／完整回复的实际文字点击与暂停状态下的 fake 播放器跳转。根应用完整测试 1848 项、API 390 项、player 41 项、danmaku 86 项、mux 2 项通过；mux 另有 7 项条件性原生测试跳过。本次文件及四个包静态分析、根应用及四个包格式检查通过。`tool/check.ps1 -SkipPub` 在全仓静态分析阶段被工作区已有的 `integration_test/windows_ime_shortcuts_test.dart:161` 的 `NativeCallable` 类型错误阻断，未改动该并行任务文件，其余测试单独执行。未构建或进行 Windows／Android／macOS 实机点击验收。

链接由显式点击触发。2026-10-08 起，共用评论入口优先识别 B 站视频：`b23.tv/BV…`、`bilibili.com/video/BV…`、`www.bilibili.com/video/BV…` 和移动版链接直接提取完整 BV 号；对应 AV 形式通过 `/x/web-interface/view?aid=…` 取得 BV 号。随机 b23.tv 短链读取 301/302/303/307/308 的 `Location` 后重复识别，整个解析限时 8 秒、最多 3 次重定向。域名精确匹配，要求 HTTP/HTTPS 默认端口、无 userInfo，并锚定完整视频路径；不会搜索任意网页的路径、查询或片段中的 BV 字符串。这里只定位视频，不解析链接中的分 P 或进度参数。

识别成功由 app 注入的导航动作进入既有 `/video/:bvid` 工作区，共用评论面板因此覆盖主评论、回复预览、完整楼中楼，以及动态/影视使用的评论入口；动态评论弹窗先关闭再导航。短链使用独立无 Cookie/Authorization 传输，关闭自动跳转、不下载 HTML，只请求 b23.tv；离站目标不会由短链解析器继续请求。AV 转 BV 使用既有 API 会话和取消边界。新点击、换评论目标、页面隐藏/销毁、账号切换会取消旧解析或阻止旧结果导航，其他弹窗遮挡期间也不导航。网络解析失败显示重试提示，不自动打开浏览器。

其他链接经 `core/platform/external_links.dart` 的 `webLinkOpenerProvider` 用系统外部应用打开 HTTP/HTTPS 地址（桌面使用默认浏览器），不添加账号凭据；短链成功解析为非视频时也沿用原地址的浏览器打开行为。非 Web scheme、缺失 host、带 userInfo 的地址不能打开；既有官方入口继续使用原 `externalLinkOpenerProvider` 的目标范围。打开失败显示可重试提示。

本轮只读参考 `biliuwp-lite` 的 [MessageCenter.HandelUrl](../../../biliuwp-lite/src/BiliLite.UWP/Services/MessageCenter.cs) 与 [BiliExtensions.GetShortLinkLocation](../../../biliuwp-lite/src/BiliLite.UWP/Extensions/BiliExtensions.cs)，借鉴先还原短链、再识别视频身份的职责；独立编写 Dart，没有复制 C# 或新增资源。在线无凭据 HEAD 验证用户示例 `https://b23.tv/BV117BkBsEWw` 返回 302，目标为 `https://www.bilibili.com/video/BV117BkBsEWw`。

验证：根应用完整测试快照 1377 项通过，之后新增的动态评论弹窗导航及视频评论回归共 36 项通过；三个包格式/分析和测试通过（API 325、player 32、danmaku 65）。本次涉及文件的定向静态分析通过。`tool/check.ps1 -SkipPub` 首轮通过签名/安装包边界和根格式检查，曾被并发任务的 `tool/validation/video_preview_contention_probe.dart:27` 缺少花括号告警阻断；该告警随后消除，最终单独执行 `flutter analyze --no-pub` 全仓通过，测试也已单独执行。首轮脚本及根测试日志为 `artifacts/comment-video-links-check.log`、`artifacts/comment-video-links-root-tests.log`。31 个文档相对链接和 `git diff --check` 通过。未构建，Windows/Android/macOS 实际点击、随机短链在线解析和 AV 在线转换尚未实机验收。

进度点击读取当前标签作用域内的 `PlaybackSession`，核对当前视频身份及已加载媒体后调用既有 `seek`，沿用弹幕重建与进度保存流程，保留播放／暂停意图。超过已知视频时长的时间点限制到视频末尾，播放器未就绪或视频身份不匹配时提示用户。点击回复预览中的链接／进度不会触发外层楼中楼展开。

定向测试 42 项通过，覆盖用户提供的箭头／URL／三个时间点、单次实体解码与非法字符、URL 查询／标点、时间合法性、表情保留、实际文字点击、相同链接样式、180px 双倍字号、控件复用时回调更新、主评论／预览／完整回复路由、暂停意图、播放会话复用和打开失败提示。检查使用 fake 播放器及链接打开端口，没有提交真实账号写操作；真实评论、默认浏览器打开和原生播放跳转的 Windows/Android/macOS 实机验收尚未完成。

Windows `flutter build windows --debug --no-pub` 构建成功。检查过程中共享评论模块迁移已保留本次解析、链接和 seek 交互；`CommentsPanel` 的 Provider getter 使用显式类型，避免评论排序枚举的扩展成员经动态调用导致列表构建失败，迁移后上述 42 项回归再次通过。

本轮检查快照中，根应用完整测试 1035 项、`bili_api` 291 项、`bili_player` 22 项、`bili_danmaku` 32 项分别通过。根应用和协议包格式复核通过，三个包静态分析通过。`tool/check.ps1 -SkipPub` 已运行，但工作区持续有并行动态功能及其测试改动：最后一次执行停在新建 `test/features/dynamic/interactive_dynamic_post_card_test.dart` 的未使用 import 和 if 大括号 lint，完整脚本尚未整体通过。该新增动态测试不属于上面的 1035 项根测试快照；保留并行改动，未将早期检查结果当作当前完整工作区验收。本文相对链接、源码路径和本次改动的 `git diff --check` 通过。
