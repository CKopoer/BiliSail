# 投屏遥控与连播

初版为 2026-12-06，2026-12-07 根据用户实机反馈复核。

## 官方 Android 客户端与云视听对照

- 国内版 Android 安装包为 `tv.danmaku.bili` 9.22.0（9220300），SHA-256 为 `9854cba7f7a3450a8e41eb7ca3c47259d76685a424d4f45d316a3a64b5e07e10`。从 `classes12.dex` 核对 `ProjectionFullScreenFragment`、`ProjectionSeekBarWidget`、`ProjectionQualityFullScreenPanel`、`ProjectionSelectorPanel` 和 `NirvanaEngine`。全屏遥控器分别提供远端拖动、画质、选集和弹幕操作。进度拖动在释放时提交目标，画质选择使用投屏侧的当前档和候选，选集通过投屏控制器切换内容。[B站官方下载中心](https://app.bilibili.com/)
- 云视听小电视 APK 为 `com.xiaodianshi.tv.yst` 1.9.0（109000），SHA-256 为 `bdee21c78d4da7ebac8a9030292f41be005a50950fad844a18cecd350023209e`。核对接收端服务描述、`DLNAProjectionHandler`、`DLNAProjectionHelper`、`SimpleUrlDataSource` 与播放／弹幕解析路径。上次用户实测所用的 1.8.9 另有固定安装包的[静态核对记录](casting-danmaku-receiver-1.8.9-2026-11-14.md)。[云视听小电视官方 APK](https://dl.hdslb.com/mobile/latest/android_tv_yst/iBiliTV-master.apk)
- APK 只用于定向静态核对。下载地址随版本更新，摘要对应本次样本。反编译文件保留在本机临时目录。

## 协议与能力

| 路径 | 状态和动作 |
| --- | --- |
| 通用 DLNA | `GetTransportInfo` 回报播放状态，`GetPositionInfo` 回报相对时间、时长和当前媒体 URI。相对时间缺失时尝试绝对时间。空值、未实现值、非法时间、零时长均保留为未知。设备报告播放错误时显示失败。进度动作使用 `InstanceID=0`、`Seek`、`Unit=REL_TIME`、整秒 `Target`。已确认当前媒体处于播放或暂停且有时长时，可以拖到绝对目标，即使接收端暂未回报位置。设备明确列出当前动作时遵守其 `Seek` 标记。 |
| 普通直链画质 | 点播使用 TV 取流接口响应的 `quality`、`accept_quality`、`accept_description`、`support_formats`、`qn_extras` 和 `timelength` 或单段 `length`。直播使用此次选中的 AVC 封装及编码的 `current_qn`、`accept_qn`。画质来自当前投屏取流，普通直链排除仅云视听可用的档位。 |
| 同主机 Nirvana 扩展 | 发现设备自己声明的 Nirvana 服务后，首次交接在直链及 DIDL 的媒体地址加空 `_nva_ext_=`，DIDL 元数据携带 `an=false`、aid／cid、剧集身份或规范直播间 ID、弹幕开关和点播起播位置。弹幕通过 `SetDanmakuSwitch(DesiredSwitch)` 控制。`GetPlayInfo(Params="")` 回传经过当前内容身份核对的播放状态、进度、时长和弹幕状态。 |
| 云视听 NVA 定位 | 对已声明同主机 Nirvana 服务、`ottVersion >= 104001` 且 UDN 不以 `_sdk` 结尾的接收端，点播遥控优先建立 NVA 控制连接，核对电视和当前节目后发送一次 `Seek`。其余设备使用标准 AVTransport 定位。 |

标准动作与参数定义见 [UPnP AVTransport](https://upnp.org/specs/av/UPnP-av-AVTransport-v1-Service.pdf)。两种设备都播放取流接口返回的 HTTP(S) 媒体，普通设备使用原地址。设备控制沿用同主机地址验证、有界 SOAP 请求、取消机制和不重放结果不明的写入限制。[DLNA 投屏](dlna-casting.md)

## 2026-12-07 遥控复核

- 旧遥控器第一次开启电视弹幕时需要重建交接，依次重新取流、停止、设置媒体并播放，因此电视画面会重新加载。现在连接时会把本机弹幕偏好和内容身份一并交给支持 Nirvana 的接收端，后续点击只发送弹幕开关命令。普通 DLNA 遥控器显示该设备未提供电视弹幕。
- 旧进度条在跳转后清空当前位置，直到新的轮询回报才恢复时间。现在点击或拖动释放时立即显示目标时间，期间保留已确认位置，忽略准备中、空值及旧进度。暂停和继续也立即反映操作意图。收到电视应答后最多等待八秒确认，失败时显示提示，遥控器恢复已知状态。用户可以再次操作。普通 DLNA 若省略媒体 URI 但能回报完整播放时间线，也能手动定位；连播仍需要独立的片尾证据。
- 在标准 DLNA 路径上，Android 9.22.0 的 `NirvanaEngine` 设置 URI 成功后调用 AVTransport `Play`，暂停走 `Pause`，拖动走 `Seek(REL_TIME, HH:mm:ss)`。TV 的 `AVTransportServiceImpl` 将时间解析为整秒再乘 1000，转交给已绑定的播放控制器。电视收到 SOAP 命令就可以应答，实际暂停和定位由后续状态回报确认。官方客户端另有针对兼容电视的 NVA 路径。
- Android 发送端的 DIDL 路径使用空 `_nva_ext_=` 和 `longDescription`。TV 1.9.0 的 `DLNAProjectionHelper` 优先解析 `longDescription`，按 URI 中的标记识别 B 站直链，并用 `NirvanaUtil` 剥离扩展参数后打开 CDN 地址。本项目把同一投屏 URI 放在 SOAP 和 DIDL，保留 CDN 查询的顺序、重复项和百分号转义。收到原始 URI 或带本次标记的 URI 都能与当前投屏匹配。电视 SDK 的 scheme 起播在缺少该标记时有无法遥控提示，而标准 SOAP 通过 `ProjectionLauncherImpl` 传入参数，这两条启动入口的行为不能用于确定实机故障原因。
- `GetPlayInfo` 的 `playerStatus` 4、5、6、7 分别表示播放、暂停、自然播完和停止。`AVTransportServiceImpl` 收到自然播完会清空 `TrackURI` 和时间线并报告 `NO_MEDIA_PRESENT`。因此，云视听结束时可结合当前媒体身份与明确的 6 判断片尾，设备停止或 URI 消失本身不触发换集。状态 8 和标准播放错误不会记为播完。
- Android 9.22.0 的兼容读取以秒解释字符串 `position`，TV 1.9.0 SOAP 把毫秒计数放入整型 `position`，`duration` 以毫秒表示。两个状态源都确认当前媒体且仍处于播放或暂停时，允许用同一条 URI 的另一份回报补齐缺失时间。读取失败或缺少扩展身份时仍可使用标准状态，两个来源的身份冲突时不确认该样本。时长也可用于限定跳转目标，取流时长与设备回报的进度分开。省略可选动作列表的点播设备可尝试一次标准跳转，直播不提供拖动。
- `SimpleUrlDataSource` 把 `ct=3` 和规范 `roomId` 交给直播播放及弹幕链路。普通与带扩展的直播均复用本项目的 AVC 取流及实际画质映射，保持原地址、直播音画与协议选择。云视听的直链资源没有足够的播放器画质字段用于覆盖取流结果，切档通过重新协商直链。

## 连播归属

- 云视听的 `autoNext/an` 同时控制内容解析和电视连播。`SetPlayMode` 虽写在服务描述里，TV 1.9.0 的实现未把该动作接到播放器的连播设置。当前投屏使用已有直链和 `an=false`，由 BiliSail 管理点播队列。
- 云视听 1.9.0 的 `SimpleUrlDataSource` 把 DIDL 中的身份和弹幕偏好交给 TV 播放器，`NormalVideoPlayHandler` 再用对应的参数发起弹幕解析。点播起播位置使用交接元数据中的秒数，之后的拖动按设备能力选择控制通道。TV 支持倍速时，`ProjectionManager` 也会应用元数据中的本机播放速度。

## 云视听小电视 1.8.9 的进度跳转

用户在同一台云视听小电视 1.8.9、同一段视频上对照，官方手机端可以跳转，BiliSail 点击进度条后电视继续停在原位置，手机提示“电视未确认播放位置”。旧实现对所有电视都发送 AVTransport `Seek`。1.8.9 接收端可在播放器没有收到定位指令时返回 SOAP 成功。官方 Android 9.22.0 对符合条件的接收端可选择“哔哩必连”，由 `DefaultLinkDevice` 通过 NVA 将播放器目标毫秒换算成整数秒发送。

BiliSail 连接设备描述中已验证的主机和端口，发送 `SETUP /nva/projection NVA/1.0`，核对会话和电视 UUID。随后用 NVA `GetPlayInfo` 核对正在播放的 cid 和已提供的节目身份，再发送 `Seek`，例如十分钟对应 `{"seekTs":600}`。控制连接在本次操作后释放，电视继续使用同一媒体。建立连接或读取节目资料失败、且尚未发送跳转时，可以使用标准 DLNA。发现身份冲突或跳转发出后丢失应答时终止本次写入。遥控器根据电视后续回报的播放位置确认结果；如果落在目标之前一秒内，还需确认同一节目已离开原来的播放进度。

本次静态核对的两份 1.8.9 渠道包与 1.9.0 使用同一份 `libnirvana.so`，SHA-256 为 `5607bfad77ab1279fdc5765ef38c05caebb08c0952fb20a66e444ba25d43e544`。这两份渠道包按需加载投屏业务模块，本次核对了 1.8.9 的握手、帧和应答格式。向播放器提交定位的业务分支取自完整的 1.9.0 模块。[云视听小电视渠道版本](https://app.shafa.com/apk/yunshitingxiaodianshi.html)

本机 HTTP/TCP 回归模拟电视确认 SOAP 但停在原位置的情况。从 2:00 跳到 10:00 时，电视只处理一次 NVA 定位，保持暂停，全程只取流一次。用户设备上的最终效果待实机复测。

## 播放页与选集

设备确认播放后，播放页暂停本机并卸下视频表面，在原位置显示电视名称、当前节目、播放状态和遥控操作。普通视图与全屏共享同一投屏会话。设备选择器可重新打开；关闭选择器取消搜索。结束投屏后还原本机暂停画面。接收端失联或停止未获确认时可仅断开控制，电视可能继续播放。

直链使用远端进度完成跳转和换画质，换档保留暂停意图。候选来自 TV 取流接口的响应，实际画质按协商结果显示。点播可从电视正在播放的条目选择分 P、合集和影视剧集，也可在显式播放队列中换集。选择不会切换本机视频页。直播保留画质和兼容接收端弹幕控制。

普通设备和带 Nirvana 扩展的设备共用播完暂停、单集循环、列表循环与连续播放设置。连续播放分别遵守列表内和相关推荐两个开关，合集保留播放方向。只有能归属当前媒体的片尾证据才触发续播，用户停止、节目变化、状态不明或账号变化时取消待处理动作。

## 验证范围

协议回归使用本机 HTTP 模拟接收端，覆盖暂停和定位的 SOAP 参数、TV 画质降档、签名查询保留、状态查询相互回退、身份隔离、自然播完和停止的区分、点播与直播 DIDL。此次没有连接真实接收端，用户反馈的设备仍需实机复测暂停、拖动、弹幕和连播。

2026-12-07 云视听定位修复后，106 项投屏定向测试通过。按阶段运行仓库固定 SDK 的 `tool/check.ps1 -SkipPub`，根应用 6446 项通过、14 项条件跳过，四个包 1586 项通过、23 项条件跳过，包含未配置 `BILI_MUX_LIBRARY` 的原生封装用例。格式、静态分析和打包边界检查通过。此次未构建应用。

2026-12-07 在仓库固定 Flutter 版本下运行 `tool/check.ps1 -SkipPub` 的全部阶段，格式、静态分析及打包边界检查通过。根应用 6430 项通过、14 项条件跳过。四个包共 1586 项通过、23 项条件跳过，其中包括未配置 `BILI_MUX_LIBRARY` 的原生封装测试。组件测试还覆盖了电视确认前的时间显示、暂停时连续开关弹幕、精选单集循环，以及读取下一集期间更改播放模式。

2026-12-06 初版在固定 Flutter 3.50.2 下运行 `tool/check.ps1 -SkipPub` 的全部阶段。格式、静态分析和打包边界检查通过。根应用 6414 项通过、14 项条件跳过，bili_api 1125 项、bili_player 294 项、bili_danmaku 162 项、bili_mux 5 项通过。独立包另有 23 项条件跳过，包含未配置 `BILI_MUX_LIBRARY` 的原生封装用例。
