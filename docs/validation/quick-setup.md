# 首次使用与快速设置

## 入口和退出

[应用入口](../../lib/app/bili_app.dart)等设置和本机引导记录读取结束，再由[路由](../../lib/app/router.dart)选择快速设置或工作区。引导期间只保留目标位置和空的子导航器，返回键可以逐步返回。首页、目标视频和启动更新检查等到用户退出引导后才开始。更新提示还会等待正在显示的对话框关闭。

新安装显示「欢迎使用哔帆」。已有偏好、没有处理记录的用户从当前值开始。启动时已有播放会话则本次暂缓引导。切换账号、恢复默认、独立播放窗不会重启引导。

完成或跳过引导后，仍可在设置目录顶部选择「快速设置」重新进入。空间不足时入口显示为调节图标。每次手动打开都会载入最新偏好，保存或取消后回到设置页，下次启动不会再次自动弹出。

## 选择与预览

[快速设置](../../lib/features/settings/presentation/quick_setup_screen.dart)可按顺序完成，也可以直接点选步骤或进入汇总。宽屏左右并排，窄屏上下排列并可折叠预览。电视根据现有电视模式显示安全区和遥控步进控件。示例使用本地绘制的画面，不启动播放器或发起推荐、历史、反馈及空降请求。

| 步骤 | 预览与设置 |
| --- | --- |
| 外观布局 | 主题、标签模式、导航栏、视频卡片列数阈值，以及字体、缩放、封面比例和侧栏等选项 |
| 首页推荐 | 以同一批示例比较最短时长过滤，标识来源、首页游客身份和推荐反馈状态 |
| 播放习惯 | 以看过一半的剧集演示起播位置、播放模式、自动播放和倍速。更多选项随设备能力变化 |
| 画质声音 | 视频、直播、音质、编码。支持按网络区分时展示 Wi-Fi 和移动数据的偏好，实际档位仍受片源等条件限制 |
| 弹幕字幕 | 对照显示区域、不透明度、字号、重复合并、颜色和字幕背景 |
| 片段跳过 | 在示例时间轴尝试手动、自动或关闭空降助手。官方片头片尾独立设置 |

普通界面的「视频卡片列数阈值」复用[完整设置编辑器](../../lib/features/settings/presentation/video_grid_breakpoint_editor.dart)。选择 2–12 列后，示例宽度定位到该列当前阈值。拖动阈值或精确输入时示例宽度保持不变，也可单独拖动示例宽度查看换列。按默认字号，选 2 列，示例宽度 286，阈值改为 320 后预览变成 1 列。选择「应用到预览」只更新草稿。

列数由[共享网格](../../lib/shared/ui/responsive_card_grid.dart)按扣除侧栏和边距后的可用宽度与文字缩放计算。恢复默认使用自动规则（`videoGridMinWidths == null`），自定义值需要严格递增。此项不改 App 推荐请求列数。电视网格有单独的列数规则。

## 保存与升级

- [草稿](../../lib/features/settings/presentation/quick_setup_draft.dart)只在内存中保存。恢复原值会移除对应更改。汇总可以回到任一步，确认时[设置控制器](../../lib/features/settings/application/settings_controller.dart)把已改字段合并到最新成功保存的设置。
- [SQLite 仓储](../../lib/features/settings/data/sqlite_settings_repository.dart)在同一事务中写入偏好和本机记录 `onboarding.quickSetup.v1`。完成为 `completed`，明确跳过为 `skipped`。没有改动或选择跳过时仅写本机记录，不改 `preferences.v1`，无需升级偏好快照或数据库表结构。手动打开只保存确认过的偏好，不写引导记录。
- 有改动时跳过需要确认放弃。异常退出、保存失败后点「本次先进入」都不写完成记录，下次冷启动仍会提示。读取失败时保留原记录。写入失败可留在汇总页重试。

## 验证

执行 `flutter test --no-pub test/features/settings/quick_setup_test.dart test/features/settings/app_update_test.dart test/features/settings/television_settings_test.dart test/features/settings/responsive_layout_settings_controls_test.dart`。覆盖启动与重新打开、系统返回、旧设置保留、事务回滚与重试、窄屏与电视、阈值预览及更新弹窗顺序。

真机验收时另查系统返回手势、软键盘遮挡、电视遥控器焦点、桌面窗口控件和冷启动。
