# W2 · 电视入口与偏好

2026-12-12，基线 `2a561035`，沿用 [W1](w1-native.md) 的 SDK、开发身份、版本、证书及已验证的本地原生库。测试仅在新建的 Google Android TV API 36 虚拟机进行，1920×1080，320 dpi，x86_64，4096 字节页。

## B01

- [清单](../../android/app/src/main/AndroidManifest.xml)保留两个互斥手机别名，在 MainActivity 使用独立的 Leanback 过滤器。正式与本地开发资源分开，使用仓库自有图标与抖音美好体，通过 [Java 生成器](../../tool/GenerateTvArtwork.java)重建。横幅为 320×180，图标为 160×160。
- [合并清单检查](../../tool/verify_android_tv_manifest.py)和 APK 的 aapt badging 检查通过。Leanback、触屏、模拟触屏及 Wi-Fi 均为可选。电视系统查询到一个电视入口与一个启用的普通入口。系统桌面“Apps”下选中“BiliSail 测试版”横幅，按中心键冷启动后经模拟以太网加载游客首页。再次向已解析的 MainActivity 发送电视启动意图，系统将意图交给已有实例，任务内仅一条 Activity 记录。
- 未测手机图标实际切换、厂商混合桌面、实体有线网络及媒体卡片重入。入口复用不证明播放源复用。

## B02、S01

- [原生通道](../../android/app/src/main/kotlin/dev/bilisail/bilisail/DeviceCapabilitiesPlugin.kt)随 Activity 重新绑定。设备上同时有 Leanback 和触屏标志，自动进入电视布局。仅缺触屏、无标志时提供选择，探测超时或缺插件保留普通布局，首页空焦点的首次方向输入可补选。
- [界面宿主](../../lib/app/android_interface_host.dart)复用 Navigator 与工作区。设置 → 外观 → 界面模式可预览、取消、确认或恢复自动识别。设备有电视标志时，自动方向避免套用手机的短边竖屏规则，手动普通模式仍可使用显式方向偏好。虚拟机上发现过 540 dp 短边被误判为手机，预览时变成竖屏且未能确认，15 秒后自动恢复。调整方向规则并防止新建的首页按钮抢走确认框焦点后，在 BiliSail-test-x64-release.apk（SHA-256 为 `b30670ffac42dcb83afb587e1a406e42800b5218cdc5b5be0e4618d74b38966c`）只用方向键和中心键切至普通模式并保存，冷启动保持普通模式，随后恢复自动识别，原推荐内容仍在。
- `preferences.v1` 升到 76，旧快照自动识别、边距 4%、资源自动，分别回退非法值并保留原有有效偏好。SQLite 表和字体迁移门槛不变。验证了排队写入失败、过期结果、恢复默认及隐藏侧栏时用方向键和确认键切回自动。[界面测试](../../test/app/android_interface_host_test.dart)和[通道测试](../../test/core/platform/android_device_test.dart)共 18 项通过，原生 Debug JVM 通道用例 2 项通过。
- 待 W9 核对其他外观设置、低内存实际开销、所有账号和播放中的切换。两种 ARM 设备、手机及定制系统保持待验收。
- W2 开发期间执行 `tool/check.ps1 -SkipPub`，根应用 6596 项通过、14 项跳过，四包 1131、312、168、19 项通过，播放器另跳过 9 项，使用本机 mux 及 ffprobe。最终的焦点、方向修正另行分析和定向复测。
