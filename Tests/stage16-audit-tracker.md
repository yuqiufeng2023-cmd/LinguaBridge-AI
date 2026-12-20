# Stage 16 三份审核问题追踪台账（16I-3）

基准：Stage15C ZIP。Muse 121、Gemini 8、Dola 6，共 135 个原始条目；不是 135 个已确认或独立 Bug。所有编号保留，修复时按根因合并。G/O 为本台账给 Gemini/Dola 的编号。Muse 原报告级别不自动继承为确认级别。

当前 16A 为初步分流与持续复核；16B-1/2/3 已实施 API 安全、兼容、超时及部分性能改动。16C-1 已修复备份三个配置文件非原子保存；16C-2 已实施配置与 Keychain 失败补偿、历史有界读取及新增收藏上限，16C-3 增加备份密钥检查、合并容量拒绝、快照字段校验及非破坏性重新读取。iOS 原生路径、崩溃间隙、真正损坏文件的隔离修复待验证/实现。16D-1 调整弱音门控、前导缓冲和诊断；真实语音及原生 VAD 待真机验证。未逐行复核全部 135 个条目；无 Xcode/真机/真实 API 证据。先修已确认问题，禁止盲目复用修复建议。

16I-1：本轮按台账核对所有135个编号的完整性，对具体源码和构建门禁作定向复核；原始三份报告全文未重新取得，不宣称全部逐行重审。未关闭原生/服务/硬件待验事项。

16I-3：独立补充备份外部文件读取安全及 Token 用量统计校验；已知重连/语言/跨存储一致性/损坏恢复/原生阻塞等问题按用户要求保留到最终三家 AI 交叉审核。176 组回归计划未全部执行。

| ID | 来源 | 主题 | 计划阶段 | 当前状态 |
|---|---|---|---|---|
| A-01 | Muse | 签名与 App Group | 16I | 确认空 Team；签名构建条件项，非未签名编译阻断，真实 Team 待用户提供/自签方式确认 |
| A-02 | Muse | 未签名 IPA 与发布签名 | 16I | 确认现有产物为未签名 IPA；不等于代码缺陷，签名验证待办 |
| A-03 | Muse | SDK 与 Xcode 版本 | 16I | 16I1：标准 SDK 预检仍支持 >=18；GitHub 官方列出 xcode-27 runner，工作流已选此标签；实验分支显式要求 SDK>=27，完整 host/extension 双平台编译门禁。当前 Linux 无 Xcode，未运行 CI，未关闭。 |
| A-04 | Muse | SceneManifest 启动 | 16I | 16I1：主 App 明确使用 SwiftUI @main App + WindowGroup，两个手工 host Info.plist 无 UIApplicationSceneManifest；Apple iOS27 要求 scene 生命周期。新增 hosted XCTest 检查 UIWindowScene 实际连接；避免随意添加 UIKit delegate。原生冷启动未执行。 |
| A-05 | Muse | ReplayKit 迁移 | 16E | 官方确认 iOS 27 ScreenCaptureKit 替代 ReplayKit；16E-7A 新增显式编译开关下的主 App 原生帧计数诊断、生命周期与 SDK 检查脚本；默认仍为 ReplayKit。16E-7B 追加显式同意的前台本机选区 OCR 状态诊断，复用语言、容量、稳定性策略；方向与有效画面元数据必须无歧义。SDK 仍被缺少 Xcode 阻断，真实帧几何、后台/翻译/PiP 未验证，不关闭。 16E-7C 增加显式授权、确认停止及 OCR 排空后的一次性 Apple 离线接译（实验源码），不等于新版连续翻译；SDK/真实帧/PiP 仍未验证。 16E-7D 在默认关闭的实验路径中增加显式授权的前台连续 Apple 离线翻译，最新稳定 cue 单次尝试、无待办队列，撤销及排空后才释放资源。真实 SDK、在线引擎、后台与 PiP 仍未完成，不关闭。 16E-7E 接入显式授权的前台连续 HTTPS 文本翻译实验，复用现有云端传输；原生 SDK、后台和 PiP 未验证/未完成，不关闭。 16E-7F 新增仅 host 的可选 screen-capture 后台模式、显式单会话授权、后台连续接译控制及帧中断/保护状态撤销；普通构建不变，实际 SDK、系统执行、真机与新版 PiP 未验证/未完成，不关闭。 16E-7G 新版采集的连续译文接入现有系统 PiP 渲染器，仅显式后台连续授权可启用，关闭撤销采集；真实 SDK 编译、采集与 PiP 并行及后台刷新仍待验证，不关闭。 |
| A-06 | Muse | 隐私清单 | 16I | 16I1：检查两份隐私清单，含 required-reason API 和 NSPrivacyTracking=false，未声明 NSPrivacyCollectedDataTypes。Apple 对第三方留存也有披露要求；自用 BYOK 不代表可宣称零收集，服务商数据留存和发行隐私披露未核实。 |
| A-07 | Muse | Swift 严格并发 | 16H | 16H2 确认并修复 portable core 并发诊断；8个 project/target 配置启用 complete，保留 Swift 5；本机9文件 strict warning gate 通过；Apple SDK 真实诊断仍待16I |
| A-08 | Muse | Actions 运行时 | 16I | 16I1：官方 Node20 已退役；checkout v5.0.0 和 upload-artifact v6.0.0 已改为确切 Node24 commit SHA，保留最小权限和禁持久化凭据；CI 未实际执行。 |
| A-09 | Muse | 工具链固定 | 16I | 16I1：macos-latest 改 xcode-27 官方 runner 标签，记录实际 Xcode/SDK 版本；未固定补丁版及 Ubuntu Swift 工具链，云端可用性/版本仍待验证。 |
| A-10 | Muse | Entitlements 工程引用 | 16I | 16I1：主 App 两个配置与扩展两个配置均有 CODE_SIGN_ENTITLEMENTS，源文件存在且使用相同 REGION_CAPTURE_GROUP；工程资源组中主 entitlements 可见性非编译必要条件。实际签名 entitlement 不可从 plist 推断。 |
| A-11 | Muse | 版本与 bundle 检查 | 16I | 16I1：确认旧 validator 可接受两个同错的 group/ID；已强化精确 bundle ID、group、最小系统、权限描述、实验标记、后台模式、第三方 notices 与扩展 principal 验证。31 个合成包/接线测试通过；原生产物仍未生成。 |
| A-12 | Muse | UIScreen 捕获状态 | 16E | 16E-5 六处 UIScreen.main.isCaptured 改为实时场景 traits，三处监听改 isSceneCaptured；未知/无场景拒绝独立采集。1093 项策略及 13 项接入检查通过；原生多窗口/跨应用语义待验证。 |
| A-13 | Muse | VAD 供应链 | 16I | 16I1：Package.resolved 与 PBX pin 同一 af2a72...；公开仓库声明 MIT，原包装器及 libfvad 许可文字已随包；未取回并核验确切上游树、全部许可/供应链，不能宣称许可审计完毕。 |
| A-14 | Muse | 广播内存验证 | 16E | 16E-6 已加广播输入像素/已知缓冲字节上限；实际扩展 RSS、峰值内存及系统终止阈值待真机验证。 |
| A-15 | Muse | Xcode 测试 target | 16H | 已确认原工程无 iOS XCTest target；16H1 新增宿主 App XCTest target 及 5 个测试方法，CI 门禁已接线；实际模拟器运行待 Xcode，Debug/Release 设备差异另待 16I |
| A-16 | Muse | 工程解析器 | 16I | 16I1：check-build-dependencies.py 仍用单行正则解析 PBX；遇格式改变倾向拒绝而非静默跳过。非结构化解析器，Xcode 重写兼容风险仍在。 |
| A-17 | Muse | VAD notices | 16I | 16I1：生产配置要求 LINGUABRIDGE_REQUIRE_VAD，旧 notices 称 optional 不准确；已修正文案且 validator 检查包内 notices 字节一致，真实上游许可与原生链接待验证。 |
| A-18 | Muse | 本地化 | 16G | 16I1：CFBundleDevelopmentRegion=zh-Hans，界面中文为当前用户的明确偏好，不以多语言本地化为当前缺陷；发行国际化需求另定。 |
| A-19 | Muse | 图标变体 | 16G | 16I1：AppIcon Contents.json 仅 universal 1024 图标；暗色/tinted 属可选外观增强，保留现有图标。实际 asset 编译待验证。 |
| A-20 | Muse | SwiftPM exclude | 16I | 16I1：SwiftPM exclude 缺少新增实验 plist，已补；实际 swift test 8/8 通过。SwiftPM 只覆盖 SegmentQueueCore，不代表 App 全模块。 |
| A-21 | Muse | CI 并发与校验 | 16I | 16I1：174 组、8 个连续无遗漏分片，needs: regression，最小权限、固定 Actions SHA、独立日志；新增实验编译门禁。全174组未执行，未做每次产物外部校验/云端重试。 |
| A-22 | Muse | 工程格式/workspace | 16I | 16I1：project.xcworkspace 内有 Package.resolved，但无 contents.xcworkspacedata；Xcode project 的隐式 workspace 是否正常解析须实际 xcodebuild 验证，未擅造工程文件。 |
| A-23 | Muse | App Group 值一致性 | 16I | 16I1：四个 app/extension 配置与 RegionCaptureChannel.defaultGroup 一致；原 validator 两边同错可通过，已加强精确匹配；自签重写 group 需同时配置并验证实际权限。 |
| A-24 | Muse | SpeechAnalyzer 机会项 | 16G | 16I1：当前使用 SFSpeechRecognizer；未接入 SpeechAnalyzer，属于新 API 机会项而非原功能必然缺陷，不能用迁移替代现有回归。 |
| A-25 | Muse | iPad 窗口布局 | 16G | 16I1：target 家族 1,2 且 iPad 声明四方向；实际分屏、多窗口、布局和录音会话交互仍需 iPad 实测。 |
| B-01 | Muse | PiP 退役与媒体门 | 16E | 16E-2 部分修复：脱离页面的有限重试、退出动画开始即撤销字幕、手动恢复；缺失原生终止回调仍保留门锁，需真机确认 |
| B-02 | Muse | 媒体文件预检与复制 | 16F | 16F-1 批量复制前64 GiB上限、512 MiB余量、1 MiB分块及周期空间检查；Files取消信号贯穿协调回调，失败清除副本；直接播放不受限。时长仍在复制后检查，Photos/文件提供商阻塞下载和原生取消待验证，部分修复。 |
| B-03 | Muse | 取消/draining 与付费并发 | 16F | 16F-3 文件识别取消/超时后等原生 completed 再释放；批量字幕发布前复核文件。16F-4 批量及实时媒体接入原 API authorizePart 分段授权检查，失效时停止后续请求，不自动重放。已发送部分可能计费；真实服务取消及显式恢复后的重复计费仍待验证。 |
| B-04 | Muse | 广播同步 OCR 与回调 | 16E | 串行回调假设有 Apple 官方保证；16E-6 增加原始帧预算、过期 OCR 结果提前拒绝，保留节流及无积压设计；同步 Vision 阻塞及实测性能仍待验证。 |
| B-05 | Muse | 原生 worker 超时 | 16F | 16F-3 部分修复：已有90秒识别结果期限，新增原生终止等待及取消提示；原生任务永不结束时仍需重启，不强制解锁；导出及文件提供商阻塞待验证 |
| B-06 | Muse | 图片导入内存 | 16F | 16F-2：四个 PhotosPicker 入口改为 FileRepresentation，在 OCR 有界队列内分块读取，保留25/50 MiB限制；ImageIO 缩略图前检查原始像素，快捷指令收件箱有界读取。系统提供商暂存、UIImagePicker 原生拍照图像、真实内存待验证。 |
| B-07 | Muse | 历史/配置内存与写盘 | 16C | 16C-2 历史读写16 MiB限制、记录/字段校验及收藏新增限制；同步 I/O、导出性能仍待处理 |
| B-08 | Muse | 主线程轮询与绘制 | 16E | 16I1：RegionCaptureView 前台 task 调用 pollCapture；RegionPiPPreview 仍使用 UIGraphicsImageRenderer，并有300/500ms轮询；缓存及前台授权保护存在，不代表主线程性能无问题。须 Instruments 实测和有界异步优化，开放。 |
| B-09 | Muse | Speech router 锁 | 16D | 16H2 复核仍存在 SpeechRequestRouter 锁内原生 append 调用；当前保留顺序和排空保障，未盲目将调用移出锁；原生音频线程及锁等待需进一步验证，保持开放 |
| B-10 | Muse | OCR 队列阻塞 | 16F | 16E-6 确认并限制 OCR 排队（2个总名额）、禁止预处理失败回退原图；原生任务长期阻塞仍未解决，真机及媒体输入检查继续 16F。 |
| B-11 | Muse | 流式二次扫描/模型列表上限 | 16B | 16B-3 部分修复：模型总量/JSON 节点限制、增量译文字节计数、ASCII 密钥重叠扫描；Unicode 全文检测与 UI 预览扫描保留，字幕/性能真机待测 |
| B-12 | Muse | 备份事务 | 16C | 16C-1 已实现单文件原子快照与写成功后发布；偏好、真机文件保护待验证 |
| B-13 | Muse | 逐字节网络读取 | 16B | 保留原生 AsyncBytes 逐字节接收及有界块累积；改 delegate 传输涉及高风险取消/计费语义，暂不重构，性能待真机测量 |
| B-14 | Muse | 权限 continuation | 16F | 16I1：Speech.swift 与 MediaTranslationView.swift 确认使用 checked continuation 等系统授权回调；尚无独立超时/一次性恢复覆盖全部入口。权限长时间无回调及返回前台需复测，仍开放。 |
| B-15 | Muse | Delegate 隔离 | 16F | 16I1：LiveCameraScanner Coordinator 明确 @MainActor；Speech 的合成 delegate 为 nonisolated。其他 Apple delegate 的隔离/Sendable 警告仍需真实 SDK 全编译，不认定无风险。 |
| B-16 | Muse | 跨进程邮箱竞争 | 16E | 16I1：RegionCaptureChannel 已使用 session UUID 目录、原子 mkdir claim、原子写和提交前二次 config 校验；host/extension 单写者前提，检查与写入之间仍可能竞争，但旧目录不能复用。跨进程 stress 与签名后 App Group 实测仍开放。 |
| B-17 | Muse | Keychain 与 usage | 16C | 16C-2 编辑器区分 Keychain 不可访问/无密钥/无效 scope，处理 duplicate add；全局错误传播、孤儿清理及 usage 取消仍待处理 16I3 补充：用量记录使用16 MiB读写/迁移限制，校验 Token 数值及汇总边界，原始 Keychain/usage 取消问题不关闭。 |
| B-18 | Muse | 音频会话所有权 | 16D | 16D5：同传中断/音频服务失效清理当前所有权、待重连、暂存及迟到回调；空闲通知不释放其他功能音频所有权。实际 AVAudioSession 失效/恢复、跨功能路由和资源退役仍待真机核实，未关闭。 |
| B-19 | Muse | 数值钳制 | 16F | 16I1：MediaSubtitle/LiveProtocol 多处 finite 与边界守卫存在，播放器时间转 Int 仍需极端值逐条审查；未认定全覆盖。 |
| B-20 | Muse | 静态正则/图层转换 | 16F | 16I1：LiveProtocol 固定模式 try! 正则及两个 UIView layer as! 转换仍存在；layerClass 与转换类型一致，不等于可由外部数据任意触发的 crash。建议补固定正则初始化及原生视图测试，未关闭。 |
| C-01 | Muse | 弱音/噪声底门控 | 16D | 部分修复 16D-1：弱音波形分支、限制噪声底学习、弱音提示；真实远场录音/不同设备尚待验证 |
| C-02 | Muse | WebSocket 心跳 | 16D | 16D-2：两模式接入15秒 ping/8秒 pong 超时；旧模式4秒采集看门狗与30秒无事件提示；模拟策略通过；原生网络/服务端停滞仍待验证 |
| C-03 | Muse | 双向切换丢句 | 16D | 16D4B文字并行暂存仍保留；16D7实时译音模式在有线耳机/HFP、原生Voice I/O开启且引擎正常时允许手动反向提前收音，旧译音继续排空，单一引擎及独立缓冲，12秒/240片段上限，旧会话正常结束并校验方向、配置及路由后单次交付；其余路由仍串行。138项专项模拟断言及576项文字回归通过。真实回声、tap切换、硬件连续性、实际握手及超过上限仍开放，非彻底关闭 |
| C-04 | Muse | 回声/路由 | 16D | 16D4：实时译音模式启用原生Voice I/O并校验；全路由通知与播放检查，扬声器/听筒/未知路由停机；文字收音不改变。50项模拟断言通过；16D7增加并行路径的耳机/HFP白名单与交付前复检，AEC/路由失效立即取消暂存；真机AEC效果、系统路由通知延迟与设备兼容仍待验证 |
| C-05 | Muse | 中断/后台尾音 | 16D | 16D5：系统中断、前台失去/后台、音频服务丢失和重置统一取消本地暂存/自动重连/未确认任务，保留已确认字幕，提示尾音可能不完整。中断结束只提示手动开始，系统 shouldResume 不作为录音许可；权限弹窗单独处理、回调重验前台。原生录音及未确认尾音无法保证恢复，历史保存遵循用户原有设置；真机来电测试未完成，未关闭。 |
| C-06 | Muse | Speech 静音判定 | 16D | 16D6：SpeechController 不再以文字停更单独触发分段；实时PCM低峰值连续静音+文字停顿双条件，空部分结果不覆盖原文；旋转超时仅交接未提交缓冲，保留明确遗漏提示；真机环境噪声、阈值及原生识别提前final仍待验证 |
| C-07 | Muse | 重连范围 | 16D | 16D5：仅允许原有明确网络错误在前台且无系统中断时按既有策略重连；来电/后台/重置取消重试，禁止重放。Gemini goAway/resume 及锁定转写重连范围仍未处理，保持开放。 |
| C-08 | Muse | 分段与双向语码 | 16D | 16D6：普通连续听译减少文字停更误切；保留45秒系统识别单段上限；双语混说、原生自动final、实时专用引擎分段及真机表现仍开放 |
| C-09 | Muse | 短答与前导音 | 16D | 部分修复 16D-1：800ms前导缓冲、弱音短答抢救；不放宽孤立点击准入，实际擦音/短答及停录竞态待验证 |
| C-10 | Muse | 时间戳漂移 | 16D | 16I1：Live.swift 固定语言 tap 路径调用 observeInput 验证 sampleTime，异常主动停止；真实漂移阈值及非固定语言路径尚需核对。 |
| C-11 | Muse | 引擎重启空洞 | 16D | 16I1：Live.swift 初次及重连仍先握手再收音，反向切换专用暂存不用于自动重连；存在明确收音空窗，不应自动重放。仍待改善/真机确认。 |
| C-12 | Muse | 临时字幕延迟 | 16D | 16I1：Live.swift 有 provisionalSource 与 provisionalTarget，双语自动方向未确定时主动隐藏临时源文；目标流式预览存在，但不能声称解决所有 commit 前延迟。实际服务端及 UI 时延待测。 |
| C-13 | Muse | 单次语音看门狗 | 16D | 16D6：普通/连续语音输入统一4秒无PCM看门狗；20秒有非静音证据但无文字进展仅提示；保留未确认原文，不自动发起翻译；实际系统识别、设备挂起仍需验证 |
| C-14 | Muse | 事件去重 | 16D | 16I1：LiveProtocol.events 只对 OpenAI event_id 去重；Gemini 无同等 event ID 去重。直接按文本去重会误删重复话语，待协议与真机回放验证。 |
| C-15 | Muse | hasSignal 噪声 | 16D | 部分修复 16D-1：提交使用门控实际语音证据而非恒true；噪声幻听与低语音占比仍需真实样本评估 |
| C-16 | Muse | 停录尾帧 | 16D | 16I1：Live.swift installCapture 有 loss.closeInput 等待已准入 tap 退出、全局队列排空转换器机制；真实音频回调/停止边界仍待实测。 |
| C-17 | Muse | 采样率与电平 | 16D | 16I1：Live.swift 依据实际 input.sampleRate 计算转换容量，LiveProtocol 存在采样率范围及时间戳检查；真实电平、硬件路由和全部数值边界未验证。 |
| C-18 | Muse | MainActor 音频 | 16D | 16I1：音频 tap 负责 PCM 转换/数据复制，尾音 drain 在全局队列；Live.swift 仍有主 actor 控制/发送及 PCM 处理路径，需 Instruments 量化，非已修复。 |
| C-19 | Muse | 麦克风权限 | 16D | 16I1：Speech.swift 与 Live.swift 请求麦克风授权；16D5 已加入迟到权限结果防护。拒绝后全部系统设置入口、硬件弹窗时序仍待真机核实。 |
| C-20 | Muse | 媒体音频会话 | 16F | 16I1：LiveVideoAudio.swift 使用 AVPlayer、监听音频中断/重置/路由变化，但未发现该文件显式 setCategory；跨功能音频 session 所有权及恢复仍需真机测试。 |
| D-01 | Muse | Claude 温度 | 16B | 本轮修复；旧模型继续支持，未知 Claude ID 默认不发采样参数；真 API 待测 |
| D-02 | Muse | OpenAI 目标语言 | 16D | 16I1：LiveProtocol.targetLanguageCode OpenAI 路径压缩为 base code，未见目标输出语言白名单；官方仅支持有限输出语言。需核对模型当前精确列表，增加预检并测试简繁、双向选择，仍开放。；16I2A：按用户要求保留待最终交叉核对。 |
| D-03 | Muse | 旧系统 PiP 离线 | 16E | 16I1：RegionCaptureView 和 RegionPiPPreview Apple 直接 installedSource 路径有 compiler>=6.2 + iOS26 gate，旧系统独立翻译入口保留；原生浮窗与 18-25 的界面可用性待实测。 |
| D-04 | Muse | 跨厂商错误恢复 | 16B | 16B-2 部分修复：区分额度/明确限流、Claude 529 与重试否决、HTTP-date；模糊 5xx/超时不自动重放，长 Retry-After 保持暂停；真实请求待测 |
| D-05 | Muse | 实时 error 与握手确认 | 16D | 16I1：LiveProtocol.events 原生翻译 session.updated 直接 ready；锁定转写已有回显检查。未核对原生 session 回显和可恢复错误类别，仍开放。；16I2A：新增原生接收路径握手前内容拦截及 Gemini setupComplete 结构校验，OpenAI session.updated 回显核对与错误分类仍按用户要求留待三方交叉核对。 |
| D-06 | Muse | Gemini Argon | 16B | 本轮修复官方精确 Argon alias 迁移、提示、LOW 参数；未知别名不猜测 |
| D-07 | Muse | Gemini goAway | 16D | 16I1：确认 Gemini goAway 直接产生 failure，未读 timeLeft/恢复令牌；待官方协议与计费安全策略验证，不自动重放。；16I2A：按用户要求暂不修改 goAway/resume。 |
| D-08 | Muse | Apple 离线覆盖 | 16G | 16G-1/2：普通文本、多模型对比、面对面单次口译、连续分段听译接入 Apple 离线选项；口译强制本机语音识别、预检语言包并冻结识别要求。原生云端实时同传仍为独立入口，16G-3：批量音视频及实时播放翻译冻结实际本机识别要求，Apple 模式不可关闭，云端偏好保留；实时字幕缓存按实际识别方式隔离。Apple 语音合成使用系统本机接口；实际断网识别/翻译/朗读、语言资源及设备测试仍待办，未关闭。 |
| D-09 | Muse | 模型能力过滤 | 16B | 16B-2 部分修复：官方 OpenAI 已知专用模型过滤及手填预检；保留未知/自定义模型；其他服务商能力元数据待核实 |
| D-10 | Muse | Chat content parts | 16B | 16B-2 已支持 Chat 流式及非流式有序纯文字 parts；拒绝工具/媒体/拒绝块，fixture 已测 |
| D-11 | Muse | Claude stop_reason | 16B | 16B-2 部分修复：Claude 已知 stop_reason 安全文案；未知类型仍拒绝，stop_details 未处理 |
| D-12 | Muse | Gemini positioned schema | 16B | 16B-3 部分修复：官方已知 Gemini 4 模型 positioned responseJsonSchema；未知模型/自定义网关保持 MIME；thought metadata 忽略但工具/媒体仍拒绝，真实 API 待验 |
| D-13 | Muse | 转写 prompt/keywords | 16D | 16I1：LockedTranscriptionProtocol.setup 已限制 keywords 50 项、单项80字符并过滤控制字符；Live.swift 过滤含两类密钥的提示。语境质量、提供商字段限制与实测未关闭。 |
| D-14 | Muse | DeepSeek 参数与 base | 16B | 16I1：DeepSeek 默认 HTTPS /v1 及 thinking disabled 路径仍存在；官方支持非思考参数，base URL 兼容与真实请求待核对，不盲改。 |
| D-15 | Muse | 请求超时与 Google 测试 | 16B | 16B-3 部分修复：短云端 POST 90s 空闲超时，锁定同传独立 30s 资源超时，普通请求资源 180s；Google Key 验证及原生取消待办 |
| D-16 | Muse | Gemini Live 指令 | 16D | 16I1：Gemini setup 同时含 translationConfig（live-translate 模型）及 systemInstruction；需真实服务确认是否接受及指令是否生效，未关闭。 |
| E-01 | Muse | 动态 PiP 后台 | 16E | 确认主 App 挂起风险；16E-5 继续明确后台实验性质，不增加静默音频保活。16E-7A/B 原生帧计数与 OCR 诊断仅前台；尚未加入后台采集模式，不证明后台翻译或 PiP 并行。 16E-7C 仅新增停止后前台接译，不增加后台模式，不开启新版 PiP；待真机验证，不关闭。 16E-7D 前台连续接译已写入实验源码；未开启后台模式或新 PiP，不关闭。 16E-7E 在线路径仍限前台，不增加后台模式、保活或 PiP，不关闭。 16E-7F 后台连续接译实验代码已接入（仅内存译文，无 PiP），模型轮询独立于页面；必须启用实验构建并逐次授权，帧中断、设备保护异常及撤销时停止。系统挂起期间不能保证执行，不用静默音频保活，真机/PiP 待办，不关闭。 16E-7G 新版后台字幕浮窗实验源码接入；复用媒体子令牌、独立渲染轮询、当前 cue 与授权复核、终止确认，不新增网络请求，不使用静默音频。系统挂起、锁屏、PiP 启动/退出、遮挡回读与后台实际运行待真机验证，不关闭。 |
| E-02 | Muse | 广播租约与明文 | 16E | 16E1 部分修复：扩展视频回调续期租约，120秒无回调后恢复拒绝；iOS 共享文件 completeFileProtection，字幕目录排除备份，异常结束尽力写空终态；不限制连续观看总时长。锁屏/进程暂停/崩溃残留的实际保护和清理待真机验证 |
| E-03 | Muse | 前台浮窗命名 | 16E | 16E-5 前台连续浮窗标题及启动按钮明确仅限本 App 前台；既有离开前台关闭策略保留，真机待验证。 16E-7G 新版显式授权后台连续模式单独命名，旧前台浮窗关闭策略保留；原生行为仍待验证。 |
| E-04 | Muse | 样式脱钩 | 16E | 16E3：原浮窗字号/配色已有接入；样式失效提前至暂停/背压判断前、UI主动触发刷新、清除旧帧；画内字幕样式独立保留，原生显示待真机验证 |
| E-05 | Muse | 区域引擎联动 | 16E | 16E4 已实现区域/广播引擎默认联动，原独立配置保留显式入口；动态浮窗继承实际引擎，缺失/不可用时拒绝，不自动回退。原生 UI/真实 API 待验证。 16E-7C 原生实验只在当前区域选择 Apple 且语言组合有效时允许一次性接译，其他引擎不自动回退。 16E-7E 原生在线实验继承实际区域/广播引擎，使用实时设置与 Keychain 复核会话授权；模型、语言、密钥和术语偏好变化拒绝后续请求。真实 UI/API 待验证。 16E-7F 后台 Apple 模式也复核实际选择及语言组合，云端沿用逐请求授权；真实系统运行待验证。 |
| E-06 | Muse | 拍照权限 | 16F | 16F-2：普通相机先检查硬件/授权、仅未决定时请求，拒绝时提供系统设置和有界相册回退；关闭/后台保护及返回前台刷新。实际 iOS 权限/UI 待验证。 |
| E-07 | Muse | 实时相机恢复/语言 | 16F | 16F-2：VisionKit 相机返回前台重新检查授权与可用性，提供设置/重试入口，继续扫描使用当前语言；迟到回调隔离。真机待验证。 |
| E-08 | Muse | 快捷指令预配置与结果 | 16G | 16G-4：两项 AppIntent 返回明确的导入回执，增加 AppShortcutsProvider；不是翻译成功回执，也不替用户安装背面轻点。真实 Xcode 元数据提取、快捷指令发现与运行待验证。 |
| E-09 | Muse | 待处理截图 | 16G | 16G-4：手动/自动各一个受保护待处理槽，拒绝覆盖、先 peek 后按文件身份/内容 ack；手动 OCR 成功后 ack，自动在前台预检/OCR 后、翻译提交前 ack；持久尝试标记禁止自动重试。超时仍为10分钟；已提交后取消不保留自动重发；进程间竞争、原生锁屏/临时目录回收待真机验证。 |
| E-10 | Muse | 旧译文残留 | 16G | 16E3 前台字幕严格租约校验；16E4 实际引擎、源/目标语言、密钥及偏好变化后的发布/授权校验。16F4 媒体冻结授权。16G4 屏幕结果绑定实际模式、语言、引擎、选区、位置覆盖及提示词，遮蔽不匹配译文；请求提交/发布核对钥匙串。普通文本保留已完成译文的实际引擎标签，输入与语言变化清理；其余入口与原生界面待最终复核。 |
| E-11 | Muse | 视频全屏覆盖 | 16E | 16I1：MediaTranslationView/RegionLiveVideo 使用 SwiftUI VideoPlayer；内嵌字幕与系统原生全屏时的 overlay 行为不同，尚无全屏运行验证。 |
| E-12 | Muse | PiP 退役 | 16E | 同 B-01，16E-2 部分修复；不能以超时替代系统确认 |
| E-13 | Muse | 扩展 OCR 内存 | 16E | 与 B-04/A-14 同组；16E-6 增加输入帧预算，尚无原生峰值内存数据，保持开放。 |
| E-14 | Muse | 签名与 App Group | 16I | 与 A-01/A-23 同组，待签名验证 |
| E-15 | Muse | OCR 语言 | 16F | 16I1：广播/native OCR 存在 explicit recognitionLanguages 与 automatic 分支；Speech.swift 仍同时指定语言并开启 automaticallyDetectsLanguage，实际识别策略及多语言效果待核对。 |
| E-16 | Muse | 坐标与方向 | 16E | 16I1：RegionCaptureGeometry.crop 统一选区坐标，新版 native OCR 使用该策略与方向元数据校验；缺少真实 iOS27 screen buffer 方向、scale 和有效区样本，保持开放。 |
| E-17 | Muse | 媒体授权预检 | 16F | 16F-4：确认批量任务过早冻结计划；改为 Apple 语言包、Speech 授权与可用性、源文件检查通过后才提交冻结计划。增加批量云端显式授权，批量及实时媒体每段请求/发布前检查服务商、模型及当前密钥（区分无密钥与钥匙串不可访问），保留既有完成字幕；实际权限弹窗、iOS Keychain、付费调用及配置变更时序仍待真机验证，不关闭。 |
| E-18 | Muse | 动态浮窗语言 | 16E | 16E4 动态浮窗默认继承区域源/目标语言，12 种现有安全组合不变，不支持时明确拒绝；独立选择仍可用。扩大语言范围及真机验证待办。 16E-7C 复用 12 种拉丁文字到中文组合，未扩展语言范围。 16E-7D 继承原有12种 Apple 语言组合；未扩大覆盖。 16E-7E 在线实验仍限制原有 12 种拉丁文字到中文组合，未扩大语言范围。 |
| E-19 | Muse | 死代码 | 16G | 16I1：InterpreterTheme 与 TextInputView 定义仍存在，全文搜索未见直接构造调用；不为清理死代码删除潜在预留 UI，非发布阻断。 |
| E-20 | Muse | 按钮反馈 | 16G | 16G-1：对比页明确显示缺失服务商、模型、认证与离线输入限制；取消后等待任务组退出。其他入口待核实。 |
| E-21 | Muse | 邮箱轮询 | 16E | 16I1：RegionCaptureView 使用以 armed ID 与 phase 为键的 task 轮询，调用 RegionForegroundPollPolicy 选择周期，取消即退出；已有可变频率保护，仍未做跨进程通知/主线程 I/O 性能实测。 |
| E-22 | Muse | 媒体字幕边界 | 16F | 16F-4：批量及实时播放器统一有效原生时钟判定，未就绪、非有限值、负时间、终点及超界不显示字幕；实时路径不再用夹取的 UI 进度猜测当前字幕。保留半开区间、中点归属及旧识别边界策略。100ms 刷新粒度、识别时间戳漂移、原生 seek 和系统全屏覆盖仍待实测，不关闭。 |
| F-01 | Muse | 配置/备份非原子 | 16C | 16C-1 原子配置/备份；16C-2 服务商配置先写后改密钥，Keychain 报错补偿回滚，双失败明确提示；进程被杀的跨存储窗口和 iOS 实测仍待验证 |
| F-02 | Muse | 本地 JSON 校验 | 16C | 16C-1/2 配置及历史16 MiB限制；16C-3 快照读写均验证服务商、收藏、短语条数、ID、字段及端点，提供重新读取入口；真实损坏文件隔离/替换恢复仍待处理。 |
| F-03 | Muse | 历史收藏上限 | 16C | 16C-2 新增收藏最多500条，总条数新上限1000、文件16 MiB；旧超量收藏不自动删除，允许清理；同步 I/O 待处理 |
| F-04 | Muse | 备份密钥/加密 | 16C | 16C-3 导出前扫描当前可读 Keychain 密钥及常见格式（含 URL 百分号解码），导入检查常见格式；加密备份、未知或孤儿密钥、实际 Keychain 验证待处理，JSON 仍明确标注未加密。 16I3 补充：外部 JSON 备份导入复用有界普通文件读取器，拒绝符号链接/非普通文件及大小变化，2 MB 限制不变；真实文件提供商行为待验，不关闭原备份隐私问题。 |
| F-05 | Muse | 备份迁移 | 16C | 16C-3 未知版本明确拒绝；短语语言字段 UTF-8 20 字节限制；未来版本迁移及未知字段保留仍待设计。 |
| F-06 | Muse | 合并截断 | 16C | 16C-3 收藏容量溢出拒绝合并，短语新增/重复/超限计数；UI 超限拒绝整次合并、不静默截断；iOS UI 待验证。 |
| F-07 | Muse | Keychain 错误 | 16C | 16C-2 编辑器区分读取状态、duplicate add 重试 update；其他调用仍返回空串，孤儿凭据恢复/清理与真机测试待处理 |
| F-08 | Muse | 历史关闭与清除 | 16C | 16C-2 明确关闭历史仅停止新增、设置页显示清除结果及写入失败；关闭时自动删除不实施，损坏文件恢复待处理 |
| F-09 | Muse | 本地网络身份 | 16C | 16I1：API.swift 限制 localChat 为本地地址 HTTP/HTTPS，HTTP 禁止带 key；Settings 已明确可信网络与明文风险。并非 TLS 身份认证，局域网 HTTP 是有意兼容模式；DNS/网络变化风险待核对。 |
| F-10 | Muse | 设备备份隐私 | 16C | 16C-3 明示设备备份可能包含本机数据；未擅自关闭设备备份，备份排除策略和提示词存储保护待决定。 |
| F-11 | Muse | Xcode 测试 target | 16H | 与 A-15 同根因；16H1 已新增 Xcode 测试目标，未执行原生测试，保持待验证 |
| F-12 | Muse | 字符串接线检查 | 16H | 确认静态字符串断言不是 UI 测试；16H1 新增实际 App 模块 XCTest 入口，不宣称覆盖 UI 运行时；UI 测试仍待补 |
| F-13 | Muse | 抽取改写测试 | 16H | 确认抽取控制器与平台替身非 iOS 执行；16H1 单独复跑同传控制器模拟通过，并新增宿主 App 模块测试入口，实际 iOS 控制器路径待验证 |
| F-14 | Muse | 平台 mock | 16H | 原平台替身只能模拟逻辑；16H1 明确区分便携逻辑、静态、原生测试，真机麦克风/网络/语音权限仍待验证 |
| F-15 | Muse | 备份密钥测试 | 16H | 16C-3 新增实际 JSON 结构键集合及多字段哨兵密钥拒绝测试；真实 iOS Keychain 导出路径待验证。 |
| F-16 | Muse | 回归入口差异 | 16H | 16I1：确认174组完整计划和8分片无重叠遗漏；本轮只重新执行定向回归及策略测试，未执行完整174组。 |
| F-17 | Muse | 编译警告 | 16H | 16H2 新增9个生产文件严格并发及 warnings-as-errors 便携门禁；Swift 5 保留、原生全局 warnings-as-errors 暂不启用，真实 SDK 警告仍待16I |
| F-18 | Muse | 编辑密钥冲突 | 16C | 16C-2 编辑器不默认装载密钥明文，留空保留、测试时仅按原 scope 取出；同时删除/输入新密钥拦截；UI/Keychain 真机待验证 |
| G-01 | Gemini | OpenAI 新转写协议 | 16D | 官方确认新模型/复数 languages/keywords/commit；握手回显待真实请求，不回退旧协议 |
| G-02 | Gemini | 原生实时翻译 endpoint 与模型 | 16D | 官方确认专用 endpoint/事件；Gemini Live 及真实连接仍待验证 |
| G-03 | Gemini | DeepSeek 迁移/思考 | 16B | 官方确认 DeepSeek 旧 ID 退役与 thinking disabled 合法；保留原迁移策略 |
| G-04 | Gemini | 短密钥误杀 | 16B | 本轮缓解：局域网 HTTPS 短凭据在请求前明确拒绝；不关闭回显检测；不支持短 token |
| G-05 | Gemini | CameraView 权限 | 16F | 同 E-06，16F-2 主要源码修复，真机待验证。 |
| G-06 | Gemini | 互换语言自动译 | 16G | 16G-4：文本合并 snapshot 变化回调，移除分别取消的语言回调；有已完成译文的互换使用反向输入并触发一次去抖（包括文字相同），无译文时仅换语言不自动提交。用户自动翻译开关和当前请求上下文仍生效；真机 SwiftUI/AppStorage 事件顺序待验证。 |
| G-07 | Gemini | 主线程 PCM | 16D | 16I1：与 C-18 同组；PCM tap 与转换器排空部分已移出主 actor，但实时发送/文字处理线程负载尚未量化；保留开放。 |
| G-08 | Gemini | lockedWorkerOwner 超时 | 16D | 16B-3 已为锁定同传生产 transport 设置 30s 资源超时（控制器原 35s 总预算保留），worker 退出与真机原生取消待16D验证 |
| O-01 | Dola | 流式密钥分片绕过 | 16B | 报告所述跨分片绕过未复现：累计文本扫描+所有分割位置测试；不代表所有泄露路径均已验证 |
| O-02 | Dola | JSON 遍历资源限制 | 16B | 本轮修复：已解析 JSON 深度/节点有界，空密钥也检查；底层 JSON 解析仍由 Foundation 承担 |
| O-03 | Dola | 语音分段上下文 | 16D | 源码已有已审核话语的 LockedTranslationContext；段内子分片仍不承接未审核上下文，质量待验证 |
| O-04 | Dola | DeepSeek thinking 与迁移 | 16B | 与 G-03 部分重合；合法参数，原设计低延迟非思考；是否开放 thinking 待产品决策，非确定故障 |
| O-05 | Dola | 魔法数字 | 16B | 16B-3 部分处理：集中流式译文上限与资源超时常量；其他常量重构非阻断，随模块修复处理 |
| O-06 | Dola | 内嵌提示词 | 16B | 16I1：API.swift 仍内嵌系统提示词、区分 spoken/positioned 模式及 JSON 数据边界；抽取资源属于维护性优化，不能代替提示词质量、安全和真实翻译测试。 |
