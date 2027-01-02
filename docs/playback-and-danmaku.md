# 播放、直播与弹幕设计

2027-01-02 在线点播沿用 mpv 原生续读、起播窗口与用户字节上限，持续播放后按码率和倍速扩展预读。短断供优先原线恢复，确认持续欠载后才使用已有换线机会。点播各阶段共用选线规则，直播在原有重连次数内刷新同一直播流。当前策略及实测见[线路选择与缓冲恢复](validation/native-route-recovery-2026-12-05.md)。

点播可以在「画质与声音」中开启 [Anime4K 超分辨率和实验性插帧](validation/video-enhancements.md)。两项默认关闭，只作用于兼容的本地画面输出。

2026-12-12 点播准备期会保留本次打开的最后一次跳转。暂停和撤回播放权能打断首播确认。同一分 P 手动切换普通 SDR 分轨时，兼容的后端可在暂停后复用。适用范围、色彩与网络故障分类、原生验证见[播放器起播与输出回归](validation/player-startup-and-output-2026-12-12.md)。

精选页由当前播放会话独占播放控制、进度和弹幕。组合根另提供进程共享的一台静音备用引擎，相邻视频可在滑动前静音准备，露出时按目标条目的播放意图预览，落位后接管同一画面和引擎。切条时先暂停旧源，并在清空弹幕事件时同步清除滚动和固定弹幕的上一帧绘制数据，避免新卡片的首帧显示旧稿件文字。最近 8 条保留详情和播放状态，相邻回滑优先接回上一条已静音的引擎。离开精选或撤销播放权会收回额外的原生资源，切换账号会清除历史状态。见[精选切片与预加载](ui-redesign/featured-video-feed-2026-11-28.md#滑动播放权与预加载)。

精选与上下滑观看在准备相邻视频时预取预计起播位置的一段弹幕。落位后复用当前账号、视频分 P 和弹幕分段匹配的结果或在途请求。未命中预取时，弹幕请求与原生打开并行。会话用引擎确认的播放位置立即刷新弹幕，弹幕网络请求与视频起播独立进行。

「播放器设置」和「设置 → 播放」共用「精选／上下滑自动播放」开关，控制首次打开及切换到新视频后的起播，也控制新视频在滑动露出时是否开始静音预播放。回到已访问的条目时恢复该条目的播放意图。新安装、恢复默认以及旧快照缺少有效值时均开启。两个开关分别保存。

「设置 → 播放 → 精选／上下滑背景不透明度」以 1% 为步长调整左下信息卡和右下互动栏的黑色背景。0% 为透明，100% 为全黑，文字和按钮仍可见、可操作。精选与上下滑观看共用该设置。改动立即应用并保存，旧设置缺少此项时和恢复默认时均使用 54%。

当前组合根直接为各播放标签和预览创建 MediaKitEngine。源选择、分轨配置、首帧与渲染生命周期见 [Predidit 播放链路](validation/predidit-playback-2026-11-23.md)。

Windows 和 Android 按当前显示设备选择 HDR 视频面。Android 在支持的手机上优先使用系统杜比视界硬解，包括搭配 AAC 的视频。media_kit 路径由播放器处理杜比视界 RPU。设备条件和实测见 [Windows 与 Android 原生 HDR 输出](validation/windows-android-native-hdr.md)。macOS 和 iOS 使用原生 Metal 图层，显示面协商和 JOC 压缩音频输出见 [Apple EDR 与 JOC](validation/apple-edr-joc.md)。

2026-11-22 对齐 PiliPlus 的直播启播流程。房间资料和播放地址并行获取。HLS／HTTP-FLV 获得原生加载确认后按当前播放意图开始，随后确认音视频与首帧。默认画质、同画质切流和首帧前暂停规则见[直播选择器与启播](validation/live-stream-audio-preferences-2026-10-30.md#直播启播与默认行为2026-11-22)。

2026-11-28 在「设置 → 播放 → 播放缓存大小」中可独立调整 media_kit 的点播前向、点播后向和直播前向解封装缓存。点播默认由 8／4 MiB 提高到 16／8 MiB，直播由 8／0 MiB 提高到 16／0 MiB。前向可填 1–128 MiB，点播后向可填 0–128 MiB。配额随设置持久化，在线播放期间更新当前源的原生参数，无需重开。点播预读仍为 16 秒乘起播倍速，直播沿用 mpv 预读时间策略。卡片悬停预览沿用 5 秒窗口及原有字节配额，离线文件和 Android Media3 杜比链路沿用各自的缓存策略。

2026-11-30 在线点播通过 mpv 文件级 `cache-pause-wait=5` 设置欠载后的恢复门槛。门槛按媒体时长计算，2 倍速下这 5 秒缓存约可播放 2.5 秒。读到文件末尾或因缓存容量上限结束预读时，mpv 可提前恢复。直播和卡片悬停预览沿用 mpv 的默认恢复门槛。

2026-11-18 补齐 Windows 原生 TLS 续读边界：本项目固定 FFmpeg 对不完整 TLS 记录可能无限返回 `EAGAIN`，仅 `network-timeout=5` 无法限制这层等待。保留已对齐的 PiliPlus 缓存／同步与错误重试逻辑，为 lavf 配置 `rw_timeout=5000000`，由原生在超时后按字节续读。运行进程线程栈、实际 PiliPlus 原生库对照和双轨截断回归见[持续缓冲修复](validation/windows-tls-buffering-2026-11-18.md)。

2026-11-17 起，在线点播和直播按 PiliPlus 的 mpv 缓存配置和明确网络错误重试，移除半窗口、累计缓冲、时钟故障推断及启动换线。同日晚补全 HTTP 原生读取、同步、音频缓冲／滤镜、seek 与解码队列的底层对齐，使用 lavf 续读修复 curl 累计重试耗尽造成的中途失声。此前记录中的策略属于历史实现。见[缓存与重试](validation/piliplus-network-retry-2026-11-17.md)及[完整底层对照与失声回归](validation/piliplus-playback-parity-2026-11-17.md)。

2026-11-15 PGC 接入共享空降加载及播放器设置入口，官方片头／片尾来自现有 Web playurl 的 `clip_info_list`。新增默认关闭、可独立工作的“自动跳过官方片头／片尾”；空降自动模式下，已选中的片头／片尾类别也优先使用有效官方区间，缺失的类别保留社区回退，广告等其他类别仍使用空降数据。两者共用确认进度、单次跳转及 source／账号隔离；协议、来源、游客非空样本与验收边界见[PGC 跳过记录](validation/pgc-skip-segments-2026-11-15.md)。

2026-11-15 读取和解码恢复统一为原生优先：有可播缓存且音视频仍推进时，明确读错、静默读停滞、音频／视频解码和输出故障共用首次实际缓存窗口的一半，按倍速换算；重复错误不延长。等待期间保留原生播放器，不暂停、不重开或提示自动重试；半窗口用尽、真实 buffering 或任一所需轨道持续两秒不推进后，才交给原有有界恢复。仅在故障等待期间低频检查轨道时钟及有效性，避免音频掩盖停帧；缓存增长只能清除读流故障，不能证明解码器恢复。实际窗口、原生缓存复用边界及回归见[有缓存时静默恢复](validation/silent-prefetch-retry-2026-11-15.md)。

2026-11-15 Android 解码直出 HDR 色彩修复：根据实际解析的 HDR／杜比媒体提示，在原生创建与复用判断前改用兼容 GPU 输出，使 HDR 可经过色调映射；保留硬解偏好及已保存的直出设置，切回 SDR 后恢复直出。普通视频、PGC、离线和预览共用规则，已有 Profile 5 转换继续保留。PiliPlus 来源、自动回归与本轮未构建／实机边界见[直出 HDR 色彩记录](validation/hdr-direct-output-2026-11-15.md)。

2026-11-15 点播预读错误覆盖修正：解封装层的 `partial file` 虽已识别为提前读断，主类别仍为 unknown，可能直到已有缓存耗尽、音频解码失败后才恢复。现将明确提前截断、分片／清单读取失败归为 I/O，并让 SDK log／error 共用同一有界恢复入口，补齐 TLS 路由；正常 EOF、满缓存 idle 与普通坏包 warning 保持原有边界。现场时间线、类别审查及回归见[提前截断错误恢复](validation/prefetch-read-error-coverage-2026-11-15.md)。

2026-11-15 Windows 有声停帧修复：明确硬解帧错误可能由 mpv 以 warning 报告，总 position 也可能仅由音频维持。新增视频错误入口，对明确硬解失败／输出 error 保守暂停整对并进入已有有界恢复，不让音频推进消除失败；普通坏帧和原生正常回退沿用既有策略。证据、恢复范围与未证明的原始 GPU／码流原因见[有声停帧记录](validation/windows-video-freeze-2026-11-15.md)。

2026-11-14 后续修正正常预读 EOF 被当作断流的回归：DASH 两轨尾部不一致时，`duration - cache-end > 0.5s` 不能证明网络故障。现移除该判断及恢复链上的估计端点参数，输入 EOF 仅取消读停滞探测，交由原生消费已有缓存；明确错误和真正提前播放结束继续沿用有界恢复。此前“明确提前输入 EOF 立即恢复”的描述由本次修订覆盖，现场 140.5 秒／139.853 秒数据、PiliPlus 对照、原生复现和验证见[正常预读 EOF 修复](validation/windows-release-dash-eof-2026-11-14.md)。

2026-11-14 点播在少量补数后短播 2–3 秒又缓冲的循环此前没有恢复出口：无错误信号且缓存持续小幅增长会反复清除断流检查。现只对 HTTP(S) 点播／听视频观察原生 `paused-for-cache`，90 秒内至少两次有效等待、累计停滞 12 秒时沿用会话既有预算切备用线路；正常连续播放、暂停、seek、代次变化清除证据。缓冲条保持原生估计端点，不用它强行否定真实缓存暂停。现场证据、自动回归及未测边界见[反复缓存暂停恢复](validation/repeated-rebuffer-recovery-2026-11-14.md)。

2026-11-14 修复控件显隐导致弹幕区域高度变化：共享播放面板对点播弹幕固定保留底部 48 逻辑像素，控件浮层不再修改弹幕视口。普通视频、影视和离线播放的普通／全屏画面沿用同一规则，区域比例与顶部距离仍由已有设置决定；原因与回归证据见[弹幕视口修复记录](validation/danmaku-fullscreen.md#控件显隐保持弹幕区域高度2026-11-14)。

2026-11-14 直播现场的视频解码错误未进入依赖的 error stream，自动恢复因此没有启动。共享适配器现将 `ffmpeg/video` error/fatal 接入原有停滞检查，并对反复伴随解码错误的短时缓冲做有界判断，统一交给会话原有重开额度。提示改为“播放缓冲中”，补充实例/代次、错误子类与按事件采样的脱敏原生缓存及播放时钟；真实坏流自动重开、正常弱网等待和平台验证边界见[直播解码错误恢复](validation/live-decoder-recovery-2026-11-14.md)。

2026-11-14 Windows Release 现场出现音频解码报错后持续失声，但视频继续推进使通用错误监测误报恢复。音频解码错误、预读网络错误及明确的提前输入 EOF 现在立即触发已有会话重试；即使缓存充足或处于 buffering，也不等待播放进度追上缓存／故障点。整对音视频暂停后复用原恢复预算，无错误事件的静默读停滞仍保留有界超时探测；没有新增周期查询，seek／换源／关闭隔离旧事件，详见[播放中途失声修复](validation/audio-decoder-recovery-2026-11-14.md)。

2026-11-14 历史续播实测发现自动模式先用的 PCDN 在目标 Range 停滞，首轮耗尽 6 秒后才切换备用。按用户要求，对齐 PiliPlus 默认常规 CDN 优先的选线行为：音视频分别稳定排序接口返回的常规 CDN，其余原地址保留回退；`os=mcdn`／302 节点不作为常规线路优先。签名、显式节点设置、初始 seek 和双轨就绪校验保持原契约，详见[历史续播与默认 CDN](validation/resume-startup-cdn-2026-11-14.md)。

2026-11-14 点播预读出现网络错误、读取停滞或提前输入 EOF 时，独立观察缓存终点是否继续增长；已有缓存仍可播放不再清除这条恢复证据。原生续读未恢复时，有界探测当前音视频媒体线路，可达后沿用会话的当前位置、停帧和有限重开预算提前恢复加载。探测仅在预读故障后启动，暂停、seek、换源和关闭取消，不新增常驻原生轮询；来源、回归与平台边界见[预读断流恢复](validation/prefetch-network-recovery-2026-11-14.md)。

2026-11-13 修复长按加速停顿及松开恢复时的追帧：在最新 `MediaKitBackend` 打开有声点播前恢复 50ms 输出缓冲、常驻 `scaletempo2` 与 `autosync=30`／音频同步。配置跟随原生实例生命周期，复用到直播或静音源时恢复首次读取的默认值；EDL、SDK 事件和换源复用沿用当前实现。回归原因、自动验证和设备边界见[倍速回归修复](validation/hold-rate-regression-2026-11-13.md)。

2026-11-12 移除 fvp／MDK，常规播放使用 media_kit。2026-11-25 起，Android 10 及以上为含 JOC 的杜比节目尝试使用单个 Media3 会话，同步分轨、系统音频解码和视频输出。Windows 继续由 mpv 处理音视频。[杜比全景声播放方案](dolby-atmos-playback.md) · [fvp 移除记录](validation/fvp-removal-2026-11-12.md)

2026-11-12 播放入口改用 mpv EDL 双轨和 SDK 事件队列，移除额外原生客户端、hook、周期音频时钟查询与强制音频缓冲/变速滤镜。同配置且已就绪的媒体源可复用 media_kit 实例，取消、失败与配置变化保留释放屏障；行为与验证边界见[换源复用记录](validation/player-source-reuse-2026-11-12.md)，其中 fvp 部分已随本次清理退役。

2026-11-12 视频合集加入顶部／底部／当前分 P 定位、列表排序与合集播放方向操作。选择列表“顺序／倒序”会同步设置合集续播方向，“正序播放／倒序播放”仍可单独调整播放方向；保留当前源和视频内分 P 顺序。上一集／下一集、连续播放和列表循环共用领域规则，显式播放队列仍优先；行为、PiliPlus 参考和验证边界见[合集操作记录](validation/video-collection-controls-2026-11-12.md)。

2026-11-11：修复 fvp 显式关闭 HTTP reconnect 后，瞬断音轨耗尽缓存才整源恢复的问题。HTTP(S) 点播在原生层按字节位置有界续读，读取无响应以 5 秒截止；自然 EOF、非 seekable 流、直播及本地源保留各自边界，不扩大应用恢复次数。Windows 音频提前结束事件补充脱敏的原生解码端点、队列与状态。现场归因限制、原视频公开流及受控断流验证见[HTTP 续读记录](validation/fvp-http-read-recovery-2026-11-11.md)。

2026-11-12 Windows ARM64：#100 后续排查发现 ANGLE 生产者 pbuffer 在 resize 后被绑定成采样纹理，却继续用于绘制，违反 EGL 表面读写契约。个人 media-kit 修复该生命周期，应用升级固定提交；保留两种解码模式与 GPU 输出默认值。新增回归在旧代码失败、修复后通过，Surface Pro X 实际显示效果仍待确认，见[生产者表面修复](validation/windows-arm64-egl-surface-2026-11-12.md)。

2026-11-10 Windows ARM64：按用户要求撤回强制软件渲染与 `auto-copy` 的统一降级，media_kit 在 ARM64／x64 上继续使用相同 GPU 输出与 SDK 自动解码默认值，显式软件解码仍为 `hwdec=no`。保留 fvp ARM64 SDK 更新：单独固定到官方 MDK v0.40.1，并按归档摘要隔离下载缓存。当时未定位 #100 黑屏的具体原因，不能将上述 SDK 更新或自动检查表述为黑屏已修复；证据与实机未测边界见[黑屏与 MDK 过期提示](validation/windows-arm64-black-video-2026-11-10.md)。

2026-11-09 移动输入修复：评论区在键盘可见时按实际剩余空间布局，优先保留编辑器，横屏头部让出高度；共享弹窗立即跟随键盘 inset，避免二次动画造成短暂遮挡。移动图片入口改用系统相册并保留原校验。定位、依赖和自动检查／实机边界见[移动评论与弹幕输入](validation/mobile-composer-keyboard-gallery-2026-11-09.md)。

2026-11-09 缓冲显示修复：MDK 的 `buffered()` 是未解码包队列时长，与呈现位置不同步。fvp 先将音视频队列分别换算为媒体端点再取交集；点播缓冲条在未进入 buffering 且剩余缓存充足时，仅抑制不超过 250ms 的端点回缩。真实 buffering、接近耗尽、更大回退、seek 和换源立即采用新证据，健康检测及缓存内 seek 始终使用未经显示修正的原生值。原因、复现和平台验证边界见[缓冲条回缩](validation/fvp-buffer-timeline-2026-11-09.md)。

2026-11-08 Android 实机修复：fvp 已播放的纯音频管线可能不能在暂停中完成 seek 回调。视频目标确认后，适配器在既有 seek 预算内静音驱动音频目标，再确认原生暂停并恢复最新音量；共同进度、缓存和播放意图逻辑不变。取消／重建复用本次目标的暂停确认，旧目标不能恢复声音。另修复 AGP 原生固定参数生效时机，并对 APK 内实际 SDK 做校验。原因、PiliPlus 职责参考及手机回归见[音频定位阻塞](validation/android-fvp-seek-audio-2026-11-08.md)。

2026-11-08 后续：对照 PiliPlus 简化两后端的普通继续和跳转。后端确认目标后直接按最新意图继续，不再重复执行暂停／音频和画面确认／音量恢复，不人为标记网络 buffering。seek 不再显示初次准备提示，真实缓冲持续 300ms 且用户想播放时显示；缓冲条沿用当前原生端点。media_kit 普通 seek 保留原生播放意图和缓存，只为已阻塞的取消操作保留解阻塞重载。fvp 双管线同步及两端旧事件、EOF、释放保护继续保留。设计、参考许可和本轮构建／原生验证见[跳转流程对照](validation/piliplus-seek-flow-2026-11-08.md)。

2026-11-08 最新调整：参考 PiliPlus 的职责划分，HTTP DASH 直接交原生播放器读取和缓存，删除应用侧 HTTP 代理、分轨字节缓存与 MP4 时间索引。事件和采样共用确认时间线入口，连续跳转只保留一个执行操作与一个最新目标，跳转后重新接收原生缓冲范围；双轨暂停就绪、用户意图、健康检测及释放屏障保留。缓冲条表示后端报告的媒体时间，不能当作两轨已解码的保证。行为变化、参考许可及本次未构建／实机边界见[控制流程简化](validation/player-control-simplification-2026-11-08.md)；早先[分轨续读](validation/track-buffer-recovery-2026-11-08.md)与[缓冲显示修复](validation/buffer-display-rapid-seek-2026-11-08.md)为历史记录。

2026-11-08 后续：Apple media_kit 的 GPU／软件输出改为发布独立完整 CoreVideo 帧，fvp 等待 Metal blit 完成后交付不可变图像；Linux media_kit 补齐跨 context 双向完成屏障与软件像素副本。Android 两后端通过系统 Surface 队列交接，未发现同类应用层覆盖路径。源码、受控回归和未实测边界见[Apple／Linux 与 Android 检查](validation/apple-linux-texture-handoff-2026-11-08.md)。

2026-11-08：Windows media_kit／fvp 改为交付 GPU 已完成的不可变纹理快照，避免 Flutter 取样期间被后续帧覆盖；GPU 复制未完成时沿用上一完整帧并请求重试。来源、延后消费回归、额外分配／复制的性能边界及其他平台的独立实现见[纹理交接记录](validation/windows-texture-handoff-2026-11-08.md)。

2026-11-08：fvp 连续跳转与片尾释放并发时，仅最新跳转可以改变播放状态；MDK busy／unloaded 在原总预算内最多重新准备一次当前源，旧 EOF／旧异常不清除在途跳转。Android Release 证据、暂停／重播和平台回归见[连续跳转与片尾竞态](validation/fvp-rapid-seek-eof-2026-11-08.md)。

2026-11-08：media_kit／fvp 共用静音起播门槛，轨道和所需视频输出确认后才恢复用户音量；fvp 从准备起静音，全部预滚等待原生暂停完成，共享纹理输出等待画面揭示后的 Flutter 帧。取消、超时和加载期间手动暂停不能放行旧播放意图，纯音频和明确无音轨视频保留各自能力边界。原因、回归及未测平台见[跨后端起播同步](validation/synchronized-playback-startup-2026-11-08.md)。

2026-11-08：UGC 接纳服务端明确声明所有音轨不存在的完整视频，并将 `isIntentionallySilent` 从协议、选流和会话传给已有 `DashPairSource`。普通缺轨响应仍执行权益诊断和有界重试；无音轨视频不提供“听视频”。响应形态、权限边界和 Windows 两后端原视频回归见[无音轨视频播放](validation/silent-video-playback-2026-11-08.md)。

2026-11-07 补齐 fvp／MDK 外部音频的持续健康检测：实际播放管线的音频帧回调只递增原生原子计数，250ms 采样。后续按用户要求将单轨缺失时另一轨独自播放的上限由约 8 秒缩短到 2 秒，media_kit 与 fvp 复用 `NativeTrackHealth` 的截止时间，各自采集原生轨道活动；异常先暂停整组，再进入已有有界恢复。正常双轨同步 buffering 仍保留 30 秒补充缓存预算。启动探针不代替实际音轨出帧确认，暂停、seek、换源与结束保留独立边界，详见 [fvp 中途断音专项](validation/fvp-audio-recovery-2026-11-07.md)和[双轨两秒同步](validation/paired-stall-synchronization-2026-11-07.md)。

2026-11-08：播放后端统一保留默认 media_kit 与可选 fvp。已移除第三后端的 Dart／原生实现、插件注册、资产、CI 和验证入口；旧设置自动回退默认值，其他偏好保持。范围与验证见[后端清理](validation/playback-backends-2026-11-08.md)。

2026-11-07／08 修复 Windows x64 的 AV1 硬解底部／右缘绿线：个人 mpv 的 D3D11/EGL mapper 对有对齐填充的表面在 GPU 内复制可见区域，media-kit 分发固定 SDK，应用只升级统一依赖并保留硬解。AMD 新库 200 次、NVIDIA 新库 96 次像素抓图通过，另有同构建旧 mapper 的 96 次故障对照。合成 HEVC 未复现原问题；详见[Windows 硬解边缘绿线](validation/windows-amd-hwdec-edges-2026-11-07.md)。

2026-11-07 修复应用实际使用的 `ConfigurablePlayerEngine` 将完整 seek 加载排队的问题。包装层只串行下发控制命令，新目标及时进入 media_kit／fvp 的既有取消路径；打开、换源及释放仍等待生命周期屏障，未下发的连续目标只保留最新一个。原因、兼容／直出及原生验证见[连续跳转优化](validation/rapid-seek-latest-target-2026-11-07.md)。

2026-11-07 设置先选择软件／硬件解码，硬解下显示后端、GPU 和 Android 输出；Windows fvp 可选择 DXGI 解码设备，其他组合说明自动选择的能力边界。软件模式保留后端与设备偏好，详见[GPU 设备设置](validation/gpu-device-settings-2026-11-07.md)。

2026-11-07 新增 Android「解码直出纹理」实验设置，media_kit／fvp 均保留现有 Flutter 弹幕、字幕和控件，默认兼容输出。4K60 H.264 约 25 Mbps／3× 真机性能、SurfaceView HC／HCPP 原型及逐项未测边界见[直出验证](validation/android-surface-output-2026-11-07.md)。

2026-11-07 新增桌面置顶／迷你小窗及移动端小窗入口。呈现沿用原播放会话，普通／小窗 surface 分帧交接，桌面小窗几何独立持久化；Android 使用系统画中画，iOS 使用应用内浮窗。样式、所有权、来源和逐平台验证见[迷你小窗与置顶](validation/mini-player-2026-11-07.md)。

2026-11-07 新增可选 fvp／MDK 后端，media_kit 仍为默认。在设置中保存后，下次打开或重新加载源时生效；现有会话、弹幕和合成保持同一契约。固定依赖、首帧／外部音轨确认、对照方法和验证边界见[可选 fvp 后端](validation/fvp-backend-2026-11-07.md)。

2026-11-07：核心、视频和全部平台库插件统一到以官方主线为基线的个人 `CKopoer/media-kit` 固定提交，mpv 源码与构建入口也由个人 fork 维护。平台修复进入依赖，应用恢复官方控制器接口并保留源代次、分轨与首帧确认；弹幕绘制和时钟不变。当前来源、已修复问题及平台验收见[个人媒体 fork](validation/media-kit-personal-fork-2026-11-07.md)，以下依赖切换段落为各次历史记录。

2026-11-06 针对 #83 的缓冲充足冻结，健康采样改用独立 weak client 的异步音频时钟请求，避免同步 native 读取阻塞自身截止时间；补充进度抖动保护、缓冲恢复宽限和安全原因日志，沿用有界自动重载。源码定位、受控原生回归和硬件／最终合成验证边界见[缓冲充足时的播放冻结检测](validation/buffered-playback-stall-2026-11-06.md)。

2026-11-06 视频与听视频共用会话定时，支持 1–1440 分钟；新增默认播完暂停、连续播放、列表循环与单集循环，保留旧连续播放偏好；Android／iOS 播放页顶部安全区使用黑色背景与浅色图标。分组提交、自动检查和用户后续构建／实机验收项见[本轮功能记录](validation/playback-social-enhancements-2026-11-06.md)。

2026-11-06 为 #64 增加双指缩放／移动视频画面及还原，中部纵滑进入／退出全屏；左右三分之一区域保留亮度／音量。画面变换由播放页持有并在普通／全屏间共享，只作用于视频输出，不改变弹幕／字幕／控件或播放状态；不支持手势旋转。设置、PiliPlus 参考和验证见[双指缩放与全屏手势](validation/player-picture-gestures-2026-11-06.md)。

2026-11-05 UGC 播放地址缺失 DASH／所需轨道或返回未分类业务错误时，在核对权益后增加有界自动重试。每次解析与网络重试、WBI 重签共用最多 3 次 playurl 请求及同一超时／账号代次；悬停仍允许无音频，充电／付费限制和试看不因重试改变。实现与验证见[播放地址重试](validation/playurl-unavailable-retry-2026-11-05.md)。

2026-11-03 修复 Android 打开视频时的灰黑／单色首帧：解码前准备 Surface 尺寸，原生通知排除初始缓冲，视频就绪前过滤纹理颜色并继续消费缓冲；就绪后移除过滤层，保留硬解与播放所有权。实现、真机四组回归及边界见[Android 首帧记录](validation/android-video-first-frame-2026-11-03.md)。

2026-11-02 按后续要求，普通小窗隐藏清晰度、倍速和音量的直接入口，通过“更多播放选项”调节，音质选择仍保留。宽屏／全屏沿用直接控件和点播音量菜单选音质；视频／影视共用换源、播放意图和导航检查点。范围、参考来源及验证见[小窗播放控件与音质选择](validation/player-compact-audio-controls-2026-11-02.md)。

2026-11-22 全屏紧凑底栏将音量调节移入“更多播放选项”顶部，复用标准工具栏的连续音量滑块，为底栏腾出一个按钮位。见[播放控件与小窗布局](validation/responsive-player.md#行为)。

2026-11-01 继续定位键盘／触摸长按倍速的剩余停顿：在常驻变速滤镜之外，点播打开前将音频输出最小缓冲设为 50 ms，减少旧速率音频队列造成的视频等待与恢复速度时的追帧。网络缓存仍沿用原策略；Windows Flutter Profile 的 ABBA 对照、PiliPlus 参考及设备边界见[输出缓冲记录](validation/hold-rate-output-buffer-2026-11-01.md)。

2026-11-01 后续核对：PiliPlus 的 Windows runner 明确关闭 Impeller，本项目也改为 Skia。实际硬解仍按 `hwdec-current` 读取，不能由 `auto` 或纹理复制日志推断；渲染后端的独立全屏对照、二进制哈希及验证边界见[Windows Skia 播放记录](validation/windows-skia-playback-2026-11-01.md)。

2026-11-01 后续：按用户要求将核心、视频、原生库插件与 canvas_danmaku 切换为 PiliPlus 锁文件的精确提交，Windows 恢复 ANGLE，保留分层、单一时钟与视口／释放保护。当前来源、异步 API、headers 和首帧适配及验证见[依赖切换](validation/piliplus-dependencies-2026-11-01.md)；下文 Predidit／D3D11 说明属于历史。

2026-11-01 按用户后续要求参考 PiliPlus 分离滚动／固定绘制层，固定内容置于滚动内容之上，各层内部维持到达顺序。两层仍共享一个 Ticker、一次帧准备及原文字缓存，外部整体透明度保持；固定内容不随滚动反复绘制。实现、语义变化与前后性能对照见[分层记录](validation/danmaku-layers-performance-2026-11-01.md)。

2026-11-01 对比 PiliPlus 的锁定播放器／弹幕实现，修复进度、缓冲与时间更新向底栏静态内容传播的布局／绘制失效，点播与直播补充动态绘制提示。保留原依赖、组透明度及随刷新率运行的单 Ticker；GPU 对照和未完成的原生分支 A/B 见[播放 GPU 记录](validation/playback-gpu-piliplus-2026-11-01.md)。

2026-10-31 视频／影视发送样式改为可一次确认的位置与颜色面板，支持 17 个普通 RGB 预设及十六进制／RGB 自定义颜色，按窗口宽度和键盘空间适配。2026-11-01 按用户后续要求将确认后的发送位置和颜色保存为全局设置，新视频和应用重启继续使用；取消不保存，恢复默认和写入失败回退沿用设置控制器。交互、参考来源及验证边界见[发送色板与样式面板](validation/danmaku-send-style-picker.md)。

2026-10-31 弹幕显示增加当前视频首帧门槛：媒体准备完成后，还需视频输出首帧信号、有效纹理与视频显示尺寸齐备，并经过一帧 Flutter 绘制，才挂载弹幕层。普通／全屏、视频／影视／直播／离线播放共用；换源重置并隔离旧通知，暂停和正常缓冲保留已有弹幕。实现与验证见[视频首帧与弹幕同步](validation/danmaku-first-frame.md)。

2026-10-30 增加共享“听视频”模式：独立 DASH 音轨单独打开，普通／全屏使用常驻音频控件，保留播放意图和导航检查点。能力范围、PiliPlus 参考与逐平台验证见[听视频](validation/listen-video.md)。

2026-10-29 开始切换至固定提交的 Predidit canvas_danmaku / media-kit。弹幕继续由本项目控制器持有确认媒体／单调到达时钟、布局和预算，绘制使用上游批量 Canvas 管线；播放器改用 Native Assets 和 Windows D3D11。旧 ANGLE／库插件描述属于历史实现，当前依赖、采用边界和验证见[切换方案](predidit-media-migration.md)。

2026-10-28 手机普通页面保持竖屏窄屏布局；横向视频播放时由物理旋转进入／退出全屏，竖屏点全屏按钮仍可请求横屏。宽屏播放页旋转只调整整体布局，保留当前全屏选择；折叠／展开和分屏边界不冒充旋转手势。保留媒体源、进度、信息标签和滚动位置，Android 16 通过原生窗口接口隐藏系统栏。当前尺寸与所有权规则见[主窗口、播放器旋转与折叠边界](validation/adaptive-window-rotation.md)，最初接入与构建记录见[手机旋转全屏](validation/responsive-player.md#手机旋转全屏2026-10-28)。

普通／全屏播放画面均可左侧滑动调亮度、右侧滑动调音量，默认开启，可在播放设置关闭。iOS 从当前系统亮度起调，拖动时实时改变屏幕亮度。Android 使用可恢复的窗口亮度覆盖，桌面平台只调暗播放画面。Android 和 iOS 默认通过右侧滑动调节系统媒体音量，也可在「设置 → 播放」选择应用内播放音量。桌面触屏的右侧滑动继续调节播放器音量。详见[播放器滑动亮度与音量](validation/fullscreen-swipe-controls.md)。

2026-10-25 播放器移除顶部标题及空降片段状态；Android 单／双标签在播放控件中显示返回／主页，其他平台单／双标签放在顶部导航行，多标签统一隐藏这两个按钮。主页分别恢复播放前页面或聚焦浏览窗口；UGC 右上显示服务端正在观看人数。来源、普通／全屏及刷新／取消边界见 [顶部导航与人数](validation/player-top-navigation.md)。

日期：2026-10-05。首版已使用 `media_kit`，Windows 分轨与请求策略已验证，三端结论仍以完整 M0 为准。本文中的参数为初始预算，不是已测结果；当前证据见 [实测记录](validation/m0-results.md)。

2026-10-16 按用户要求参考 PiliPlus，将 Android Surface load/unload 与相关核心扩展移植到用户 media-kit fork，并固定 Git 依赖；Android 自动解码优先 MediaCodec，弹幕减少无新候选时的重复轨道/缓存工作。来源、采用范围及验证见 [移植记录](validation/piliplus-media-kit-port.md)。

2026-10-11 已接入高能进度条：Windows/macOS 默认开启、移动默认关闭；等待章节确认，无章节才加载，存在章节不请求、不显示。复用唯一会话及已有位置订阅，缓存曲线几何，仅改变已播放裁剪；可选读取不阻塞媒体打开，见 [设计](high-energy-progress-design.md) 与 [实现验证](validation/high-energy-progress.md)。

影视弹幕、直播实时连接/画面弹幕及 SC 状态合并的当前实现和容量限制见 [影视与直播弹幕修复](validation/pgc-live-danmaku.md)；直播使用独立到达时间时钟，继续复用唯一原生播放会话。

2026-10-24 直播弹幕的状态所有者移到共享播放面板外，普通／全屏画面继续共用控制器、到达时钟和实时消息订阅；切换呈现不再清空画面弹幕，页面隐藏／换房等清理边界保留，见 [直播全屏切换](validation/danmaku-fullscreen.md#直播全屏切换2026-10-24)。

2026-12-31 起，开启记住进度的登录点播优先采用取流返回的当前分 P 或剧集进度。普通视频的播放器信息和取流并行请求，游客与离线播放沿用本地记录。上报、账号和源隔离及验证边界见[云端播放进度](validation/cloud-playback-progress.md)。

2026-10-06 点播倍速增加应用运行期间的内存记录：播放页菜单/快捷键修改后，新视频、分 P 与影视剧集继承最近成功选择的倍速；重启应用使用设置默认值。已有源恢复保留自己的倍速，长按临时加速与直播不写入记录，见 [应用会话内继承倍速](validation/session-playback-rate.md)。

2026-10-11 音量沿用应用运行期间的内存继承方式，覆盖普通视频、分 P、影视、直播和离线播放。拖动音量或快捷键调节成功后，后续新源继承最近选择，包括静音；已有源恢复／换清晰度／重试保留自己的音量。关闭全部播放页不清除记录，重启应用回到默认音量，见 [音量继承与验证](validation/session-playback-rate.md#音量继承2026-10-11)。

2026-10-27 增加默认关闭的“全局音量记忆”：开启后，最近成功选择的音量独立持久化，应用重启和后续新源继续使用；默认音量保留但暂不生效。关闭后沿用本次运行内的音量继承，下一次启动使用默认音量。设置兼容、写入合并与验证边界见[全局音量记忆](validation/session-playback-rate.md#全局音量记忆2026-10-27)。

2026-10-07 点播普通／全屏画面支持触摸长按，复用设置中的长按延迟和临时倍速；松开、手势取消或页面／播放源／应用状态改变后恢复原速度。单击、双击及播放意图保留，触摸不受键盘快捷键总开关影响，见 [触摸长按临时倍速](validation/touch-hold-playback-rate.md)。

2026-10-31 增加触摸长按后的上滑固定：提示第二行显示“上滑固定倍速”，上滑后松手仍保持该倍速；固定时再次长按临时使用 1.0x，松手恢复固定倍速，提示“上滑解除固定”，上滑后解除并保持 1.0x。固定／解除作为手动调速沿用运行内倍速记忆；固定标记只属于当前播放源，普通／全屏共用，详见[固定倍速记录](validation/touch-hold-playback-rate.md#上滑固定倍速2026-10-31)。

播放器提供“点击／动态”控件交互设置，桌面端默认动态模式，Android 和 iOS 默认点击模式。2026-10-30 起，点击模式新打开播放页时控件默认隐藏，准备媒体与开始播放后继续隐藏，单击画面唤出；普通与全屏切换保留当前显隐状态。动态模式由鼠标活动显示控件，静止 2.5 秒或移出画面隐藏；悬停在控件上时保持显示，移开控件后重新计时。弹幕输入框持有编辑焦点时，两种模式都暂停自动隐藏；动态模式移出画面也保留输入，避免输入法候选界面触发失焦，结束编辑后重新计时。普通与全屏共用状态，设置迁移与验证见 [播放控件与小窗布局](validation/responsive-player.md#动态模式悬停保护与隐藏计时2026-10-09)。

「双击画面」可选播放／暂停或切换全屏。Windows、macOS、Linux 默认切换全屏，Android、iOS 默认播放／暂停。鼠标、触屏和触控笔共用这一选择。双击播放／暂停时，单击只切换控件显隐。双击切换全屏时，点击模式单击切换控件显隐，动态模式单击点播画面播放／暂停、单击直播画面无操作。详见[双击画面设置](validation/responsive-player.md#双击画面设置2026-12-20)。

精选页普通视图与全屏共用「播放器控件交互」和「双击画面」设置。精选页左下信息卡和右下互动栏在控件收起时距画面底边 12 个逻辑像素，展开时距底栏上沿 4 个逻辑像素。两侧随底栏的 200 毫秒淡入淡出同步平移，显隐状态在动画中改变时从当前位置反向。「减少动态效果」开启时直接就位。每次切片先测量当前工具栏，再在同一次布局中放置信息卡和互动栏。两侧叠层从可见首帧就使用当前工具栏的实际高度，短视口也直接确定互动栏的横竖排列。章节、高能曲线和听视频工具栏按实际高度避让。只有当前卡片保留底部工具栏，隐藏时暂停时间显示和进度条的播放位置监听。动态模式将画面、信息卡与互动栏视为同一悬停区域，鼠标在三者之间移动时控件保持显示，离开卡片后收起。底栏全屏按钮旁可一起隐藏或恢复两组叠层，选择在同一个精选页面的切片过程中保留。

## 1. 四个独立职责

2026-10-31 增加视频／影视 DLNA 投屏：通过独立 TV 接口取得完整音视频地址，再由局域网设备自行拉流；普通／全屏共用入口，成功交接后暂停本机唯一会话，不创建第二个本地播放器。协议、控制器生命周期、参考许可和设备验收边界见 [DLNA 投屏](validation/dlna-casting.md)。

2026-11-13 扩展直播投屏，按接收端声明的 Bilibili 服务能力交接内容 ID、播放位置与弹幕偏好，电视自行取流和弹幕；普通 DLNA 保留原点播地址交接，直播优先 AVC HLS。扩展报文不携带账号凭据，写命令不自动重放，SOAP／旧式 TCP NVA 的实现范围及实机未验收项见同一[投屏记录](validation/dlna-casting.md)。

2026-11-14 修复云视听加载失败回归：默认重新使用完整媒体直链，保留直播投屏；身份投屏和电视弹幕改为当前面板主动开启的实验模式，模式改变后显式重投，避免服务声明触发未经实机验证的默认行为。原因与验证见[修复记录](validation/casting-compatibility-regression-2026-11-14.md)。

2026-12-06 起，确认交接后由原播放页持有投屏会话，普通／全屏均显示独立遥控页；设备选择器只负责发现与交接。进度、画质和播放状态使用电视或当前投屏媒体的回报。远端选集和自动播放从电视当前条目计算，不改变本机页面选择，不上报为本地播放进度。2026-12-07 起普通 DLNA 与云视听兼容设备统一沿用 BiliSail 的播放模式。遥控器跳转时先显示操作目标，收到电视进度再完成确认；连播只使用接收端的结束证据。[投屏遥控与连播](validation/casting-remote-player.md)


同日继续修正实验模式：按官方云视听 1.8.9 接收逻辑补齐身份取流开关、初始弹幕状态和秒单位协议标识，避免身份 URI 被降级成空直链。默认模式保持不变，身份模式的接收端连播行为与实机验证边界见[后续修复](validation/casting-danmaku-receiver-1.8.9-2026-11-14.md)。

2026-10-11 播放器设置加入标准／高动态／关闭三种音量均衡模式，普通视频与影视共用响度元数据和独立原生增益；默认关闭，无合法元数据时保持原声。协议、切源隔离及平台验证见 [播放器音量均衡](validation/audio-normalization.md)。

2026-10-06 增加视频 CDN 偏好，自动／运营商模式只排序服务端地址。2026-10-28 按用户要求参考 PiliPlus 增加 19 个具体节点与点击展开测速：具体节点允许替换兼容 UPOS `/upgcxcode/` 地址的 host，保留 scheme/path/query 与原始备用地址；默认和有效旧设置继续保留。视频、影视、悬停与下载共用地址规则，直播线路独立。测速串行、有字节／时间上限，关闭或账号变化取消，不创建播放器；边界与实测见 [CDN 设置与测速](validation/video-cdn.md)。初版悬停的 8 秒／一次备用策略已由下段后续修订覆盖。

同日官网加载对照后，悬停改为独立 `DashVideoSource` 无音轨预览，自动模式优先服务端常规 CDN，每地址外层/原生统一 3 秒、最多三个地址；有效 cid 直传。普通点播/影视继续验证音视频分轨，预览不作为完整点播验收；现行预览策略与原因见 [悬停加载验证](validation/video-preview-loading.md)，覆盖上段早期策略。

2026-10-07 默认前向预读窗口最初为 5 分钟；2026-11-07 按用户后续要求，media_kit／fvp 统一改为普通播放最多 **2 分钟**，悬停预览继续显式采用 **5 秒**（由最初的 15 秒按用户要求缩短）。`OpenOptions.maxBufferAhead` 必须大于 0 且不超过 2 分钟；media_kit 在打开媒体之前设置 `cache-secs` 和 `demuxer-readahead-secs` 并关闭临时磁盘缓存，fvp 将实际窗口传给 MDK `setBufferRange`，不再额外压到 4 秒。2026-11-01 起，media_kit 直播采用 64 MiB 前向／0 后向及约 3 秒首次／恢复预缓冲；点播保留 32 MiB 前向／32 MiB 后向，缓冲后约 2 秒恢复；悬停保留约 1 秒恢复门槛。取舍与验证见[弱网缓存调整](validation/network-playback-buffering-2026-11-01.md)。窗口随当前位置推进，不截断视频或限制总播放时长；原生分包、解码和网络 I/O 边界有少量超出，内存配额也可能让预读提前停止。现行两后端对照见 [统一缓冲窗口](validation/unified-buffer-window-2026-11-07.md)，历史实现见 [播放器预读窗口](validation/player-buffer-ahead.md)，预览另见 [悬停加载验证](validation/video-preview-loading.md#5-秒向前预读窗口)。

| 组件 | 所属位置 | 职责 |
| --- | --- | --- |
| PlaybackResolver | 主应用 playback/application，依赖内容 Repository | bvid/cid/episode/roomId → 权限、可选轨道、URL 与请求上下文 |
| PlaybackSession | 主应用 playback/application | 会话、命令串行化、错误恢复、续播、播放队列、进度上报 |
| PlayerEngine | `packages/bili_player` | 通用媒体源打开、解码、音视频同步、seek、事件和 native 资源 |
| DanmakuController | `packages/bili_danmaku`，由会话注入数据与时钟 | 事件调度、轨道、过滤、布局、绘制；无 API 依赖 |

视频解码在原生后端内进行，不把每帧图像通过 Dart/Rust 来回传递。Flutter 在视频 surface 之上绘制弹幕、字幕和控制层；高频重绘局限在对应层。

2026-10-11 共用播放器按字段派生视图订阅：位置与缓冲进度只更新时间、字幕及进度等局部，值相等的快照不重复发布；这不节流确认位置或另建播放状态。影视与直播页面在资料不变时复用播放器子树，主题／设置仍通过 inherited 依赖传播。结构对比与回归见[性能热点第一批结果](validation/performance-hotspots-results-2026-10-11.md)。

同日 P2 优化：保存旧进度后，stop、媒体解析和适用的本地进度读取并行；新媒体 open 仍等待 stop 屏障，保留源 generation、账号代次和用户意图。会话仅保留最多 32 条无 URL／凭据的阶段诊断，不自动上传。字幕用保留原始重叠优先级的时间区间索引，顺播游标／跳转二分，只在 cue 改变时更新字幕。弹幕新增图像缓存回退计数，仍保持每控制器 32 MiB 和原绘制策略。直播保持 20 秒对账，后台相同结果不发布状态；聊天纯内容缓存最多 500 项，稳定条目与相对视口锚点保留滚动位置。实现、测量及平台边界见[P2 优化结果](validation/performance-p2-results-2026-10-11.md)。

2026-10-07 Windows 悬停崩溃转储确认 mpv 核心销毁时渲染上下文仍存在。Windows 构建现在对锁定的 `media_kit_video 2.0.1` 应用可校验补丁：方法通道的 Dispose 回复必须晚于纹理注销、渲染队列排空和渲染上下文释放，随后才允许依赖销毁 mpv 核心。主应用接口不变，补丁来源、顺序约束与未实机验收范围见 [Windows 悬停预览销毁崩溃](validation/windows-preview-dispose.md)。

2026-10-08 Windows 预览和主视频继续共用 GPU 渲染队列；尺寸检查改为消费原生适配器的显示尺寸事件，移除渲染线程对 mpv 核心的同步查询，避免预览启动时约 200 毫秒的等待阻塞主视频。原因、Profile 对照及剩余 GPU 创建开销见 [悬停预览与主视频出帧争用](validation/video-preview-contention.md)。

2026-10-11 Windows 增加可选 `VideoViewportSource`，由共享 surface 按可见区域和 DPR 发送中间纹理上限；保持源分辨率和硬解，放大立即恢复、缩小延迟 300ms，surface 所有权与原生 revision 隔离旧尺寸请求。原生更新通知合并但保留渲染期间的新唤醒和队列公平性。两轮 720p/1080p Profile 已确认纹理面积下降；GPU 百分比仍有波动，未证明固定降幅或转换流畅度提升，详见 [Windows 输出性能](validation/windows-video-render-performance-2026-10-11.md)。

`media_kit` 文档列出了三端、外部音轨、字幕和 HTTP headers 等能力，适合作为首选；这些能力组合后的行为仍需项目验证。[media_kit](https://pub.dev/packages/media_kit)

2026-10-13 Windows x64 使用固定、已修复 ANGLE 扩展检查的 LGPL libmpv 构建，本机 H.264/HEVC/AV1 自动解码实值为 `d3d11va`。输出借用 ANGLE D3D11 device，使绘制和必要复制在同一即时上下文有序提交，以 `glFlush` 代替每帧 CPU 等待；明确相同消费者设备才直接共享，否则保留保护性复制。空点播弹幕不连续刷新，未来事件在有界插值内单次唤醒，播放时钟和暂停/seek 语义保留。前后 GPU 数据、原生回归、Release 构建与未测边界见 [Windows GPU 优化结果](validation/windows-gpu-optimization-2026-10-13.md)。

同日增加 `BILISAIL_VIDEO_FRAME_QUEUE` 构建实验，后续按用户要求改为 Android 默认开启、macOS 和 Windows 默认关闭，显式构建参数可覆盖默认值：DASH 播放可额外启用 8 帧／100 毫秒媒体时间／64 MiB 的解码队列，保留当前解码选择与 seek 策略。硬解兼容性和跳转后掉帧改善须另行实测；容量与启用方法见 [供帧缓冲实验](validation/video-frame-queue-experiment-2026-10-13.md)。

2026-10-14 按用户要求撤回弹幕 17ms 帧驱动，点播／直播重新使用随屏幕刷新率运行的单一 Ticker，并恢复原控制器和空闲唤醒逻辑。该撤回不改变视频解码供帧队列；历史候选测量见 [弹幕高刷合成实验（已撤回）](validation/danmaku-frame-cadence-2026-10-13.md)。

## 2. 通用播放契约

以下为完整目标契约示意；实际公共接口见 `packages/bili_player/lib/bili_player.dart`，现有 DASH/progressive 和 manifest 源；Windows 已验证点播分轨、直播 HLS/FLV。字幕由应用解析并叠加，尚未开放 native 字幕选择和离线源。本轮三类页面及未测项见 [影视与直播内置播放](validation/content-playback.md)：

```dart
abstract interface class PlayerEngine {
  Stream<PlaybackSnapshot> get snapshots;
  Stream<PlayerFailure> get failures;
  PlayerCapabilities get capabilities;
  Future<void> open(ResolvedMediaSource source, OpenOptions options);
  Future<void> play();
  Future<void> pause();
  Future<void> seek(Duration target);
  Future<void> setRate(double rate);
  Future<void> setVolume(double volume);
  Future<void> selectAudioTrack(String trackId);
  Future<void> selectSubtitle(String? trackId);
  Future<void> stop();
  Future<void> dispose();
}
```

- `ResolvedMediaSource` 是 `ProgressiveSource / DashPairSource / ManifestSource / LiveSource / LocalSource` 联合类型，不能用一个裸 URL 表示全部播放形态。
- `DashPairSource` 包含独立视频/音频轨道、codec、码率、分辨率、duration、备用 URL、过期信息及各自的请求策略；无音轨必须区分合法无声视频和解析失败。
- `MediaRequestPolicy` 含允许的目标来源、UA/Referer 等实际所需头、重定向规则。凭据只在会话内存中短期存在；不作为可打印的模型字段暴露给 UI。
- `PlaybackSnapshot` 含 phase、position、duration、buffered、seekable、rate、轨道和播放意图；禁止 UI 直接操作 `media_kit.Player`。
- `PlayerCapabilities` 表示实际可用的外部音轨、字幕、codec/容器、截图等；系统 PiP/媒体键属于 PlatformServices，不能混为后端能力。
- `VideoSurface` 是 bili_player 的 Flutter UI 出口；`bili_player_control.dart` 提供不依赖 Flutter 的控制、诊断和输出生命周期契约，`VideoOutputSource` 提供稳定的输出对象。`VideoCompositionAdapter` 在应用根统一注入，负责画面构建与前景合成；当前仍使用 media-kit Video 与原 Stack，测试可分别替换 engine、output 和 composition。实现与后续平台边界见[输出与合成拆分](player-output-composition-design.md)。

2026-11-22 验证点播尾部进度。用现有 BiliSail 和 PiliPlus Windows libmpv 加载同一 DASH 双轨，两者在 16.114 秒的媒体上都确认到达 EOF，`time-pos` 分别为 15.790 秒和 15.760 秒。[复现视频](https://www.bilibili.com/video/BV1LK411Y7Gp)

PiliPlus `217fb54f` 及其锁定的 media-kit `73771ec3` 分别处理完成事件与位置采样。其视频进度条继续使用位置流的整秒值。BiliSail 的视频快照也保留原生位置和缓存终点，普通、全屏及收起的进度条和时间标签在确认完成后显示到总时长。提前结束仍走原有中断判定。该显示逻辑在本项目独立实现。[PiliPlus 完成与位置订阅](https://github.com/bggRGjQaUbCoE/PiliPlus/blob/217fb54f51f6764176319bbdedab2a7522d75401/lib/plugin/pl_player/controller.dart#L1063-L1096) · [锁定 SDK 的 EOF 处理](https://github.com/My-Responsitories/media-kit/blob/73771ec38176be2d984a3049c28177bce23b54a0/media_kit/lib/src/player/native/player/real.dart#L1392-L1421)

从用户偏好、服务端授权的 representation、后端支持和当前设备能力的交集选轨。优先使用经过验证的 H.264/AAC 组合；HEVC/AV1、HDR、高帧率逐项测试，不仅凭 codec 名宣称硬解成功。

2026-11-02 修复 Windows Dolby Vision Profile 5 的绿／紫偏色：从容器元数据识别后，在解码前设置 libplacebo RPU／色彩转换，输出 BT.709／sRGB 的 SDR 纹理；该源自动模式使用 copy 硬解，其他视频保留原路径。公开样片、实际纹理对照及大会员／其他平台未测项见[Profile 5 验证](validation/dolby-vision-profile5-2026-11-02.md)。

2026-11-03 扩展到共享跨平台检查：Android 的 Profile 5 使用保留 RPU 的软件 HEVC 和 gpu-next SDR 映射，其他嵌入式后端须具有 libplacebo 滤镜能力。原生库不支持或映射失败时返回专用错误，由应用会话对在线视频最多切换一次兼容画质／编码，保留播放位置、意图、倍速和音量；离线内容不请求在线替代源。普通视频沿用原解码路径。设备证据与未测范围见[跨平台验证](validation/dolby-vision-cross-platform-2026-11-03.md)。

当前设置已提供 H.264/HEVC/AV1 点播编码偏好，以及三类播放共用的自动/软件解码方式。默认 H.264 和 SDK 自动模式；同清晰度优先匹配编码，缺失时使用其他已识别编码。源 generation 捕获偏好，下次打开/重新加载时应用；软件解码保持 GPU 渲染开启。具体选择顺序、SDK 差异和 Windows/其他平台验证边界见 [视频编解码设置](validation/video-codec-settings.md)。

## 3. DASH 分轨处理

Bilibili playurl 的 DASH 响应通常提供 representation 信息而非可以直接播放的完整 MPD。**播放器能打开 MP4 URL，不等于已经实现带独立音轨的 Bilibili 播放。**

首选路径：`DashPairSource → MediaKitEngine`，在暂停状态装载视频与外部音轨，确认轨道与目标进度准备好后统一播放。必须验证外部音轨是否获得需要的 headers、seek 同步和换轨行为，不能用两个互不关联的 Player 分别播放音视频。

部分投稿（如 `BV19C4y1T7t3` 年度报告）通过同一 Web playurl 返回单条 `durl`。无 DASH 时，完整的单文件响应使用 `ProgressiveSource`，由播放器读取内嵌音轨，保留实际画质和备用 CDN。试看仍按权限错误处理，多段 `durl` 按资源不可用处理。参考 PiliPlus 的播放格式分流，代码由本项目独立实现。[样例视频](https://www.bilibili.com/video/BV19C4y1T7t3) · [PiliPlus 播放控制器](https://github.com/bggRGjQaUbCoE/PiliPlus/blob/217fb54f51f6764176319bbdedab2a7522d75401/lib/pages/video/controller.dart#L929-L961)

2026-10-10 点播打开改为提前配置 mpv `audio-files`，由原生文件加载 worker 装载外部音轨；确认当前选中的外部文件后，播放时继续验证真实音频解码。避免串行 `audio-add` 网络等待占住命令锁，关闭、换源及 deadline 可中断准备。普通点播有不同备用地址时，首地址最多 6 秒（2026-10-11 从 8 秒调整），两次打开共享 35 秒预算；匹配当前文件的 mpv 错误终止事件立即结束就绪等待，普通错误日志继续等待。自动模式首地址仍保留服务端顺序，失败后的备用优先本次响应中的常规 CDN。直播和只有一个地址的源保持原预算。证据、竞态与跨平台边界见 [点播打开优化](validation/playback-startup.md)。

2026-10-24 将 DASH 首次播放时的音频解码失败接入同一备用恢复：打开和音频准备共用最多两次打开额度及 35 秒累计预算，有备用地址的首轮共用 6 秒。暂停打开不主动播放探测，首次播放沿用剩余额度，暂停等待不计时；恢复保留进度、倍速、音量与最新播放许可。此项不增加播放途中音频实际输出的持续监测，边界见[音频解码失败恢复](validation/playback-startup.md#2026-10-24-音频解码失败复用有界备用恢复)。

若首选不满足三端需求，再在适配层评估完整 MPD：从实际返回的 codec、timescale、init/index range、duration 等构造，不凭空填写；优先会话临时文件。只有后端确实需要时才加入本地 loopback 服务，绑定回环地址、随机端口和会话 token，正确处理 Range、Content-Type、清理与访问边界。首版不默认引入本地代理。

如果两条路径都失败，使用相同契约验证 `fvp`；它基于 libmdk，提供额外后端 API，但仍须验证分轨请求头和许可/打包依赖。[fvp 文档](https://pub.dev/packages/fvp)

2026-10-11 进一步比较硬解与画面交付路径，仍保留现有生产后端。后续隔离对照优先考虑三端 fvp/libmdk，以及 Android Media3；硬解支持、解码到渲染器零复制和 Flutter 最终合成属于不同边界。候选的单会话分轨、逐轨请求策略、音画时钟、许可与生命周期门槛见 [硬解后端调研](validation/playback-backend-research-2026-10-11.md)，文档能力不作为本项目实测结果。

### 在线点播的 HTTP 分段

[问题 #244](https://github.com/CKopoer/BiliSail/issues/244) 的复测中，同一条签名地址在开放式 Range 下可能返回 403，指定末字节后返回 206。所有 HTTP(S) 点播直链都使用有界 Range，覆盖 DASH 双轨、静音视频、纯音频、卡片预览、预载和单文件点播。自动和手选 CDN 共用这套规则，不改线路顺序、签名地址、鉴权头或恢复次数。直播、清单、本地文件、下载和投屏接收端保持原行为。

[打开计划](../packages/bili_player/lib/src/validated_source.dart)每次按所选网络轨道的最高码率计算。码率至少按 204800 bit/s 估算，除以 8 后换算为字节。正常倍速下探测段取约 2 秒，限制为 200 KiB 至 1 MiB。后续段取约 16 秒，最小 400 KiB，上限为当前前向缓存字节预算。显式缓存窗口会缩短目标时长，例如预览最多 5 秒。默认窗口按打开时的倍速缩放。首段不会大于后续段。

[mpv](../packages/bili_player/lib/src/native_playback_policy.dart) 在点播条目设置 `initial_request_size` 和 `request_size`，通过 `multiple_requests=1` 允许连接复用，保留 5 秒读写超时。EDL 的音视频共用长度参数，各自按读取偏移续段和跳转。卸载条目后恢复全局选项。[Android Media3](../android/app/src/main/kotlin/dev/bilisail/bilisail/VodRangeDataSource.kt) 在杜比播放路径按同一组长度分别读取两轨，校验响应区间，向解封装器报告完整资源的剩余长度。服务端忽略 Range 并返回 200 时，每次打开只跳过一次前缀，随后沿用同一个响应。只有 416 报告的资源长度和当前偏移一致，且与已知总长相符时，才按正常结尾处理。正常续段不触发应用换线。

这里参考官方 Android 9.24.0 的非直播分段方式和码率换算。探测窗口、倍速和缓存边界由本项目设定。切画质、换源或重开时重新计算，已打开的 mpv 流在探测后沿用该次计算的续段长度。播放中单独修改倍速不会为了改变分段而重开媒体。

2026-12-18 在 Linux 使用发行包的 libmpv 和本地合成音视频，验证双轨跨段、前后跳转、音视频 TLS 截断后续读和同播放器切回直播。匿名读取公开样本 `BV1uv411q7Mv` 时，视频 32、音频 30232 的首段为 204800 字节，续段为 1467622 字节。双轨 Akamai 和视频 cosov／音频 Akamai 两组均能起播并跳至 60 秒。上述结果仅覆盖该云端出口，马来西亚与港澳台用户网络以及 Android 真机仍需单独验证。[分段规则](../packages/bili_player/test/vod_http_ranges_test.dart) · [双轨原生回归](../packages/bili_player/test/native_http_audio_playback_test.dart) · [TLS 续读](../packages/bili_player/test/native_https_read_playback_test.dart) · [Media3 区间校验](../android/app/src/test/kotlin/dev/bilisail/bilisail/VodRangeWindowTest.kt)

#### 连续播放验证

Linux 使用 1.3.3+7 发行包的 libmpv、空音视频输出和本地 HTTP 服务，播放两组各 3600 秒的合成分片 MP4。按常速计算分段，16 倍速连续推进，最后约 25 秒恢复常速。服务端校验双轨请求与上次实际送达的偏移是否衔接，并定期断开空闲连接或提前截断响应。

| 场景 | 视频／音频请求数 | 主动截断响应次数 | 结果 |
|---|---|---|---|
| 每次响应最多 128 KiB | 347／805 | 13 | 两轨完整读完，正常 EOF |
| 视频 2,246,022,595 字节 | 227／12 | 2 | 跨过 2 GiB，正常 EOF |

两组均未观察到重复区间、跳过字节或多余的 416。最后 20 秒常速采样中，播放位置和音频时钟相差不超过 60 毫秒。全程 16 倍速时，空音频输出在片尾约 6 秒已无法读取 `audio-pts`，离线对照也有相同行为。加速测试验证分段连续性，无法覆盖真实网络中一小时的签名有效期变化。另用[原生拒绝测试](../packages/bili_player/test/native_network_open_playback_test.dart)验证续段 403 的错误分类，并用[播放会话测试](../test/features/playback/playback_session_test.dart)验证按已确认位置刷新双轨。

### 点播打开流程

```mermaid
sequenceDiagram
  participant Page as 页面
  participant Session as PlaybackSession
  participant Resolver as PlaybackResolver
  participant Engine as PlayerEngine
  participant DM as DanmakuController
  Page->>Session: open(PlaybackTarget)
  Session->>Session: generation++，取消上次操作
  Session->>Resolver: resolve(target, accountScope)
  opt 登录用户自动续播普通视频
    Session->>Resolver: 并行请求 player/v2（进度、字幕、章节）
  end
  Resolver-->>Session: 权限、音视频轨道、请求策略、可选的云端位置
  Session->>Session: 优先取流位置，其次采用已返回的播放器位置，再回退本地
  Session->>Engine: open(source, startPosition)
  Engine-->>Session: sourceReady / failure
  Session->>DM: bindClock + 装载当前弹幕时间窗
  Session->>Engine: play（若用户意图为播放）
  opt 取流无进度且异步补读确认需要定位
    Session->>Engine: seek(云端位置)
    Engine-->>Session: 确认的播放位置
    Session->>DM: 刷新弹幕时间窗
  end
  Engine-->>Session: position / buffering / ended
  Session-->>Page: 局部状态更新
```

`open` 对含视频源须确认视频已解码及本源原生输出信号，不能只凭 HTTP、轨道列表或外部音轨选中就返回成功；暂停打开同样检查，失败仍在打开预算内交给备用线路恢复。纯音频源不等待视频输出。原生输出信号与屏幕实际呈现像素仍是不同边界，`sourceReady`、seek 完成和首帧分别记录指标。实现与受控复现见[点播打开优化](validation/playback-startup.md#2026-10-21-阻止仅音频的打开假成功)。

### 清晰度、换源与恢复

1. 保存确认的 position、pause/play 意图、rate、音量和字幕选择，提升 source generation。
2. 解析当前允许的轨道；以用户偏好筛选可用结果，不能申请未授予的权益。
3. 暂停并重新打开成对轨道，定位到有效位置，再恢复用户意图；MVP 允许短暂缓冲，不承诺无缝换清晰度。
4. 刷新弹幕定位点，丢弃旧后端事件。失败时若旧源仍有效，可尝试恢复一次并清楚提示。

CDN 故障先尝试响应中同一轨道的备用 URL；疑似过期则刷新 playurl，再尝试一次。对每次打开设统一恢复预算，默认最多 3 次后端重开，包含换 CDN、刷新 URL 和 codec 降级，避免各层重试相乘。

2026-10-30 统一点播／直播加载与播放途中失败的自动恢复：视频／外部音频任一轨提前耗尽，先暂停同一 native player；普通缓存不足交给明确启用的 `cache-pause` 同步等待，自 2026-11-01 起，正常 buffering 连续 30 秒无播放进展才重载；2026-11-07 将单轨缺失和非 buffering 静默停滞的上限缩短为 2 秒，见[双轨两秒同步](validation/paired-stall-synchronization-2026-11-07.md)。活动播放以 250ms 间隔监测视频缓冲和适用的外部音频时钟／实际音频帧，暂停、seek、准备与结束阶段不轮询。CDN 备用与最多两次重新解析共享最多 **3 次 native open** 和 **35 秒 native 准备预算**，首次重试立即排队，再次退避 1 秒；持续正常推进 30 秒后重置故障恢复额度。暂停、播放许可撤销、换源、账号变化和关闭隔离旧恢复，本地离线文件不自动网络重试。实施依据与原生验证见[双轨同步与重试](validation/audio-video-recovery-2026-10-30.md)。

缓冲、准备和自动重试全程（包括退避与首次音频就绪检查）由共享画面居中显示转圈；2026-11-01 起按状态分别显示“网络缓冲中…”、“正在准备音视频…”和“正在恢复播放…”，窄窗、普通和全屏一致，不依赖控件展开。恢复完成、取消或重试耗尽后清除恢复提示；手动暂停仍保持暂停。

2026-11-07 修正 buffering 期间的单轨中断误判：已明确进入缓冲时，落后的主缓存端点／采样音频时钟不立即触发重开，保留原纹理的最后一帧并叠加加载提示，仍受 30 秒无进展截止时间约束；退出缓冲后恢复单轨检查。故障注入、停帧像素及连续网络 seek 验证见[缓冲停帧与误恢复修复](validation/buffering-frame-retention-2026-11-07.md)。

同日补齐 seek 的双轨准备屏障：有视频时先暂停同一引擎，等待本次原生 seek／playback-restart 及目标位置确认，再按用户意图统一恢复；新跳转、暂停、stop 和源变化使旧等待失效。等待期间保留原纹理并显示准备提示，纯音频不等待视频事件。原因、检查点隔离与 Windows 回归见[跳转后音视频同步恢复](validation/seek-av-synchronization-2026-11-07.md)。

软解导致持续掉帧/高负载时，允许建议切到较低分辨率或已验证 codec。错误恢复不能无提示改变用户账号、内容、付费权限或全局清晰度设置。

## 4. 播放状态与所有权

采用一个播放 phase 加正交字段 `desiredPlaying / isSeeking / screenMode`，避免把全屏、暂停、缓冲拼成大量组合状态。

```mermaid
stateDiagram-v2
  [*] --> Idle
  Idle --> Resolving: open
  Resolving --> Opening: 成功
  Opening --> Ready: 后端就绪
  Ready --> Playing: play
  Ready --> Paused: 保持暂停
  Playing --> Paused: pause
  Playing --> Buffering: 数据不足
  Buffering --> Playing: 数据恢复且 desiredPlaying
  Buffering --> Paused: 用户已暂停
  Paused --> Playing: play
  Playing --> Ended: 完成
  Resolving --> Failed: 解析失败
  Opening --> Failed: 打开失败
  Playing --> Failed: 后端失败
  Buffering --> Failed: 超时且恢复耗尽
  Failed --> Resolving: 重试
  Ended --> Resolving: 下一项
  Ready --> Idle: stop
  Paused --> Idle: stop
  Playing --> Idle: stop
```

公共约束补充：所有活动状态都可 `stop → Idle` 或 `dispose → Disposed`；所有未完成步骤可失败或取消。新 open 从任意非 Disposed 状态进入 Resolving，旧任务作废。状态图展示主路径，不是允许事件的完整代码表；实现时以表驱动测试补齐。

- 命令按会话串行处理，拖动 seek 合并到最后目标，不积压每个拖动事件。
- `seek` 后等待后端确认再重建弹幕时间基线；不能用请求位置冒充已播放位置。
- 切全屏/窗口/布局只改变 surface 的布局和系统状态，不创建第二个音视频播放实例。
- 移动全屏在显示屏最短边小于 600 逻辑像素时，按当前源的已解码显示尺寸选择方向，包含像素宽高比与旋转元数据修正：横向画面横屏，纵向／正方形画面竖屏；尺寸晚到或全屏换源时更新方向，退出／隐藏／关闭后释放本次安装的方向限制。平板等大屏保留系统方向策略，全屏只切换系统栏和播放器布局；判断使用当前 Flutter view 的完整 display 尺寸，避免兼容居中窗口或分屏导致误判。尺寸与方向命令均隔离旧源和旧全屏 owner，具体平台边界见 [移动全屏方向验证](validation/responsive-player.md)。
- 手机前台可见的播放 owner 在横向画面有播放意图、窗口由竖转横时自动进入同一全屏路由；暂停、未知／纵向尺寸、后台、隐藏页及覆盖弹窗不抢占呈现。全屏中 Android/iOS 通过物理方向通知识别锁定界面后的回转，须先确认横拿再在竖拿时退出。系统栏、方向限制和通知订阅随 owner 取消／退出释放；手动退出后保持当前布局，下一次竖转横才重新自动进入。
- 页面订阅销毁与会话销毁分开；播放页关闭时默认停止，应用内小窗启用时显式转交给 PlaybackManager。
- 定时关闭由 `PlaybackManager` 为本次播放共享截止时间，切换／连续播放视频、新建播放页、暂停和缓冲均继续计时；到期暂停全部保留会话并阻止迟到自动播放。关闭最后一个播放页才取消，账号清理和退出同样取消；见[定时关闭](validation/listening-sleep-timer.md)。
- 单、双标签连续打开媒体时复用同一 `PlaybackSession` 并换源，返回时按媒体身份恢复进度、暂停意图、倍速等选项。多标签为每个已加载的播放标签创建独立会话，播放标签容量默认 16 个，可单独调整。换 P、选集、清晰度或线路仍替换该会话内的源。“允许多个标签页同时播放”默认关闭，仅在多标签模式生效；用户开启后，打开新播放页不停止旧视频，隐藏只移除 surface、绘制与输入。单／双标签或关闭开关时，由 `PlaybackManager` 先暂停旧会话，再放行新会话，许可同样约束迟到解析和排队播放命令。设置立即生效，关闭并发时保留当前／最近选择的播放标签。导航暂停保留原源、进度和用户意图；返回或恢复允许并发时继续，手动暂停保持暂停。切到普通页面保留最近播放会话；关闭标签只释放自己的会话，账号变化与退出清理全部会话。移动系统后台暂停按各媒体 owner 执行，不能把应用内隐藏等同于系统后台音频支持。验证见 [多标签并发播放](validation/multi-tab-playback.md)。
- 暂停、缓冲、后台策略变化都同步通知弹幕时钟；后台恢复不得自动抢占已被其他应用取得的音频焦点。
- Android／iOS 的前台视频画面通过共享 `VideoSurface` 管理防息屏。播放意图生效时，起播、缓冲和正常播放均保持屏幕唤醒。暂停、完播、失败、关闭画面、切到听视频或退到系统后台后恢复系统自动息屏。普通／全屏、精选、小窗及 Android 系统杜比输出共用该策略，列表预览沿用系统自动息屏。组件测试模拟两端生命周期与画面交接，移动端系统行为待实机验证。[Android 屏幕常亮](https://developer.android.com/develop/background-work/background-tasks/awake/screen-on) · [iOS 空闲计时器](https://developer.apple.com/documentation/uikit/uiapplication/isidletimerdisabled)

## 5. 点播弹幕与字幕

播放设置支持默认关闭的连续播放：确认完播后推进下一分 P、合集视频、稍后再看条目或同组影视下一集，到末尾停止。手动下一集与自动推进共用顺序规则和账号/源隔离，普通与全屏控件共享最新动作；自动推进从下一项零点开始。实现及验证边界见 [连续播放与下一集](validation/continuous-playback.md)。

互动视频在片尾停住，普通窗口、全屏与听视频模式共用剧情选项。选择后在原会话按目标 CID 从零开始，节点 ID 用于区分复用同一片段的剧情。到达剧情结局可从头再看。协议和验证范围见 [互动视频](validation/interactive-video.md)。

### 弹幕互动

「设置 → 弹幕」和播放器内的弹幕设置共用「弹幕互动」开关。快速设置的「更多弹幕与字幕选项」提供相同选项，确认后保存。偏好快照 104 添加 `danmakuInteractionEnabled`，新安装、旧快照缺失、值无效及恢复默认时均关闭。

开启后，普通及全屏播放器支持点按弹幕、鼠标右键或悬停约 150 毫秒。触屏按下时记录候选，原有单击手势获胜才打开菜单。菜单保留原文，复制使用完整文本。原弹幕继续按原时钟移动。精选和上下滑观看复用同一入口。按住弹幕纵向滑动仍可翻页，切换视频后只允许操作当前视频的弹幕。遥控器界面和迷你播放器不接管选择手势。

顶栏显示时，按钮优先响应。普通和全屏播放都按[播放器可用宽度](validation/responsive-player.md#行为)分配工具，放不下的操作收进顶部「更多播放选项」。渐变背景、标题、观看人数、时间和电量允许选中其下的弹幕。点按桌面顶栏空白处未命中弹幕时，保持原有播放状态。悬停菜单以触发时的鼠标横坐标为中心，在播放器边缘向内收，移向菜单时位置保持固定。

绘制槽复用活动弹幕及已测量尺寸。只在交互输入时按绘制顺序逆向检查最近一帧，固定层优先。命中不调用 `frame()`，不消耗调度预算，不为每条弹幕创建控件。关闭互动时不安装选择监听器、不执行命中查询、不请求互动接口。

普通视频和影视仅对身份明确且来源匹配当前 CID 的弹幕提供[点赞与举报](api-design.md)。本人在当前会话可确认的发送回显不显示举报。直播、课程、离线、临时 ID 和来源不明的弹幕仅可复制。换源、切换账号或离开播放视图时旧选择失效。真实账号写入和实机帧耗时需另行验收。

2026-12-31 在 Windows 上用 Flutter 3.50.2 的 `flutter test` 做局部对照。以 `45a6fde9` 为基线，固定 120 条已排布的滚动弹幕，在同一进程交替执行三组，每组预热 3 轮、记录 12 轮，每轮 2400 帧。各轮平均每帧耗时的中位数分别为基线 4.00 µs、当前 `preparePaintLayers` 4.13 µs、额外每帧执行一次遍历全部在屏项的未命中查询 4.30 µs。该对照只测绘制数据准备和查询，未覆盖分段解码、GPU 绘制、视频解码及设备帧率。

### 数据管线

`DanmakuRepository → HTTP Protobuf → 有界解码任务 → 标准事件 → 过滤/排序 → 预取时间窗 → 轨道调度 → Painter`。

点播单段响应最多 8 MiB，支持时在流式接收阶段执行上限。每项最多 4096 字节，字符串字段最多 1024 字节。超过 32 KiB 的响应进入有并发限制的 isolate 解码，保留取消、超时和会话检查。历史对照见[密集番剧弹幕](validation/pgc-dense-danmaku.md)和[大分段修复记录](validation/danmaku-large-segment-2026-11-16.md)。

解码器单独按每段 8 MiB 估算保留数据。每项为对象、字符串头和索引预留 256 字节，ID 和正文按每个 UTF-16 码元 2 字节计入。预算内保留全部有效普通弹幕，取消原先每段 6000 条的限制。超出预算时原地隔项保留并将后续采样间隔加倍，保留首尾，仍校验完整响应。估算只针对单段保留数据，进程峰值还包括响应、解码临时对象、相邻分段和绘制缓存。

应用层缓存当前段及前后各一段，分段到达时按时间稳定排序。按确认位置减去弹幕偏移后，从缓存中二分切片、有序归并。首次向前准备约 4 秒播放时间，剩余覆盖时间降到 2 秒时只追加尚未处理的区间。两个阈值都按播放倍速折算为媒体时间。切片以整秒为边界，含起点、不含终点，按媒体秒应用密度设置。空区间和全部被过滤的区间同样推进游标。历史范围覆盖当前倍速下的最长动画寿命及仍在显示的项。

分段到达、过滤设置变化和发送成功回显时重新核对窗口，保留未变的活动弹幕和已处理的 ID。确认跳转或媒体时钟大幅跳变时从目标位置重建，允许回看。隐藏播放 owner 时取消点播弹幕读取、冻结呈现时钟并释放 raster，再次可见时按确认位置重建。全屏仍是同一可见播放 owner。

当前使用 6 分钟分段，快速跳转取消远处请求。应用层按 ID 去重、过滤并生成 `DanmakuEvent`，文字布局与绘制留在 Flutter UI isolate。

### 时钟

点播唯一业务时间源是 PlayerEngine 的确认位置，用于加载分段和决定弹幕何时出现。Ticker 的单调时间在两个位置样本间插值媒体位置：

```text
estimatedPosition = anchorPosition + (monotonicNow - anchorTime) × playbackRate
```

弹幕滚动、固定项停留与轨道占用使用独立的动画时间，累积可播放阶段的单调时间差，不乘播放倍速。播放倍速只影响媒体位置和触发节奏；滚动速度仍由独立弹幕速度设置控制。收到新 position 或调整倍速时先结算旧动画时间，再更新媒体 anchor，保留活动弹幕的滚动进度。

两个时钟都只在确认 Playing 且未 buffering/seeking 时前推；位置样本超过 700ms 未更新时冻结，避免后端已停而弹幕继续跑。暂停/缓冲冻结，seek 清空活动项并从目标时间附近二分检索重建；历史事件的媒体年龄按当前倍速换算为动画年龄，回看范围同时覆盖仍可见的项。回退 seek 允许弹幕再次出现；已调度 ID 只保留在有界当前时间窗，正常刷新不会重播已丢弃或过期的项。实现和测试边界见 [弹幕速度与播放倍速](validation/danmaku-playback-rate.md)。

### 渲染与轨道

2026-11-03 补齐会员彩色弹幕显示与发送：字段 24 的 `colorful=60001` 经在线／离线数据和成功回显进入同一有界绘制链路，显示白字配粉蓝渐变描边。显示无需会员，发送依据已验证账号权益并提交独立 `colorful` 参数；默认显示开关、迁移与验证边界见 [#35 专项记录](validation/vip-danmaku-2026-11-03.md)。

现有播放器与全局设置已共用弹幕配置入口，支持独立字体、加粗、阴影/描边/无效果、时间偏移、重复合并、同屏密度、权重/颜色/本地关键词过滤。点播按偏移后的时间调度，直播只允许消息延后；权重过滤仅适用于点播。具体默认值、范围、持久化与未测项见 [弹幕配置验证](validation/danmaku-style-settings.md)。

UGC／PGC 发送栏的模式与颜色由同一播放会话保留，普通／全屏切换后继续使用。成功写入按服务端 ID 加入最多 120 条的会话内回显缓存，沿用原调度与绘制链路；换源、停止、账号／会话变化隔离旧结果，不回显失败／未知结果、不自动重试。回显与远端窗口按 ID 去重，服务端审核与公开可见性仍以远端为准，详见 [发送样式与回显](validation/danmaku-display-area.md#发送样式与成功回显)。

- 基础实现使用 `CustomPainter`、`TextPainter`、`RepaintBoundary`，单一 Ticker；不为每条弹幕创建动画 Widget。
- 支持右到左滚动、顶部固定、底部固定；轨道高度受字号/行高影响，字幕安全区和控制区预留。
- 显示区域先扣除顶部距离与底部避让，再应用 25%–100% 比例；轨道随实际文字行高与区域高度分配，不再固定截断为 24 行。同屏数量仍受 120 条安全上限约束，区域是允许使用的最大范围，不保证弹幕铺满。默认值、容量与回归见 [弹幕显示区域](validation/danmaku-display-area.md)。
- 弹幕行距表示文字布局之间的空白，范围 0–100 逻辑像素，默认 5，0 时紧挨着；轨道高度为最大文字布局高度加设置行距。两处设置入口与点播／直播接入见 [弹幕行距](validation/danmaku-line-spacing.md)。
- 滚动轨道考虑前项的尾部、后项速度及追尾时间，不能只检查初始间距；固定弹幕按显示区间占位。
- 点播与直播的全屏、窗口尺寸和控件避让变化保留活动弹幕的时间进度，只移除超出可用轨道的项；不能清空后重放已丢弃的历史弹幕。零尺寸过渡不消耗调度项；点播保留调度游标，实际 seek 仍按确认位置重建；直播继续按原单调时间过期。验证见 [全屏弹幕保留](validation/danmaku-fullscreen.md) 和 [移动端键盘布局](validation/mobile-danmaku-keyboard-performance.md)。
- 点播同屏数量为 0 时自动分配，最多显示 120 条。每秒最大数量为 0 时不做按秒限流。点播待调度事件按时间保留，直播仍使用独立的 500 条待调度上限。
- 字形/段落布局使用含文本、字体、字号、缩放、描边的有界 LRU；用户改字体时失效相应布局，单行弹幕的文字布局不依赖窗口宽度，尺寸变化沿用缓存。
- 点播和直播每帧最多准备 32 个到期候选，未来事件不提前排版。点播已到期的积压超过 120 条时，仅从本批到期范围均匀选取 120 个候选，分帧处理，不消耗后续时间的弹幕。轨道按模式和行索引，仅扫描同轨占用。新文本变大时，只在所有已占用行仍能放入显示区的情况下增大轨道，否则丢弃该新候选。活动期间轨道高度只增不减，避免较大文字到期时整屏跳动。
- 阴影、描边和普通文字仅在实际绘制时按显示 DPR 预渲染到 `ui.Image`，后续帧移动图像。每控制器最多 256 个文字布局，图像的 RGBA 像素预算为 32 MiB；优先释放非活动图像，预算不足或图像尺寸过大时沿用原文字绘制，避免活动图像互相挤出。DPR/字体/效果变化、LRU 淘汰和控制器销毁释放原生资源；描边段落按绘制需要才创建。源码依据、基准方法和平台边界见 [密集弹幕性能优化](validation/danmaku-performance.md)。
- 降级顺序：减密度 → 简化描边/阴影 → 限制字体尺寸与轨道；是否进一步降帧要实测，不能拖慢视频控件。
- 支持按模式、关键词和用户规则过滤；任意用户正则可能阻塞，MVP 先提供字面关键词/类型过滤，后续正则需限制执行成本。
- 特效、脚本、高级定位弹幕不在 MVP，未知模式可跳过并计数，不执行内容中的代码。

已有 Flutter 弹幕库只有在“暂停/seek/倍速一致性、Canvas 开销、内存上限、三端字体和许可”均通过后才替换 Painter；保持公共事件/时钟契约。

2026-10-10 移动端键盘布局优化：工作区和三类播放页把可复用内容与高度相关的几何布局分开，共享播放器仅在宽度或标签/排版输入变化时重新测量控件。点播/直播绘制层显式依赖 DPR，直播尺寸变化沿用文字及图像缓存。模拟键盘开合的结构对比和实机未测边界见 [移动端弹幕输入与键盘布局](validation/mobile-danmaku-keyboard-performance.md)。

字幕统一为 cue 列表，与确认播放时间同步。优先在独立 Flutter 层绘制基础文本以控制样式和避让；后续需 ASS 等格式时可使用后端字幕能力，但同一轨道不双重渲染。把 Bilibili JSON 字幕转为 cue 或受支持文本格式，不能把 JSON URL 直接当 SRT。

播放器「字幕样式」支持单独选择画面字幕字体，切换后立即应用于普通和全屏播放。默认跟随界面字体，也可使用系统默认字体或内置的抖音美好体，Windows 与 macOS 还可选择已安装字体。旧版选择内置 HarmonyOS Sans 的字幕会[自动切换为抖音美好体](validation/font-selection.md)。

### 5.1 章节时间轴与预览

普通视频已实现章节分段进度与悬停缩略图：章节和字幕元数据合并读取，雪碧图索引首次悬停才加载；预览保留局部状态、播放源/账号隔离和有界图片缓存，不 seek 或创建第二个播放器。标题按片段可用宽度显示，完整入口保留在章节菜单。协议、生命周期、真实样本与平台边界见 [视频章节与悬停缩略图](validation/playback-timeline.md)。

2026-10-26 点播画面接入触屏横向滑动，普通／全屏共用中央缩略图与「目标时间 / 总时长」提示，底部进度条同步预览，松手提交一次跳转。2026-11-08 连续横滑改为从会话最新待完成目标累计，跳转结束后恢复使用确认位置，与进度条、快捷键交替操作时共用目标。缩略图复用时间轴的按需索引和图片缓存，拖动仅更新局部预览与进度；取消、切源、后台及模态变化丢弃未提交目标。行为、绘制隔离和验证边界见[触屏滑动进度](validation/touch-swipe-seek.md)。

列表视频卡另使用真实视频悬停播放：复用 Web/WBI 点播源接口请求低清晰度，通过独立、静音的临时 PlayerEngine/VideoSurface 播放。预览不属于正式播放标签，不访问进度存储或上报；进程级管理器最多保留一个预览，切换前等待释放，离开/隐藏/后台/账号转换均取消。网页实际请求、容量与原生验证见 [视频卡悬停播放](validation/video-card-hover.md)。

Windows 正片会话打开视频输出前会取消卡片预览，并等待正在释放的预览引擎完成纹理注销。正片视频打开期间跳过新的悬停预览请求，等待期间切换视频只打开最新选择的源。纯音频源无需等待纹理交接，多个正片标签仍按原有并发设置播放。

2026-10-26 增加独立的“设置 → 播放 → 视频卡悬停播放”选项，Android 默认关闭、其他平台默认开启，保留用户已保存的有效选择。预览组件只在开启且卡片实际悬停、页面可见时挂载；关闭或未悬停时跳过预览专用生命周期／滚动监听、定时器和播放器组件。关闭后取消已有等待、请求和预览；重新开启后仍按前台、滚动状态及 200 毫秒等待启动。该选项不改变正式视频的自动播放，迁移、资源收益及验收边界见[悬停播放设置](validation/video-card-hover.md#2026-10-26悬停播放设置)。

## 6. 直播媒体与消息

窄屏直播间在播放器下方显示一行主播信息和当前在看人数。点箭头展开房间标题、分区、房间号、人气、累计观看及当前页的刷新入口。消息区左滑查看 SC，右滑返回聊天，发送栏旁也可点击切换。房间详情和播放器的直播信息开关沿用视频简介的 220 毫秒渐变高度与透明度，开启「减少动态效果」时立即切换。详情展开状态由当前房间的头部组件持有，收起过渡结束后卸载详情和累计观看监听。整个信息区开合时，聊天视口保持原有高度，播放器、实时连接、消息分页和发送框持续复用。回看消息时保留阅读位置，正在跟随直播时随新高度对齐列表底部。

2026-11-08 直播聊天增加粉丝牌名／等级和可用的用户直播等级，实时与历史消息共用领域模型；正文支持桌面拖选、移动长按与复制。选择时保留有界阅读快照，滚回底部恢复跟随；协议来源与离线验证见[直播聊天牌子、等级与内容选择](validation/live-chat-medals-selection-2026-11-08.md)。

直播与点播共用 `PlayerEngine`。直播接口按协议、容器和编码返回流组合，每个组合提供自己的清晰度与 CDN 地址列表。

普通／全屏共用直播选择器，可选择实际返回的协议／格式／编码和流内 CDN，并保存组合偏好。2026-11-21 起，自动模式与手动偏好缺失时均取接口返回的第一组可用直播流，清晰度和线路随该组合切换。点播另识别杜比视界并按音质偏好选择 AAC／FLAC／杜比音轨，行为与逐平台验收见[直播流与点播音质偏好](validation/live-stream-audio-preferences-2026-10-30.md)。

直播不复用点播的续播位置、完播和分 P 逻辑；默认不可 seek，除非服务端明确提供回看窗口。重连后追直播边缘，不 seek 到断线前的时间。缓冲长度作为播放策略配置，先保证稳定，再测延迟。

FLV、HLS（TS／fMP4）和其他直播直链可能在房间仍开播时收到 EOF。直播会话在读取终止后等待 3 秒核对房间状态。仍在播时沿用选中的地址、线路和画质重新打开，滚动 30 秒内最多安排 3 次，重连后首帧前再次结束也计入该上限。已下播或无法确认状态时停止自动恢复。暂停、关闭或切换房间会取消待处理的核验。本地播放日志用同一播放器 ID 与源代次关联 `endOfFile` 和 `liveRecovery`，区分原生流结束、房间下播、核验失败及重试耗尽。

2026-11-19 点播的“自动播放”开关仅控制点播。进入新直播间时自动起播，返回保留的直播间时恢复该房间的播放或暂停意图，并继续遵守工作区播放许可。普通窗口和全屏的暂停键旁提供“重新加载直播”，重新解析当前房间的直播流，保留清晰度、线路偏好、音量和播放或暂停意图。

`LiveChatSession` 的状态：Idle → FetchingConnectionInfo → Connecting → Authenticating → Connected → Backoff / Offline / Closed。

- 每次连接取当前 roomId、token 和候选 host，不能永久硬编码单一 WS 地址。
- 使用完整 packet length/header length/version/operation/sequence 校验。正确处理单 message 内的多个包与解压后的嵌套包；库若暴露帧，则先按其 API 聚合完整 message。
- 实现并验证 raw/zlib；Brotli 必须有解码器和 fixture 后才声明协议版本 3，不能广告不支持的压缩。未知版本形成可诊断失败或已验证的协议降级。
- 初始限制单包 1 MiB、单批解压 8 MiB、嵌套 4 层，超限丢弃并受控重连；这些阈值由正常直播样本验证调整。
- 鉴权成功后按已验证协议发送心跳（初始按 30 秒验证），超时或无响应判定失联；重连指数退避+抖动，上限 30 秒，连续 5 次失败后进入需要用户重试的状态。
- 切房间、退出、后台策略变更都会停止心跳、定时器和重连任务。恢复网络先重新获取连接信息，避免沿用过期 token。
- 解析、聊天列表和屏幕弹幕使用独立有界队列。状态/鉴权消息优先，普通聊天超限丢最旧；初始聊天列表保留 500 条，UI 批量更新。
- 直播弹幕基于收到消息的单调时间调度，视频缓存造成的延迟仅允许用户偏移；服务端未提供可靠映射时不声称逐帧同步。重连不重播积压弹幕。

媒体断线与消息断线独立恢复：聊天室暂时断开不能停视频；视频缓冲也不能无限堆积弹幕。房间已下播进入明确 Offline 状态，不持续刷播放 URL。

## 7. 下载与离线扩展

M4 复用 PlaybackResolver 的轨道选择，下载走独立 `TransferEngine`；不通过录屏或实时转码完成下载。

任务状态：Queued → Resolving → Downloading → Verifying → Completed；中间可 Paused/Failed/Cancelled。下载器属于进程级服务，不绑定下载页生命周期。初始并发 2 个任务、每任务至多 2 个传输，播放出现带宽压力时降低下载并发。

记录内容标识、账号 scope、轨道 representation/codec、已完成 ranges、总大小、ETag/Last-Modified（如有）、文件相对路径。URL 过期重新解析同一资源；必须确认新内容与原部分文件可拼接，否则重下该轨道。

断点续传验证 `206 + Content-Range`、长度和校验信息；收到 200 时不能追加整个文件，416 时核对大小而非直接标记成功。先写临时文件，验证后原子改名并事务提交索引；崩溃恢复能处理“文件完成但数据库未提交”的中间状态。

离线 manifest 带 schema、contentId/cid、相对轨道路径、时长、大小/校验及字幕/弹幕。M4 首版先直接播放本地分轨，合并导出延后到有明确需求时。离线文件不是普通缓存，清缓存不删除它。

Android 初期只承诺前台下载与重启恢复；后台持续下载必须另做系统服务和权限验证。macOS 目录授权、Windows 文件占用、磁盘不足、跨盘移动、取消清理都需要平台测试。

## 8. 后端验收与诊断

自 2026-12-05 起，在线点播和直播根据原生缓存欠载情况选择备线，点播自动模式可短期降低异常主机组合的优先级。适用条件、恢复预算和受控回归见[线路选择与缓冲恢复](validation/native-route-recovery-2026-12-05.md)。

2026-11-15：Android `1.2.9+7` 现场日志区分了两次真实原生缓存耗尽与一次仍有约 40.7 秒估计缓存的重开；后者缺少发起原因，不能直接归为网络或解码异常。修复静默预读探测在原生 idle 后未取消、向后跳转仍沿用旧缓存终点的误恢复边界，补充预读读错／停滞与音频解码失败的固定原因日志。独立回归证据、现场归因限制与 Android 实机未测项见[专项记录](validation/android-rebuffer-reload-2026-11-15.md)。

2026-11-12：修复 fvp 点播 DASH 倍速暂停后继续时复用旧就绪状态的同步缺口。继续前在同一原生源内通过现有可取消 seek 屏障确认当前视频目标与伴随音频，再共同播放；不重新解析播放地址或重建整组播放器。无需切后台也能触发的现场证据、其他后端边界及本轮仅单元验证见[倍速暂停后继续](validation/fvp-pause-resume-synchronization-2026-11-12.md)。

2026-11-08：音视频中断后的同内容恢复共用停帧与进度保持逻辑，首次音频失败的备用线路也不先清空播放进度；旧管线释放前保存一帧，替换音视频就绪后撤下，停止／换内容清理。实现、容量和未做原生验收的边界见[恢复时保留画面与进度](validation/recovery-frame-retention-2026-11-08.md)。

2026-10-30 接入系统媒体通知和控制：Android 媒体通知、Apple 正在播放、Windows SMTC、Linux MPRIS 通过共享会话管理器观察同一播放器，系统命令沿用会话和源／账号隔离；多标签只选一个系统目标。历史 Android 自动听视频已被保留原播放源的后台行为替代，Android／iOS 均支持该策略。2026-11-09 新增默认开启的“后台播放”设置，关闭后移动端 owner 在 `hidden`／`paused` 暂停，回前台保持暂停；共享控件覆盖视频、影视、直播与离线，桌面不受影响，详见[后台播放开关](validation/android-background-playback.md#后台播放开关2026-11-09)。逐平台构建与设备边界见[系统媒体通知与控制](validation/system-media-controls.md)。

M0 必测：三端带真实请求头的分轨音视频、暂停/seek/倍速、音画同步、前后台、全屏、线路失效、HLS/FLV、密集弹幕以及 30 分钟持续播放。

记录首帧、seek 到恢复画面、buffering 时长、backend error、视频 dropped frames（后端提供时）、Flutter UI/raster 帧耗时、CPU/GPU/内存。Flutter 帧率与视频解码掉帧是两个指标，不能互相代替。

不假设单个基准能证明全部硬解/codec 可用。播放器失败记录阶段和错误分类，对媒体 URL、native 日志和 headers 脱敏。量化预算及验证记录格式见 [实施与验收](implementation-plan.md)。

2026-11-08：`bili_player` 的 `MediaKitEngine`／`FvpEngine` 已委托同一 `SharedPlayerEngine`。共享层拥有快照、起播与每次 play 的双轨暂停就绪屏障、暂停意图、最新 seek、EOF／重播、250 ms 健康采样、增益平滑和释放屏障；两个适配器只执行原生命令并报告轨道、帧和时钟。应用侧 `PlayerEngine`／`PlaybackSession` 接口与恢复预算保持原边界。设计及逐平台验证见[后端重构方案](player-backend-refactor-design.md)和[实施记录](validation/player-backend-refactor-2026-11-08.md)。

2026-11-08 后续按用户要求移除静音预滚：起播、seek 和每次恢复播放都在暂停中核对当前目标的音频／视频，确认后才推进。media_kit 等本次原生双轨 restart；fvp DASH 在同一会话内控制真实音频管线和视频管线，视频在原生线程跟随音频时钟。详细边界及新验证见[双轨同步屏障](validation/paused-pair-synchronization-2026-11-08.md)。
