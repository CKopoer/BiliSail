# 宽屏侧栏样式与收起

初版 2026-10-27，首页标签管理更新于 2026-12-30。

## 首页标签管理

打开「设置 → 导航与布局 → 首页标签管理 → 标签显示与排序」。每行右侧的开关控制显示，拖动左侧手柄或用上下箭头调整位置。首页、推荐、动态和我的始终显示，开关锁定为开启，位置可以调整。

窄屏和宽屏共用显示开关，分别保存首页顶部、动态顶部、底栏和侧边栏的顺序。在窄屏首页顶部关闭直播，切换到宽屏侧边栏或底栏就能看到直播开关也已关闭。隐藏的标签仍可排序，再次显示时沿用各组保存的位置。侧栏末尾的消息、下载和设置保持靠下，移到首页等入口之前时随上方列表滚动。

「重置顺序」只恢复当前列表的顺序，保留显示开关。「确定」一次保存所有组的调整，「取消」放弃本次编辑。快速设置使用同一个编辑器，调整先记入草稿，完成快速设置后保存。

| 可选入口 | 显示位置 |
| --- | --- |
| 热门、番剧、国创、放映厅、分区 | 首页顶部 |
| 直播 | 窄屏在首页顶部，宽屏在侧边栏或底栏 |
| 视频动态 | 动态页顶部。隐藏时进入动态页会显示「动态」，保留原默认标签偏好 |
| 精选 | 侧边栏或底栏 |
| 消息、下载 | 侧边栏 |
| 设置 | 侧边栏或宽屏底栏。隐藏时仍可从「我的」打开设置 |

[导航规则](../../lib/app/workspace_navigation.dart)让顶部标签和左右滑动使用相同的可见频道顺序。手机旋转后仍按设备尺寸和安全区内的可用宽度判断布局。排序不改变首页启动时选中的推荐或动态页的默认标签偏好。隐藏上次浏览的首页频道后，返回首页会选中推荐。隐藏入口不影响账号菜单里的直播关注、我的下载和首页 Story 卡。

`preferences.v1` 快照版本 101 用 `hiddenHomeTabs` 保存隐藏项。旧版关闭 `showFeaturedNavigation` 的用户继续隐藏精选。版本 102 新增 [`homeTabOrder`](../../lib/features/settings/domain/home_tab_order.dart)，升级时保留已有隐藏项，缺少排序时沿用原顺序。读取时忽略重复、未知和不属于本组的标签，缺项按默认顺序补到末尾。恢复全部默认设置后显示所有可选项并恢复原顺序。数据库表结构不变。

[标签管理测试](../../test/features/settings/home_tab_order_test.dart)覆盖跨布局开关联动、拖动隐藏项、窄屏大字号、取消、分组重置、合并保存、失败回退和旧快照升级。[导航规则测试](../../test/app/workspace_navigation_test.dart)、[路由组件测试](../../test/app/workspace_router_test.dart)、[设置持久化测试](../../test/features/settings/navigation_bar_mode_test.dart)和[快速设置测试](../../test/features/settings/quick_setup_test.dart)覆盖单项和全部隐藏、旋转、跨布局恢复、滑动跳过和预览确认。未构建或进行实机验收。

## 一体式顶栏

安全区内宽度至少 600 逻辑像素且使用侧栏时，所有一级页面、搜索结果和单／双标签模式下主窗口内的播放页共用一行顶栏。桌面高 44，平板高 52。顶栏和侧栏共用背景，正文紧接顶栏，四角半径均为 18。无原生按钮占位时，侧栏开关与默认导航轨图标居中对齐。

- 左侧按需依次显示侧栏开关、返回、回到播放页、头像和搜索框。收藏、稍后再看频道继续隐藏搜索和头像。
- 「设置 → 导航与布局 → 宽屏顶部标签栏布局」可选「靠左」或「居中」。首页、动态、直播和搜索结果的分类标签默认紧跟搜索框或左侧按钮。选择居中时，标签栏以整条顶栏的中线对齐。两种布局都按标签宽度收窄搜索框，最小宽度为 120。空间不足时优先避开左右控件，标签可横向滚动。
- 「我的」、设置、独立下载和我的消息页内的横向分类标签也跟随该设置。默认从正文左侧排列，选择居中时以正文中线对齐。空间不足时标签可横向滚动，右侧操作按钮保持原位。「我的」中嵌入的下载列表保留原布局。
- 我的消息、视频播放、精选等页面的标题和图标仍然居中。多标签模式的工作区标签行保留原布局。
- 消息页有独立分类侧栏时，操作按钮放在侧栏顶部。会话优先用顶栏返回，缺少顶栏返回入口的单栏会话保留页内返回。从“我的”打开设置时，顶栏返回原分类。窄屏恢复页内返回按钮。
- UP 主主页、个人空间、独立观看历史、专栏、图文、文集、动态详情和话题也使用同一行顶栏。空间的返回按钮从封面移到顶栏，返回时先退出已打开的收藏夹或合集。观看历史保留列表内的筛选和历史搜索。
- 专栏和文集的操作、话题的刷新和菜单放在标题右侧，空间不足时优先保留这些操作。话题发起人移至简介上方。单栏阅读时打开评论，顶栏显示“专栏评论”，返回时先退出楼中楼、再回正文。[专栏测试](../../test/features/article/article_reader_test.dart)覆盖文集排序和跨断点切换，[话题测试](../../test/features/dynamic/dynamic_topic_screen_test.dart)覆盖三种标签模式。
- [胶囊标签](../../lib/shared/ui/paging_tab_strip.dart)点击切换时仅淡出原选项、淡入目标选项，中间标签保持原色。连续点击从当前颜色继续过渡，手势翻页时高亮仍跟随滑动进度。空间不足时标签栏可横向滚动。
- 桌面端点击搜索后，输入框和下拉面板以整条顶栏的中线对齐。展开宽度最多 460，左右按钮不移动。对称空间不足 180 时，输入框会在按钮之间尽量靠近中线。窗口缩放或 macOS 切换系统全屏时立即重算位置，仅在展开和收起时显示过渡动画。
- 「我的」在宽屏顶栏居中显示页面图标和标题。历史记录、稍后再看、我的收藏和下载始终排在个人信息下方，紧接对应内容。宽屏使用胶囊标签，窄屏保留下划线，切换布局时保留选中项和列表状态。
- 单／双标签模式下，主窗内的播放标题居中，长标题按左右对称的可用宽度截断。返回和回到主页沿用[各平台的播放导航规则](player-top-navigation.md)。
- 多标签模式下，工作区标签靠左排列，避开原生窗口按钮和左侧工具，新建按钮紧随末项。标签过多时保留新建、拖动和窗口控件的位置，标签行可横向滚动，切换时自动显示选中项。
- 多标签模式下，视频、影视、课程、直播间、离线播放和 Story 标签只在标签行显示标题。默认铺满标签行下方的安全区域，隐藏工作区侧栏、页面顶栏、外边距和圆角。即使手动固定侧边栏，播放标签内也默认停用侧栏开关和[快捷键](../../test/app/sidebar_shortcut_test.dart)。直播频道和精选根页仍保留浏览导航。
- 在「设置 → 导航与布局 → 工作区」开启「在播放标签页显示侧边栏」后，播放标签与浏览页共用左侧导航栏的样式和收起状态。宽屏可用标签行右侧的按钮或快捷键收放侧栏。底栏布局、单／双标签模式和播放器右侧信息栏不受影响。
- Windows 和 Linux 主窗右侧的最小化、最大化和关闭按钮各宽 46，悬停背景和点击区域占满所在行的高度。可拖动标题栏空白处或单标签播放标题移动窗口。macOS 主窗由 AppKit 保留红黄绿按钮，Flutter 按主窗口返回的按钮占位和界面缩放避让。系统全屏时释放占位并停用拖动，退出时恢复。独立播放窗沿用自己的标题栏，系统全屏不改变播放器全屏状态。
- Android 和 iOS 的横竖屏均可用一体式顶栏收起或展开侧栏，有可返回的播放页时才显示播放入口。点击搜索仍进入独立页。桌面搜索结果的分类和计数沿用各标签页的控制器。
- 底栏、电视和弹窗保留各自的导航布局。电视设备使用标准界面时，宽屏首页保留可用遥控器触发的“界面模式”按钮，收起侧栏也能切回电视界面。

标签栏布局保存在 `preferences.v1` 的 `wideTabAlignment` 字段，快照版本为 79。首次使用、旧配置缺少该字段、字段值无效或恢复默认时均采用靠左布局。数据库表结构不变。

快照版本 89 新增 `showSidebarInPlaybackTabs`。[设置测试](../../test/features/settings/navigation_bar_mode_test.dart)覆盖首次使用、升级缺失、非法值和恢复默认时关闭，以及切换模式保留选择。[工作区测试](../../test/app/workspace_router_test.dart)覆盖保存失败回退、返回原播放页、按钮与快捷键收放和窄屏切换。

[顶栏组件测试](../../test/app/integrated_header_test.dart)覆盖平板安全区和横竖屏、Windows／Linux 拖动与输入、macOS 主窗口消息、界面缩放与全屏切换。[工作区](../../test/app/workspace_shell_test.dart)核对按钮尺寸、切页高度和播放标题拖动，[我的](../../test/app/account_workspace_test.dart)核对设置返回、宽窄屏标签位置、对齐和列表保留，[连续全屏](../../test/app/continuous_fullscreen_test.dart)核对播放器覆盖顶栏和退出恢复。[路由回归](../../test/app/workspace_router_test.dart)逐帧核对首页及直播跨标签点击，[标签组件测试](../../test/shared/ui/paging_tab_strip_test.dart)覆盖连续点击、手势接管和减少动画。主窗和全屏消息使用测试替身，未构建或进行原生窗口验收。

### 从播放标签切回首页（2026-12-18）

桌面多标签共用工作区外壳。此前进入播放页会将侧栏宽度和正文外边距的动画目标清零，切回首页时两者用 240 毫秒恢复。在 1280 × 820 的组件测试中，窗口尺寸保持不变，首页正文却从 1280 × 732 收缩到 1188 × 716。即使已收起侧栏，恢复外边距也会带来一次缩放。

[工作区外壳](../../lib/app/shell.dart)现在只在布局时隐藏播放标签的侧栏和外边距，保留浏览页的动画目标。切回首页首帧就恢复原尺寸，手动收放侧栏仍有过渡。[工作区测试](../../test/app/workspace_shell_test.dart)在侧栏展开和收起时分别核对首帧、120 毫秒和动画结束后的正文边界，覆盖 Windows、Linux、macOS、Android 和 iOS 平台配置。未做原生窗口实机验证。

### 桌面顶栏高度和窗口按钮贴顶验证（2026-12-13）

合并导航和标题栏时，桌面顶栏从 44 增至 54，居中的窗口按钮上下各留下 5 逻辑像素。桌面一体式顶栏现与独立标题栏共用 `desktopCaptionHeight`，恢复为 44。多标签模式上方的标签行仍高 44，浏览页两行合计 88，播放页仅保留标签行。平板的触控顶栏和系统安全区不变。

[窗口控件测试](../../test/core/platform/playback_window_chrome_test.dart)覆盖 Windows 和 Linux 明暗主题、宽窄窗口、右上角点击和独立播放窗的按钮尺寸。Windows Debug 使用设置页外壳，向 Flutter 注入距顶边 1 逻辑像素的鼠标悬停事件，确认关闭按钮背景从顶边覆盖到顶栏底部。未验证 Linux 原生窗口或物理鼠标操作。

## 行为

- 「设置 → 导航与布局 → 导航栏模式」提供自动、底栏、侧边栏。自动模式按安全区内可用宽度和配置的切换阈值判断，默认阈值为 600 逻辑像素。移动端紧凑布局优先使用底栏，电视界面使用侧栏。
- **侧栏样式**提供“随窗口宽度”“完整侧栏”“图标文字上下”，在侧栏布局时生效。默认使用 76 宽的“图标文字上下”。选择“随窗口宽度”后，达到展开阈值（默认 1600）时使用 164 宽完整侧栏，其余使用 76 宽导航轨。手动固定侧边栏时窄窗口也可使用这两种样式。切换底栏后继续保留侧栏样式和收起状态。
- Windows、Linux、macOS、Android 和 iOS 共用侧栏开关与“回到播放页”的按钮样式，尺寸 46 × 44、圆角半径 14、图标大小 18。未使用一体式顶栏的页面优先复用桌面标题栏或多标签栏，移动端没有这些栏时按需显示 44 高的工具行。侧栏完全收起后仍能从顶部展开。
- Android／iOS 横屏的独立工具行隐藏收起按钮和禁用的“回到播放页”按钮。单／双标签在工具行没有可用按钮时由内容区使用其高度。
- 收起／展开使用 240ms `easeInOutCubic` 宽度和透明度过渡，内容区及左留白同步调整，按钮图标轻微旋转。侧栏内部保持完整布局宽度并裁剪，避免文字在收起过程中挤压折行。快速反向点击从当前宽度继续；系统减少动画时立即到位，进入窄屏也立即让出空间。
- 收起期间侧栏停止接收指针、键盘焦点和无障碍导航；完全收起后不绘制侧栏。内容页保持同一组件树，不复制页面、播放会话或数据请求。主导航、消息／下载／设置的底部布局和短窗口滚动沿用现有实现。
- `AppSettings.sidebarStyle/sidebarCollapsed` 经设置控制器立即应用并串行保存，失败回退已保存配置并提示。`preferences.v1` 的有效旧设置继续保留。缺失／非法字段分别回退为“图标文字上下”和展开状态，恢复默认时也使用这两个值。
- `AppSettings.navigationBarMode` 沿用同一保存／回退流程，快照版本从 27 增至 28，数据库版本保持 3。旧快照缺失或非法模式回退自动，恢复默认也回到自动；有效设置继续保留。直播归组和首页频道仍按页面宽度判断，窄屏固定侧栏不重复显示独立直播入口。Android 预测式返回动画和“返回播放／回到播放页”入口随实际底栏／侧栏布局选择。

## 导航栏模式验证（2026-10-27）

- [模式与路由组件回归](../../test/app/navigation_bar_mode_test.dart)覆盖 320／599／600／1280／1600 宽度、三种导航栏模式与侧栏样式组合、组件身份和输入草稿保留、收起偏好保留、三种页面导航模式下即时保存／重新加载／失败回退，以及 Android 返回动画和安全区下返回播放入口。
- [设置持久化回归](../../test/features/settings/navigation_bar_mode_test.dart)覆盖默认自动、复制／归一化、旧快照和非法字段回退、全部模式往返及恢复默认；原设置页回归增加了控件滚入视口的操作，适配新增选项后的页面高度。
- 受影响的 11 个 Dart 文件格式检查和静态分析通过，模式／侧栏／布局／预测返回／设置回归共 258 项通过，日志 `build/navigation-bar-mode-regression-final.log`。四包测试共 659 项通过；10 项 mux 原生用例因未配置 `BILI_MUX_LIBRARY` 跳过，日志 `build/navigation-bar-mode-package-tests.log`。
- 共享工作区的 `tool/check.ps1 -SkipPub` 在同期推荐设置代码格式检查处停止；另行执行根测试为 3137 项通过、13 项符号链接权限相关跳过、1 项设置分类连续滑动失败。失败来自同期新增推荐分类后仍断言原分类顺序，未修改该任务的分类逻辑；日志 `build/navigation-bar-mode-check.log`、`build/navigation-bar-mode-root-tests.log`。本次全量检查不记为通过。
- 以已提交源码加本任务差异导出独立源码快照，离线解析依赖后复测新增模式和设置滑动，共 17 项通过，包含共享工作区失败的连续滑动用例；日志 `build/navigation-bar-mode-snapshot-tests.log`。提交仅包含本任务差异，保留同期其他工作区修改。
- 本轮未进行平台构建、设备操作或性能测量；组件回归不代表实际设备手感验收。

## 验证

- [侧栏组件与真实路由回归](../../test/app/sidebar_test.dart)：浅／深主题、放大文字、599／600／1280／1600 宽度、两种排列方向、连续反向、完全收起后入口、宽窄往返、草稿和组件身份保留、减少动画中途启用；单／双／多标签设置即时应用、保存／失败回退及重新加载。
- [设置仓储](../../test/features/settings/sqlite_settings_repository_test.dart)：旧快照、非法字段、全部样式与两种收起状态往返；[设置页面](../../test/features/settings/settings_screen_test.dart)验证恢复默认；[外壳布局](../../test/app/shell_layout_test.dart)继续覆盖底栏、短窗口工具入口和内容保留。

- 本次 11 个 Dart 文件的格式检查与定向静态分析通过；三个文档共 55 个相对链接及 `git diff --check` 通过。使用真实 shell、主题和字体生成浅／深色的完整、紧凑、收起共六张组件渲染图，内容使用本地占位数据，未请求账号或网络；图像位于本地 `build/sidebar-*.png`。
- `flutter test --no-pub --concurrency=1 test/app/sidebar_test.dart test/app/shell_layout_test.dart test/app/workspace_shell_test.dart test/features/settings test/features/video/video_comments_controller_test.dart`：369 项通过，日志 `build/sidebar-regression-final.log`。包含侧栏全部路径、设置回归及同期评论输入失败项的复测。
- `tool/check.ps1 -SkipPub -Stage PackageTests`：bili_api 478、bili_player 83、bili_danmaku 93、bili_mux 5，共 659 项通过。10 项 mux 原生用例因未配置 `BILI_MUX_LIBRARY` 跳过，不计为原生集成验证；日志 `build/sidebar-package-check.log`。
- 已运行 `tool/check.ps1 -SkipPub`：格式、分析及平台打包边界检查在该次运行通过；根应用 2992 项通过、13 项跳过，6 项同期新增评论 Enter 测试失败，后在上述 369 项回归中全部复测通过。未将这次全量脚本报告为通过，日志 `build/sidebar-check-final.log`。
- 后续全量 Lint 阶段遇到同期新增的 `test/shared/ui/retained_scroll_activity_test.dart`、`test/shared/ui/video_card_content_reuse_test.dart` 格式问题；最新全量分析另在后者第 46 行报告 `curly_braces_in_flow_control_structures`。保留这些独立任务文件，未为凑全量检查修改它们；日志 `build/sidebar-lint-final.log`、`build/sidebar-analyze-final.log`。

本机 DTD 未发现运行中的 Flutter 调试实例，热重载无可用连接。未进行新的平台构建、Windows／Android／macOS 实机操作、屏幕阅读器或 Profile／Release 动效帧耗时验收；组件渲染和行为测试不能替代这些验收。

## 宽屏返回播放页（2026-10-27）

- 安全区可用宽度达到 600 逻辑像素、当前浏览其他页面时，左上角侧栏开关旁显示“回到播放页”按钮。启用时配色与侧栏开关一致，没有保留播放页时仍显示为灰色禁用状态，不可点击；侧栏收起后仍保留，当前已在播放页时隐藏。
- 单／双／多标签共用工作区选择逻辑。点击侧栏首页、动态、直播等入口后，可直接回到原播放页面，沿用页面状态和播放会话。桌面双标签模式激活已有独立播放窗口；即使路由已经选中播放页，重复点击仍可唤回该窗口。
- 多标签按最近访问顺序选择仍保留的播放页，覆盖视频、影视、直播与离线播放。关闭最近播放页后回退到上一个保留的播放页，全部关闭后入口变为灰色禁用状态。访问顺序按开放页面去重保存，受 16 页上限约束，不依赖会被一级导航清空或被 64 次访问截断的返回历史；后台换源不改变访问顺序。
- 宽屏应用内双标签统一使用左上角入口；窄屏继续使用原“返回播放”浮动按钮。按钮位于标题栏拖动区域之外，不占用内容页、搜索和播放控件的位置。
- [外壳回归](../../test/app/workspace_shell_test.dart)覆盖三种模式、原生标题栏／普通工具栏、侧栏首页／动态／直播返回、页面与计数状态保留、侧栏收起、599／600 断点和关闭后的回退；[独立窗口回归](../../test/app/windowed_workspace_test.dart)通过 Windows／macOS 平台配置和 fake 多 view 验证重复激活、不重复创建窗口及原页面／view 保留；[工作区回归](../../test/app/workspace_tabs_test.dart)覆盖访问顺序、返回、后台换源、关闭和历史上限。
- `tool/check.ps1 -SkipPub` 通过：格式、静态分析、平台打包边界检查、根应用 3027 项与四包 659 项测试通过；13 项根测试因 Windows 符号链接权限跳过，10 项 mux 原生用例因未配置 `BILI_MUX_LIBRARY` 跳过。日志 `build/return-to-playback-check.log`。
- 安全区边界修正后，五个工作区／侧栏／布局测试文件最终 224 项通过，覆盖总宽 620、左右安全区各 20 时仍使用窄屏浮动入口；日志 `build/return-to-playback-targeted.log`。最终根静态分析、两个文档共 38 个相对链接和 `git diff --check` 通过。未进行新的平台构建、原生媒体回归或实机操作验收。
- 后续统一按钮配色与灰色禁用态：外壳／独立窗口／侧栏／布局共 181 项定向测试及三个修改文件的静态分析通过，覆盖初始无播放页不可点击、打开后启用、全部关闭后禁用。日志为 `build/return-to-playback-disabled-targeted.log`、`build/return-to-playback-disabled-analysis.log`。本次 `tool/check.ps1 -SkipPub` 在根格式阶段被同期 `lib/features/feed/data/app_recommendation_identity_store.dart` 的格式问题阻塞，未改动该文件，不能将本次全量检查报告为通过；日志 `build/return-to-playback-disabled-check.log`。

## Windows 标题栏尺寸统一（2026-10-28）

- Windows 双标签主窗口标题栏从 32 调整到与独立播放窗口一致的 44 逻辑像素，标题从 12 调整为 13 号字，保持垂直居中与单行省略。共用此标题栏的单标签模式同步采用相同尺寸，多标签栏继续保持原有 42 高度。
- 两个窗口共用[标题栏尺寸和按钮组件](../../lib/core/platform/window_caption.dart)：返回、主页与窗口按钮采用 18 号图标、46 × 44 点击区域及一致的悬停样式，关闭按钮继续使用红色悬停。主窗口仍通过原有 window_manager 执行最小化、最大化／还原和关闭，播放窗口保留按 view 操作及拖动／双击最大化。
- 标题栏内的侧栏开关和“回到播放页”按后续要求改为播放窗口同款平面按钮，共用按钮样式、46 × 44 点击区域、18 号图标和悬停效果，移除圆角描边、常驻底色及额外间距；保留灰色禁用态、提示、侧栏图标旋转和点击行为。普通工具栏和多标签栏沿用各自原有导航按钮样式。
- [组件回归](../../test/core/platform/playback_window_chrome_test.dart)覆盖浅／深主题、420／600／1280 宽度、1／1.5 倍文字缩放、两个窗口的标题和按钮尺寸一致、窗口操作转发、最大化事件后切换还原按钮及监听释放。现有工作区回归同步更新标题栏和内容起点的高度断言。
- 根检查首次在同期弹幕文件的两条 `TickerMode.of` 弃用提示处停止；随后这些文件更新后，`tool/check.ps1 -SkipPub` 的 Lint、RootTests、PackageTests 三阶段均通过，根应用 3183 项、四包 682 项测试通过。13 项根测试因 Windows 符号链接权限跳过，10 项 mux 原生测试因未配置 `BILI_MUX_LIBRARY` 跳过。日志为 `build/window-caption-check.log`、`build/window-caption-lint.log`、`build/window-caption-root-tests.log`、`build/window-caption-package-tests.log`；本任务七个 Dart 文件的定向分析和文档相对链接、`git diff --check` 同样通过。
- 后续将两个导航按钮改为平面样式后，185 项相关回归、三个 Dart 文件定向分析及完整 `tool/check.ps1 -SkipPub` 通过：根应用 3184 项、四包 692 项通过，仍有 13 项符号链接权限用例和 10 项未配置 `BILI_MUX_LIBRARY` 的 mux 原生用例跳过。日志为 `build/window-caption-flat-buttons-targeted.log`、`build/window-caption-flat-buttons-analysis.log`、`build/window-caption-flat-buttons-check.log`；文档相对链接及 `git diff --check` 通过。
- 本轮未进行平台构建、原生窗口目视验收或性能测量；组件测试不代表实际窗口视觉确认。

## macOS 宽屏按钮统一（2026-10-28）

- 单／双标签模式的桌面导航按钮按平台选择共用样式，不再依赖是否注入自绘窗口控制。macOS 主窗口的侧栏开关和“回到播放页”与 Windows 一样使用扁平按钮、46 × 44 点击区域和 18 号图标，移除常驻底色、圆角描边与额外间距，保留提示、禁用态和侧栏图标旋转。
- macOS 原生标题栏下的独立导航工具行同步使用 44 逻辑像素高度，避免压缩共用按钮。原生窗口控制、侧栏收起状态与返回播放行为沿用既有实现；多标签栏及移动平台的按钮样式不变。
- `tool/check.ps1 -SkipPub` 通过：格式、静态分析、平台打包边界检查、根应用 3188 项及四包 699 项离线测试通过；13 项根测试因 Windows 符号链接权限跳过，10 项 mux 原生用例因未配置 `BILI_MUX_LIBRARY` 跳过。日志为 `build/macos-navigation-buttons-check.log`。文档的 11 个相对链接检查通过。
- 当前 Windows 主机没有运行中的 Flutter 调试实例，热重载因无 DTD 连接未执行成功。本轮未进行平台构建、macOS 原生窗口视觉确认或性能测量。

## 多标签按钮统一与关闭播放后侧栏交互（2026-10-29）

- 多标签此前被排除在桌面导航按钮样式之外。现三种页面导航模式共用扁平按钮样式、46 × 44 点击区域、18 号图标和悬停／禁用反馈；桌面多标签栏同步为 44 高，避免压缩点击区域。移动平台保留原有样式。
- 用户反馈 macOS 双标签播放窗通过快捷键关闭后，只有主窗侧栏按钮失效。源码检查发现输入宿主失焦时仅清理业务快捷键序列，没有取消 Flutter 控件自身未结束的鼠标手势。模拟旧窗口丢失 Up 后，保留的侧栏按钮继续持有旧点击，新的鼠标点击无法收起侧栏；该回归在修复前失败，补充清理后通过。此结果证明该输入边界存在缺口，尚不能替代用户 Mac 上对实际事件顺序的确认。
- [AppInputHost](../../lib/core/presentation/app_input_host.dart) 使用现有全局 pointer route 按所属 view 跟踪未结束的鼠标指针，在窗口失焦、应用失活、跨 view 迁移、设备移除和宿主销毁时，通过 Flutter `cancelPointer` 取消对应手势；不增加页面级监听，不重新挂载侧栏或页面，也不触发被取消的点击。迟到的抬起不会执行动作。
- [侧栏回归](../../test/app/sidebar_test.dart)覆盖 Windows／macOS、浅／深主题、三种导航模式的按钮样式与尺寸；[双窗口快捷键回归](../../test/app/playback_window_side_button_test.dart)覆盖丢失 Up、Command+W 关闭、修饰键尚未释放时再次点击、展开／收起和再次打开关闭，保留原按钮实例。[输入宿主回归](../../test/core/presentation/app_input_host_test.dart)覆盖两平台失焦／失活和迟到 Up；[真实路由回归](../../test/app/workspace_router_test.dart)补充关闭后的设置保存与侧栏展开／收起。
- `tool/check.ps1 -SkipPub` 最终通过：格式、静态分析、平台打包边界、根应用 3352 项和四包 709 项离线测试通过。13 项根测试因 Windows 符号链接权限跳过，10 项 mux 原生用例因未配置 `BILI_MUX_LIBRARY` 跳过，不计为原生通过。日志 `build/sidebar-navigation-check-final.log`；定向 39 项回归另见 `build/sidebar-close-targeted.log`。首次全仓测试发现三处旧多标签栏高度断言，已修正并在最终全仓检查复测通过。
- 本轮在 Windows 主机执行离线组件检查，未发现可连接的 DTD／Flutter 调试实例，无法热重载。macOS 构建、原生物理键鼠复测及性能测量未执行，设备验收需覆盖普通／全屏窗口和连续打开关闭后的侧栏按钮。

## 底栏页面顶部随滚动收起（2026-10-30）

- 底栏布局下，首页列表向上滑动时，头像和搜索框在 240 ms 内向上收起，并释放顶部空间；向下滑动即恢复，无需先回到列表顶部。频道标签与底部导航保留。宽屏手动选择底栏也采用独立的工具行，侧栏布局保留原有常驻工具。
- “我的”页使用相同动效收起完整用户资料，历史／稍后再看／收藏／下载标签保持可操作。切换内容标签保留资料收起状态、列表身份和滚动位置；向下滑动恢复资料。布局启用状态由外壳传入，不按账号页面自身宽度另行推算。
- [共享组件](../../lib/shared/ui/scroll_collapsing_header.dart)只响应活动页面的纵向用户滚动方向，忽略水平切页、程序滚动、隐藏页面和不足一屏的列表。通知继续冒泡以保留下拉刷新；收起时停用资料区域的点击、焦点与无障碍内容，系统减少动画设置即时生效。动画只更新顶部局部，不逐帧重建内容页面或更换其滚动控制器。
- 只读参考本地 PiliPlus 提交 `936072449e82e3d90c28c728c0087bf5136fa441` 的 [首页工具行](../../../PiliPlus/lib/pages/home/view.dart)、[滚动方向通知](../../../PiliPlus/lib/pages/common/common_page.dart)和[我的页资料区](../../../PiliPlus/lib/pages/mine/view.dart)。PiliPlus 应用为 GPLv3；这里只借鉴交互，独立实现 Flutter 组件，未复制应用源码、资源或增加运行时依赖。
- [共享动效回归](../../test/shared/ui/scroll_collapsing_header_test.dart)与[外壳和账号页回归](../../test/app/scroll_collapsing_headers_test.dart)共 13 项通过，覆盖动画中间态、未到顶部反向恢复、搜索草稿、内容身份、窄屏自动底栏、宽屏强制底栏、侧栏、账号内容切换、水平滚动、程序滚动、隐藏页面、短列表、下拉刷新及减少动画。
- 基于 `91cdff1` 只叠加本任务六个文件导出源码快照，五份锁文件使用 `pub get --offline --enforce-lockfile` 解析。`tool/check.ps1 -SkipPub` 的格式、全仓与 Linux 适配器分析、平台打包边界阶段通过，后续通过脚本的 `RootTests`／`PackageTests` 阶段完成全套测试：根应用 3407 项、四包 715 项通过。13 项根测试因 Windows 符号链接权限跳过，10 项 mux 原生用例因未配置 `BILI_MUX_LIBRARY` 跳过，不计为原生集成通过。日志为 `build/validation/scroll-collapsing-header-snapshot-check-final.log`、`build/validation/scroll-collapsing-header-snapshot-root-tests.log`、`build/validation/scroll-collapsing-header-snapshot-package-tests.log`。
- 快照首次启动测试遇到 SQLite 下载连接中断；随后复用当前工作区的 SQLite 与 libmpv 官方资产缓存，由原构建钩子继续验证 SHA-256 后运行，未修改 Pub 缓存或绕过来源／哈希校验。共享工作区的根应用 3412 项和四包 715 项同样通过；其全量入口最初被同期 `primary_navigation_transition.dart` 的格式问题阻塞，全仓分析另报告同期 `video_card_cover.dart` 两条 `invalid_null_aware_operator`。本任务文件定向分析、文档 22 个相对链接与 `git diff --check` 通过；未修改或提交上述同期差异。
- 本轮平台构建、Android／iOS／macOS 设备操作、实际触摸手感及性能测量未执行。已连接当前 Windows Flutter 实例并尝试热重载；该实例为 AOT 构建，VM 返回 `Compiler is disabled in AOT mode`，未将其记为更新后的运行验收。
