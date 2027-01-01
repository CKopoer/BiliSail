# 首次使用与快速设置

## 入口和退出

[应用入口](../../lib/app/bili_app.dart)等设置和本机引导记录读取结束，再由[路由](../../lib/app/router.dart)选择快速设置或工作区。引导期间只保留目标位置和空的子导航器，返回键可以逐步返回。首页、目标视频和启动更新检查等到用户退出引导后才开始。更新提示还会等待正在显示的对话框关闭。

新安装显示「欢迎使用哔帆」。已有偏好、没有处理记录的用户从当前值开始。启动时已有播放会话则本次暂缓引导。切换账号、恢复默认、独立播放窗不会重启引导。

完成或跳过引导后，仍可在设置目录顶部选择「快速设置」重新进入。空间不足时入口显示为调节图标。每次手动打开都会载入最新偏好，保存或取消后回到设置页，下次启动不会再次自动弹出。

## 选择与预览

[快速设置](../../lib/features/settings/presentation/quick_setup_screen.dart)可按顺序完成，也可以直接点选步骤或进入汇总。电视根据现有电视模式显示安全区和遥控步进控件。示例使用本地绘制的画面，不启动播放器或发起推荐、历史、反馈及空降请求。

宽屏下，面板使用扣除安全区和窗口标题栏后的空间。右侧表单限制行宽，剩余宽度交给左侧预览。首页示例按可用高度排列卡片，实际列数仍按窗口的网格宽度计算。汇总页保留当前步骤的预览。高度充足时默认展开更多选项，手动展开或收起后，同一次引导内切换步骤和调整窗口都会保留选择。窄屏采用单栏，预览可以折叠。

| 步骤 | 预览与设置 |
| --- | --- |
| 外观布局 | 主题、标签模式、导航栏、卡片列数阈值、字体、缩放和封面比例。普通界面还可切换过渡动画，在示例标题上试用全文提示 |
| 首页推荐 | 选择来源、游客身份和推荐反馈。按时长、播放量、点赞率和已关注 UP 豁免规则筛选示例。更多选项中可分别屏蔽带货评论和带货动态 |
| 播放习惯 | 以看过一半的合集演示起播位置、自动播放、倍速和连播顺序。精选与上下滑可单独选择自动播放和自动连播。另有快速收藏和高能进度条，移动端还可设置全屏方向和与其他应用同时播放 |
| 播放页布局 | 视频、番剧、课程和直播可分别选择信息位置，共用左右布局阈值、右侧栏宽度和自动收起设置。电视界面跳过此步 |
| 画质声音 | 选择视频和直播清晰度、视频输出、音质、编码和超分辨率。支持按网络区分时展示 Wi-Fi 和移动数据偏好。关闭全局音量记忆后可调默认音量 |
| 弹幕字幕 | 对照显示区域、不透明度、字号、滚动速度、重复合并、颜色和字幕背景 |
| 片段跳过 | 在示例时间轴尝试手动、自动或关闭空降助手。官方片头片尾独立设置 |

「更多选项」收起时也会列出其中的功能。首页的四条本地示例复用[推荐过滤规则](../../lib/domain/recommendation_settings.dart)，展示播放量、点赞率和已关注标记。已有的自定义阈值会和预设一起列出，选回原值即可撤销对应更改。最低播放量设为 500、最低点赞率设为 3% 时，保留城市和已关注的列车示例，关闭豁免后只剩城市示例。

手机和平板在「播放习惯」首项选择[全屏方向](../../lib/shared/ui/full_screen_direction_setting.dart)，预览展示所选方向，不旋转引导界面。桌面和电视不显示此项。自动模式在手机上跟随视频，在平板和折叠大屏上沿用应用方向。

普通界面第 4 步「播放页布局」用[本地示意图](../../lib/features/settings/presentation/quick_setup_playback_layout.dart)展示画面、标题与简介、选集或聊天区的位置。拖动「示例页宽」可跨过分栏阈值。低于阈值时信息区在画面下方，达到阈值后出现右栏。选择「信息在下方」时，标题和简介移到画面下方，选集、评论或聊天仍在右栏。「自动」复用[播放页分栏组件](../../lib/shared/ui/playback_split_layout.dart)判断示例画面的留白。实际位置还取决于窗口高度、片源比例和摘要高度。

选中播放页类型后，只调整该类型的左右布局样式。左右布局阈值和右侧栏宽度沿用[完整设置](responsive-layout-settings-2026-11-14.md)的范围和默认值。开启自动收起后，可点「展开示例信息」查看展开效果。切换示例类型、拖动示例页宽和临时展开都不计入更改。沿用现有偏好字段，确认后才保存。

「画质声音」和完整设置共用[视频输出控件](../../lib/features/settings/presentation/video_output_setting.dart)。[Android](android-layered-playback-2026-12-30.md) 可选兼容渲染、解码直出纹理（实验）和原生独立分层。[iOS、macOS、Windows 和 Linux](native-video-layers.md) 可选兼容渲染和原生独立分层。软件解码时保留原选择并禁用控件，预览标注兼容渲染。确认保存后，输出偏好在下次打开点播视频时生效。

选择超分辨率档位后可限定只对番剧和国创自动开启。预览只展示偏好，实际输出、画质和增强效果取决于片源、账号和设备。调节弹幕滚动速度时示例会按新速度重新滚动，系统要求减少动态效果时仍保持静止。

「外观布局」与设置页共用[主题选项](../../lib/features/settings/presentation/settings_theme_picker.dart)，提供「跟随系统」「浅色」「深色」「中性深灰」。默认「跟随系统」在系统深色时沿用蓝灰色的「深色」。切换两种深色时预览立即更新，确认保存前不影响应用主题。

「中性深灰」在桌面、移动端和电视上共用[同一套配色](../../lib/shared/ui/bili_theme.dart)。桌面标题栏和导航栏使用 `#141414`，页面使用 `#1C1C1C`。首页视频卡片保持透明，动态卡片、设置分组和输入框使用 `#242424`。搜索建议和菜单使用 `#2C2C2C`，悬停反馈使用 `#343434`。视频画布保留黑色。

「播放习惯」始终显示[连续播放顺序](continuous-playback.md)。可以先调整来源、顺序和是否允许跳出播放列表，播放模式仍默认「播完暂停」。选中「连续播放」后，预览用一个有两段分 P 的视频对比两种打开方式。只保留「分 P → 视频列表」时，从列表打开会在 P2 结束后播放列表下一条，直接打开则在 P2 结束后停止。所有调整都在确认保存后生效。

普通界面的「视频卡片列数阈值」复用[完整设置编辑器](../../lib/features/settings/presentation/video_grid_breakpoint_editor.dart)。选择 2–12 列后，示例宽度定位到该列当前阈值。拖动阈值或精确输入时示例宽度保持不变，也可单独拖动示例宽度查看换列。按默认字号，选 2 列，示例宽度 286，阈值改为 320 后预览变成 1 列。选择「应用到预览」只更新草稿。

列数由[共享网格](../../lib/shared/ui/responsive_card_grid.dart)按扣除侧栏和边距后的可用宽度与文字缩放计算。恢复默认使用自动规则（`videoGridMinWidths == null`），自定义值需要严格递增。此项不改 App 推荐请求列数。电视网格有单独的列数规则。

## 保存与升级

- [草稿](../../lib/features/settings/presentation/quick_setup_draft.dart)只在内存中保存。恢复原值会移除对应更改。汇总可以回到任一步，确认时[设置控制器](../../lib/features/settings/application/settings_controller.dart)把已改字段合并到最新成功保存的设置。
- [SQLite 仓储](../../lib/features/settings/data/sqlite_settings_repository.dart)在同一事务中写入偏好和本机记录 `onboarding.quickSetup.v1`。完成为 `completed`，明确跳过为 `skipped`。没有改动或选择跳过时仅写本机记录，不改 `preferences.v1`，无需升级偏好快照或数据库表结构。手动打开只保存确认过的偏好，不写引导记录。
- 偏好快照版本 97 用「中性深灰」替换「深色（纯黑）」。读取旧快照时将 `darkAmoled` 映射到 `darkNeutral`，下次保存偏好时写入新值。其余主题选择保持原样，恢复默认时回到「跟随系统」。
- 有改动时跳过需要确认放弃。异常退出、保存失败后点「本次先进入」都不写完成记录，下次冷启动仍会提示。读取失败时保留原记录。写入失败可留在汇总页重试。

## 验证

[快速设置测试](../../test/features/settings/quick_setup_test.dart)核对普通界面七步和电视六步、四类播放页的独立样式、示意图中信息区的实际位置、分栏临界值、右栏比例、收起与展开、恢复默认、放弃修改和跨窗口合并。示例仅用于比较布局，未启动真实播放器。

快速设置选项回归覆盖筛选预览、切回自定义阈值、合并其他窗口更新的关键词、移动端放弃更改、音量记忆与默认音量切换、超分辨率适用范围、弹幕速度和电视方向键调节音量。用 `flutter test --no-pub test/features/settings/quick_setup_test.dart test/features/settings/app_orientation_settings_test.dart test/features/settings/playback_backend_test.dart` 验证引导与完整设置中的全屏方向、各平台视频输出、软件解码限制和确认保存。原生输出和设备旋转需另行实机验收。

[主题选择器测试](../../test/features/settings/settings_theme_picker_test.dart)覆盖卡片与分组底色、辅助文字对比度、输入框边界和四列、两列、单列布局。[桌面顶栏测试](../../test/app/integrated_header_test.dart)检查搜索框和建议浮层。[快速设置测试](../../test/features/settings/quick_setup_test.dart)覆盖同一系统亮度下的深色切换与确认保存，[偏好仓储测试](../../test/features/settings/sqlite_settings_repository_test.dart)覆盖旧版纯黑偏好升级、重载和恢复默认。[Android 工作区测试](../../test/core/presentation/android_system_ui_test.dart)采样内容区和手势区的像素，[独立播放窗测试](../../test/app/workspace_playback_window_test.dart)核对 Windows 标题栏通道收到的背景色。原生窗口边缘和实际屏幕观感需另行验收。

执行 `flutter test --no-pub test/features/settings/quick_setup_test.dart test/features/settings/app_update_test.dart test/features/settings/television_settings_test.dart test/features/settings/responsive_layout_settings_controls_test.dart test/features/settings/playback_mode_test.dart test/shared/ui/video_continuation_setting_test.dart`。覆盖启动与重新打开、系统返回、旧设置保留、事务回滚与重试、窄屏与电视、连续播放顺序与跳出列表预览、阈值预览及更新弹窗顺序。

宽屏回归用例模拟 1920 × 1031 的 Windows 窗口和 44 像素标题栏，检查双标签下的六列卡片、独立播放窗预览、表单和汇总布局，并在调整窗口后核对展开状态。真机验收时另查系统返回手势、软键盘遮挡、电视遥控器焦点、桌面窗口控件和冷启动。
