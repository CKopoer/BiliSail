# 移动端小窗播放方案

**实现基线 · 2026-12-24 · master `4da13bc4`**

[打开可交互样稿](mobile-mini-player-preview.html) · [查看四种场景大图](mobile-mini-player-layouts.png) · [现有迷你窗记录](../validation/mini-player-2026-11-07.md)

在「设置 → 播放 → 开始播放」的「后台播放」下方选择 **小窗播放方式**。播放器保留一个小窗按钮。选 **应用内小窗**，点按钮就回到刚才的浏览页，视频悬在底栏上方。选 **应用外小窗**，点按钮请求系统画中画，可以切到其他应用看。两端共享应用内交互，系统部分分别使用 Android Activity PiP 和 iOS AVKit。

Android 默认应用外，以延续已有习惯。iOS 默认应用内。**返回时自动小窗** 默认关闭，只在应用内模式显示。原有返回、后台播放与手动暂停习惯都能保留。按 Home 键时沿用后台策略，不自动拉起画中画。

![从左到右依次为 Android 首页小窗、iOS 竖视频避让键盘、iOS 系统画中画模拟、设置项选择](mobile-mini-player-layouts.png)

## 已实现的行为与验证入口

以下说明对应当前代码。后文保留原设计及验收目标，样稿中可模拟的平台行为仍需用设备验证。

- 在设置页、播放器的播放配置和移动端更多播放选项中共用[方式选择面板](../../lib/shared/ui/mobile_mini_player_settings.dart)。设置快照升级到 85，保留原有后台播放偏好。更改方式不会移动当前小窗。系统明确不支持画中画时，设备本次使用应用内方式。系统拒绝请求或当前片源无法交付画面时，可以取消或仅本次使用应用内小窗。
- [工作区宿主](../../lib/shared/ui/mobile_mini_player.dart)位于导航内容之上、对话框之下。收起后保留源标签和原会话，播放页移除画面后才挂载浮窗。恢复时激活原标签，关闭时只暂停该会话。移动端使用[独立控件](../../lib/features/playback/presentation/mini_player.dart)，支持拖动、左右吸边、双指缩放、暂停、还原、关闭和点播进度。直播显示状态。精选和上下滑不自动创建小窗。
- [返回处理](../../lib/app/shell.dart)只在确认返回普通浏览页时询问当前播放页。全屏、页内返回、暂停、切回上一条媒体、听视频和投屏不自动收起。系统 Home 键沿用后台策略。
- [Android](../../android/app/src/main/kotlin/dev/bilisail/bilisail/PictureInPictureHandler.kt)复用系统 Activity PiP 与媒体会话。请求和退出事件按编号匹配。模式通知与 Activity 恢复或停止共同决定还原与关闭。进入回调缺失时查询实际模式。
- [iOS](../../ios/native/PictureInPicture.swift)由构建阶段加入 media-kit 插件，原生层按手柄定位已注册的视频输出。进入时在渲染线程将同一 mpv 实例切到软件渲染上下文，最长边限制为 960 像素。只投递最新已完成的像素缓冲到 AVSampleBufferDisplayLayer。退出后等前台恢复再重建 GL 渲染上下文。播放、暂停、跳转、还原和关闭交回原会话。独立的 HDR／杜比视界输出暂走应用内回退。
- [iOS 模拟器工作流](../../.github/workflows/ios-pip.yml)构建[独立入口](../../tool/validation/apple_pip_probe.dart)，播放仓库内视频并检查显示层接收帧、退出后播放继续。模拟器报告支持时另等 AVKit 启动回调。模拟器不能验证真机跨应用显示、硬件渲染切换和长时间功耗。按文末清单复核 iPhone、iPad 与 Android 真机。

### 已核验范围

[独立分支上的 iOS 模拟器检查](https://github.com/CKopoer/BiliSail/actions/runs/51593219512)使用提交 `9c3767e7` 构建 AVKit 桥，验证了同源渲染上下文切换、至少三帧入队、显示层进入渲染状态和退出后播放进度继续。该次运行返回 `system supported=false`，因此没有走系统窗口启动回调。系统按钮、切换应用、锁屏与真实 GPU 恢复仍需真机验收。

[通道测试](../../test/core/platform/picture_in_picture_service_test.dart)覆盖 Android 拒绝、还原、关闭和迟到事件，以及 iOS 暂停、定位边界、直播、还原、关闭和过期请求。[设置面板测试](../../test/shared/ui/mobile_mini_player_settings_test.dart)覆盖两端切换与能力降级。[播放面板测试](../../test/features/playback/playback_panel_test.dart)在两种平台、三种工作区模式验证返回、手动收起、还原、暂停、关闭、原播放进度和单一画面。单标签另验证全屏交接。

## 一分钟试用

下载 HTML 后直接用浏览器打开即可，无需启动服务。打开时直接展示应用内场景，左侧的场景切换不修改偏好。手机窄屏上，场景在顶部，演示选项在样机下方。

1. 在首页把小窗拖到左上角，切「动态」或「我的」。暂停小窗，点左上角还原，查看进度与暂停状态。再次进入后点右上角关闭，观察浏览页是否保持不动。
2. 点「播放设置 → 小窗播放方式」，选择应用内。开启「返回时自动小窗」，回到播放页开始播放，再按返回。暂停重试一次。
3. 选择应用外，再点播放页右上角小窗按钮。切换 Android／iOS 对照系统模拟。关掉「允许本次系统请求」后再试，选择「本次改用应用内小窗」，然后核对偏好。关闭「设备支持画中画」，查看禁用原因。
4. 切竖视频、直播、横屏与平板。双指缩放，鼠标可滚轮调节，聚焦小窗后可用方向键和加减键。勾选「弹起键盘」，取消「保持控件可见」后等 3 秒，或模拟切到后台。

样稿复用[播放器交互稿](mobile-player-controls-preview.html)的帆船、湖景与图标，其他封面和界面本地绘制。演示默认展开控件便于评审。时间、视频、桌面、键盘、系统能力和偏好保存均为本页模拟，刷新重置。导航与精选接管仅示意，未连接账号、请求媒体、调用系统 PiP 或修改客户端。**图中的 iOS 画中画是目标效果，需先通过真机出帧验证。**

## 1. 参考范围与现状

| 证据 | 能确认的行为 | 对哔帆的影响 |
| --- | --- | --- |
| [哔哩哔哩智能机的客户端更新目录](https://www.bilibili.com/read/mobile-readlist/rl32746) | 5.53、5.56、5.57 分别提到 iPad、UP 主稿件、番剧／电视剧小窗 | 普通视频和影视使用相同入口，兼顾平板 |
| [国内版 7.29.0 对照](https://www.bilibili.com/opus/795906832333799490)和 [iPhone 14 Pro、iOS 16、7.16.0 操作记录](https://jingyan.baidu.com/article/d5a880ebcf95dd52f047cc77.html) | 用户记录了视频右上角的小窗入口，以及播放设置中的应用内自动小窗 | 手动入口可直接找到，自动行为单独说明 |
| [2025 年操作说明](https://www.shihuishuo.com/m/78078.html)和[早期 iOS 直播记录](https://jingyan.baidu.com/article/75ab0bcb253b9e96864db2cc.html) | 有应用内／外自动小窗区分，早期直播支持尺寸预览和返回后右下角播放 | 借鉴场景命名、右下角起点和可调尺寸。按本需求将手动入口做成二选一 |

本轮未操作同版本 B 站真机，第三方教程的账号状态和部分设备信息未知。上表只作交互参考。以下默认值、尺寸、手势和技术路线均为哔帆提案，未推断官方内部实现。

### 为什么已有浮窗仍无法边看边逛

- [播放面板](../../lib/features/playback/presentation/playback_panel.dart)的 `_enterMiniPlayer` 先判断电视和桌面，再经 [PictureInPictureService](../../lib/core/platform/picture_in_picture_service.dart) 探测系统能力。目前只探测 Android，支持时直接进系统 PiP。Android 不支持和 iOS 都走 [FloatingMiniPlayer](../../lib/features/playback/presentation/mini_player.dart)。它可以拖动、右下角改变宽度，初始宽 280，默认靠右上，控件沿用通用迷你窗。窄屏普通播放器里的 `smallWindow` 仅表示工具栏紧凑。
- 这层浮窗由播放页持有。打开后原播放器区域变成黑色，当前页仍在底下。`didChangeDependencies` 发现页面不再活动、导航命令生效或页面销毁都会调用 `_dismissMiniPlayer`。只增加模式选择仍会在切页时消失。
- [WorkspaceTabs](../../lib/app/workspace_tabs.dart) 的 `returnFromPlayback()` 在单标签会关闭播放标签并清理媒体历史，`goBack()` 也可能切到上条媒体或释放页面。[路由作用域](../../lib/app/router.dart) 销毁时会调用 `playback.release`。把浮窗放在根 Overlay 再调用原返回命令，仍可能丢失会话。
- [PlaybackSession.deactivate](../../lib/features/playback/application/playback_session.dart) 已支持隐藏页面、停弹幕和高能曲线、保存进度，同时保持当前播放所有者。可以借用这个分工。不要额外挂载隐藏播放器，也不要绕开 `detach` 或 `release`。
- Android 已有 [Activity 声明](../../android/app/src/main/AndroidManifest.xml)、[原生桥](../../android/app/src/main/kotlin/dev/bilisail/bilisail/PictureInPictureHandler.kt)和[历史实机记录](../validation/mini-player-2026-11-07.md)。iOS 已有音频后台声明，缺少视频 PiP 的内容源和代理。跨页浮窗和系统画中画分别交付、分别验收。

## 2. 用户能看到的操作

### 入口与设置

| 位置 | 交互与文案 |
| --- | --- |
| 普通播放页右上角 | 复用小窗按钮，排在定时、投屏、听视频之前。语义随选择读作「打开应用内小窗」或「打开应用外小窗」。没有足够宽度时把动作放进「更多播放选项」，同屏只保留一处启动动作 |
| 更多播放选项、播放配置 | 显示「小窗播放方式　应用内小窗 ›」等当前值，进入同一个选择面板。先关上层菜单，再执行后续动作。完整工具栏可用播放配置改偏好 |
| 全屏 | 在未锁定的工具栏提供同一命令，先退出全屏并等方向、路由稳定，再进入目标模式。全屏的返回仍只解锁或退出全屏。现有 `_enterMiniPlayer` 会拒绝全屏，实施时须显式传递回调给全屏路由 |
| 设置 → 播放 → 开始播放 | 「后台播放」下方增加「小窗播放方式」，右侧为已保存值和箭头，下方提示「再次打开小窗时生效」。本项只在 Android／iOS 标准界面显示 |
| 底部选择面板 | 「应用内小窗 · 在哔帆内边看边浏览」「应用外小窗 · 切到其他应用后，用系统画中画观看」。两行各有图标、标题、说明。当前行浅粉底并带勾。点选即保存，关闭或滑回不提交。保存失败提示「设置保存失败，请重试」并回退 |
| 仅应用内模式 | 可选开关「返回时自动小窗」，说明「正在播放时，返回浏览页继续观看」。切走模式后保留开关值但不生效。设备不支持系统画中画时按当前可用方式决定是否显示 |

设置立即更新下次命令，正在显示的小窗保持原样。想从应用内转到系统，先还原，按新偏好打开，避免修改设置时突然跳出应用。设备明确不支持或该版本未集成系统能力时，应用外选项禁用并标明原因，主入口直接使用应用内，设置页同时显示「当前使用应用内小窗」。保留原偏好，设备恢复能力后重新生效。**区分设备不支持和这一次启动失败**。用户明确发起后遇到拒绝、缺帧、当前片源不兼容或超时，留在播放页，给出「本次改用应用内小窗」和取消。Android 确认为权限问题时可增加「去系统设置」，不要求悬浮窗权限。

### 同一动作在两种方式下的结果

| 动作 | 应用内小窗 | 应用外小窗 |
| --- | --- | --- |
| 手动点击 | 收起播放页，回最近浏览位置。无来源则回首页。暂停时也可进入 | 调用系统 API 请求画中画。Android 收起 Activity，iOS 不主动让应用退后台 |
| 播放中按返回 | 仅开关开启、将从播放页返回普通浏览页且用户已提交返回时触发 | 遵循普通返回，绝不因选择了系统模式就自动跳出应用 |
| 浏览、滚动、搜索、看评论或进入设置 | 保留同一个小窗，窗外点击和滚动交给当前页面。模态层覆盖小窗 | 位置、层级和操作由系统管理。iOS 前台可继续在应用内导航，原页显示「正在画中画播放 · 还原」 |
| 点击还原 | 选中原标签当前内容，恢复原进度、暂停、倍速、音量和选轨。浏览位置可再返回 | 根据平台恢复请求显示原播放页，等待画面接回再完成回调 |
| 点击关闭 | 先使小窗命令失效，暂停对应会话、保存进度并移除小窗，留在浏览页。保留原标签，可从原入口回看 | 明确关闭时暂停，即使后台播放开启也不残留声音。若应用仍在前台，恢复原位置的暂停画面，不强行跳页 |
| 切到其他应用或锁屏 | 不显示应用内窗。沿用后台播放开关，关闭时暂停，回来不自动继续。回前台若会话有效则恢复小窗及停靠位置 | 已确认可见的系统 PiP 可以播放。锁屏或 PiP 被停止后按实际可见性、用户动作及后台策略处理，不把画中画当成永久后台许可 |
| 手动点另一条内容 | 先撤旧窗再交给原导航和播放仲裁。选同一内容可还原。打开普通详情、静音预览、后台新建未选中标签均不抢占 | 退出旧 PiP 后再提交新播放。旧的停止、恢复回调不得影响新内容 |

**返回优先级**沿用[工作区](../../lib/app/shell.dart)。先处理模态、输入法、页内详情、锁定与全屏，再看媒体历史和目标。下一步要返回另一条媒体时，保持原媒体回看顺序。只在将离开播放页到普通浏览目标、当前确实在播且无待处理分支时允许自动小窗。iOS 侧滑取消、Android 预测返回取消都不改变状态。浏览页的返回操作继续由浏览页消费。Android 一级页回首页和退出确认保持原逻辑。

## 3. 组件和手势

应用内小窗只提供观看必需的操作。画质、投屏、弹幕、倍速、字幕样式、评论输入和锁定回原播放页操作。小窗期间隐藏弹幕、字幕和高能曲线，保留原设置。系统画中画使用系统控件，应用内按钮不叠加到系统画面。

### 视觉规格

以下均为建议的 Flutter 逻辑像素。颜色沿用 [BiliTheme](../../lib/app/theme.dart)，组件遵循[移动端播放器控件](mobile-player-controls.md)的可见区域和动作去重规则。

| 部件 | 建议规格 |
| --- | --- |
| 浮窗容器 | 黑底，圆角 14，1 像素低透明亮描边，阴影黑色 26%、纵偏移 6、模糊 18。按旋转后的显示宽高比 `contain`，不得裁掉字幕区、拉伸或沿用上个视频比例。尺寸未知时暂用 16∶9 |
| 展开态 | 顶端黑色 38% 到透明，底端透明到黑色 26%。左上还原，右上关闭，中央播放／暂停。白图标 19～21，圆形衬底约 60% 黑。角按钮视觉直径 31，中央 40，各自热区 48 × 48。标题只用于辅助功能 |
| 点播进度 | 控件展开时底部两侧留 12，轨道 3，滑块直径 10，触摸带高 24。拖动显示目标时间，松手只提交一次。收起时留 2 像素只读细条，遵循现有隐藏进度偏好。播放色 `#FF7998`，未播白色约 40%。未知时长和不可定位内容不显示可拖轨道 |
| 直播与异常 | 直播左下为红点和「直播中」，无 seek。缓冲用一个小型忙碌指示，避免重复遮挡。播完无下一条显示重播，下播、权限错误或需要用户选剧情时改为「返回查看」，不自动重试账户操作 |
| 设置面板 | 复用 [SettingsGroup 和 SettingChoice](../../lib/shared/ui/settings_group.dart) 的移动底部面板、勾选、关闭和安全区。组圆角 10，标题 15，说明 12～13，选中取主题主色和浅色容器。需要逐项说明或禁用原因时扩展通用选项，面板最高 75%，大字可滚动 |

### 尺寸与避让

1. 取当前 FlutterView 内可用的连续区域。优先选原播放器中心所在的折叠屏分区，避开铰链、刘海、侧栏和系统手势区。以扣除设备安全边界后、弹键盘和业务底栏前的短边为 `S`。可停靠矩形再扣实际可见导航栏、编辑器、键盘和 12 外距。底部重叠的系统边界与键盘取较大值，只扣一次。侧滑返回边保留完整手势起点，样稿 iOS 左右各留 22。
2. 横视频初始**宽**为 `clamp(0.56 × S, 200, 320)`，竖视频初始**高**为 `clamp(0.68 × S, 240, 384)`。用户缩放系数 0.70～1.45，长边上限取 `min(440, 0.82 × S)`，横视频宽优先不低于 176、竖视频高优先不低于 240。最终由可用矩形等比缩小，空间上限优先。过宽源可提高容器最小高度并留黑边。
3. 首次右下。只在内存里记住左／右侧、相对纵坐标和缩放倍数。释放时按中心点选最近侧，保留纵向位置。旋转、分屏、键盘和底栏变化后重算边界，系统造成的临时位移不覆盖用户锚点。在播放设置页尽量把小窗移到「开始播放」分组下方，空间不足时允许滚动或手动移窗。离开恢复原锚点。
4. 高度不足 104 时先移除可拖进度，保留只读细条。横窗宽不足 176、竖窗宽不足 126 或高度不足 94 时临时折成 176 × 48 控制条，保留还原、播放、关闭。宽度不足 144 时优先保留还原与关闭，低于 96 或连 48 高也放不下时暂停，原浏览页提供可聚焦的「回到播放页」。不得留下没有出口的后台声音。

| 示例 | 结果 |
| --- | --- |
| Android 390 × 844，顶部 36、底部 18、底栏 58 | 横窗约 218 × 123，左上约 (160, 633)，与底栏相距 12 |
| iPhone 390 × 844，顶部 48、底部 26 | 9∶16 视频约 149 × 265。键盘出现只上移，键盘收起回到原位置 |
| 平板 820 × 1060 | 默认横窗 320 × 180，竖窗 216 × 384，放大后长边不超过 440 |
| 横屏同时输入文字 | 按实际剩余高度调整。优先保证可按到还原与关闭，不压键盘或底栏 |

### 手势分配

- 单点窗内空白切换控件，播放中空闲 3 秒收起，暂停、拖动、缓冲错误、读屏焦点和按住控件时保持显示。收起时同步关闭命中测试。180 毫秒贴边，160 毫秒显隐，启用减弱动态效果时直接就位。
- 按钮按下后超过移动阈值改判拖动，松手不触发原按钮。样稿用 8 像素，Flutter 使用设备手势阈值。进度条优先横向拖动，第二指落下取消未提交的 seek，转为等比缩放。窗外的列表、侧滑返回和页面手势不受影响。不用甩出屏幕关闭，也不挪用双击播放偏好。
- 还原和关闭都需一个明确动作。读屏提供内容标题、当前状态、还原、关闭、播放、移动到左／右、增大／缩小和可用时的进度调整。焦点顺序与视觉一致。模态打开后浮窗失去命中、焦点和语义，关闭后恢复。保留设备音量键、系统媒体控制和通话中断策略。

## 4. 落地架构

**一个工作区最多一个小窗。** 小窗只改变输出位置，原标签继续持有会话和队列，`PlaybackManager` 保持播放仲裁权。桌面独立窗、置顶、窗口几何及 Android TV 遥控小窗沿用原实现。

```mermaid
flowchart TD
  S["设置仓储与控制器"] --> P["播放器入口与返回决策"]
  P --> C["移动端小窗协调器"]
  W["BiliAppShell 与 WorkspaceTabs"] <--> C
  M["PlaybackManager · 原标签会话"] <--> C
  C --> F["工作区 Flutter 浮窗"]
  C --> A["Android Activity PiP"]
  C --> I["iOS AVKit PiP"]
  V["原引擎的同一视频输出"] --> F
  V --> A
  V --> B["原生视频样本输出"]
  B --> I
```

图中三条展示路径互斥。iOS 的准备阶段允许暂存同源样本，进入后只保留一个可见画面。任何路径都不为小窗创建第二个播放器、重取签名地址或重复上报播放开始。

| 归属与建议改动点 | 职责 |
| --- | --- |
| [AppSettings](../../lib/features/settings/domain/app_settings.dart)、[平台默认值](../../lib/app/platform_defaults.dart)、[依赖注入](../../lib/app/dependencies.dart) | 新增纯 Dart 枚举 `MobileMiniPlayerMode { inApp, system }` 与偏好 `mobileMiniPlayerMode`。自动开关拟用 `autoMiniPlayerOnBack`。补构造、defaults、copyWith、平台默认注入、恢复默认 |
| [设置控制器](../../lib/features/settings/application/settings_controller.dart)、[SQLite 设置仓储](../../lib/features/settings/data/sqlite_settings_repository.dart) | 沿用 `preferences.v1`，本基线快照版本 84，落地用下一个可用版本。按枚举名写入，缺失、非法类型或未知枚举按平台回退。合法选择和显式 false 保留。无数据库表变更，不把权限、临时回退、坐标或播放信息写入偏好 |
| [设置页](../../lib/features/settings/presentation/settings_screen.dart)、[播放配置](../../lib/features/playback/presentation/player_settings_dialog.dart)、[更多面板](../../lib/features/playback/presentation/player_more_dialog.dart) | 共用一份选择组件和设置控制器。区分设备支持、当前可用和已保存偏好，接入保存失败反馈。电视和桌面不显示移动项 |
| [组合根](../../lib/app/shell.dart)及[工作区页面作用域](../../lib/app/router.dart) | 每个移动工作区创建一个 `MobileMiniPlayerCoordinator`，注入已有管理器、导航与平台端口。将 `MobileMiniPlayerHost` 放在页面栈及返回预览之外、当前 Navigator 路由之内，低于对话框与模态遮罩。只让实际小窗区域命中，不能跟着原标签 Offstage |
| [播放面板](../../lib/features/playback/presentation/playback_panel.dart)与[迷你窗](../../lib/features/playback/presentation/mini_player.dart) | 提交进入请求、响应展示状态，处理普通／全屏交接。拆出移动端容器、控件和纯几何计算，复用进度、播放和缓冲组件。原 `_dismissMiniPlayer` 的页面隐藏分支只清理页面持有的展示，移动跨页窗由协调器按所有权清理 |
| [PlaybackManager](../../lib/features/playback/application/playback_manager.dart)、[系统媒体控制](../../lib/features/playback/application/playback_system_media_controller.dart) | 用 `sessionFor(tabId)` 取回原会话。在普通浏览页保持原选中媒体，PiP 期间系统命令优先绑定该有效会话。失效后退回正常选择策略。不要全局开启并发或对所有会话调用 pause |
| [平台服务](../../lib/core/platform/picture_in_picture_service.dart)与 [bili_player](../../packages/bili_player/lib/bili_player.dart) | Android 和 iOS 统一能力、开始、停止及事件契约。视频包仅公开可选原生输出能力和输出代次，业务选择、账号与路由留在应用。位置更新仅由小窗局部监听快照 |

### 导航与所有权

新增建议方法 `minimizePlayback(tabId)`、`restorePlayback(tabId)` 和只读目的地查询。调用者通过 Shell 提交一次路由变化。不要用 `pop`、调用播放页主页按钮、重建分享链接或直接选 `latestPlayback` 代替。完整保留原标签、当前视图键、PageStorage、控制器和播放快照。

| 模式 | 收起 | 还原及返回 |
| --- | --- | --- |
| 单标签 | 从当前访问序列反查最近的普通浏览位置，必要时从保存的访问记录恢复。没有则回首页。将播放标签留在共享槽，保留媒体前后记录，原访问序列中这一次收起不额外制造回看项 | 按原标签 ID 还原当前内容。浏览位置没有变化时还原原访问关系，变化时将新浏览位置作为一次返回来源。不能在浏览页返回时无条件弹回浮窗来源，也不能堆叠重复访问 |
| 双标签 | 只显示现有浏览槽，保留播放槽和媒体历史 | 激活原播放槽。正常返回仍优先媒体历史，耗尽才按原逻辑关闭 |
| 多标签 | 选最近非媒体浏览标签，否则首页。原播放标签继续计入播放容量，后台未选中标签不预热 | 按确切 ID 选回。原标签被关闭就撤窗，绝不复活。新媒体接管时按既有并发策略仲裁，无论是否并发只允许一个小窗 |

实施时将播放槽关联的访问记录与浏览栈游标一起处理。单标签需要保留 `_playbackEntry`、`_playbackHistory` 里的 `browseOrigin` 和 `depth` 的对应关系。收起期间的浏览按独立游标前进，合并时去掉这一次往返的重复边，按保留前缀重算受影响的深度。保留 16 页常驻上限和原有历史规则，只保护正在使用的播放标签，浏览页仍可按原规则逐出。既有历史只保留身份和快照。

**关键回归**是「首页 → 视频 A → UP 空间 → 视频 B」。手动收起 B 应在空间看 B，不能在后台偷偷换回 A。原地还原 B 后，第一次普通返回到空间，再返回才显示 A。若停在空间时继续搜索并还原 B，下一次返回先到搜索。连续收起还原十次不应多出十条历史。多标签另测先打开 A、B，再把 A 置于小窗，此时还原必须命中 A。

普通浏览不改会话的播放许可。进入会自动播放的精选或新视频时，在确认目标能接管后撤旧窗，再由管理器先静音／暂停旧会话、放行新会话。并发已开启的其他独立标签遵守原偏好。精选根页的 `featured-<tabId>` 设置了 `foregroundOnly`，其预载与可见页面耦合。首版不把该会话直接悬浮，提供「进入视频详情」路径。Story 也先从详情进入，避免给预载引擎误授播放权。普通视频、影视、课程、直播、离线均从同一个正式播放面板进入。

## 5. 状态与交接

把「设置里选什么」「当前由谁显示」「此刻视频想播放还是暂停」分开。协调器只负责展示和取消，播放意图读 [PlaybackSession](../../lib/features/playback/application/playback_session.dart)，实际阶段读快照。每次操作携带工作区、标签 ID、会话身份、页面所有者、账号代次、源代次和递增请求 ID。平台侧只收不透明请求 ID 和必要的输出标识。每次 await 和原生事件回来都重新核实有效性。

| 当前状态 | 触发 | 动作与终态 |
| --- | --- | --- |
| 普通播放 | 用户请求或有效的自动返回 | 校验前台、拥有权、媒体就绪、非投屏、非听视频、未锁定。申请唯一请求 ID，取消临时倍速和未提交手势，进入准备中 |
| 准备中 | 选择应用内 | 先解析目标且不关闭播放槽。撤掉原 [VideoSurface](../../packages/bili_player/lib/src/video_surface.dart)，前台布局结束后再挂小窗。提交浏览选择后，原页正常进入隐藏状态，小窗独立可见 |
| 准备中 | 选择应用外 | Android 先显示干净画面再请求系统接管。iOS 先预热原生显示层再请求接管，原页在成功前可恢复。只有匹配请求的原生启动事件能确认「系统小窗中」 |
| 准备中 | 重复点击、返回取消、探测失败或启动超时 | 合并重复请求。取消时作废令牌，撤掉临时输出。仍是原会话才恢复原页和原播放意图。明确失败时允许本次改用应用内。超时后先查询平台真实状态再决定是否回退 |
| 小窗中 | 还原、选择原播放标签 | 进入还原中，封锁旧按钮。撤掉浮窗，等待输出释放，再激活原标签并接回普通画面。成功后退出小窗。重复还原只执行一次 |
| 小窗中 | 换清晰度、线路恢复、同一队列自动下一项 | 原标签不变，更新绑定到新源代次。失效旧 seek、旧快照和画面，显示缓冲。重新判定输出兼容性并更新比例。连播沿用已有完成处理，不能由小窗再触发一次 |
| 任意 | 明确关闭、关闭标签、登出、账号重登、应用退出 | 先作废令牌，再按原因暂停或停止。解除所有监听、焦点、定时器、系统控制绑定和视频输出。标签释放仍归原作用域，退出等待原生销毁完成 |

应用内宿主只取得同一会话的展示权，不能再调一次 `session.activate` 充当新页面所有者。恢复时走原所有者的同源快路径，不把历史位置覆盖到正在播放的进度。控制条、进度和缓冲状态使用局部 Listenable，拖拽只更新小窗布局，不能逐帧重建整个工作区。

**两处需要单独防竞态。**

1. 用户在建立小窗时打开 B、切账号或关闭 A。清理旧请求只能移除自己的资源，不能暂停 B 或切回 A。平台回调也检查输出代次。Android 回调若没有天然请求标识，桥层按 Activity 串行处理一次切换，旧请求未决期间不接受另一次进入。超时状态不明时保持单一展示，不能同时亮起两种窗。
2. 进入系统画中画时生命周期可能先到 `inactive`、`hidden` 或 `paused`。让 [后台策略](../validation/android-background-playback.md) 和自动连播读同一份有效展示状态。仅给当前请求短暂的启动宽限，确认失败后立即补执行后台规则。切入后台后不能等 Flutter 下一帧才能停止、恢复或完成连播。应用内小窗退后台时先停绘制与常亮，音频按原设置处理。

建议沿用现有 2 秒支持探测、3 秒启动等待作为首轮上限，覆盖原生回调等待并设总期限，取消后停止计时。原生事件与查询失配时保留诊断原因码，禁止记录签名 URL、Cookie、媒体文件路径和画面。

## 6. 平台路线

### Android

1. 复用同一个 Activity、Flutter 引擎、MediaSession 和 `bilisail/picture_in_picture`。选择应用内时不探测也不调用系统 PiP。选择应用外时检查 API 26+、`FEATURE_PICTURE_IN_PICTURE`、当前 Activity 是否可进入。API 24／25 和无能力设备走应用内。Android TV 仍由 `TelevisionScope` 决定。
2. 更新 `PictureInPictureParams`，宽高比仅在系统参数层限制到 1∶2.39～2.39∶1。现桥层使用整个 decorView 作为 `sourceRectHint`，建议取交接时实际可见的视频矩形，转换到窗口物理像素，避开黑边、系统栏和裁切区。展开时按恢复后目标更新，Android 12+ 保留平滑调整。暂不设置自动 Home 进入。
3. 沿用无标题、无弹幕、无应用按钮的画面。播放、暂停与队列动作由已有系统媒体会话提供。仅在所选会话有效时应答。系统拒绝、异常、返回 false 和无回调均要收回临时全窗覆盖，不能留下黑屏。
4. `onPictureInPictureModeChanged` 与 Activity 的 resumed／stopped 联合判定。当前面板按 300 毫秒延迟推断退出，容易把慢恢复误判为关闭。保留「退出待确认」状态，前台恢复走还原，明确关闭或停止且未恢复时暂停，配置变更和 Activity 重建先重查实际 PiP。对原因不确定的后台退出优先暂停，不伪造系统关闭事件。
5. 覆盖普通纹理、直出、Media3 杜比和横竖切换。只有实际画面连续、声音单路的输出组合才能开放。无需 `SYSTEM_ALERT_WINDOW` 或新后台服务。[Android PiP 指南](https://developer.android.com/develop/ui/views/picture-in-picture) · [系统控件与过渡](https://developer.android.com/design/ui/mobile/guides/home-screen/picture-in-picture)

### iOS 与 iPadOS 15+

**先验证在真实 iPhone 上，Flutter 停帧后同一引擎能否向系统持续交付视频样本。** 仓库已有 [UIBackgroundModes.audio](../../ios/Runner/Info.plist) 和 [playback / moviePlayback 音频会话](../../lib/core/platform/playback_audio_focus.dart)。这两项只能提供音频和后台配置，仍需有效视频源和 AVKit 控制器。

| 可选路线 | 评估 |
| --- | --- |
| 直接把 Flutter Texture 或现有 Metal 图层传给 AVKit | AVKit 对本类媒体要求 AVPlayerLayer 或 AVSampleBufferDisplayLayer，现有视图不能直接传递 |
| 临时新开 AVPlayer | 要重新处理 DASH 分轨、签名请求、直播、离线封装、选轨和续播，容易产生第二路音频和时间漂移。排除 |
| 原 mpv 会话提供视频样本，交 AVSampleBufferDisplayLayer | 推荐验证。沿用现有解复用、视频解码、音频时钟、请求和媒体命令，新增原生输出契约。成本集中在后台持续供帧、色彩与生命周期 |

**锁定依赖的限制。** 根 [pubspec.yaml](../../pubspec.yaml) 和 [播放器包](../../packages/bili_player/pubspec.yaml) 固定 `CKopoer/media-kit@679e6c07ae560a1cafde48f1a671de99b29d3891`。已查该提交的 [VideoOutput.swift](https://github.com/CKopoer/media-kit/blob/679e6c07ae560a1cafde48f1a671de99b29d3891/media_kit_video/common/darwin/Classes/plugin/VideoOutput.swift)、[TextureHW.swift](https://github.com/CKopoer/media-kit/blob/679e6c07ae560a1cafde48f1a671de99b29d3891/media_kit_video/ios/media_kit_video/Sources/media_kit_video/plugin/TextureHW.swift) 和 [TextureSW.swift](https://github.com/CKopoer/media-kit/blob/679e6c07ae560a1cafde48f1a671de99b29d3891/media_kit_video/common/darwin/Classes/plugin/TextureSW.swift)。普通纹理在渲染后通知 Flutter，硬件路径使用 OpenGL ES 和循环复用的 pixel buffer，模拟器走软件路径。插件内有 `copyPixelBuffer()` 不代表应用已有独立的带时间戳样本流。[Apple 对后台 OpenGL ES 的限制](https://developer.apple.com/library/archive/documentation/3DDrawing/Conceptual/OpenGLES_ProgrammingGuide/ImplementingaMultitasking-awareOpenGLESApplication/ImplementingaMultitasking-awareOpenGLESApplication.html) 使后台继续调用原 GL 渲染存在终止风险。另有[独立 Metal 输出](../../apple/AppleVideoSurface.swift)与 [EDR／JOC 链路](../validation/apple-edr-joc.md)，其中音频样本不能用于视频 PiP。

**建议的验证顺序**

1. **优先验证原生视频输出。** 在现有 mpv 原生构建或固定媒体 fork 做隔离原型。在应用进入后台前切换同一会话的视频输出，优先从解码后、合成前的 VideoToolbox 帧取得带 PTS 的 `CVPixelBuffer`，软件帧用有上限的 CPU 转换和缓存池。以 mpv 音频时钟决定呈现时间。此处需要新增原生能力，当前 Dart API 没有承诺可行。明确停止并排空旧 GL 工作，不依赖 Flutter 纹理回调、定时截图或逐帧 MethodChannel。若切输出强制重开媒体、双路出声或导致音频中断，视为验证未通过。
2. **建立原生样本队列。** 按像素格式、色彩空间和尺寸复用格式描述，构造带正确时间的 `CMSampleBuffer`。使用一个串行输出队列，起步只留两帧待交付，保留样本至消费者释放，避免复写仍在显示的缓冲。背压时丢弃过时视频帧，不阻塞音频。seek、换代、尺寸或格式改变时清队列、重置 timebase。暂停和缓冲时冻结时钟，恢复时重新对时。控制器和显示层操作遵循主线程约束。
3. **注册系统控制器。** 在 [AppDelegate 的隐式引擎初始化](../../ios/Runner/AppDelegate.swift) 注册平台桥，将显示层绑定到请求所在的 UIWindowScene 和有效视图。检查 `isPictureInPictureSupported()`，建立 `AVPictureInPictureController.ContentSource(sampleBufferDisplayLayer:playbackDelegate:)`，等待有效首帧与 `isPictureInPicturePossible`。仅在用户动作后启动，以 didStart／failedToStart 确认，不能用“已发出请求”代替。
4. **同步播放状态。** 实现 `AVPictureInPictureSampleBufferPlaybackDelegate`。同步查询从本地原子快照读暂停状态和时间范围，点播时间范围包含 timebase 当前时刻，直播用正无限时长并禁用跳转，无内容返回 invalid。播放、暂停、跳转带请求 ID 交回原会话，跳转完成或超时必须回调一次。处理目标渲染尺寸变化，按需 `invalidatePlaybackState()`。通话、耳机和其他应用混音继续经过现有音频焦点服务。
5. **还原和清理。** `restoreUserInterfaceForPictureInPictureStopWithCompletionHandler` 仅还原有效原标签，在路由及原生画面接回后完成，失败或超时也只回调一次。以恢复请求、主动停止原因和 didStop 区分展开与关闭。撤销观察、解绑输出并清空显示层，Flutter 无帧时也要能完成。iOS 可以停留在哔帆内同时看到系统小窗，禁止再开应用内窗或强退应用。
6. **按输出放量。** 先在 SDR 点播验证分轨、暂停、seek、后台连续出帧和还原，再验证直播、离线、HDR10、HLG、Dolby Vision（含 P5）与 JOC。无可靠色彩转换时该输出只提供应用内方案，不能以偏色、冻结或黑屏换取宣称支持。需要变更 fork 时另审补丁和许可，同步两份声明及锁文件的完整提交，不修改 Pub 缓存。

参考 [AVKit 自定义播放器](https://developer.apple.com/documentation/avkit/adopting-picture-in-picture-in-a-custom-player)、[样本显示层内容源](https://developer.apple.com/documentation/avkit/avpictureinpicturecontroller/contentsource-swift.class/init(samplebufferdisplaylayer:playbackdelegate:))、[播放代理](https://developer.apple.com/documentation/avkit/avpictureinpicturesamplebufferplaybackdelegate)、[时间范围要求](https://developer.apple.com/documentation/avkit/avpictureinpicturesamplebufferplaybackdelegate/pictureinpicturecontrollertimerangeforplayback(_:))。

### 平台桥的最小契约

沿用现有通道，新增参数需与原 Android 两个方法兼容。以下均是建议接口。

| 操作或事件 | 关键入参与约束 |
| --- | --- |
| `capabilities` | 返回平台、设备支持、当前输出可用性和原因码。Android 沿用 `isSupported` 作为基础判断。进前台、切输出或授权返回时刷新 |
| `prepare / enter` | 请求 ID、输出标识及代次、比例、源矩形和播放快照。返回受理结果，实际状态由事件确认。重复 ID 幂等 |
| `started / failed / state` | 带请求 ID，状态查询可校正冷启动或延迟回调。失败码区分 unsupported、notReady、denied、timeout、sourceChanged，文案由 Dart 决定 |
| `play / pause / skip / update` | iOS 原生控制命令与状态回传，携带请求和代次。跳转另有命令 ID。同步状态变化和必要的时钟锚点，不传逐帧图片。Android 复用 MediaSession |
| `restoreRequested / restored / stopped` | 恢复动作带一次性应答 ID，记录退出原因。停止可重复清理。iOS 可主动请求停止，Android 通过系统展开、关闭与 Activity 生命周期收敛，不假定双方都支持强制退出 |

## 7. 交付顺序和验收

| 阶段 | 交付范围 | 放行条件 |
| --- | --- | --- |
| A · 最早验证 | iPhone 真机独立验证带时间戳的视频样本输出。同步用 fake 会话跑通工作区收起、恢复与销毁 | 离开应用后画面持续变化、音画同步、可暂停和恢复，原引擎无额外开源。失败要记录具体输出和原因，不能把系统能力标成已支持 |
| B · 双端应用内 | 落地手动入口、设置持久化、跨页宿主、浮窗组件、队列和生命周期。保留 Android 系统入口和原有默认 | 两端应用内都通过页面、输入法、还原、暂停、账号和异常测试。iOS 原生验证未过时显示系统项不可用，应用内可独立交付 |
| C · 系统画中画 | 加固 Android 进入／退出确认与回退，上线已验证的 iOS 输出。增加状态同步、系统命令和干净退出 | 按系统版本、机型和输出分别验收。iOS 系统画中画在此阶段通过才算双端两种模式齐备 |
| D · 返回增强 | 依据评审决定是否一并启用「返回时自动小窗」 | 三种导航、手势取消、媒体历史、全屏、弹层及关闭行为回归通过。此项不阻塞手动二选一 |

### 实施后的测试清单

| 层级 | 验证步骤及预期 |
| --- | --- |
| 设置 | 扩展 [模型](../../test/features/settings/app_settings_test.dart)、[仓储](../../test/features/settings/sqlite_settings_repository_test.dart)、[控制器](../../test/features/settings/settings_controller_test.dart)和[页面](../../test/features/settings/settings_screen_test.dart)。旧版 84、缺字段、非法枚举、显式关闭、保存失败、重启、还原默认和两入口同步。系统禁用后保留偏好，应用内零平台调用 |
| 工作区 | [标签](../../test/app/workspace_tabs_test.dart)和[路由](../../test/app/workspace_router_test.dart)覆盖上文 A／B 顺序、缓存逐出、容量满、三种模式互切、并发开关、异步连播更新原标签、根页和深链无来源。系统返回和 [iOS 边滑](../../test/core/presentation/ios_back_region_test.dart)都验证提交与取消 |
| 浮窗 | [几何](../../test/features/playback/mini_player_layout_test.dart)与[播放面板](../../test/features/playback/playback_panel_test.dart)覆盖 320 宽、折叠铰链、旋转、键盘、底栏自动收起、双倍字号、减弱动态、读屏、暗色、控件隐藏、窗口外点击、进度与缩放竞争。普通与小窗之间来回 20 次，不重开媒体，始终最多一份活动画面 |
| 生命周期和竞态 | 用假平台服务、假时钟、[移动后台用例](../../test/features/playback/mobile_audio_playback_test.dart)覆盖重复点击、启动前切账号、快速关页、旧回调倒序、超时后迟到的成功、启动过程中切后台、恢复中换源。旧事件不得暂停新媒体，不保留孤儿浮窗、计时器或监听 |
| Android 真机 | 沿用 [mini_player 集成入口](../../integration_test/mini_player_test.dart)，使用开发包。API 24／25 验证降级，26+ 验证支持和拒绝，31+ 验证过渡及多窗口，另验主流厂商系统。覆盖系统暂停、关闭、展开、从最近任务恢复、横竖屏和媒体键。独立回归 Android TV |
| iPhone／iPad 真机 | iOS 15 基线与当前可用新版本，手机、平板分屏各测。PiP 启动后在其他应用至少观察 10 分钟，核查连续运动画面和 PTS、声音、锁屏／解锁、控制中心、通话、耳机、系统暂停和恢复、结束及切集。模拟器软件纹理结果不能替代此项 |
| 媒体和性能 | 本地可核对画面时间码的 DASH 音视频分轨、普通 MP4／MKV、影视、课程、直播、离线、竖屏、杜比和 HDR 分开测。确认两轨推进、画面确实更新、音量／倍速／选轨保持、无重复心跳或额外音频。Profile 或 Release 记录首次可见帧、掉帧、音画差、CPU、温升、内存和反复进出后的释放情况 |

业务实现后运行 [根检查脚本](../../tool/check.ps1)，另跑上述原生验证。验证报告拆开记录浏览器样稿、Flutter 自动化、平台构建、真实设备、内容类型及未测组合。不得用系统 API 返回成功、通知栏有声音或仅有进度推进推定视频通过。

### 原交互稿的验证边界

设计阶段交付了文档、独立 HTML 和对照图。Chromium 离线加载样稿后，用 Playwright 检查 15 条交互路径，包括跨页还原、手势缩放、设置切换、单次降级和后台暂停。另检查 180 组布局，覆盖 5 个浏览器尺寸 × 2 个模拟系统 × 3 种样机 × 3 类内容 × 2 组键盘与缩放组合。断言浏览器无水平溢出、小窗边界不越过屏幕或底栏。上述浏览器结果仅验证交互稿。
