# W10 双架构分发与本地复验

2026-12-12，B06。手动与自动构建均通过同一个 Android 开关选择 `android-arm64` 和 `android-armv7`。部分命中可复用产物时只补建缺项。两个任务各自准备原生依赖，Gradle 共享缓存只有一个写入者，复用产物与新建产物在汇总后再次检查。发布前要求两份 APK 的签名证书都符合仓库配置，包名、版本码、目标、ABI、SHA-256 与元数据相符。下载表仅链接已经上传的实际版本。旧版本缺少 ARMv7 时显示暂未提供。

## 本地构建

从 `a0e1da37` 导出干净源码并加入 W10 分发改动。普通入口 `lib/main.dart`，版本 1.3.3+1，紧凑版本码 13301，开发 Release 包名 `dev.bilisail.bilisail.test`，名称 BiliSail 测试版。以下是开发签名测试文件，不能上传作正式包。原生构建沿用 [W1 的固定源码和本地校验](w1-native.md)，用哈希校验过的缓存处理下载失败。三份成品位于 `build/development/<目标>/`，各附校验文件和元数据。

| 目标 | 唯一 ABI | 文件名 | SHA-256 |
| --- | --- | --- | --- |
| android-arm64 | arm64-v8a | BiliSail-test-arm64-release.apk | `54af06d1a25b6c31410bd5273736cbe19d3b0770ab0dc51ba1c345f663331995` |
| android-armv7 | armeabi-v7a | BiliSail-test-armv7-release.apk | `1ab7da6bed5cf5efb1087fc25b07ba184bf1e394ab7ef8469f5e2a8efd86c3bb` |
| android-x64 | x86_64 | BiliSail-test-x64-release.apk | `cb3016468f57c8c024001b48cd8e8d96699b2c6a75b916b86419a3123b51335a` |

开发证书 SHA-256 为 `1a69fd8175656b4c091bea4dda3f30772901280f193a4c774c1412679ca30d1b`。三包通过 ABI、AOT、非调试、签名、清单和 API 28 依赖闭包检查。API 24–27 上 libmpv 有两项 Vulkan 强符号风险，电视验收下限仍为 API 28。

## 测试与复现

- [矩阵](../../tool/test-ci-build-plan.ps1) 314 项、版本 42 项、签名边界 21 项通过。发布复用、下载表、缓存策略的 Node 测试共 100 项通过，含错误元数据、缺包、错误证书、单目标补建与旧表迁移。脚本测试用替身代替正式签名和发布。
- Gradle 任务图预检接受两个 ARM 目标，拒绝未启用本地开发参数的 x64。两份开发 APK 分别被正式清单校验拒绝，按对方 ABI 检查时也都被拒绝。未执行正式签名、实际远端 CI、GitHub 草稿或发布操作。
- Google Android TV API 36 x86_64，1920×1080，4 KiB 页，测试包覆盖安装。运行下方[导航测试](../../tool/test-android-tv-navigation.ps1)通过。它只接受指定的 Leanback 模拟器，重启普通测试应用，从桌面别名及电视入口分别打开，再检查首页到下载按钮、设置弹窗默认取消、返回和焦点恢复。使用专用游客环境，不在播放或下载任务运行时执行。层级树仅在内存中匹配，不输出页面内容。
- 同一虚拟机的 W9 开发包另验证公开直播出画、进入主播空间后返回、进入聊天和回到原直播卡片。主播扩展资料一次加载失败，显示可聚焦的重试按钮。未做聊天发送或线上账号写入。

```powershell
./tool/build-android-development.ps1 -Target android-x64 -Install -DeviceId emulator-5572
./tool/test-android-tv-navigation.ps1 -DeviceId emulator-5572
```

ARM 实机升级、16 KiB 设备、真实遥控和输入法、接收端投屏、长播与性能仍按[验收表](08-checklist.md)保留。这里的本地构建和虚拟机检查不能推导出完整电视支持。

## 最终仓库回归

2026-12-12，W10 提交 `4270c3dc`。主工作区包含同期独立提交 `ddd1c0f9`。执行 `./tool/check.ps1 -EnforceLockfile` 成功，依赖锁、构建边界、格式与静态分析通过。设置了 Windows 的 `BILI_MUX_LIBRARY` 和 `BILI_MUX_FFPROBE`，包含实际封装、并发与取消用例。

| 范围 | 通过 | 跳过 |
| --- | ---: | ---: |
| 根应用 | 6719 | 14 |
| bili_api | 1131 | 0 |
| bili_player | 312 | 9 |
| bili_danmaku | 168 | 0 |
| bili_mux | 19 | 0 |
| 合计 | 8349 | 23 |

跳过项包含 Windows 符号链接权限、独立原生 mpv 媒体夹具与 HTTP 音频专项。并行构建期间一次独立快照检查的日志轮转用例超过 30 秒，单文件重跑 4 项通过，主工作区整套重跑也通过。未调整超时或放宽断言。测试结束后关闭模拟器，保留 `BiliSail_TV_1080p_API_36` 配置与普通入口测试包。
