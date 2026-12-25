# 推荐、视频动态与搜索的共享视频卡片

日期：2026-10-05。工具链为 Flutter 3.47.6 / Dart 3.13.5，在用户已有工程上增量修改。

2026-10-25 DPI 补充修复：共享网格按实际 15px 标题字号的缩放比例计算卡宽，不把 140／160／300 的卡宽当作字号缩放，兼容 Android 系统非线性大字体；默认列数与平板三列策略保留。溢出标题支持手机长按全文，桌面悬停保持。非线性字号、触摸单次打开、Android 模拟器与 Windows 工作区验证见 [DPI 与文字缩放](dpi-adaptation.md)。

## 窄屏双列布局

2026-12-25 更新。[共享网格](../../lib/shared/ui/responsive_card_grid.dart) 在计算默认列数和分配卡宽时使用相同的列间距。扣除页面留白后的网格宽度小于 600 逻辑像素时，列间距为 6，否则为 20。电视界面沿用独立规则。

默认双列的单卡最小宽度按 15 逻辑像素标题的实际缩放比例乘以 140 计算，限制在 140–210。默认字号下两张卡片和一个间距共需 286，首页加上左右各 4 的边距后，页面宽度达到 294 即可显示两列。标题放大到 115% 时，页面起点从 350 降至 336。三列和常规多列仍按原有最小卡宽计算。

Android 推荐页组件测试模拟 1216×2640、像素倍率 3.5 和 4:3 封面。标题缩放 115% 时同一行显示两张约 166.7 逻辑像素宽的卡片，增至 120% 时回到单列，沿用已加载的推荐。首页和搜索另覆盖 Android 非线性大字体下页面宽度 433／434 的切换。以上为离线测试，未在反馈设备上验收。

## 全文提示

2026-12-13 起，可在「设置 → 外观 → 显示全文提示」切换。Android 和 iOS 默认关闭，其他平台默认开启。首次使用、旧配置缺少有效值和恢复默认时采用平台默认值，已保存的选择在升级后保留。

开关即时作用于视频卡片、历史记录和合集的溢出标题，以及搜索词、下载列表标题、创作团队、动态 UP 主名称和卡片标签等全文提示。各处沿用原有的悬停或长按手势。关闭后，标题跳过提示所需的溢出测量，操作按钮说明、状态和日期提示仍然可用。

## 稍后再看与热门的列表封面

2026-11-28 直接统计 B 站列表响应中具有有效 `cover43` URL 的条目。稍后再看和综合热门使用本机 Windows Release 登录态，其余三个栏目使用游客态。每组样本中的全部条目均有普通封面 `pic`。

| 列表 | 抽样范围 | 有 `cover43` 的条目 / 返回条目 |
| --- | --- | ---: |
| 稍后再看 | 该账号的完整列表 | 49 / 77 |
| 综合热门 | 首页 | 20 / 20 |
| 每周必看 | 最新一期 | 48 / 49 |
| 入站必刷 | 当前列表 | 1 / 98 |
| 排行榜 | 全站榜 | 95 / 100 |

稍后再看的「全部」与「未看完」共用 `/x/v2/history/toview`，客户端按进度筛选。现已把返回的 `cover43` 传给列表卡片和播放队列。所有共享视频卡在 4:3 下优先加载列表给出的 4:3 地址，缺失时直接加载普通封面并居中等比裁切。16:9 始终选普通封面。[API 方案](../api-design.md#视频卡-43-封面)

## 视频与直播卡片封面比例

在「设置 → 外观」里可分别为三组页面选择 16:9 或 4:3，保存后立即生效。Android 和 iOS 的首页组默认使用 4:3，其他平台的首页组以及所有平台的动态组、我的组默认使用 16:9。恢复默认会应用对应平台的默认比例。升级时保留已保存的有效比例，旧版的有效全局比例继续应用到三组。

| 设置 | 适用范围 |
| --- | --- |
| 首页卡片封面比例 | 首页各子标签中的通用视频卡、直播列表与搜索结果中的视频卡和直播卡。App 推荐请求也使用首页比例。 |
| 动态卡片封面比例 | 「动态 → 视频动态」里的视频网格，包括按 UP 主筛选的结果。 |
| 我的卡片封面比例 | 稍后再看、我的收藏、历史记录的视频卡与直播记录卡，以及个人和其他 UP 主空间收藏夹中的视频。 |

两种比例使用同一网格列数和卡片宽度。4:3 视频网格卡的标题占满两行的可用宽度，右下角用更多按钮替代日期。直播列表、搜索与直播观看历史的房间卡仅调整封面高度。

2026-11-27 补充封面来源。热门等既有视频列表在返回 `cover43` 时优先用该地址渲染 4:3 卡片，普通封面继续用于 16:9。缺少有效地址时，4:3 卡片等比裁切普通封面。游客抽样中，[视频卡片接口](https://api.bilibili.com/x/article/cards?ids=av114261766443215)为同一个稿件返回的两张图分别是 1746×982 和 1440×1080。[综合热门](https://api.bilibili.com/x/web-interface/popular?ps=20&pn=1)有 18／20 条返回有效的 `cover43`，Web、桌面和 App HD 游客推荐的单页样本均只取得普通封面地址。

直播推荐、分区、搜索和房间详情的公开响应未发现按比例区分的封面字段。[直播分区](https://api.live.bilibili.com/room/v3/Area/getRoomList?platform=web&parent_area_id=0&area_id=0&sort_type=online&page=1&page_size=20)抽测三间直播间，`cover` 和 `user_cover` 实际为 720×540，`system_cover` 则为 1280×720 的截帧。房间卡沿用既有的封面选择顺序，尺寸不同的源图等比裁切填充卡片。

此前版本曾按 BV 号批量补查独立封面。游客请求抽查中，Web、桌面和 App HD 推荐单页分别补到 19／20、28／30 和 18／19 张独立封面。另一次游客 Web 推荐第二页的 20 条全部补到独立地址，也曾遇到补查接口返回 `-352`。2026-11-28 已从共享视频卡移除补查和排队等待。

## Android 手机版推荐封面

2026-11-28 通过改后的 App 推荐客户端以同一临时游客设备请求首屏和下一页，直接读取返回的封面地址。每页抽查前 6 张普通视频卡的原图，按宽高比相对误差 1% 计数。

| 卡片设置 | 推荐请求 | 两页中有直接封面的普通视频卡 | 抽查原图符合设置 |
| --- | --- | ---: | ---: |
| 4:3 | `column=2`，`small_cover_v2` | 16／16 | 12／12 |
| 16:9 | `column=1`，`large_cover_single_v9` | 18／18 | 12／12 |

以上为 2026-11-28 分别请求两种版式的实测。2026-12-06 再次以游客抽样，手机版单列两页 17 张普通视频封面均为 16:9，双列两页 18 张中有 16 张为 4:3、2 张为 16:9。登录态推荐结果尚待对照。

「设置 → 推荐流 → App 推荐请求列数」可选 `1`、`2`、`3`、`4`。从 2026-12-09 起，缺失或无效的设置和恢复默认均使用 `4`。升级保留已保存的有效列数。切换请求列数取消旧分页并从首屏开始；切换显示比例保留原列表、在途分页与锚点。卡片直接加载推荐响应提供的图片。4:3 优先加载有效的 `cover43`，其余情况使用 `cover`。

手机版游客首屏抽样中，`column=3` 返回 9 张单列大卡，`column=4` 返回 8 张双列小卡。两组响应的 `config.column` 分别为 3 和 4。试请求 `column=5` 得到业务码 `-400`。

此前用于 App 推荐宽封面补查的开关和批量请求已移除。历史 Debug 滚动测试中，批量接口在第 22 页返回限流，随后 35 页因冷却未发出补查请求。

此前同一账号扫码取得两种签发端的 token，固定手机设备与双列参数，交替请求 10 轮。手机版 token 的 83 条普通视频中有 3 条带已关注标识，HD token 的 90 条中为 0 条。这个指标只衡量样本中明确标记的关注内容。

## 2026-11-27：App HD 推荐封面

App 来源恢复 Android HD 2.0.1，固定发送 `column=2`。用同一临时游客设备分别发送 `column=1/2/3/4`，每组均得到 19 张可播放普通视频小卡，响应未提供独立 `cover43`。每组原始 URL 读取前 10 张图片尺寸，40 张全部在 16:9 的 1% 误差内。切换封面比例沿用当前列表及翻页游标。16:9 直接显示普通封面，4:3 按卡使用列表或批量接口给出的独立封面，缺项时裁切普通封面。

恢复后的 Dart 客户端游客请求首屏返回 19 张可播放普通视频卡，翻页返回 20 张。首屏抽取 8 张进行同批补取，均获得独立 `cover43` 地址。

此前以[官方手机 Android](https://app.bilibili.com/) 9.21.0 对照时，手机版双列两页共 20 张游客视频封面接近 4:3，首轮 10 张里有 9 张与批量接口的 `cover43` 指向相同图片。手机版单列首屏返回大卡。手机版与 HD 双列的每页视频量也有差异。上述抽样仅使用游客身份。

手机版请求曾继续附带应用内扫码、密码或短信登录取得的 HD token，但以手机 profile 签名。离线测试验证了身份字段和签名参数的发送，真实账号在该组合下的鉴权与个性化未做在线验证。对照游客请求，附加随机无效 `access_key` 后，HD 和手机版都仍返回业务码 0 和推荐列表，因此接口成功不能证明已应用账号身份。恢复 HD 后，请求 profile 与现有 App 凭据的签发端一致。[HD 请求和登录凭据](app-recommendation-alignment-2026-11-16.md)

Web 与桌面签名接口共试 8 组游客参数、88 张卡片，覆盖现有调用、Web 首页布局、缩为两列、`feed_version` 的 V1／V8 及桌面 `plat` 变化。服务端响应包含 `pic_4_3` 字段，样本中未获得独立的 4:3 地址。[官方 Web 首页脚本](https://s1.hdslb.com/bfs/static/shanks/laputa-home/assets/index-a5f8e5ab.js)在解析响应时保留该字段，卡片通用封面仍取 `pic`。

2026-11-28 用游客身份复核。只计普通视频卡，读取推荐响应原始 `pic` 或 `cover` 指向的图片文件头，以宽高比相对误差 1% 判定。三个现有推荐源使用当前工程的请求，手机版对照使用历史提交 `e5e6e264` 中的请求实现，App 各组使用同一临时游客标识。

| 推荐请求 | 视频卡数 | 列表另给 4:3 地址 | 抽查普通封面原图 |
| --- | ---: | ---: | --- |
| Web | 20 | 0 | 10／10 约 16:9 |
| 桌面 | 30 | 0 | 10／10 约 16:9 |
| Android HD 双列 | 20 | 0 | 10／10 约 16:9 |
| Android 手机版双列 | 8 | 0 | 8／8 约 4:3 |
| Android 手机版单列 | 9 | 0 | 9／9 约 16:9 |

另外按官方 Web 首页的参数传入双列和 1024×768 窗口，桌面端也传入双列和相同分辨率。两组分别返回 12 张视频卡，独立地址均为 0，各抽查 6 张原图均接近 16:9。

本次手机版双列的小卡直接返回 1200×900、1448×1086 等原图，同为 `small_cover_v2` 的 HD 小卡则返回 1920×1080 等宽图。仅凭卡片类型不能确定图片比例。此轮未验证登录个性化或不同账号的实验分组。

### GitHub 客户端与接口样例复核

[Goooler 的首页推荐接口记录](https://github.com/Goooler/bilibili-API-collect/blob/c8bb8c9df0992e0db9e2ba2f26b3ec45e96795db/docs/video/recommend.md#L299-L326)列出 `y_num`、`last_y_num`、`feed_version`、`screen` 等布局参数。[历史响应](https://github.com/Goooler/bilibili-API-collect/blob/c8bb8c9df0992e0db9e2ba2f26b3ec45e96795db/docs/video/recommend.md#L405-L471)中的 11 条普通视频均有 `pic_4_3`，其中 9 条指向与 `pic` 不同的文件路径。逐张读取两组原图，BV1DJ4m1u7Mp 对应 1485×835 和 750×562，BV1jH4y1w7A6 对应 1920×1080 和 1440×1080。另两条两字段的文件路径相同。用文档示例的五个查询参数重新游客请求，接口返回业务码 0，12 条普通视频的 `pic_4_3` 全为空。目前证据能确认 Web 曾直接返回独立图，但未找到保证填充该字段的请求参数。

- [PiliPlus](https://github.com/bggRGjQaUbCoE/PiliPlus/blob/217fb54f51f6764176319bbdedab2a7522d75401/lib/http/video.dart#L137-L185) 的 App 请求使用 `mobi_app=android_i`、`device=phone`、`column=2`，并带 HD 标识的请求头。[视频模型](https://github.com/bggRGjQaUbCoE/PiliPlus/blob/217fb54f51f6764176319bbdedab2a7522d75401/lib/models/home/rcmd/result.dart#L18)直接取 `cover`。本次按其布局参数做简化游客请求未成功，手机版 8／8 的尺寸结论来自另外实测的 `mobi_app=android`。
- [BewlyCat 的 Web 请求](https://github.com/keleus/BewlyCat/blob/d5de0d4db16ed0e45785fea6e4794064f43a963e/src/background/messageListeners/api/video.ts#L4-L22)使用 V8、列数和视口参数，[首页卡片](https://github.com/keleus/BewlyCat/blob/d5de0d4db16ed0e45785fea6e4794064f43a963e/src/contentScripts/views/Home/components/ForYou.vue#L769)取 `item.pic`。
- [Bilibili-Gate 的 PC 请求](https://github.com/magicdawn/Bilibili-Gate/blob/3b84579bc16a768b94ddd64cc35bcea1c8ed57fb/src/modules/rec-services/pc.tsx#L114-L129)使用 V8 和 `fresh_type=8`。游客抽样 30 条均无独立地址，读前 8 张原图有 7 张约 16:9、1 张为 1296×809。[iPad 请求](https://github.com/magicdawn/Bilibili-Gate/blob/3b84579bc16a768b94ddd64cc35bcea1c8ed57fb/src/modules/rec-services/app.tsx#L239-L254)使用 `platform=ios`、`mobi_app=iphone`、`device=pad`。其游客参数返回 15 张 `large_cover_v1` 视频卡，前 8 张原图均约 16:9。

### Windows Release 登录态与游客态对照（2026-11-28）

使用本机 Windows Release 已保存的 Web 会话，由 `/x/web-interface/nav` 确认登录组 `isLogin=true`、游客组 `isLogin=false`。两组使用相同的本机 Web 设备 Cookie。同一推荐源、同一页的两组请求共用完整 URL（含 WBI 签名）和相同的浏览器请求头，仅替换 Cookie。Web 使用项目的 V8 推荐，桌面使用 V1、`plat=1`，分别读取首屏和后续四页。下表只计 `goto=av` 且有 BV 号的视频，每组五页内均无重复。独立封面按 `pic_4_3` 与 `pic` 的文件路径不同计数，忽略 CDN 子域名差异。

| 推荐源 | 游客 `pic_4_3` 非空 | 登录 `pic_4_3` 非空 | 游客独立封面 | 登录独立封面 |
| --- | ---: | ---: | ---: | ---: |
| Web | 90/90（100%） | 86/88（97.7%） | 88/90（97.8%） | 82/88（93.2%） |
| 桌面 | 140/140（100%） | 139/140（99.3%） | 139/140（99.3%） | 133/140（95.0%） |

两组收到的推荐视频不同。这次抽样中，登录组的字段返回率没有提高。另用上文 Goooler 示例的五个查询参数各取一页，游客 11/12、登录 12/12 有独立封面。

为复核此前游客样本大量空字段的现象，另外对两个推荐源各取两页，每页共用相同 URL，改变是否携带本机 Web 设备 Cookie（`buvid3`、`buvid4`、`b_nut`）。登录组移除这三项时保留原会话其余 Cookie，仍通过 nav 登录校验。

| 会话 | Web `pic_4_3` 非空 | 桌面 `pic_4_3` 非空 |
| --- | ---: | ---: |
| 游客，无 Cookie | 0/40 | 0/60 |
| 游客，带本机设备 Cookie | 36/36 | 56/56 |
| 登录，移除上述设备 Cookie | 36/36 | 56/56 |
| 登录，带本机设备 Cookie | 35/35 | 56/56 |

从带设备信息的 Web、桌面游客与登录组各取前三张非空 `pic_4_3`，读取原图尺寸。12/12 张在 4:3 的 1% 误差内，包括 1440×1080、1920×1440 和 840×633。本次结果适用于一个账号和一组本机设备信息，无法据此确认单个 Cookie 或服务端分组规则。现有客户端已在组合根启用 [Web 设备上下文](../../lib/app/dependencies.dart)，推荐列表解析会读取 [`pic_4_3`](../../packages/bili_api/lib/src/api_client.dart)。

### 推荐列表直取封面与 App 登录态复核（2026-11-28）

Web 和桌面推荐接受接口标明的有效 4:3 地址，包括 `pic_4_3` 与 `pic` 经 HTTPS 规范化后完全相同的情况。使用 Release 已保存的会话及同一组设备 Cookie，经项目的推荐入口各读取首屏与后续三页。表中计数单位为视频卡，当前只有最后一列会在 4:3 模式下回退到普通封面。

| 来源及身份 | 普通视频卡 | 4:3 与普通地址相同 | 缺有效 4:3 地址 |
| --- | ---: | ---: | ---: |
| Web 游客 | 71 | 0 | 0 |
| Web 登录 | 72 | 1 | 0 |
| 桌面游客 | 112 | 0 | 0 |
| 桌面登录 | 112 | 3 | 1 |

用同一个 Release App 会话与设备标识请求 `app.bilibili.com/x/v2/feed/index`。Android HD 和手机版分别以对应的客户端参数请求只读的 `/x/v2/account/myinfo`，携带 App 凭据时均返回业务码 0，返回的账号与本机会话相符。推荐样本只计可播放的普通视频卡，对每页前 8 张（不足时全取）读取 `cover` 原图尺寸。表中“约”以宽高比相对误差 1% 判定，少数原图属于其他比例。

| App 参数 | 身份 | 页数 | 视频卡 | 抽测原图 | 约 4:3 | 约 16:9 |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| Android HD，pad，双列 | 游客 | 2 | 38 | 16 | 0 | 15 |
| Android HD，pad，双列 | 登录 | 2 | 38 | 16 | 0 | 14 |
| Android HD，pad，分别设 1、3、4 列 | 登录 | 各 1 | 57 | 24 | 0 | 24 |
| Android HD，仅将 device 改为 phone，双列 | 登录 | 1 | 19 | 8 | 1 | 7 |
| Android 手机版，phone，双列 | 游客 | 2 | 16 | 15 | 13 | 2 |
| Android 手机版，phone，双列 | 登录 | 2 | 17 | 16 | 16 | 0 |
| Android 手机版，phone，单列 | 游客 | 1 | 10 | 8 | 0 | 8 |
| Android 手机版，phone，单列 | 登录 | 1 | 10 | 8 | 1 | 7 |

所有 App 样本都未给出非空的 `cover43`、`pic_4_3` 或 `cover_4_3`。手机版双列直接在普通 `cover` 中返回 4:3 原图，例如 2560×1920 和 1194×896。HD 双列和手机版双列都能返回 `small_cover_v2`，但原图比例和每页视频数量不同。此次 App 对照限一个账号，两种客户端身份都能识别该账号，个性化排序是否等价仍未验证。

## 2026-11-26：16:9 视频卡更多按钮与标题排版

更多按钮放在标题行右侧，按卡宽占 18／20／22 个逻辑像素。标题使用剩余宽度和字体原生字距，按 Flutter 的文字规则折行，最多显示两行并在溢出时显示省略号。普通视频卡和非视频历史卡沿用相同布局。

90 项定向组件测试通过，覆盖中英文混排、搜索高亮、窄卡整词折行、菜单的触摸／悬停／键盘操作及推荐反馈与撤销。本轮未构建或实机验证。

## 2026-11-14：播放列表复用相关推荐卡片

播放页相关推荐和稍后再看、收藏、投稿等播放队列统一使用 [HorizontalVideoCard](../../lib/shared/ui/horizontal_video_card.dart)。沿用推荐卡的 140×79 封面、时长、两行标题、UP 图标、作者跳转、播放／弹幕统计、标题截断提示和悬停预览；队列保留选中背景与标题高亮，服务端统计文本继续通过公共格式化函数显示。

稍后再看在卡片右下角保留独立删除按钮，提交中禁用，当前播放项不显示删除入口。其封面和长按不再额外提供稍后再看操作，避免绕过现有删除同步和当前项保护；收藏、投稿和相关推荐使用共享封面操作及长按菜单。队列仍按视口懒创建，固定行高根据当前字体、统计换行与删除按钮测量，保留分页锚点、当前项定位和折叠状态，不改变播放会话或账号写入规则。

定向 `flutter test --no-pub test/features/video/watch_later_queue_test.dart test/features/video/video_screen_test.dart` 共 84 项通过，日志 `build/playback-queue-shared-cards-targeted.log`。回归覆盖共享卡片、作者和视频入口、删除命中隔离与右侧对齐、当前项保护、删除成功／失败／结果不明／账号变化、计数格式、分页锚点、明暗主题与 360 逻辑像素双倍字号，以及推荐卡预览／释放和播放器保留。已尝试热重载，但没有运行中的 DTD／调试应用；未构建安装包或进行设备验收。

`tool/check.ps1 -SkipPub` 全量通过，退出码 0：格式、全局静态分析与构建／打包边界检查通过；根应用 5,356、`bili_api` 920、`bili_player` 238、`bili_danmaku` 161、`bili_mux` 5，共 6,680 项测试通过。根应用 13 项符号链接用例、播放器 3 项原生用例与 mux 10 项原生用例按当前权限／配置跳过；其中未设置 `BILI_MUX_LIBRARY`，不能视为 mux 原生验证通过。日志 `build/playback-queue-shared-cards-check.log`。另外已生成并检查普通浅色和窄屏双倍字号预览，图片位于 `build/watch-later-queue-preview/`；本节链接、源码路径和 `git diff --check` 检查通过。

## 2026-11-08：首页影视与空间追番共用竖版卡片

首页番剧、国创、放映厅的影视条目改为复用个人／UP 主空间追番、追剧的样式，共同使用 [SeasonCard](../../lib/shared/ui/season_card.dart)：3:4 竖版封面、12px 圆角底色、左下分类角标、两行标题与两行更新信息。空间保留“追番／追剧”角标，首页使用频道名称；“我的收藏”下的追番／追剧条目也沿用同一组件。收藏夹、合集、普通视频和直播的原有卡片保持。

沿用原有懒加载网格、响应式列数、局部宽度／字号适配、分页及滚动状态；影视缺少封面时仍保留竖版占位。点击继续进入应用内影视页，时间表保留指定剧集 ID。本轮没有改变协议、账号或播放会话。

70 项定向 Widget 测试通过，日志 `build/season-cards-targeted.log`：覆盖首页三个频道全部子标签、窄屏／宽屏、两倍字号、缺图占位、共享组件和内部影视／剧集跳转，以及空间追番／追剧的内部跳转与列表保留。按用户要求不构建、不进行实机验收，设备显示效果由用户后续确认。DTD 未发现运行中的调试应用，无法热重载。

本次 5 个 Dart 文件格式检查及定向静态分析通过；根应用全量 4709 项测试通过，另有 13 项 Windows 符号链接用例跳过。`tool/check.ps1 -SkipPub` 的打包边界脚本及根应用格式检查通过，但同期 `bili_player` 重构中 6 个文件未格式化，检查在包格式阶段停止；补跑全局分析发现该包 `test/fvp_engine_test.dart` 的 12 条 `avoid_print` 提示。上述同期文件不属于本次提交，未修改。

分包补跑：`bili_api` 719、`bili_danmaku` 161、`bili_mux` 5 项通过；mux 另有 10 项原生测试因未配置 `BILI_MUX_LIBRARY` 跳过，不计为原生集成通过。`bili_player` 测试运行到 252 项通过、5 项失败后持续无进展，已中止该轮；失败来自 `fvp_process_failure_test.dart` 的 3 项进程故障用例、`media_kit_engine_test.dart` 的无音轨源校验及 `video_viewport_test.dart` 的 Windows 缩放用例。日志分别为 `build/season-cards-check.log`、`build/season-cards-analyze.log`、`build/season-cards-root-tests.log`、`build/season-cards-package-tests.log`、`build/season-cards-danmaku-tests.log` 和 `build/season-cards-mux-tests.log`。

## 2026-10-30 常规参考卡宽调整

共享 `ResponsiveCardGrid` / `SliverResponsiveCardGrid` 的常规参考卡宽从 300 调整为 260 逻辑像素。默认字号下，扣除侧栏、外层留白和页面内边距后的网格宽度达到 1100 时由三列切到四列，1380 时进入五列，1660 时进入六列；每张卡片仍按实际可用宽度减去列间距后均分，参考卡宽不是固定尺寸。推荐、首页直播／影视、搜索视频及历史等共享网格同步生效。

继续沿用手机双列、平板三列的最小宽度策略、窄屏 6／宽屏 20 的列间距、行间距和页面内边距，以及 16:9 封面、自然文字高度、懒加载和侧栏布局。文字缩放仍按 15px 标题计算比例，常规参考宽度随比例放大，上限保留 450；两倍字体下三列切四列仍为 1860。下文早期记录中的 300 参考卡宽及对应列数为各次验证时的历史快照。

验证：共享网格、懒加载生命周期、首页直播／影视、平板侧栏、搜索和个人主页收藏相关的 70 项定向测试通过，覆盖 1099／1100、1379／1380、1659／1660、130%／200% 字号和连续缩放。`tool/check.ps1 -SkipPub` 最终通过格式、静态分析、打包边界脚本及 4223 项测试：根应用 3508、API 496、播放器 96、弹幕 118、封装 5。根应用另有 13 项符号链接用例因 Windows 权限不足跳过，封装另有 10 项原生用例因未配置 `BILI_MUX_LIBRARY` 跳过；不作为原生集成通过。日志为 `build/video-grid-260-targeted.log`、`build/video-grid-260-profile-tests.log` 和 `build/video-grid-260-check-final.log`。当前未发现可连接的 DTD／调试应用，热重载未能执行；本轮未构建安装包或进行 Windows／Android／macOS 实机界面验收。

## 2026-10-25 平板列数与导航阈值

按用户要求，常见 Android 平板尺寸下推荐流至少三列，较宽时允许四列。导航侧栏展开阈值从 1180 延后到 1600；600–1599 逻辑像素宽继续使用 76 宽的收起导航轨，图标下的小字、提示和导航行为保持。阈值统一按实际可用宽度应用，不按设备型号或横竖屏判断。

共享 `ResponsiveCardGrid` / `SliverResponsiveCardGrid` 允许每张卡片最小约 160 逻辑像素时进入三列，具体边界包含实际列间距；默认字号下，扣除边距后的网格宽度达到 492 即可使用三列。四列及更多列沿用约 300 的常规最小卡宽计算。三列最小卡宽随文字缩放增长至 240；大字号和窄分屏可以减少列数，不缩小系统字号。封面 16:9、两行标题高度、自然行高和懒加载保持；推荐、首页其他频道、搜索及历史等共享网格一并生效。

| 应用可用宽度（逻辑像素） | 默认字号推荐流 | 左侧导航 |
| --- | --- | --- |
| 600、720、800、840、960、1024、1180、1280 | 3 列 | 收起导航轨 |
| 1392、1440、1536、1599 | 4 列 | 收起导航轨 |
| 1600 | 4 列 | 展开侧栏 |
| 1920 | 5 列 | 展开侧栏 |

[推荐页与导航联合回归](../../test/features/feed/tablet_feed_layout_test.dart) 使用离线数据和实际 HarmonyOS Sans 字体，覆盖上述尺寸、1391/1392 与 1599/1600 边界、1/2.625 像素比例、130%/200% 字号、横竖窗口反复切换后列表元素和数据请求保持。默认字号的 480 宽窗口保持两列，800 宽在 130% 字号下保持三列，1024 宽在 200% 字号下保持三列。现有[共享网格](../../test/shared/ui/video_grid_test.dart)和[首页其他频道](../../test/features/feed/home_responsive_cards_test.dart)同步覆盖三列阈值与局部宽度；四组定向测试共 47 项通过，日志为 `build/validation/android-tablet-layout/updated-tests.log`。

另外加载项目字体、BiliIcons 和 MaterialIcons，离线渲染 600×960、1024×600、1440×900 的推荐页预览，检查三列／四列、两行标题、作者与计数排版。图片位于 `build/validation/android-tablet-layout/previews/`，使用空封面和离线样本，不代表在线推荐接口或设备截图。当前无运行中的调试应用，DTD 发现和热重载尝试未能连接应用。

`tool/check.ps1 -SkipPub` 最终通过格式、静态分析、打包边界脚本及 3217 项测试：根应用 2585、`bili_api` 456、`bili_player` 81、`bili_danmaku` 93、`bili_mux` 2。另有 10 项 mux 原生用例因未配置 `BILI_MUX_LIBRARY` 跳过，不作为原生集成通过；日志为 `build/validation/android-tablet-layout/check-final.log`。首轮全量检查指出两项旧列数断言，[懒网格生命周期回归](../../test/shared/ui/sliver_grid_lifecycle_test.dart)已同步至新阈值，仍验证宽度／字号变化后正确重算及滚动时保留挂载卡片；该文件 10 项定向测试通过。

本轮修改 Flutter 布局阈值，没有修改原生播放或依赖。widget 验证不代表 Android 平板真实触控、系统非线性字号或三端设备验收；尚未构建本轮 Android/macOS 安装包。

## 前序实施记录

2026-10-25 晴湾第五轮按用户反馈收紧窄屏留白：共享网格在局部可用宽度小于 600 时列间距从 20 改为 10，其他宽度保持 20；原 300/440 两列及 940 三列边界不变。推荐、热门、首页内容和历史通过 `SliverCardGridPadding` 在未扣边距宽度小于 600 时使用左右 12，否则 20。搜索沿用既有窄屏 12px 留白。卡片字段、封面比例、字阶、行间距和业务不变，390px 内容区的双列卡宽从 165 增至 178。共享网格/懒列表 17 项回归通过（`build/validation/qingwan/fifth-grid-tests.log`），覆盖局部宽度与整个窗口不同、断点/大字体以及滚动时保留已挂载卡片。全量与构建结果见[晴湾实施记录](../ui-redesign/implementation.md)，本轮不进行设备界面验收。

2026-10-06 统一公共视频卡计数展示：播放数与弹幕数均在 `VideoCard` 内格式化，数值和十进制计数文本使用同一万/亿规则（含 10000、100000000 边界，保留一位小数）。接口已提供的缩写文字原样保留；空白文本回退数值，真实 0 显示 0，缺失计数显示横杠。封面文字、布局测量与无障碍标签使用同一次格式化结果。收藏夹内的视频与稍后再看经现有 `HomeVideoCard` 自动使用该规则；API/Repository 继续保留原始计数，不在各列表重复格式化。

计数统一验证：新增三项公共卡片 widget 回归，覆盖数值/数字文本、万/亿边界、文本优先级、既有缩写保留、空白回退、0/缺失与无障碍标签一致性。`tool/check.ps1 -SkipPub` 通过根应用和三个包的格式、静态分析与测试：根应用 868、API 269、播放器 22、弹幕 32，共 1191 项；日志为 `build/video-card-count-check.log`。本轮使用离线样本，未进行真实账号列表读取或 Windows/Android/macOS 实机界面验证。

2026-10-11 播放页稍后再看队列的独立行卡片也接入公共 `compactCountLabel`，并移除直播卡片独有的千缩略参数；三处统一按万／亿规则处理数字和十进制文本。折叠状态保留与轻量动效见 [队列验证](watch-later-queue.md)，直播计数边界见 [直播卡片人气缩略](live-card-count.md)。

2026-10-06 按本机官方哔哩哔哩客户端接入封面悬停放大、悬停静音自动播放、移开停止的真实视频预览与右上角添加稍后再看按钮，公共网格和个人主页横向投稿卡共用交互组件；当前行为、容量与验证边界见 [视频卡悬停预览](video-card-hover.md)。

2026-10-06 已将我的收藏和个人主页收藏夹内的视频接入同一公共卡片，补齐收藏资源统计并共用网格尺寸；最新页面范围及验证见 [收藏子标签与视频卡片](favorites-tabs.md)。下面的“三处”和测试数量保留前序验证快照。

2026-10-06 后续将“稍后再看”的“全部”和“未看完”接入同一 `HomeVideoCard → VideoCard` 与 `ResponsiveCardGrid`，显示封面、播放/弹幕数量、时长、两行标题、作者和发布时间；作者入口继续独立打开用户主页，视频点击沿用现有播放入口，缺少 bvid 的资源保留原有不可播放卡片。沿用已有端点与字段映射，没有新增依赖或修改原生播放。

上述卡片改动时点播仅采纳本地进度；后续已按用户要求接入 [云端进度上报与本地优先续播](cloud-playback-progress.md)。`toview` 的云端 `progress=-1` 仍仅用于“未看完”筛选，云端续播另从当前分 P 的播放器信息读取。

2026-10-06 修正稍后再看播放量映射：此前共用视频映射只读取 `play`，但 `toview` 使用 `stat.view`，使卡片把已有播放量显示为缺失的横杠。现在先读取 `view`，保留收藏资源 `cnt_info.play` 的兼容；真实 0 次与缺失字段仍分别显示 0 和横杠。协议回归覆盖“全部”和“未看完”的正常计数、0 次及缺失字段，并复查既有收藏计数和共用卡片布局测试。本轮使用脱敏 fixture，未读取真实账号稍后再看列表。

本次播放量修复在当前工作区运行 `tool/check.ps1 -SkipPub` 通过：根应用 693、API 包 227、播放器包 16、弹幕包 21 项，共 957 项；根应用与三个包格式检查、静态分析通过。新增两项稍后再看协议回归；日志为 `build/watch-later-count-check.log`。

2026-10-06 再次核查计数链路，确认上述播放量修复已经存在于当前源码。本轮没有重复改动计数映射：Web GET `/x/v2/history/toview` 的 `data.list[].stat.view`／`stat.danmaku` 经 [HomeClient](../../packages/bili_api/lib/src/clients/home_client.dart) 转成 `ApiHomeEntry.playCountText`／`danmakuCountText`，[ApiHomeRepository](../../lib/features/feed/data/api_home_repository.dart) 原样传给 `HomeEntry`，再由 [HomeVideoCard](../../lib/features/feed/presentation/home_feed_cards.dart) 传给公共 `VideoCard`。缺失值保持空文本并显示横杠，数字 0 或字符串 `"0"` 显示 0，未用缺失值伪造统计。收藏的 `cnt_info.play`／`cnt_info.danmaku` 仍按既有格式解析。

字段依据来自只读核对 kernel 的 [ViewLaterResponse.cs](../../../bili-kernel/src/Services/Services.User/Core/Models/ViewLaterResponse.cs)、[VideoStatusInfo.cs](../../../bili-kernel/src/Services/Services.User/Core/Models/VideoStatusInfo.cs) 和 [VideoAdapter.cs](../../../bili-kernel/src/Services/Services.User/Core/Adapters/VideoAdapter.cs)：稍后再看 `stat.view` 明确是播放数，`stat.danmaku` 是弹幕数，适配器使用这两个统计。UWP 的 [WatchlaterItemModel.cs](../../../biliuwp-lite/src/BiliLite.UWP/Models/Common/User/WatchLater/WatchlaterItemModel.cs) 没有声明统计字段，不能据此判断端点不返回统计；只借鉴协议字段职责，没有复制 C# 代码或资源。kernel 模型还声明了 `view_text_1`／`right_text`，但其适配器未使用，本轮没有据此新增未经 Web 登录响应证实的回退路径。

本轮新增两个子标签各一项协议回归，覆盖字符串计数、缺少整个 `stat` 和仅返回一种统计的情况，复查正常整数、0 次和“未看完”筛选。仅计数核查阶段的 `dart test test/home_client_test.dart test/favorites_client_test.dart` 共 27 项通过；首页布局与公共卡片定向 22 项通过；修改的协议测试格式检查和定向静态分析通过。本轮未读取真实账号稍后再看列表，不能将脱敏手写样本和 widget 验证记为登录接口或 Windows/Android/macOS 实机验收。

同日[视频卡操作菜单](video-card-menus.md)扩展了稍后再看 `aid` 元数据，以十进制文本与 BVID 分别保留，不改变已有计数映射。缺少 BVID 但有合法 `aid` 的失效条目保留封面和统计，并可按 `aid` 删除；没有可识别身份仍报告协议失败。补充大整数、非法 ID 与正常／失效混合列表回归后，上述 API home/favorites 定向检查为 33 项通过。

稍后再看本轮验证：`tool/check.ps1 -SkipPub` 全量通过，根应用 647、API 包 207、播放器包 16、弹幕包 21 项测试通过，共 891 项；根应用与三个包格式检查、静态分析通过。扩展已有首页布局测试，覆盖两个稍后再看子标签在 320/800/1920 像素宽、两倍字体下使用公共卡片并保留统计、时长、作者和日期，定向 17 项通过。检查日志为 `build/watch-later-cards-check.log`。本轮未进行真实账号列表或 Windows/Android/macOS 实机界面验证；云端进度结论来自现有代码核查。

## 页面行为

2026-10-25 继续收紧窄屏留白：共享网格的可用宽度小于 600 逻辑像素时，列间距由 10 改为 6，行间距由 24 改为 16；列表分配宽度小于 600 时，左右内边距各由 12 改为 4。推荐、热门、历史及首页直播／影视卡片共用该规则，搜索结果也接入同一内边距组件并保留宽屏 28 的边距。390 宽度的双列视频卡由每张 178 增至 188，封面保持 16:9；网格仍按父容器实际宽度计算，原有列数与大字体阈值保持。

本轮共享卡片、懒加载生命周期、首页布局／直播／影视和搜索的定向 59 项 Widget 测试通过，覆盖 320／390 窄屏、大字体、连续调整宽度和宽屏布局；已检查 390 宽度的离线搜索渲染图。`tool/check.ps1 -SkipPub` 的格式、静态分析和打包边界检查通过，根测试 2357 项通过、1 项失败：同期窗口修改中的 `window_service_test.dart` 用例 `main close waits for application cleanup with playback open` 预期 2 次清理、实际 1 次。未修改该窗口逻辑；单独补完四包格式、分析和测试，API 456、播放器 81、弹幕 93、封装 2 项通过，封装的 10 项原生测试因未配置 `BILI_MUX_LIBRARY` 跳过。日志为 `build/narrow-video-cards-tests-final.log`、`build/narrow-video-cards-check-final.log` 和 `build/narrow-video-cards-packages.log`。未发现运行中的 DTD/debug 应用，无法热重载；本轮未构建安装包或进行设备验收。

三处使用 [VideoCard](../../lib/shared/ui/video_card.dart)，统一 16:9 圆角封面、封面底部播放/弹幕图标与时长、两行标题和作者/日期。保留封面失败占位、作者独立跳转、鼠标悬停、键盘激活及历史播放进度。搜索继续高亮关键词和显示 UP 图标；推荐隐藏 UP 图标，可显示浅橙色推荐理由；视频动态隐藏 UP 图标及“投稿视频”标签，不展示推荐理由。

2026-10-06 修正窄卡片元信息布局：原封面信息在可用宽度小于 210、作者信息小于 260 逻辑像素时直接拆行，导致内容明明能放下也出现两行。封面现按当前字体、文字缩放、实际统计/时长文本及图标间距测量，仅在确实不足时将时长移至下一行；统计能完整放下时不再等分宽度而提前省略。作者、推荐理由和日期保持同一行，UP 主名称使用扣除理由、日期及间距后的剩余宽度，最多一行并在放不下时省略；作者入口仍按实际名称宽度响应。标题明确占用卡片可用宽度，保持最多两行、超出显示省略号。

2026-10-10 公共视频卡与播放页右侧相关推荐卡的标题被两行省略时，鼠标悬停标题显示完整名称 tooltip；能完整显示的标题不弹提示。两处共用 `HighlightedText` 的可选截断提示，按标题实际可用宽度、当前字体、系统文字缩放和搜索高亮文本测量，公共卡片的更多操作按钮占用空间也计入。提示只由鼠标悬停触发，标题点击、触屏打开视频与封面预览沿用既有行为。公共卡片和播放页定向 32 项 widget 测试通过，覆盖长／短标题、悬停完整文本、宽度／两倍字体变化、搜索高亮、菜单占位及点击跳转；日志为 `build/video-title-tooltip-tests.log`。本轮未进行 Windows／Android／macOS 实机界面验收，没有修改原生播放。

本轮 `tool/check.ps1 -SkipPub` 全量通过根应用与四个包的格式、静态分析及测试：根应用 1627、API 379、播放器 34、弹幕 72、封装包 2，共 2114 项通过；封装包的 7 项原生测试因未设置 `BILI_MUX_LIBRARY` 按既有配置跳过。检查日志为 `build/video-title-tooltip-check.log`；本轮未构建应用。

推荐理由从协议模型经过 FeedRepository 传到领域模型，不由页面请求或解析网络数据。只显示接口返回的非空文字，不根据本地账号状态猜测“已关注”，也不合成点赞理由。视频动态保留服务端的缩略计数和发布时间文字，避免将“2万”误当作精确播放数。

[ResponsiveCardGrid](../../lib/shared/ui/responsive_card_grid.dart) 以 300 逻辑像素常规卡宽、20 像素列距自动计算列数并均分可用宽度；大字体提高最小宽度。2026-10-06 调整手机宽度下的两列阈值：扣除页面内边距后的可用宽度达到 300 逻辑像素即可排两列，每张至少 140；不足时保留一列。三列及更宽布局继续按常规卡宽计算，默认三列起点仍为 940；两倍字体时，两列起点提高到 440。普通网格和懒加载网格共用该计算。搜索取消原 1680 像素宽度上限。在 1895 像素测试窗口下，视频区域为五列、每张约 352 像素，填满除两侧 28 像素内边距以外的区域。推荐及视频动态使用同一网格计算；富图文动态仍使用现有居中列表。

封面字号调整（2026-10-07）：播放量、弹幕数和时长按整张 `VideoCard` 的实际布局宽度使用三档基础字号：小于 180 逻辑像素为 10，180 至小于 240 为 11，240 及以上为 12。图标及信息间距按同一比例调整，系统文字缩放继续生效。选定档位后仍按真实字体、统计/时长文本和可用宽度测量，仅在确实放不下时将时长移至下一行。标题和作者字号保持原有规则。

2026-10-07 首页直播、番剧、国创与放映厅统一使用 `ResponsiveCardGrid`：替换直播约 340／影视约 250 逻辑像素的独立列数计算和 16 像素间距，卡宽、列数与普通视频共用上述规则，列距 20、行距 24。推荐、时间表、索引、追番、直播分区／关注／记录和放映厅各分类沿用同一入口。影视 `season` 卡片去掉额外外边距，使 16:9 封面铺满分配的卡宽；直播作者／热度／分区和影视更新信息继续保留，文字区域按内容与系统文字缩放取自然高度。网格变化沿用当前查询和列表，不重新请求内容。

## 协议与来源

沿用推荐端点 `/x/web-interface/index/top/feed/rcmd`：`api.bilibili.com`、Web、GET、Cookie 可选、WBI、JSON，无 CSRF。分页与既有取消、账号 epoch、deadline 和有限读重试策略保持一致。新增可选 `rcmd_reason.content` 映射，并兼容纯文本 `rcmd_reason`；空值、空内容及非文本内容均不产生标签。

视觉参考本次用户提供的三张截图；只读查看相邻 kernel 的 [RecommendVideoResponse.cs](../../../bili-kernel/src/Services/Services.Media/Core/Models/RecommendVideoResponse.cs)、[CuratedPlaylistResponse.cs](../../../bili-kernel/src/Services/Services.Media/Core/Models/CuratedPlaylistResponse.cs)、[VideoAdapter.cs](../../../bili-kernel/src/Services/Services.Media/Core/Adapters/VideoAdapter.cs) 及 UWP 的 [RecommendItemModel.cs](../../../biliuwp-lite/src/BiliLite.UWP/Models/Common/Recommend/RecommendItemModel.cs)、[RecommendRcmdReasonStyleModel.cs](../../../biliuwp-lite/src/BiliLite.UWP/Models/Common/Recommend/RecommendRcmdReasonStyleModel.cs)，仅参考字段职责。自行编写 Dart/Flutter，不复制新代码、schema、图片或图标，不修改相邻仓库。已有 Bili 图标继续使用已登记资源。

游客只读烟测入口为 [recommendation_smoke.dart](../../packages/bili_api/tool/recommendation_smoke.dart)，不加载真实账号或输出凭据。此次返回 20 条推荐视频，非空推荐理由为 0；登录推荐理由的真实返回尚未验证。协议样本覆盖“已关注”“3万点赞”、嵌套/纯文本、缺失/空白/错误类型。

## 验证

2026-10-07 直播与影视响应式网格：新增四项 [首页网格回归](../../test/features/feed/home_responsive_cards_test.dart)，覆盖四频道所有子标签、可用宽度 299／300／939／940／1880 的列数和铺满、两倍字体下 439／440 边界、连续窗口调整、20／24 像素间距、16:9 封面与查询复用。首页布局、自动分页与公共视频网格定向共 50 项测试通过；`tool/check.ps1 -SkipPub` 全量通过根应用和三个包的格式检查、静态分析与测试：根应用 970、API 282、播放器 22、弹幕 32，共 1306 项。日志为 `build/home-responsive-cards-tests.log` 和 `build/home-responsive-cards-check.log`。本轮未进行 Windows／Android／macOS 实机界面验证，没有修改原生播放。

2026-10-07 三档封面字号：共享卡片与网格定向 15 项测试通过。新增回归使用实际 HarmonyOS Sans 字体，覆盖 170/179/180/220/239/240/300 逻辑像素卡宽、连续宽度更新、截图中的播放量/弹幕数及小时级时长完整单行显示，并确认双倍字体继续放大且空间不足时拆行。`tool/check.ps1 -SkipPub` 全量通过：根应用 966、API 包 282、播放器包 22、弹幕包 32，共 1302 项；根应用与三个包格式检查、静态分析通过。日志为 `build/video-card-font-tiers-check.log`。本轮未进行 Windows/Android/macOS 实机界面验证，没有修改原生播放。

2026-10-06 窄卡片元信息修正：共享卡片与网格定向 11 项测试通过。新增回归用实际 HarmonyOS Sans 字体验证 140/183/220 逻辑像素宽时截图样本的统计、时长、作者和日期无需拆行，并覆盖长标题、长作者、搜索高亮、推荐理由、UP 图标及双倍字体下的省略与动态宽度。已检查标准浅色、双倍字体深色的离线渲染预览，文件在 `build/video-card-layout-preview/`。`tool/check.ps1 -SkipPub` 全量通过：根应用 715、API 包 227、播放器包 16、弹幕包 21 项，共 979 项；四处格式检查和静态分析通过。日志为 `build/video-card-layout-check.log`。本轮未进行 Windows/Android/macOS 实机界面验证，没有修改原生播放。

2026-10-06 手机网格阈值调整：相关卡片、首页、搜索及个人主页定向 58 项测试通过，覆盖 360/375/393/412/430 逻辑像素手机宽度扣除留白后的两列、300/940 列数边界及两倍字体。`tool/check.ps1 -SkipPub` 全量通过：根应用 709、API 包 227、播放器包 16、弹幕包 21 项，共 973 项；根应用与三个包格式检查、静态分析通过。日志为 `build/mobile-grid-tests.log` 和 `build/mobile-grid-check.log`。本轮未进行 Android/macOS 实机界面验证。

- [共享卡片测试](../../test/shared/ui/video_card_variants_test.dart)：页面显示差异、关键词高亮、16:9、播放进度、220/300/360 像素宽、双倍字体与明暗主题。
- [网格测试](../../test/shared/ui/video_grid_test.dart)：1880 像素区域五列铺满、自动换行、窄窗口、键盘/鼠标反馈及封面失败。
- [首页布局](../../test/features/feed/home_layout_test.dart)、[推荐页面](../../test/features/feed/feed_screen_test.dart)：共享组件、动态移除标签、服务端缩略计数/日期保留、推荐理由仅在推荐频道出现。
- [搜索页面](../../test/features/search/search_screen_test.dart)：1895 像素五列铺满、各内容跳转、窄窗/字体缩放、排序筛选及滚动恢复。

截图使用离线样本并通过 widget 渲染检查。Android/macOS 和登录后的推荐/视频动态尚未实机验证；本次没有修改原生播放。

本次验证快照中，根应用 489、API 包 156、播放器包 16、弹幕包 10 项测试通过，共 671 项。本次修改的 16 个应用/测试文件定向静态分析通过；三个包静态分析通过，播放器/弹幕包格式检查通过。Windows Release 构建成功，产物为 `build/windows/x64/runner/Release/bili_lite.exe`。

已运行 `tool/check.ps1`；工程同时有账户/私信等文件继续修改，全量脚本复查先遇到这些文件的格式问题，随后遇到私信页类型错误，最新一次再次停在其他文件的格式检查。本次卡片文件没有报告问题；未修改或回退这些并行改动，不能将脚本整体记为通过。检查输出保存在 `build/shared-video-cards-check.log`，各项单独验证日志在同目录 `shared-video-cards-*.log`。
