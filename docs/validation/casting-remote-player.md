# 投屏遥控与连播

日期为 2026-12-06。

## 官方 Android 客户端与云视听对照

- 国内版 Android 安装包为 `tv.danmaku.bili` 9.22.0（9220300），SHA-256 为 `9854cba7f7a3450a8e41eb7ca3c47259d76685a424d4f45d316a3a64b5e07e10`。从 `classes12.dex` 核对 `ProjectionFullScreenFragment`、`ProjectionSeekBarWidget`、`ProjectionQualityFullScreenPanel`、`ProjectionSelectorPanel` 和 `NirvanaEngine`。全屏遥控器分别提供远端拖动、画质、选集和弹幕操作。进度拖动在释放时提交目标，画质选择使用投屏侧的当前档和候选，选集通过投屏控制器切换内容。[B站官方下载中心](https://app.bilibili.com/)
- 云视听小电视 APK 为 `com.xiaodianshi.tv.yst` 1.9.0（109000），SHA-256 为 `bdee21c78d4da7ebac8a9030292f41be005a50950fad844a18cecd350023209e`。核对接收端服务描述、`DLNAProjectionHandler`、`DLNAProjectionHelper`、`SimpleUrlDataSource` 与播放／弹幕解析路径。上次用户实测所用的 1.8.9 另有固定安装包的[静态核对记录](casting-danmaku-receiver-1.8.9-2026-11-14.md)。[云视听小电视官方 APK](https://dl.hdslb.com/mobile/latest/android_tv_yst/iBiliTV-master.apk)
- APK 只用于定向静态核对。下载地址随版本更新，摘要对应本次样本。反编译文件保留在本机临时目录。

## 协议与能力

| 路径 | 状态和动作 |
| --- | --- |
| 通用 DLNA | `GetTransportInfo` 回报播放状态，`GetPositionInfo` 回报相对时间、时长和当前媒体 URI。相对时间缺失时尝试绝对时间。空值、未实现值、非法时间、零时长均保留为未知。设备报告播放错误时显示失败。进度动作使用 `InstanceID=0`、`Seek`、`Unit=REL_TIME`、整秒 `Target`。播放或暂停时，有效时间线支持拖动。设备明确列出当前动作时遵守其 `Seek` 标记；设备省略可选动作查询时仍可尝试一次标准跳转。 |
| 普通直链画质 | 点播使用 TV 取流接口响应的 `quality`、`accept_quality`、`accept_description`、`support_formats`、`qn_extras` 和 `timelength` 或单段 `length`。直播使用此次选中的 AVC 封装及编码的 `current_qn`、`accept_qn`。画质来自当前投屏取流，普通直链排除仅云视听可用的档位。 |
| 直链电视弹幕 | 用户在点播直链遥控中主动打开电视弹幕后，仍发送原始签名 URL，同时在 DIDL 写入 `an=false`、aid／cid、剧集身份与弹幕开关。Nirvana `GetPlayInfo` 只用于读回弹幕状态，进度和媒体标识继续由 AVTransport 回报，画质继续由直链取流确认，恢复位置也继续使用标准 `Seek`。此组合要求同主机声明 Nirvana 服务，适用于普通视频与影视点播。 |
| B站扩展身份模式 | 官方发送端和 TV 服务均确认 Nirvana `GetPlayInfo(Params="")` 回传 `Content` JSON，`SwitchQuality(Qn)` 原地切换，`SetDanmakuSwitch(DesiredSwitch)` 切换弹幕。实际画质读取 `qn.currentQn.quality`，候选来自 `qn.supportQnList`，其中 `userDesireQn` 只是请求偏好。登录和会员标记表示档位要求，保留服务端列出的候选。能否使用由实际账号权益决定，菜单以接收端回报标记当前档。 |

标准动作与参数定义见 [UPnP AVTransport](https://upnp.org/specs/av/UPnP-av-AVTransport-v1-Service.pdf)。兼容模式继续使用原始签名 HTTP(S) 媒体地址，身份模式继续使用显式开启的 DIDL 扩展。设备控制沿用同主机地址验证、有界 SOAP 请求、取消机制和不重放结果不明的写入限制，接收端侧使用其自身账号。[DLNA 投屏](dlna-casting.md)

Nirvana 状态使用 `playerStatus` 的 4、5、7 表示播放、暂停、停止，使用 `danmakuStatus` 的 1、0 表示开启、关闭。Android 9.22.0 的兼容读取以秒解释字符串 `position`，TV 1.9.0 SOAP 将播放器的毫秒计数放入整型 `position`，两者的 `duration` 都以毫秒表示。收到有效内容身份时，进度和时长只采用同一次 `GetPlayInfo`，避免用并行返回的上一集 AVTransport 时钟补齐新集。旧设备未返回扩展身份时可继续读取通用状态。

## 连播归属

- `autoNext/an=true` 同时启用 TV 的内容解析和连播。云视听 1.9.0 由 `ProjectionManager` 将该参数交给播放器，SCPD 虽列出 `SetPlayMode`，TV 的处理函数没有实现播放模式修改，Nirvana 服务也没有独立连播开关。身份模式按电视返回的内容身份更新选中分集，由电视推进队列。
- 云视听 1.9.0 的直链路径在 `an=false` 时可用真实 HTTP(S) URL 起播。静态代码显示 `DLNAProjectionHelper` 优先解析 DIDL `longDescription`，沿 `SimpleUrlDataSource` 传入 aid／cid 与弹幕偏好，`NormalVideoPlayHandler` 再用该播放参数发起弹幕解析。普通直链默认沿用通用 DLNA。主动开启直链电视弹幕后，手机仍根据远端结束证据推进队列。该组合缺少真实设备与旧版云视听的验证。

## 播放页与选集

设备确认播放后，播放页暂停本机并卸下视频表面，在原位置显示电视名称、当前节目、播放状态和遥控操作。普通视图与全屏共享同一投屏会话。设备选择器可重新打开；关闭选择器取消搜索。结束投屏后还原本机暂停画面。接收端失联或停止未获确认时可仅断开控制，电视可能继续播放。

直链使用远端进度完成跳转和换画质，换档保留暂停意图。候选来自 TV 取流接口的响应，实际画质按协商结果显示。点播可从电视正在播放的条目选择分 P、合集和影视剧集，也可在显式播放队列中换集。选择不会切换本机视频页。直播保留画质和兼容接收端弹幕控制。

普通直链和直链电视弹幕共用播放设置：播完暂停、单集循环、列表循环与连续播放。连续播放分别遵守列表内和相关推荐两个开关，合集保留播放方向。只有同一媒体的播放进展和片尾停止状态能触发续播；用户停止、节目变化、状态不明或账号变化时取消待处理动作。身份模式的连播由电视处理。

## 验证范围

协议回归使用本机 HTTP 模拟接收端，覆盖进度字段及 SOAP 参数、TV 画质降档、扩展状态中的实际画质、电视切集时的进度隔离、通用设备回退、直链电视弹幕保留签名 URL 和单一连播归属。此次没有连接真实接收端，官方 APK 静态行为和模拟响应均不能代替电视音画、弹幕、权限及连播验收。

固定 Flutter 3.50.2 下运行 `tool/check.ps1 -SkipPub` 的全部阶段。格式、静态分析和打包边界检查通过。根应用 6414 项通过、14 项条件跳过；bili_api 1125 项、bili_player 294 项、bili_danmaku 162 项、bili_mux 5 项通过。独立包另有 23 项条件跳过，包含未配置 `BILI_MUX_LIBRARY` 的原生封装用例。未构建应用或安装到设备。
