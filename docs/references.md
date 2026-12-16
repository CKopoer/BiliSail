# 参考项目、证据与采用边界

消息提醒和助手跳转只读对照[官方 Android 客户端](https://dl.hdslb.com/mobile/latest/android64/iBiliPlayer-bili.apk) 9.24.0（9240300，SHA-256 `640808d91a9b8c51efe9056a984cddba3a67a99e2509dce52eb6b91dc0c1d09d`）的提醒模型、[官方消息站前端](https://s1.hdslb.com/bfs/static/2233-monorepo/message-pc/static/js/index.24d6ff5c.js)的客服路由和 [PiliPlus `b361d3e8`](https://github.com/bggRGjQaUbCoE/PiliPlus/tree/b361d3e80baaa4471d06229574159303a4929a19/lib) 的 `grpc/bilibili/app/im/v1`、`pages/whisper/widgets/item.dart`、`utils/extension/three_dot_ext.dart`、`pages/whisper_detail/widget/chat_item.dart`、`utils/app_scheme.dart` 和 `pages/webview/view.dart`。仅核对协议字段、折叠页类型和链接分发行为，使用已有 Protobuf 读取器和 WebView 依赖独立实现。未引入参考项目源码、生成文件、资源或二进制。见[未读状态与助手网页](validation/grpc-messages-and-favorites.md)。

2026-11-28 只读核对 Bili-Space 的独立 SVG、内联路径、官网资源快照、SVGA 与本地交互动效。视频详情、精选和动态的首批互动图标使用独立绘制的 Flutter 图形。具体来源和实现见 [Bili-Space 图标来源与 BiliSail 互动图标](ui-redesign/bili-space-icons-2026-11-28.md)。

2026-11-17 播放底层对齐只读核对 PiliPlus `217fb54f51f6764176319bbdedab2a7522d75401` 的 `lib/plugin/pl_player/controller.dart`、`lib/utils/storage_pref.dart`、`models/hwdec_type.dart` 及其锁定的 media-kit 核心 `73771ec38176be2d984a3049c28177bce23b54a0`；核对本机两应用实际 libmpv／FFmpeg 版本与固定 mpv 的 curl／lavf 源码。独立实现 HTTP 路径、同步、音频、seek 和解码队列行为对齐；无 GPLv3 应用源码／资源复制、相邻仓库／Pub 缓存修改或依赖替换。逐项采用边界及受控失声复现见[底层对齐记录](validation/piliplus-playback-parity-2026-11-17.md)。

2026-11-17 评论链接只读参考 PiliPlus `217fb54f51f6764176319bbdedab2a7522d75401` 的评论富文本、`ReplyContent.jumpUrl` 和视频 scheme 分发，核对其实际 overrides／锁文件。仅借鉴服务端链接标题、行内图标和 BV／AV 视频身份的职责，独立实现本项目纯 Dart 解析、协议字段映射与共享评论组件；未复制 GPLv3 应用源码／资源、修改相邻仓库或依赖。来源、行为及验证见[专项记录](validation/comment-video-links-2026-11-17.md)。

2026-11-17 起，在线点播和直播按 PiliPlus 的 mpv 缓存配置和明确网络错误重试，移除半窗口、累计缓冲、时钟故障推断及启动换线。此前记录中的策略属于历史实现。行为对照与验证见[点播与直播的原生缓存和网络重试](validation/piliplus-network-retry-2026-11-17.md)。

2026-11-15 Android 直出 HDR 色彩修复，只读核对 PiliPlus `217fb54f51f6764176319bbdedab2a7522d75401` 的播放器创建入口及实际媒体 overrides／锁文件，并核对其锁定视频插件 `bggRGjQaUbCoE/media-kit` 的 `85f0a69ea66b100882b27a3375c72e5155375343` 中 Android 默认 `gpu` 输出。借鉴保留硬解并由 GPU 完成色彩映射的职责，独立实现本项目 HDR 媒体提示和按源规范化输出；未复制参考源码／资源，未修改相邻仓库、Pub 缓存或固定媒体依赖。见[原因、来源与验证](validation/hdr-direct-output-2026-11-15.md)。

2026-11-14 Windows Release 正常输入 EOF 误判修复，只读核对 PiliPlus `217fb54f51f6764176319bbdedab2a7522d75401` 的 `lib/plugin/pl_player/controller.dart` 中 SDK 缓存／缓冲订阅、明确错误判断及当前位置重开职责。实际核心和库插件锁定 `My-Responsitories/media-kit` 的 `73771ec38176be2d984a3049c28177bce23b54a0`，视频锁定 `bggRGjQaUbCoE/media-kit` 的 `85f0a69ea66b100882b27a3375c72e5155375343`。借鉴正常播放交由原生、应用依据故障证据恢复的边界，独立删除本项目的 EOF 时间戳差值启发式；未复制 GPLv3 应用代码／资源或修改参考仓库、依赖及 Pub 缓存，见[专项记录](validation/windows-release-dash-eof-2026-11-14.md)。

2026-11-14 历史续播和自动 CDN 选线只读核对同一 PiliPlus `cab0114a21ce7fad5b90b9a4d788d35d313d25f9` 的 `lib/utils/storage_pref.dart`（默认 `CDNService.backupUrl`）、`lib/utils/video_utils.dart`（优先普通镜像，跳过 `os=mcdn`／302 节点）及 `lib/plugin/pl_player/controller.dart`（EDL 分轨与 `Media(start: seekTo)`）。核对实际 overrides／锁文件：核心及库插件 `My-Responsitories/media-kit` 固定 `73771ec38176be2d984a3049c28177bce23b54a0`，视频 `bggRGjQaUbCoE/media-kit` 固定 `85f0a69ea66b100882b27a3375c72e5155375343`。仅采用默认选线行为，独立实现返回地址的稳定排序；没有复制 GPLv3 应用代码／资源，没有引入相邻运行时依赖、修改媒体 fork／Pub 缓存或复制参考项目的代理及 host 改写回退。见[续播记录](validation/resume-startup-cdn-2026-11-14.md)。

2026-11-14 点播预读断流恢复只读核对 PiliPlus `cab0114a21ce7fad5b90b9a4d788d35d313d25f9` 的 `lib/plugin/pl_player/controller.dart` 中缓存订阅、错误处理与 `refreshPlayer`，以及 `lib/utils/storage_pref.dart` 的 `initBuffer`／`initLiveBuffer`。实际核心和库插件固定 `My-Responsitories/media-kit` 的 `73771ec38176be2d984a3049c28177bce23b54a0`，视频包固定 `bggRGjQaUbCoE/media-kit` 的 `85f0a69ea66b100882b27a3375c72e5155375343`。PiliPlus 的点播错误重试还要求 buffering 且缓冲值为零，没有覆盖缓存仍能播放的提前恢复；本项目独立实现错误触发的媒体线路探测和有限会话恢复，没有复制 GPLv3 应用源码／资源、修改相邻仓库或 Pub 缓存。见[专项记录](validation/prefetch-network-recovery-2026-11-14.md)。

2026-11-13 B站扩展投屏只读核对 MIT 的 NeoBV `6c8ce4bbf82f43681cc6c5e46cd4f8c9b9b71bf6`、GPLv3 的 Danmu TV `d28b8aed03e6da6df47469ac22771dc40ae228f4`；直播地址投屏只读参考 GPLv3 的 Pure Live `1a60607cdd308132afcd85cd562f404109499633`。仅采用内容身份、压缩／编码格式、服务发现与控制的协议事实，独立实现领域模型、能力分流和仓储，无参考应用源码／资源／抓包凭据复制。精确源码路径、依赖许可和验证边界见 [DLNA 投屏](validation/dlna-casting.md)。

2026-11-12：已移除 fvp／MDK，当前仅使用 media_kit。历史文档中的双后端实现、SDK、命令及测试记录保留当时事实，不再作为现行入口；清理与设置兼容见[移除记录](validation/fvp-removal-2026-11-12.md)。

2026-11-12 评论装扮对齐只读参考 PiliPlus `cab0114a21ce7fad5b90b9a4d788d35d313d25f9` 的 `lib/pages/video/reply/widgets/reply_item_grpc.dart` 和 `lib/common/widgets/translucent_row.dart`，核对实际 overrides／锁文件。借鉴头像与作者信息共同排版、装扮靠右的职责，结合本项目 52 像素装扮实现整组垂直居中；未复制 GPLv3 源码／资源、修改相邻仓库或依赖，见[评论样式与验证](validation/official-client-typography-2026-11-09.md)。

2026-11-12 追番只读参考 PiliPlus `cab0114a21ce7fad5b90b9a4d788d35d313d25f9` 的 `lib/http/api.dart`、`lib/http/video.dart` 和 `lib/http/pgc.dart`，核对状态读取及追番／取消端点、季编号与 CSRF。仅采用协议事实，独立实现本项目仓储、控制器和主题按钮，未复制 GPLv3 应用源码／资源或修改依赖，见[PGC 追番](validation/pgc-follow.md)。

2026-11-12 视频合集工具栏只读参考 PiliPlus `cab0114a21ce7fad5b90b9a4d788d35d313d25f9` 的 `lib/pages/episode_panel/view.dart` 和 `lib/pages/video/view.dart`，核对实际 overrides／锁文件。仅借鉴定位、显示排序与倒序播放职责，独立实现合集卡片与领域播放顺序，未复制 GPLv3 应用源码／资源、修改相邻仓库或依赖，见[来源与验证](validation/video-collection-controls-2026-11-12.md)。

2026-11-11 风控处理只读参考 PiliPlus `cab0114a21ce7fad5b90b9a4d788d35d313d25f9` 的热门精选、设备 SPI／激活及 Gaia 验证职责。独立实现共享请求策略、设备上下文和测试，未复制 GPLv3 应用代码、随机指纹或资源，未修改相邻仓库或依赖；精确路径、采用边界与未线上验收项见[请求风控](validation/api-risk-control-2026-11-11.md)。

2026-11-11 动态菜单与投票只读参考 PiliPlus `4fce4bb5a35c425aee759ef9263352316a29e355` 的动态作者菜单、详情、保存、投票和 HTTP／模型职责；核对实际 overrides／锁文件，独立实现本项目管理端口、状态覆盖、编辑草稿及响应式投票，无源码／资源复制或依赖变化。路径、采用限制和验证见[动态操作菜单与投票](validation/dynamic-operations-and-voting-2026-11-11.md)。

2026-11-11 动态投票查看只读参考 PiliPlus `cab0114a21ce7fad5b90b9a4d788d35d313d25f9` 的投票卡片／正文、详情、模型及 HTTP 端点；核对实际 overrides／锁文件，仅采用协议事实与交互职责，独立实现。未复制 GPLv3 应用代码／资源或修改参考仓库、媒体依赖，详见[投票来源与验证](validation/dynamic-poll-viewing-2026-11-11.md)。

2026-11-11 动态投稿继续只读参考 PiliPlus `4fce4bb5a35c425aee759ef9263352316a29e355` 的发布／富文本、表情、用户选择、投票及直播预约页面与HTTP协议。核对其实际overrides和锁文件，仅借鉴能力和协议事实，独立实现本项目的自适应表单与账号草稿，没有复制GPLv3应用源码／资源、修改相邻仓库或增加依赖；精确路径、采用范围及验证见[动态发布能力](validation/dynamic-publishing-parity-2026-11-11.md)。

2026-11-10 独立话题页与动态发布只读参考 PiliPlus `4fce4bb5a35c425aee759ef9263352316a29e355` 的话题、发布、图片上传和话题选择职责，并核对官方话题举报 H5 的公开请求格式。独立实现应用内收藏／举报、共享草稿与发布流程，没有复制应用源码／资源或修改相邻仓库；协议、公开脚本摘要和验收边界见[独立话题页与动态发布](validation/dynamic-publishing-and-topic-page-2026-11-10.md)。

2026-11-10 动态话题外跳定位只读核对 PiliPlus `4fce4bb5a35c425aee759ef9263352316a29e355` 的 `lib/utils/app_scheme.dart` 中移动端 `/topic-detail` 与 app URI 分发，以及动态独立话题与富文本入口。独立实现身份优先、已知链接识别和应用内名称回退，未复制 GPLv3 应用源码／资源、修改相邻仓库或依赖。复现与验证见[动态话题外跳修复](validation/dynamic-topic-navigation-2026-11-10.md)。

2026-11-09 应用内话题和动态展示修复继续只读参考 PiliPlus `4fce4bb5a35c425aee759ef9263352316a29e355` 的 `lib/pages/dynamics_topic/`、`lib/http/{api,dynamics,constants}.dart`、话题 top／feed 模型、`lib/common/widgets/text_more/` 和 `lib/pages/dynamics/widgets/additional_panel.dart`。借鉴话题 GET、排序／折叠职责、实际文本溢出检测和预约的 `status == type` 规则；独立编写 API、领域、控制器、页面与排版测量，没有复制 GPLv3 应用源码或资源，没有修改相邻仓库、依赖或媒体 fork。来源、协议、行为与离线验证见[应用内话题与动态展示修复](validation/dynamic-topics-and-text-2026-11-09.md)。

2026-11-09 动态内容重构只读参考 PiliPlus `4fce4bb5a35c425aee759ef9263352316a29e355` 的 `lib/models/dynamics/result.dart`、`lib/pages/dynamics/widgets/{content_panel,module_panel,additional_panel,rich_node_panel,video_panel}.dart`、`lib/pages/dynamics_detail/view.dart` 及 `lib/utils/app_scheme.dart`。核对实际 overrides／锁文件后，只借鉴内容字段、信息层次和宽窄屏职责，独立实现解析与 Flutter UI；未复制 GPLv3 应用源码或资源，未修改相邻仓库或更换媒体依赖。逐类功能对照、官方目标动作边界与验证见[动态内容与详情重构](validation/dynamic-content-redesign-2026-11-09.md)。

2026-11-09 fvp 恢复后停帧定位只读核对 PiliPlus `4fce4bb5a35c425aee759ef9263352316a29e355` 的 `lib/plugin/pl_player/controller.dart` 及实际 overrides／锁文件。借鉴原生时钟同步、直接控制和原生缓冲事件的职责划分，独立修复本项目 MDK 桥的首次时钟接入窗口；未复制 GPLv3 应用源码／资源、修改相邻仓库或更换媒体依赖。实际日志、精确依赖与验证见[专项记录](validation/fvp-resume-clock-2026-11-09.md)。

2026-11-09 番剧续播只读参考 PiliPlus `4fce4bb5a35c425aee759ef9263352316a29e355` 的 `lib/utils/page_utils.dart`、`lib/models_new/pgc/pgc_info_model/{result,user_status,user_progress}.dart`、`lib/http/{search,video}.dart` 和 `lib/pages/video/controller.dart`。借鉴明确剧集／最近观看剧集／首集的选择顺序，以及 PGC 独立进度职责；独立实现本地优先、Web season 秒数读取和账号／取消边界，未复制 GPLv3 应用源码、资源或引入依赖，未修改相邻仓库。字段单位另核对本地 bili-kernel `PgcDetailResponse.cs`。精确来源和离线验证见[番剧续播修复](validation/pgc-resume-2026-11-09.md)。

2026-11-08 Android fvp 音频定位修复继续只读参考 PiliPlus `265f879fa85973b4bf885bde2562f1007f1013b8` 的 `lib/plugin/pl_player/controller.dart`，借鉴原生同步／缓存和薄控制器职责，独立处理 MDK 暂停音频 seek 的平台限制。Windows 对照、实际 SDK 产物偏差、GPLv3／SDK 范围及回归见[音频定位记录](validation/android-fvp-seek-audio-2026-11-08.md)。

2026-11-08 后续跳转／准备流程继续只读参考 PiliPlus `265f879fa85973b4bf885bde2562f1007f1013b8` 的播放器控制器、视图和缓存设置，独立实现两后端共用的一次目标确认、直接继续和实际缓冲提示。许可、源码范围、原生差异及本次验证见[专项记录](validation/piliplus-seek-flow-2026-11-08.md)。

2026-11-08 播放进度／缓存／跳转简化只读参考 PiliPlus `265f879fa85973b4bf885bde2562f1007f1013b8` 的 `lib/plugin/pl_player/controller.dart`、`lib/utils/storage_pref.dart` 以及实际 overrides／锁文件。借鉴原生缓存、事件订阅与统一 seek 职责，独立实现，未复制 GPLv3 应用源码／资源、修改相邻仓库或更换媒体依赖。具体采用范围、撤回代理续读的行为变化和未构建／实机边界见[专项记录](validation/player-control-simplification-2026-11-08.md)。

2026-11-08 直播聊天只读参考 PiliPlus `265f879fa85973b4bf885bde2562f1007f1013b8` 的牌子协议、点亮标记、颜色和昵称前展示职责，独立实现牌子／等级及正文选择。未复制 GPLv3 应用源码或资源，未修改相邻仓库；精确路径、旧版字段参考及验证边界见[专项记录](validation/live-chat-medals-selection-2026-11-08.md)。

2026-11-08 关注／粉丝卡片和我的关注管理只读参考 PiliPlus `265f879fa85973b4bf885bde2562f1007f1013b8` 的关注、分组、搜索与黑名单交互和 Web 协议；精确路径、独立实现范围及离线验证见[专项记录](validation/profile-relations-2026-11-08.md)。未复制 GPLv3 源码或资源，未修改相邻仓库或引入依赖。

2026-11-05 UP 主主页应用内举报只读参考 PiliPlus `265f879fa85973b4bf885bde2562f1007f1013b8` 的 `lib/common/widgets/dialog/report_member.dart`、`lib/http/member.dart` 与 `lib/http/api.dart`。仅采用多选内容/可选单选理由的交互职责，以及空间 Web Cookie/CSRF 端点、字段和布尔 `status` 响应；独立实现本项目代码，未复制 GPLv3 应用源码或资源、未修改相邻仓库或增加依赖。编码、单次写入与未验收边界见[应用内举报](validation/profile-report-2026-11-05.md)。

2026-11-05 空间与消息反馈修复继续只读参考 PiliPlus `265f879fa85973b4bf885bde2562f1007f1013b8`。空间核对头图、装扮、徽章、隐私与用户操作；消息核对会话排列、助手入口及通知子页职责。具体源码、当前公开脚本和采用范围分别记录在[空间修复](validation/profile-fixes-2026-11-05.md)、[私信修复](validation/private-message-fixes-2026-11-05.md)及[通知布局](validation/message-notification-layout-2026-11-05.md)。独立实现本项目代码，未复制 GPLv3 应用源码或资源，未修改相邻仓库；离线测试及未验收边界见[汇总记录](validation/profile-message-fixes-2026-11-05.md)。

2026-11-05 主页重构只读参考 PiliPlus `265f879fa85973b4bf885bde2562f1007f1013b8` 的 `lib/pages/member/view.dart`、`member/widget/user_info_card.dart`、`member_home/view.dart`、`member_video_web/season_series/controller.dart`、`member_season_series/controller.dart`、`http/member.dart` 及对应空间模型。仅采用头图/头像/统计的信息层级、原图预览、资料/主页操作和合集/追番浏览职责，以及 Web 请求参数和响应字段；独立编写 Flutter/Riverpod 与纯 Dart 模型，未复制 GPLv3 应用源码、资源或 schema，未修改相邻仓库或增加依赖。方案与验证边界见[主页重构方案](ui-redesign/profile-redesign-2026-11-05.md)。

2026-11-05 消息重构只读参考 PiliPlus `3565a2031fbdca180d03fad9999e48b4b0f7a4b5` 的消息首页、会话行、富消息展示及 Web 管理端点。仅采用交互职责和协议字段，独立实现 Flutter/Riverpod 页面及纯 Dart 模型，未复制 GPLv3 应用源码、资源或 gRPC schema；具体路径、当前官方脚本核对及验证边界见[消息中心重构](validation/messages-redesign-2026-11-05.md)。

2026-11-01 只读核对相邻 PiliPlus `936072449e82e3d90c28c728c0087bf5136fa441` 的 pubspec 与锁文件，按用户要求直接采用其锁定的 MIT 播放器和弹幕依赖。没有复制 GPLv3 的应用源码；完整来源、许可及适配见[依赖切换](validation/piliplus-dependencies-2026-11-01.md)。

检查日期：2026-10-05。两个参考项目只读查看，未修改它们。设计阶段未调用真实接口；随后实现首版时已进行游客公开 API 和 Windows 媒体烟测，结果见 [实测记录](validation/m0-results.md)。以下路径按三个仓库在同一父目录下给出；在其他机器上可按仓库名、提交和相对路径定位。

## 1. 来源快照

发送色板与自定义颜色另只读参考同一 PiliPlus 提交 `936072449e82e3d90c28c728c0087bf5136fa441` 的 [发送面板](../../PiliPlus/lib/pages/video/send_danmaku/view.dart) 与 [RGB 选择器](../../PiliPlus/lib/pages/setting/slide_color_picker.dart)。仅采用普通 RGB 预设值和交互职责，独立实现，未复制其 GPLv3 应用源码或资源；采用范围、固定依赖与验证见 [发送样式面板](validation/danmaku-send-style-picker.md)。

弹幕区域与发送样式修复只读参考 PiliPlus 提交 `936072449e82e3d90c28c728c0087bf5136fa441` 的 [弹幕适配](../../PiliPlus/lib/plugin/pl_player/utils/danmaku_options.dart)、[发送面板](../../PiliPlus/lib/pages/video/send_danmaku/view.dart)、[视频控制器](../../PiliPlus/lib/pages/video/controller.dart) 与 [发送请求](../../PiliPlus/lib/http/danmaku.dart)。仅参考配置比例、会话保留发送样式和成功回显行为，独立实现，未复制 GPLv3 应用源码、资源或新增依赖；来源锁文件、修复原因和验证边界见 [显示区域与发送样式](validation/danmaku-display-area.md)。

2026-10-28 CDN 扩展只读参考同一 PiliPlus 提交 `936072449e82e3d90c28c728c0087bf5136fa441` 的 [CDN 目录](../../PiliPlus/lib/models/common/video/cdn_type.dart)、[选择与测速](../../PiliPlus/lib/pages/setting/widgets/select_dialog.dart)、[URL 行为](../../PiliPlus/lib/utils/video_utils.dart) 和 [设置入口](../../PiliPlus/lib/pages/setting/models/video_settings.dart)。仅借鉴节点信息、交互与公开视频分段测速的行为，独立实现设置仓储／控制器／UI 和有界传输；未复制 GPLv3 应用源码或引入依赖，具体替换边界、原始备用与在线结果见 [CDN 设置与测速](validation/video-cdn.md)。

2026-10-16 按用户指定只读参考 [PiliPlus](../../PiliPlus/README.md)（`936072449e82e3d90c28c728c0087bf5136fa441`），并修改用户的 [media-kit fork](../../media-kit/README.md)。PiliPlus 应用为 GPLv3，仅借鉴行为；其实际使用的两个 media-kit 分支为 MIT，移植保留版权头并记录精确提交。采用内容、各分支差异、弹幕独立优化、原生资产和验证边界见 [移植记录](validation/piliplus-media-kit-port.md)。

2026-10-10 密集弹幕优化另只读查看用户指定的 [dart_simple_live](../../dart_simple_live/README.md)，提交 `ba828e6783b176ea5709fcd09f0eb01dfaceeb51`。其 [播放器弹幕入口](../../dart_simple_live/simple_live_app/lib/modules/live_room/player/player_controls.dart) 与 [添加消息入口](../../dart_simple_live/simple_live_app/lib/modules/live_room/player/player_controller.dart) 使用 `canvas_danmaku ^0.2.7`。项目许可为 GPL-3.0；没有复制其源码、资源或状态管理。

另外从 [pub.dev](https://pub.dev/packages/canvas_danmaku/versions/0.3.3) 下载并核验 `canvas_danmaku` 0.2.7 与当前 0.3.3 的源码归档（MIT，SHA-256 分别为 `98fd90f257ffe93bd6a0bd857d92f40172767fc77ffb48b2379ac692e62150eb`、`1ff071d027b1cf3320d4b58ff1aee6811de51ce39b5b5773c2e0d7693e02d401`）。参考段落复用、预渲染图像、单 Ticker 与资源释放思路，独立实现现有弹幕包中的调度预算和有界文字图像缓存；生产代码没有复制实现或新增依赖。归档在忽略目录 `artifacts/danmaku-performance/`；0.3.3 的解压副本仅将包内自引用改为相对路径，以运行隔离的原生对照，保留其 MIT LICENSE，未修改相邻仓库或原始归档。对比和采用理由见 [密集弹幕性能优化](validation/danmaku-performance.md)。

| 项目 | 本地提交 | 观察 |
| --- | --- | --- |
| bili-lite（现名 BiliSail） | 本次交付时尚无提交 | 已从设计阶段初始化为 Flutter 0.1.0 Windows 预览工程；源码版本以本地交付文件为准 |
| biliuwp-lite | `baf7e7591e8dc2fe012cf1e7ba54a056dec7f3b0` | C#/UWP 客户端，Views/ViewModels/Services 与播放器等模块 |
| bili-kernel | `e26f6dbd071e20d4220806fcff7bd675f3c29fc5` | C#/.NET API 包装，抽象、服务、鉴权、解析器、Protobuf |

用户提供的“跨平台框架比较”对话作为需求背景：采用 Flutter，并关注 Android/Windows/macOS、视频/直播/弹幕与 Rust 可扩展性。对话中的星级评价和性能概括不作为基准数据；本方案对关键依赖另外查阅维护方资料，并安排实测。

## 2. UWP → Flutter 的映射

2026-10-07 评论 IP 属地只读参考 [CommentApi.cs](../../biliuwp-lite/src/BiliLite.UWP/Models/Requests/Api/CommentApi.cs)、[CommentItem.cs](../../biliuwp-lite/src/BiliLite.UWP/Models/Common/Comment/CommentItem.cs) 和 [CommentReplyControlModel.cs](../../biliuwp-lite/src/BiliLite.UWP/Models/Common/Comment/CommentReplyControlModel.cs) 的 `reply_control.location` 字段。仅借鉴协议语义，未复制源码、样式或资源；Flutter 展示沿用当前日期行的文字样式，结果与在线验证边界见 [评论验证](validation/video-comments.md#评论-ip-属地2026-10-07)。

2026-10-08 评论被 @ 用户只读参考 [UWP 评论 schema](../../biliuwp-lite/src/BiliLite.gRPC/bilibili/main/community/reply/v1/reply.proto) 和 [bili-kernel 评论 schema](../../bili-kernel/src/BiliKernel.Grpc/bilibili/main/community/reply/v1.proto) 中的 `Content.at_name_to_mid` 字段，并以实际 Web JSON 返回的 `at_name_to_mid_str`、`at_name_to_mid` 和 `members[].uname/mid` 核对。仅借鉴字段职责，独立实现 Dart 解析与 Flutter 主页入口，未复制 schema、源码或资源，不新增运行时依赖；在线样例与验证边界见 [评论验证](validation/video-comments.md)。

| 已查看入口 | 借鉴点 | Flutter 落点/调整 |
| --- | --- | --- |
| [App.xaml.cs](../../biliuwp-lite/src/BiliLite.UWP/App.xaml.cs) | 启动、服务注册、窗口/会话初始化 | `app/bootstrap` + Provider 组合根；避免任意访问静态 ServiceProvider |
| [RegisterServiceExtensions](../../biliuwp-lite/src/BiliLite.UWP/Extensions/RegisterServiceExtensions.cs) | 服务生命周期区分 | 显式 Provider 作用域，注入构造器，取消/释放受所有权约束 |
| [MainPageViewModel](../../biliuwp-lite/src/BiliLite.UWP/ViewModels/Common/MainPageViewModel.cs)、[ViewModels](../../biliuwp-lite/src/BiliLite.UWP/ViewModels) | 导航/设置与 Home/Search/Video/Live 等功能分组 | 自适应 AppShell + feature 目录，保留产品能力而非 XAML 布局 |
| [MainPage.xaml](../../biliuwp-lite/src/BiliLite.UWP/MainPage.xaml)、[HomePage.xaml](../../biliuwp-lite/src/BiliLite.UWP/Pages/HomePage.xaml)、[DefaultHomeNavItems](../../biliuwp-lite/src/BiliLite.UWP/Models/Common/Home/DefaultHomeNavItems.cs) | 本轮多标签条、顶部频道、搜索及账号工具位置；本机已安装 UWP 的推荐/热门页也已实际查看 | Dart 工作区状态和自有 Flutter 控件；仅参考布局与交互，不复制 XAML、图标字体或图片 |
| [IBiliPlayer](../../biliuwp-lite/src/BiliLite.UWP/Player/IBiliPlayer.cs) | 播放控制、事件、单文件/分离媒体形态 | `PlayerEngine` + `ResolvedMediaSource` + `PlaybackSnapshot` |
| [BasePlayerController](../../biliuwp-lite/src/BiliLite.UWP/Player/Controllers/BasePlayerController.cs)、[States](../../biliuwp-lite/src/BiliLite.UWP/Player/States) | 播放/暂停/屏幕状态分离 | 明确播放状态机和正交字段，统一管理资源 |
| [ISubPlayer](../../biliuwp-lite/src/BiliLite.UWP/Player/SubPlayers/ISubPlayer.cs)、[WebPlayer](../../biliuwp-lite/src/BiliLite.UWP/Player/WebPlayer) | 后端差异隔离、多种直播格式 | `MediaKitEngine`；WebView 不是本项目默认播放路径 |
| [IDanmakuController](../../biliuwp-lite/src/BiliLite.UWP/Services/Interfaces/IDanmakuController.cs) | 弹幕设置、显示模式、独立控制器 | 与播放器无库级耦合的 DanmakuController |
| [弹幕设置](../../biliuwp-lite/src/BiliLite.UWP/Controls/Settings/VideoDanmakuSettingsControl.xaml)、[播放器滑条](../../biliuwp-lite/src/BiliLite.UWP/Controls/PlayerControl.xaml) | 顶部距离默认 0、播放器范围 0–200／步长 4、顶部边距语义 | 独立实现设置保存与点播／直播轨道区域计算；未复制源码或资源，见 [顶部距离验证](validation/danmaku-top-margin.md) |
| [FrostMasterDanmakuController](../../biliuwp-lite/src/BiliLite.UWP/Services/FrostMasterDanmakuController.cs) | Canvas 动画与弹幕绘制适配 | Flutter Canvas/TextPainter，不依赖 Win2D/Windows.UI 类型 |
| [IDownloadService](../../biliuwp-lite/src/BiliLite.UWP/Services/Interfaces/IDownloadService.cs)、[DownloadService](../../biliuwp-lite/src/BiliLite.UWP/Services/DownloadService.cs) | 下载、暂停恢复、索引和文件 | 独立任务状态机与存储，下载服务不直接维护页面 ViewModel |
| [WbiKeyService](../../biliuwp-lite/src/BiliLite.UWP/Services/WbiKeyService.cs) | WBI key 获取与缓存 | API 层 WbiKeyProvider，新增单飞与重签预算 |
| [AccountApi](../../biliuwp-lite/src/BiliLite.UWP/Models/Requests/Api/AccountApi.cs) | Web/TV 二维码、Cookie 刷新入口 | MVP Web auth profile；其他方式按能力单独接入 |
| [WindowSizeService](../../biliuwp-lite/src/BiliLite.UWP/Services/WindowSizeService.cs)、[IWindowSizeProvider](../../biliuwp-lite/src/BiliLite.UWP/Services/Interfaces/IWindowSizeProvider.cs) | 窗口能力接口化 | PlatformServices + 桌面适配，移动有合理无操作实现 |

本轮播放控件、视频动态与设置另参考 [DynamicPageViewModel](../../biliuwp-lite/src/BiliLite.UWP/ViewModels/Home/DynamicPageViewModel.cs)、[播放设置](../../biliuwp-lite/src/BiliLite.UWP/Controls/Settings/PlaySettingsControl.xaml)、[弹幕设置](../../biliuwp-lite/src/BiliLite.UWP/Controls/Settings/VideoDanmakuSettingsControl.xaml)，并实际查看本机安装的 UWP 视频动态/播放界面和官方桌面端直播列表。只借鉴信息层次与交互，自行实现 Flutter 控件；来源与端点验证见 [本轮记录](validation/ui-controls.md)。

这是针对具体入口的架构映射，不是全仓库代码审计。UWP 的 Windows Runtime、Win2D、WebView 播放桥接、后台下载和注册方式需要重做平台适配；成熟功能范围不等于接口都仍然在线可用。

播放页双标签与评论本轮另外实际查看官方桌面“哔哩哔哩”客户端的示例视频，参考简介内图标操作、嵌套合集和同侧栏楼中楼详情；这一轮的视觉参考不是 UWP。评论协议定位使用 [CommentAPI.cs](../../biliuwp-lite/src/BiliLite.UWP/Models/Requests/Api/CommentAPI.cs) 的 Comment／Reply／Like／ReplyComment，合集使用视频详情响应的 `ugc_season`。只采用协议字段和交互职责，未复制 C#、图片、字体或其他资源；没有扩大未明确的许可范围。结果见 [播放页与评论交互](validation/video-comments.md)。

## 3. bili-kernel → Dart 的映射

影视/直播内置播放本轮另外查看本机 UWP 番剧首页与影视选集界面，以及 `SeasonDetailPage.xaml`、`SeasonAPI.cs`、`LiveDetailPage.xaml`、`LiveRoomAPI.cs`。只借鉴交互职责和协议字段，未复制 C#、schema、图片或新增资源；不增加相邻仓库运行时依赖。实际采用与端点验证见 [影视与直播内置播放](validation/content-playback.md)。

后续影视侧栏以用户指定的 **官方桌面“哔哩哔哩”** 为视觉参考，已实际查看其“名侦探柯南（中配）”播放页；这是对前序 UWP 影视布局的调整。直播 SC 仅参考相邻 `LiveRoomAPI.RoomSuperChat`、`LiveRoomViewModel.LoadSuperChat` 和 `LiveRoomSuperChatModel` 的协议字段，自行实现 Web 读取与 Flutter 交互，不复制 App 签名或参考代码。结果见 [影视侧栏与直播 SC](validation/pgc-live-sidebar.md)。

首页悬浮刷新与回顶部本轮参考用户提供的本机客户端截图；图片缓存与状态保留另外只读查看 [PerformanceSettingsControl.xaml](../../biliuwp-lite/src/BiliLite.UWP/Controls/Settings/PerformanceSettingsControl.xaml)、[RecommendPage.xaml.cs](../../biliuwp-lite/src/BiliLite.UWP/Pages/Home/RecommendPage.xaml.cs) 和 [DynamicPage.xaml.cs](../../biliuwp-lite/src/BiliLite.UWP/Pages/Home/DynamicPage.xaml.cs)。自行编写 Flutter/Dart 控件、滚动检查和有界图片缓存，不复制参考实现或新增图片资源；本轮未操作已安装客户端实机验收，详见 [首页刷新、自动分页与图片缓存](validation/feed-scroll-image-cache.md)。

2026-10-06 视频封面缩略图另只读参考 [ImageCompressionConvert.cs](../../biliuwp-lite/src/BiliLite.UWP/Converters/ImageCompressionConvert.cs)、[RecommendPage.xaml](../../biliuwp-lite/src/BiliLite.UWP/Pages/Home/RecommendPage.xaml) 的 `200h` 和 [VideoListView.xaml](../../biliuwp-lite/src/BiliLite.UWP/Controls/VideoListView.xaml) 的 `140w`。仅借鉴给原地址追加 CDN 尺寸参数、保留已有处理地址的规则，复用本项目既有 WebP 缩略图生成器，独立实现随显示尺寸/屏幕缩放选择档位；没有采用参考源码或资源，不扩大许可范围。实际传输对比与验证见 [图片缓存记录](validation/feed-scroll-image-cache.md#视频封面-cdn-缩略图)。

用户空间另参考本机 **哔哩哔哩 UWP 4.8.18.0** 的个人中心、关注列表和 UP 主主页，以及 [UserInfoPage.xaml](../../biliuwp-lite/src/BiliLite.UWP/Pages/UserInfoPage.xaml)、[UserDetailAPI.cs](../../biliuwp-lite/src/BiliLite.UWP/Models/Requests/Api/User/UserDetailAPI.cs)、[UserDetailViewModel.cs](../../biliuwp-lite/src/BiliLite.UWP/ViewModels/User/UserDetailViewModel.cs)。本轮仅参考交互和协议字段，自行编写 Flutter/Dart；不新增资源复制或相邻仓库运行时依赖。结果见 [用户主页验证](validation/user-profile.md)。

| 已查看入口 | 借鉴点 | Flutter/Dart 落点 |
| --- | --- | --- |
| [README](../../bili-kernel/README.md)、[BiliService 示例](../../bili-kernel/src/Samples/Bili.Console/BiliService.cs) | 可组合的 API 服务 | `bili_api` 的模块化 clients，按阶段引入 |
| [BiliApis](../../bili-kernel/src/BiliKernel.Abstractions/Bili/BiliApis.cs) | 接口族与路径集中管理 | EndpointSpec，补齐 method/profile/auth/retry/response 格式 |
| [BiliHttpClient](../../bili-kernel/src/BiliKernel.Core/Http/BiliHttpClient.cs) | HTTP/Protobuf 传输边界 | 可注入 transport，系统 TLS，完整 framing 验证 |
| [BiliAuthenticator](../../bili-kernel/src/BiliKernel.Core/Authenticator/BiliAuthenticator.cs)、[执行设置](../../bili-kernel/src/BiliKernel.Core/Authenticator/BiliAuthorizeExecutionSettings.cs) | Cookie/token/CSRF/签名策略分离 | ApiProfile + 会话快照，按端点鉴权 |
| [TV AuthorizeClient](../../bili-kernel/src/Authorizers/Authorizers.Tv/Core/TvAuthorizeClient.cs) | 授权生命周期和取消 | AuthRepository；MVP 改为 Web QR，TV 实现只作参考 |
| [Resolvers](../../bili-kernel/src/Resolvers) | 凭据存储接口可替换 | CredentialStore；实际使用系统安全存储 |
| [PlayerService](../../bili-kernel/src/Services/Services.Media/PlayerService.cs)、[PlayerClient](../../bili-kernel/src/Services/Services.Media/Core/PlayerClient.cs) | 详情/播放/PGC/直播源、操作、消息分离 | 对应各 Client，PlaybackResolver 统一源模型 |
| [DashMediaInformation](../../bili-kernel/src/BiliKernel.Abstractions/Models/Media/DashMediaInformation.cs)、[LiveMediaInformation](../../bili-kernel/src/BiliKernel.Abstractions/Models/Media/LiveMediaInformation.cs) | 点播音视频轨道与直播线路不同模型 | DashPairSource / LiveSource，不都压成一个 URL |
| [DanmakuClient](../../bili-kernel/src/Services/Services.Media/Core/DanmakuClient.cs)、[dm v1.proto](../../bili-kernel/src/BiliKernel.Grpc/bilibili/community/service/dm/v1.proto) | 元信息、分段与 Protobuf 消息 | 有界分页/解码，协议 fixture；采用 schema 前记录来源 |
| [SubtitleClient](../../bili-kernel/src/Services/Services.Media/Core/SubtitleClient.cs) | 字幕索引与内容分开获取 | 字幕 metadata/cue 分离 |
| [VideoDiscoveryClient](../../bili-kernel/src/Services/Services.Media/Core/VideoDiscoveryClient.cs)、[SearchClient](../../bili-kernel/src/Services/Services.Search/Core/SearchClient.cs) | 分类/推荐/排行/搜索及不同分页 | Catalog/Search Repository，保留 cursor 语义 |
| [FavoriteService](../../bili-kernel/src/Services/Services.User/FavoriteService.cs)、[MyClient](../../bili-kernel/src/Services/Services.User/Core/MyClient.cs)、[ViewHistoryClient](../../bili-kernel/src/Services/Services.User/Core/ViewHistoryClient.cs) | 用户资产与历史 API 定位 | LibraryRepository，scope 隔离、云/本地进度合并 |

### 不能照搬的具体实现

- `BiliHttpClient` 构造中存在无条件接受证书的回调：本项目保持系统证书验证。
- `BiliHttpClient.CreateRequest(Uri, IMessage)` 把消息长度写入单个 byte：本项目如接 gRPC 要支持完整 32 位长度及标准状态/压缩处理。
- `PlayerClient.GetLiveSocketMessagesAsync` 单次读取固定 4096 字节缓冲并传给解析器：本项目按 message/packet 实际长度处理，验证合包、分片和解压边界。
- `PlayerService.GetVideoPageDetailAsync` 捕获广义异常后改走 REST：本项目仅对已分类的兼容性故障启用登记过的降级，取消、权限、风控不进入此路径。
- NativeCookies/NativeToken resolver 中的 `cookie.json`、`token.json` 示例存储：本项目凭据进入安全存储，不放工作目录或普通配置文件。

以上来自当前快照的实现细节，用来约束迁移；不据此推断整个参考项目的安全性或当前维护状态。

## 4. 许可与来源记录

### 点击模式播放控件补充参考（2026-10-08）

本轮按用户指定只读查看本地 `dart_simple_live` 提交 `ba828e6783b176ea5709fcd09f0eb01dfaceeb51` 的 [player_controller.dart](../../dart_simple_live/simple_live_app/lib/modules/live_room/player/player_controller.dart)（`PlayerStateMixin` / `PlayerGestureControlMixin`）和 [player_controls.dart](../../dart_simple_live/simple_live_app/lib/modules/live_room/player/player_controls.dart)。参考单击显隐、双击全屏、显示后 5 秒隐藏、控件操作重新计时，以及 200 毫秒过渡的职责；桌面悬停与滑动位置动画按本项目点击／动态模式及现有布局调整，两种模式均采用透明度过渡，其余交互调整仅用于点击模式。

根 [LICENSE](../../dart_simple_live/LICENSE) 为 GPL-3.0 文本。本次只借鉴交互行为，独立编写 Flutter 控件与生命周期处理，没有复制源码、样式、图标或其他资源，也没有增加参考项目运行时依赖或修改相邻仓库。实现与验证边界见 [点击模式控件验证](validation/responsive-player.md#点击模式自动隐藏与淡入淡出2026-10-08)。

2026-10-06 登录扩展另只读查看 K 的 BiliApis/TVAuthorizeClient，以及 U 的 AccountApi、LoginVM、LoginDialog 和 bili_gt.html。K 当前快照只有密码／App 登录常量，没有完整密码／短信客户端；U 有对应 App 协议与交互。最终采用内嵌官网登录页，独立编写 Flutter 适配和安全会话接入；未复制参考源码、22/33 图片或 gt.js，未把 App/TV token 混入 Web 会话。依赖、来源链接和验证边界见 [登录验证](validation/password-sms-login.md)。

用户后续指定的 [dart_simple_live dev](https://github.com/xiaoyaocz/dart_simple_live/tree/dev)，本轮固定提交 `bccd2ba2e77bc34b3e3a0897f1cb5e0b402afd2b`，仅只读参考移动端完整网页登录与 Cookie 获取职责，未复制其 GPL-3.0 源码或资源。其网页登录入口只对 Android/iOS 开放，桌面使用扫码／手动 Cookie；不能由此推导 Windows 密码／短信已提供。源码链接与对比见 [登录验证](validation/password-sms-login.md)。

本地 `bili-kernel` 根 [LICENSE](../../bili-kernel/LICENSE) 是 GPL-3.0 文本，但已查看的多个 C# 文件头写 MIT，存在需要厘清的来源信息。本地 `biliuwp-lite` 用 `rg --files` 搜索未找到 LICENSE 命名文件，这不等于可随意复制其代码或资源。

初始实现参考职责、协议入口和 UWP 实际界面，自行编写 Dart，没有复制 C# 或 Protobuf 文件。本轮按用户明确要求采用 `biliuwp-lite` 的业务图标字体、等级/认证图片和启动图标；具体来源、哈希和生成方法见 [资源清单](../assets/README.md)。2026-10-07 启动图标已替换为按 BiliSail 名称设计的小电视与船帆角标，当前采用第二轮 C 版；官网视觉参考、保留方案和提示词见 [品牌资源说明](../assets/branding/README.md)，业务图标的既有来源不变。本地参考仓库未找到明确覆盖这些资源的 LICENSE，本机预览采用不代表上游已授权开源或再分发。弹幕使用按公开 wire 字段编写的最小有界解析器，来源见 [API 验证记录](validation/api-endpoints.md)。测试媒体由本机 FFmpeg 的合成信号生成。依赖与原生来源见 [第三方说明](../THIRD_PARTY_NOTICES.md)。

项目自有源码采用 [GNU General Public License v3.0](../LICENSE)（`GPL-3.0-only`）。

### CI/CD 补充参考（2026-10-06）

本轮只读查看 `biliuwp-lite` 提交 `baf7e7591e8dc2fe012cf1e7ba54a056dec7f3b0` 的 [release.yml](../../biliuwp-lite/.github/workflows/release.yml)、[choco.yml](../../biliuwp-lite/.github/workflows/choco.yml) 和 [release-drafter.yml](../../biliuwp-lite/.github/release-drafter.yml)。仅借鉴手动选平台、打包、Release 草稿与产物上传职责，独立编写 Flutter/Dart 构建配置；未复制上游工作流代码、私有下载地址或凭据，未修改相邻仓库。采用范围沿用本节许可限制；新的 MSIX manifest 按 Microsoft 公开 schema 独立编写，工具与验证见 [CI/CD 与 MSIX](validation/ci-cd.md)。

### 快捷键和富评论补充参考

实际查看已安装的哔哩哔哩 UWP **4.8.18.0** 快捷键设置和评论区。对应源码为 [默认快捷键](../../biliuwp-lite/src/BiliLite.UWP/Models/Functions/BaseShortcutFunction.cs)、[快捷键设置](../../biliuwp-lite/src/BiliLite.UWP/Controls/Settings/ShortcutKeySettingsControl.xaml)、[评论成员模型](../../biliuwp-lite/src/BiliLite.UWP/Models/Common/Comment/CommentMemberModel.cs)、[表情 API](../../biliuwp-lite/src/BiliLite.UWP/Models/Requests/Api/EmoteApi.cs) 和 [表情模型](../../biliuwp-lite/src/BiliLite.UWP/ViewModels/EmoteViewModel.cs)。前文中“未复制图标/图片”的描述属于各历史阶段；当前采用范围以资源清单为准。功能验证见 [快捷键与富评论](validation/shortcuts-rich-comments.md)。

### 评论装扮与共享图片预览补充参考

评论图片与作者装扮本轮另对照用户提供的 UWP 评论截图，并只读查看 `CommentControl.xaml`、`CommentMemberModel.cs`、`CommentMemberUserSailingCardbgModel.cs`、`CommentMemberUserSailingCardbgFanModel.cs` 和 `ColorConvert.cs`。借鉴 `user_sailing.cardbg` 的右侧图片与 `NO.` 粉丝编号职责，独立实现 Flutter／Dart，没有复制新的源码、字体或图片；来源链接、复用边界和验证见 [评论图片与作者装扮](validation/comment-images-decorations.md)。

### 主页卡片与富动态补充参考

本轮对照用户提供的投稿截图，实际查看本机 UWP 的 UP 主投稿和空间动态页，并阅读 [UserInfoPage.xaml](../../biliuwp-lite/src/BiliLite.UWP/Pages/UserInfoPage.xaml)、[DynamicItemV2Control.xaml](../../biliuwp-lite/src/BiliLite.UWP/Controls/Dynamic/DynamicItemV2Control.xaml)、[DynamicV2Template.xaml](../../biliuwp-lite/src/BiliLite.UWP/Controls/Dynamic/DynamicV2Template.xaml)、[DynamicV2ItemViewModel.cs](../../biliuwp-lite/src/BiliLite.UWP/ViewModels/UserDynamic/DynamicV2ItemViewModel.cs) 和 [DynamicParseExtensions.cs](../../biliuwp-lite/src/BiliLite.UWP/Extensions/DynamicParseExtensions.cs)。参考横向封面/元信息布局、作者与发布时间层次、图文与转发的组合方式，使用现有 Web 动态端点返回的富文本与媒体字段独立实现 Flutter 组件。本轮未复制新的上游代码、图片或字体，未修改相邻仓库；远端表情按响应中的图片地址加载，不打包上游表情资源。验证见 [主页卡片与富动态](validation/profile-dynamic-style.md)。

### 用户页顶部与固定倍速补充参考

用户页顶部与倍速本轮继续对照本机 UWP 及 [UserInfoPage.xaml](../../biliuwp-lite/src/BiliLite.UWP/Pages/UserInfoPage.xaml)、[组合工具栏](../../biliuwp-lite/src/BiliLite.UWP/Controls/PlayerControlToolBarWithComboBox.xaml.cs)、[滑块工具栏](../../biliuwp-lite/src/BiliLite.UWP/Controls/PlayerControlToolBarWithSlider.xaml.cs)。借鉴信息排列及按可选倍速索引加减的语义，独立实现 Flutter；没有新增上游资源复制或相邻运行时依赖。普通标签继续播放是本项目本轮行为调整，依据现有单会话契约与回归验证，见 [用户页、倍速与标签播放](validation/profile-playback-rates.md)。

视频编解码设置另只读参考 [UWP 播放设置](../../biliuwp-lite/src/BiliLite.UWP/Controls/Settings/PlaySettingsControl.xaml) 的优先视频编码与后端选项，独立实现 Flutter/Dart。当前后端是 media_kit/libmpv，因此未采用 Microsoft Store 编码扩展提示、FFmpegInteropX 参数或 Web 播放器选项；没有复制新的上游代码/资源或修改相邻仓库。固定 SDK 核对、选择规则与本机六组原生样片验证见 [视频编解码设置](validation/video-codec-settings.md)。

### 直播表情与主页入口补充参考

本轮按用户要求只读参考 [LiveDetailPage.xaml](../../biliuwp-lite/src/BiliLite.UWP/Pages/LiveDetailPage.xaml)、[LiveDetailPage.xaml.cs](../../biliuwp-lite/src/BiliLite.UWP/Pages/LiveDetailPage.xaml.cs)、[LiveMessage.cs](../../biliuwp-lite/src/BiliLite.UWP/Modules/Live/LiveMessage.cs)、[LiveRoomHistoryDanmu.cs](../../biliuwp-lite/src/BiliLite.UWP/Models/Common/Live/LiveRoomHistoryDanmu.cs) 和 [LiveMessageHandleActionsMap.cs](../../biliuwp-lite/src/BiliLite.UWP/Models/Common/Live/LiveMessageHandleActionsMap.cs)，借鉴表情元数据、观看人数事件和基于 UID 的主页入口。独立实现 Dart/Flutter，远端表情按协议中的 URL 加载，不打包上游表情或复制源码；结果见 [直播表情与主页入口](validation/live-chat-profiles.md)。

### 视频标签补充参考（2026-10-06）

只读查看 `biliuwp-lite` 提交 `baf7e7591e8dc2fe012cf1e7ba54a056dec7f3b0` 的 [视频详情 XAML](../../biliuwp-lite/src/BiliLite.UWP/Pages/VideoDetailPage.xaml)、[标签点击处理](../../biliuwp-lite/src/BiliLite.UWP/Pages/VideoDetailPage.xaml.cs)、[详情 ViewModel](../../biliuwp-lite/src/BiliLite.UWP/ViewModels/Video/VideoDetailPageViewModel.cs) 和 [VideoAPI](../../biliuwp-lite/src/BiliLite.UWP/Models/Requests/Api/VideoAPI.cs)。借鉴标签列表与按名称搜索的交互及 Web 端点，独立编写 Dart／Flutter，没有复制新源码或资源，采用范围沿用第 4 节许可限制。协议与验证见 [视频标签与搜索](validation/video-tags.md)。

## 5. 外部一手资料

### 账号菜单与消息补充参考

本轮对照用户提供的头像菜单截图，读取 [HomePage.xaml](../../biliuwp-lite/src/BiliLite.UWP/Pages/HomePage.xaml)、[MessageApi.cs](../../biliuwp-lite/src/BiliLite.UWP/Models/Requests/Api/User/MessageApi.cs)、[MessagesPage.xaml.cs](../../biliuwp-lite/src/BiliLite.UWP/Pages/MessagesPage.xaml.cs)、[BiliMessageSession.cs](../../biliuwp-lite/src/BiliLite.UWP/Models/Common/Msg/BiliMessageSession.cs)、[BiliSessionPrivateMessage.cs](../../biliuwp-lite/src/BiliLite.UWP/Models/Common/Msg/BiliSessionPrivateMessage.cs)，以及内核的 [MessageService.cs](../../bili-kernel/src/Services/Services.User/MessageService.cs) 和 [MyClient.cs](../../bili-kernel/src/Services/Services.User/Core/MyClient.cs)。参考菜单信息、导航职责和 Web 会话/私信、未读、回复/@/点赞的协议字段；两仓库仍采用前文登记的提交快照。系统通知的独立 host/path 和字段另参考 [BiliChrome API 源码](https://github.com/EZ118/BiliChrome/blob/main/js/api/index.js)，并用本机已有 Web 会话只读验证。本轮独立编写 Dart/Flutter，没有新增复制上游代码、schema 或资源，也没有修改相邻仓库。许可范围沿用第 4 节限制，实际采用与验证见 [账号菜单与消息](validation/account-messages.md)。

### 用户主页关注与私信补充参考

2026-10-07 只读参考 [FollowAPI.cs](../../biliuwp-lite/src/BiliLite.UWP/Models/Requests/Api/User/FollowAPI.cs) 的 `fid`、`act=1/2`、[UserInfoPage.xaml.cs](../../biliuwp-lite/src/BiliLite.UWP/Pages/UserInfoPage.xaml.cs) 的目标用户私信导航，以及内核 [MyClient.cs](../../bili-kernel/src/Services/Services.User/Core/MyClient.cs) 的关注、历史消息和发送职责。两仓库当前 HEAD 仍分别为 `baf7e7591e8dc2fe012cf1e7ba54a056dec7f3b0`、`e26f6dbd071e20d4220806fcff7bd675f3c29fc5`。复用本项目已经接入的 Web Cookie/CSRF 客户端，不采用参考关注代码的 App token 假设；在应用内消息页打开聊天。独立实现 Flutter 导航与共用组件，没有新增复制上游代码、schema、资源或修改相邻仓库，采用范围沿用第 4 节。结果与线上验证边界见 [用户主页记录](validation/user-profile.md#2026-10-07关注与私信按钮)。

### 自建收藏夹编辑补充参考

自建收藏夹卡片按用户补充截图显示内容数、私密锁和创建日期，编辑交互与 `folder/edit` 参数只读参考 [EditFavFolderDialog.xaml](../../biliuwp-lite/src/BiliLite.UWP/Controls/Dialogs/EditFavFolderDialog.xaml)、[EditFavFolderDialog.xaml.cs](../../biliuwp-lite/src/BiliLite.UWP/Controls/Dialogs/EditFavFolderDialog.xaml.cs) 和 [FavoriteAPI.cs](../../biliuwp-lite/src/BiliLite.UWP/Models/Requests/Api/User/FavoriteAPI.cs)。独立实现 Dart/Flutter，只参考职责与协议；没有复制新增源码/schema/资源、修改相邻仓库或增加运行时依赖。采用范围沿用第 4 节，线上只读与模拟写入的区别见 [收藏验证](validation/favorites-tabs.md)。

### 七类搜索补充参考

搜索页面按用户提供的官方 B 站截图调整分类栏、排序工具条、UP 主预览与视频卡片。协议只读参考 [SearchAPI.cs](../../biliuwp-lite/src/BiliLite.UWP/Models/Requests/Api/SearchAPI.cs)、[SearchVideoViewModel.cs](../../biliuwp-lite/src/BiliLite.UWP/ViewModels/Search/SearchVideoViewModel.cs)、[SearchArticleViewModel.cs](../../biliuwp-lite/src/BiliLite.UWP/ViewModels/Search/SearchArticleViewModel.cs)、[SearchUserViewModel.cs](../../biliuwp-lite/src/BiliLite.UWP/ViewModels/Search/SearchUserViewModel.cs)、[SearchClient.cs](../../bili-kernel/src/Services/Services.Search/Core/SearchClient.cs) 和 [BiliApis.cs](../../bili-kernel/src/BiliKernel.Abstractions/Bili/BiliApis.cs)。只采用端点、字段和交互职责，独立编写 Dart/Flutter；未新增复制上游源码、schema 或资源，未修改相邻仓库。现有等级/UP 图标沿用已登记资源。接口返回与综合排序差异通过游客只读烟测验证，见 [搜索分类与排序](validation/search-categories.md)。

### 视频卡菜单与稍后再看计数补充参考（2026-10-06）

标题右侧竖三点与入口范围按用户截图实现。只读参考 [RecommendPageViewModel.cs](../../biliuwp-lite/src/BiliLite.UWP/ViewModels/Home/RecommendPageViewModel.cs)、[WatchLaterAPI.cs](../../biliuwp-lite/src/BiliLite.UWP/Models/Requests/Api/User/WatchLaterAPI.cs) 和 [ViewLaterClient.cs](../../bili-kernel/src/Services/Services.User/Core/ViewLaterClient.cs) 的操作职责、删除 `aid` 参数与响应统计模型。UWP 推荐反馈使用 App 鉴权，因此实际 Web 反馈另核对 [官网首页脚本](https://s1.hdslb.com/bfs/static/shanks/laputa-home/assets/index-12fc55c2.js) 中的 `feedback/dislike` 表单和内容不感兴趣 `reason_id=1`，删除仍使用 `toview/del` 的 `aid`。独立编写 Dart/Flutter，没有复制上游源码、schema 或资源，也未修改相邻仓库；查阅公开脚本不等于真实账号写入成功。协议与验证边界见 [视频卡操作菜单](validation/video-card-menus.md) 和 [共享视频卡片](validation/shared-video-cards.md)。

下列资料在 2026-10-05 查阅，支撑选型与接口可能性；依赖与平台范围可能改变，以 M0 锁定版本及实测为准。

| 来源 | 本次用途 |
| --- | --- |
| [Flutter 架构建议](https://docs.flutter.dev/app-architecture/recommendations) | UI/数据分离、Repository、ViewModel 与依赖注入的依据 |
| [Flutter 平台支持](https://docs.flutter.dev/reference/supported-platforms) | 初始 OS/ABI 范围；避免只用插件声明推断平台下限 |
| [Flutter video_player 教程](https://docs.flutter.dev/cookbook/plugins/play-video) | 确认单用官方默认插件不足以覆盖 Windows 方案 |
| [media_kit](https://pub.dev/packages/media_kit) | 平台、音轨、headers、字幕和初始化/释放接口 |
| [fvp](https://pub.dev/packages/fvp) | libmdk 后端和替代播放器可行性 |
| [Riverpod 生命周期](https://riverpod.dev/docs/concepts2/auto_dispose) | 自动释放与取消/所有权设计 |
| [Dio](https://pub.dev/packages/dio) | HTTP、拦截器、取消和配置能力 |
| [Drift 平台支持](https://drift.simonbinder.eu/platforms/) | 本地 SQLite 跨平台方案 |
| [flutter_secure_storage](https://pub.dev/packages/flutter_secure_storage) | 系统凭据存储选型与平台接入要求 |
| [flutter_rust_bridge 平台说明](https://cjycode.com/flutter_rust_bridge/guides/cross-platform/overview) | Rust 扩展可行性，不作为提前引入的理由 |

### Android 导航性能补充参考（2026-10-26）

只读核对本地 PiliPlus 提交 `936072449e82e3d90c28c728c0087bf5136fa441` 的主导航、页面保留、推荐/动态/稍后再看、网格、图片及骨架实现，并对照 Android 官方 Navigation、ViewModel、Fragment 生命周期、RecyclerView 和 Compose 性能文档。仅借鉴状态/视图生命周期分开、页面头部归属和局部更新原则，独立修改本项目悬停订阅和重复裁剪；未复制 PiliPlus 的 GPLv3 源码或资源，未引入相邻运行时依赖。精确路径、依赖快照、采用边界与验证见[原生与 PiliPlus 导航对照](validation/android-navigation-reference-comparison-2026-10-26.md)。

### 统一 Web / App 登录（2026-10-28）

继续只读参考 PiliPlus `936072449e82e3d90c28c728c0087bf5136fa441` 的 `lib/http/login.dart`、`lib/pages/login/controller.dart`、`lib/utils/accounts/account.dart`；核对 HD 扫码的顶层 token 和 Cookie 列表。Cookie 登录补齐 token 曾核对 bili-kernel `e26f6dbd071e20d4220806fcff7bd675f3c29fc5` 的 `Authorizers/Authorizers.Tv/Core/TvAuthorizeClient.cs` 中 SignInWithCookiesAsync；该路径在真实旧会话探测失败后已按用户要求删除，密码/短信仅保存 Web 会话。独立编写 Dart，未复制参考应用源码/资源或新增依赖。数据/许可及未验证项见[统一登录](unified-login-design.md)。

### 密码／短信 App 登录（2026-11-15）

按用户要求只读对照 PiliPlus `217fb54f51f6764176319bbdedab2a7522d75401`（2.2.1）的 `lib/http/login.dart`、`lib/pages/login/controller.dart`、`lib/common/constants.dart` 和 `lib/utils/login_utils.dart`，独立实现 App 密码／短信、极验、绑定手机号验证及授权码换取双凭据。未复制 GPLv3 应用代码／资源或修改参考仓库。bili_api 直接使用项目已有版本的 MIT `pointycastle 4.0.0`；验证码脚本来自极验官方 HTTPS 服务。来源、端点、许可与验证边界见[专项记录](validation/password-sms-app-login-2026-11-15.md)。

## 6. 尚待实测或决定的事项

2026-10-27 推荐流设置只读参考本机 PiliPlus `936072449e82e3d90c28c728c0087bf5136fa441` 的推荐设置、过滤工具、推荐控制器与 HTTP 映射；App 接入进一步核对 `lib/utils/app_sign.dart`、`lib/common/constants.dart`、`lib/utils/accounts/account_manager/account_mgr.dart`、`lib/http/login.dart`、`lib/models/home/rcmd/result.dart` 和 `lib/utils/id_utils.dart`。独立实现十一项对应能力及 App 扫码授权，未复制 GPLv3 应用源码/资源、修改相邻仓库或导入其依赖。设备 buvid 与 App token 分开存储，token 只进系统安全存储。参考 lock 实际解析 crypto 3.0.7、dio 5.11.1；media-kit overrides 及锁定 fork 不随本轮采用，本项目继续使用现有依赖。对应范围与未测项见[推荐流设置](recommendation-settings-design.md)、[App 推荐设计](app-recommendation-design.md)。

2026-10-07 下载能力另只读查看 U 的 `Controls/Dialogs/DownloadDialog.xaml.cs`、`ViewModels/Download/DownloadDialogViewModel.cs`、`Services/DownloadService.cs`、`Services/BackgroundDownloadService.cs` 与 `Models/Download/*`，以及 K 的 `Services/Services.Media/Core/PlayerClient.cs`。仅借鉴端点、分轨、选集、队列和附属文件职责，独立编写 Dart/Flutter；不参考下载 XAML 样式、不新增源码/资源复制、不修改相邻仓库。采用范围和验证见 [下载方案](downloads.md)。

1. Web QR 与实际取得的 Cookie/refresh 信息是否满足 MVP 端点，游客可用范围如何。
2. media_kit 分轨路径、外部音轨 headers、原生库版本及三端硬解/生命周期；失败时 fvp 的对照结果。
3. HLS/HTTP-FLV 在目标设备上的稳定性、可用 codec、直播消息压缩版本。
4. 最低 OS、实际设备基线、Flutter/插件组合、包体积与发布方式。
5. 弹幕渲染预算是否达标，是否需要第三方 painter 或 Rust 的纯计算模块。
6. 参考实现、schema 和原生二进制的许可与分发声明。

这些事项已有 M0/M4 的决策出口。Windows 的已测子项见实测记录；其余仍不应被描述成已验证事实。

## 直播观看与历史类型（2026-11-07）

只读参考 PiliPlus `265f879fa85973b4bf885bde2562f1007f1013b8` 的进房上报、关注分页和历史类型身份；仅借鉴端点、字段与交互职责，独立实现本项目领域端口、Riverpod 控制器与共享风格卡片，未复制 GPLv3 应用源码／资源，未修改相邻仓库或增加依赖。精确源码路径、采用范围和验证边界见[专项记录](validation/live-history-types-2026-11-07.md)。
