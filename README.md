# Stage 16E-7G — 新版跨 App 字幕浮窗实验

基准 16E-7F。通过显式后台连续翻译授权的原生采集会话可选择新版 PiP；复用原有 AVKit 字幕渲染、媒体子令牌、样式和退出确认。浮窗只读取当前有效的已译字幕，不独立请求翻译；离开前台必须有系统确认启动的 PiP 及仍有效的采集授权，关闭浮窗撤销本会话采集/翻译。原有前台浮窗和 ReplayKit 保留。没有静默音频保活。实验构建仍默认关闭，真实 SDK、跨应用并行与回读防护仍需真机测试。`bash Tests/run-stage16e7g-smoke.sh`；[本轮报告](Tests/review-build110-stage16e7g.md)。

## Build 110 Stage 16E-7F — ScreenCaptureKit 后台连续接译（默认关闭实验）

基准 16E-7E。新增仅主 App 的可选 `screen-capture` 后台配置、独立后台授权、模型自有轮询、帧连续性与设备保护检查；Apple 离线/选定 HTTPS 云端复用现有最新稳定 cue 及并发保护。无音频保活，不自动回退、不补传。普通构建、ReplayKit、前台诊断及单次接译保留。新版 PiP 尚未接入，真正后台执行仍需 Xcode 27 和真机验证。`bash Tests/run-stage16e7f-smoke.sh`；[本轮报告及独立实验构建命令](Tests/review-build110-stage16e7f.md)。

## Build 110 Stage 16E-7E — ScreenCaptureKit 前台连续云端接译（实验）

基准 16E-7D。默认诊断及 Apple 离线不变；仅显式授权的 HTTPS 文本服务可接收最新稳定 OCR 文字与必要翻译参数。每次发送及发布复核会话、语言、服务、模型、密钥、术语偏好与前台状态；单工作、每稳定 cue 单次尝试、至少 1 秒任务准入间隔，非请求数或费用上限。停止/撤销后不补传、不自动回退。原生开关仍默认关闭，后台与 PiP 待开发。`bash Tests/run-stage16e7e-smoke.sh`；[本轮报告](Tests/review-build110-stage16e7e.md)。

## Build 110 Stage 16E-7D — ScreenCaptureKit 前台连续 Apple 离线接译（实验）

基准 16H-2（含前面全部修复）。用户独立启用前台连续接译时，稳定 OCR cue 单次尝试、仅处理最新文字，复用全局原生翻译并发限制；撤销后不发布，等待系统任务实际退出才释放。保留诊断、单次接译和 ReplayKit；编译实验开关默认关闭。未接云端、后台持续翻译、新 PiP；真实 SDK 未验证。`bash Tests/run-stage16e7d-smoke.sh`；[本轮报告](Tests/review-build110-stage16e7d.md)。

## Build 110 Stage 16G-4 — 快捷指令截图交接与语言切换

继承 16G-3。手动/自动截图各自单槽，拒绝覆盖未处理截图，先读取后按文件代际及内容确认消费。手动 OCR 完成后消费；自动在前台、配置和 OCR 预检后、实际翻译前消费；持久尝试标记避免取消或失败后自行重发。十分钟有效期保留。新增 AppShortcutsProvider 和导入回执（不代表翻译完成）；统一文本语言互换去抖触发，屏幕结果与实际配置关联。`bash Tests/run-stage16g4-smoke.sh`；[本轮报告](Tests/review-build110-stage16g4.md)。未做 Xcode 编译、AppIntents 元数据提取或真机验证。ScreenCaptureKit 后台/PiP 仍按用户要求最后补修。

## Build 110 Stage 16G-3 — 音视频 Apple 离线识别一致性

继承 16G-2。批量音视频与实时播放翻译选择 Apple 时强制设备端语音识别，冻结实际识别方式；保留其他翻译引擎的用户识别偏好，实时媒体缓存使用实际识别模式。界面明确显示本机识别锁定，不支持的语言不自动联网。系统朗读保留，实际断网、语言资源及原生 SDK/真机测试尚未执行。`bash Tests/run-stage16g3-smoke.sh`；[本轮报告](Tests/review-build110-stage16g3.md)。

## Build 110 Stage 16F-2 — 图片导入及相机授权修复

- 四个相册入口改用文件传输及有界读取，保留25/50 MiB限制；原始图片尺寸检查、1800px缩略图，避免先完整解码。
- 普通相机授权及设置恢复、相册回退；实时相机权限刷新及语言联动。
- `bash Tests/run-stage16f2-smoke.sh`；真实 iOS 相机、PhotosPicker 文件提供商和峰值内存仍待验证，未执行 Xcode 编译。

## Build 110 Stage 16F-1 — 批量音视频导入安全

继承 16E-7C。批量导入改为 1 MiB 分块私有复制，64 GiB 文件上限、512 MiB 磁盘余量及每64 MiB容量复检。Files/U盘协调读取显式跨回调取消，异常不发布新副本，清除未完成文件。原有直接播放路径、批量两小时上限和支持格式不变。系统文件提供商下载或单次阻塞 I/O 仍可能延迟取消；相册和真实外部设备需验证。ScreenCaptureKit 后台连续翻译及 PiP 按用户要求最后补修。`bash Tests/run-stage16f1-smoke.sh`；[本轮报告](Tests/review-build110-stage16f1.md)。

## Build 110 Stage 16E-7C — ScreenCaptureKit 停止后一次性 Apple 离线接译（实验）

继承 16E-7B。默认帧计数、OCR 诊断及旧 ReplayKit 不变。显式启用 OCR 与离线接译、当前区域引擎为 Apple 且语言组合受支持时，用户可主动取走一次最新稳定文字。系统确认停止且 OCR 队列排空后才使用已安装语言包翻译；4 秒原文有效期、10 秒结果授权、20 秒显示期限，取消后等实际系统调用退出。实验开关默认关闭；不接云端、后台持续翻译或新版 PiP。真实 SDK 未验证。`bash Tests/run-stage16e7c-smoke.sh`；[本轮报告](Tests/review-build110-stage16e7c.md)。

## Build 110 Stage 16E-7B — ScreenCaptureKit 本机选区 OCR 实验接入

继承 16E-7A，新增显式开关的原生前台 OCR 状态诊断，复用选区、语言、容量和两帧稳定性；仅统计状态、不显示原文、不联网、不保存画面。默认仍仅 ReplayKit，实验编译条件默认关闭。真实 SDK 及方向/有效画面元数据未验证，未接翻译或后台。`bash Tests/run-stage16e7b-smoke.sh`；[本轮报告](Tests/review-build110-stage16e7b.md)。

## Build 110 Stage 16E-7A — iOS 27 ScreenCaptureKit 迁移起步（实验诊断）

原有 ReplayKit 保持默认；新增可选 `LINGUABRIDGE_SCK_PROBE` 原生帧计数路径。默认构建不启用，未接入 OCR、翻译或后台。真实 iOS 27 SDK 尚未验证。先执行 `bash Tests/check-stage16e7-native-sdk.sh`，然后仅在 App target 的实验构建配置中追加该 Swift 编译条件（保留已有条件），不能用于正式发布前未经验证的构建。详见[报告](Tests/review-build110-stage16e7a.md)。

# LinguaBridge AI v0.9.11 · Build 110 · Stage 16D-1

弱音门控、800ms 前导缓冲、短答和诊断；112 项专项断言、5 组相关回归及 55 项构建策略测试通过。原生录音、VAD 和真机识别效果未验证。

[报告](Tests/review-build110-stage16d1.md) · [台账](Tests/stage16-audit-tracker.md) · [SHA-256](Tests/build110-stage16d1-sha256.txt)

专项 `bash Tests/run-stage16d1-smoke.sh`。

---

# LinguaBridge AI v0.9.11 · Build 110 · Stage 14A 开发审核版

原生同传字幕加入每侧20,000字符/80,000 UTF-8字节双上限，覆盖增量、换行和重连标记；采集故障立即关闭回调准入并撤销未启动排空。正常手动停止尾音仍保留。原10分钟会话预算与视频时长不变。新增专项及11组相关回归通过；13F的130组为上一版本结果。未正式Xcode编译、真实API/真机测试或上传GitHub。

[审核报告](Tests/review-build110-stage14a.md) · [验证日志](Tests/build110-stage14a-test.log) · [回归日志](Tests/build110-stage14a-regression-logs.zip) · [真机清单](Tests/device-checklist-build110-stage14a.md) · [SHA-256](Tests/build110-stage14a-sha256.txt)

专项 `bash Tests/run-stage14a-smoke.sh`。

---

# LinguaBridge AI v0.9.11 · Build 110 · Stage 12C 开发审核版

动态浮窗内存警告只释放可重建像素，不重置有效字幕分页；分页单次测量复用。20,000 组分页对照结果一致，模拟测量次数减少 10.02%；2,000 组内存警告生命周期通过；14/14 组相关历史回归（含工程检查与 12A 缓存复测）通过。完整历史未重跑，正式 Xcode 编译、真机验证待完成。

[审核报告](Tests/review-build110-stage12c.md) · [验证日志](Tests/build110-stage12c-test.log) · [回归原始日志](Tests/build110-stage12c-regression-logs.zip) · [真机清单](Tests/device-checklist-build110-stage12c.md) · [SHA-256 清单](Tests/build110-stage12c-sha256.txt) · [12B 缓存补测](Tests/Stage12B_cache_retest_2026-12-17.txt)

专项 `bash Tests/run-stage12c-smoke.sh`；完整历史 `LB_REGRESSION_JOBS=3 bash Tests/run-stage12c-smoke.sh full /tmp/lb12c-history`。

---

# LinguaBridge AI v0.9.11 · Build 110 · Stage 12B 开发审核版

OCR 每个串行任务显式释放临时对象；取消后尽早停止结果整理；视频暂停时避免重复空状态写入，监视器同时撤销仅有帧证据的状态。新增 20,000 组顺序对照与 20,000 组取消边界通过；13/13 组相关历史回归通过，12A 缓存专项复测超时中断，完整历史未重跑。正式 iOS 编译、真机和耗电待验证。

[审核报告](Tests/review-build110-stage12b.md) · [验证日志](Tests/build110-stage12b-test.log) · [回归原始日志](Tests/build110-stage12b-regression-logs.zip) · [真机清单](Tests/device-checklist-build110-stage12b.md) · [SHA-256 清单](Tests/build110-stage12b-sha256.txt)

专项 `bash Tests/run-stage12b-smoke.sh`；完整历史 `LB_REGRESSION_JOBS=4 bash Tests/run-stage12b-smoke.sh full /tmp/lb12b-history`。

---

# LinguaBridge AI v0.9.11 · Build 110 · Stage 12A 开发审核版

动态浮窗译文缓存增加 64 KiB UTF-8 原文+译文预算，内存警告时清理可重建缓存。保留 LRU、5 分钟绝对有效期、云端限速和任务授权。新增 20,000 次对照操作通过；本阶段 27/27 组相关历史回归通过，其余 94 组未重跑；11Z 的 121/121 为历史基线。正式 Xcode 编译、真机内存/耗电测试待完成。

[审核报告](Tests/review-build110-stage12a.md) · [验证日志](Tests/build110-stage12a-test.log) · [回归原始日志](Tests/build110-stage12a-regression-logs.zip) · [真机清单](Tests/device-checklist-build110-stage12a.md) · [SHA-256 清单](Tests/build110-stage12a-sha256.txt)

专项 `bash Tests/run-stage12a-smoke.sh`；完整历史 `LB_REGRESSION_JOBS=4 bash Tests/run-stage12a-smoke.sh full /tmp/lb12a-history`。

---

# LinguaBridge AI v0.9.11 · Build 110 · Stage 11Z 开发审核版

多行字幕文字身份回归、Unicode 规范化后容量保护。完整便携历史回归 121/121 组通过（119 首次通过，2 组修正测试样本后复测通过）；正式 Xcode/iOS SDK 编译和真机验证仍待完成。

[审核报告](Tests/review-build110-stage11z.md) · [验证汇总](Tests/build110-stage11z-test.log) · [完整原始日志](Tests/build110-stage11z-regression-logs.zip) · [真机清单](Tests/device-checklist-build110-stage11z.md) · [SHA-256 清单](Tests/build110-stage11z-sha256.txt)

专项 `bash Tests/run-stage11z-smoke.sh`；完整历史 `LB_REGRESSION_JOBS=4 bash Tests/run-stage11z-smoke.sh full /tmp/lb11z-regression`。

---

# LinguaBridge AI v0.9.11 · Build 110 · Stage 11Y 开发审核版

跨应用 OCR 受限拉丁词内撇号字形归一化，减少同一句字幕因直/弯撇号交替而重复翻译。保留双帧确认及会话授权。正式 iOS 构建和真机验证待完成。

[审核报告](Tests/review-build110-stage11y.md) · [验证日志](Tests/build110-stage11y-test.log) · [真机清单](Tests/device-checklist-build110-stage11y.md) · [SHA-256 清单](Tests/build110-stage11y-sha256.txt)

专项回归 `bash Tests/run-stage11y-smoke.sh`，完整历史链 `bash Tests/run-stage11y-smoke.sh full`。

---

# Stage 11X 历史记录

新字幕等待确认时缩短最短 OCR 启动间隔（快速 500→375 ms，精确 1000→750 ms）；保留两次真实帧证据及处理冷却。 [审核报告](Tests/review-build110-stage11x.md) · [验证日志](Tests/build110-stage11x-test.log) · [真机清单](Tests/device-checklist-build110-stage11x.md)

---

# LinguaBridge AI v0.9.11 · Build 110 · Stage 11W 开发审核版

跨应用区域 OCR 候选文字逐条容量保护、异常像素平面边界检查。延续 11V 运动画面去重实验；不改变开关、识别频率、授权及播放时长。完整历史回归、正式 Xcode 构建和真机验证仍待完成。

[审核报告](Tests/review-build110-stage11w.md) · [验证日志](Tests/build110-stage11w-test.log) · [真机清单](Tests/device-checklist-build110-stage11w.md) · [SHA-256 清单](Tests/build110-stage11w-sha256.txt)

专项回归 `bash Tests/run-stage11w-smoke.sh`，完整历史回归 `bash Tests/run-stage11w-smoke.sh full`。

---

以下为历史阶段记录。

# LinguaBridge AI v0.9.11 · Build 110 · Stage 11V 开发审核版

在“跨应用区域 OCR”中，准备广播或动态字幕浮窗前打开 **相同画面减少识别（实验）**。开关默认关闭。连续两次比较发现选区像素变化后，暂缓计算画面摘要，继续按原节奏执行 OCR。画面静止后需重新取得稳定的识别结果才能再次跳过重复识别。

[核对报告](Tests/review-build110-stage11v.md) · [验证日志](Tests/build110-stage11v-test.log) · [真机清单](Tests/device-checklist-build110-stage11v.md) · [SHA-256 清单](Tests/build110-stage11v-sha256.txt)

专项回归用 `bash Tests/run-stage11v-smoke.sh`，完整便携回归用 `bash Tests/run-stage11v-smoke.sh full`。357 种模拟节奏合计需要摘要的采样减少 32.1%，OCR 判定增加 1.6%。没有真机功耗或端到端延迟结论。正式构建需使用 macOS、Xcode 和 iOS SDK。

---

以下为历史阶段记录。

# LinguaBridge AI v0.9.11 · Build 110 · Stage 11U 开发审核版

从 11T 完整源码继续。进入“跨应用区域 OCR”，在准备系统广播或动态浮窗前打开 **相同画面减少识别（实验）**。开关默认关闭。快速模式下，字幕经两次真实识别确认后，若下一帧选区的原始像素摘要相同且通过时序和反馈检查，可跳过一次 Vision。精确模式保持原频率。

[核对报告](Tests/review-build110-stage11u.md) · [验证日志](Tests/build110-stage11u-test.log) · [真机清单](Tests/device-checklist-build110-stage11u.md) · [SHA-256 清单](Tests/build110-stage11u-sha256.txt)

专项回归用 `bash Tests/run-stage11u-smoke.sh`，完整便携回归用 `bash Tests/run-stage11u-strict.sh`。Linux 的回放测试需要 OpenSSL 开发头文件。正式 iOS 构建仍需 macOS、Xcode 和 iOS SDK。未验证真机功耗和识别延迟。

---

以下为历史阶段记录。

# LinguaBridge AI v0.9.11 · Build 110 · Stage 10H 开发审核版

中意口述小数金额核对、可选政务与银行场景、双向术语匹配及同传会话术语快照。

[审核报告](Tests/review-build110-stage10h.md) · [测试日志](Tests/build110-stage10h-test.log)

iOS 18–27 为兼容目标，尚未进行正式 Xcode 编译、真实 API 或真机验证。以下为历史记录。

# LinguaBridge AI v0.9.11 · Build 110 · Stage 10E 开发审核版

中意实时同传数字事实核对：明确欧元金额、电话及数字日期；可疑译文标记并隔离上下文。

[审核报告](Tests/review-build110-stage10e.md) · [测试日志](Tests/build110-stage10e-test.log)

iOS 18–27 为兼容目标，未进行 Xcode 编译、签名或真机验证。以下为历史记录。

# LinguaBridge AI v0.9.11 · Build 110 · Stage 10D 开发审核版

指定语种及自动双向转写后翻译：完整相邻上下文、方向和时间隔离、忠实翻译提示。

[审核报告](Tests/review-build110-stage10d.md) · [测试日志](Tests/build110-stage10d-test.log)

iOS 18–27 为兼容目标，未进行 Xcode 编译、签名或真机验证。以下为历史记录。

# LinguaBridge AI v0.9.11 · Build 110 · Stage 9N 开发审核版

跨应用连续字幕 cue 身份隔离，防止采集 A→B→A 时迟到译文误显示。

[审核报告](Tests/review-build110-stage9n.md) · [测试日志](Tests/build110-stage9n-test.log)

iOS 18–27 为兼容目标。未进行正式 Xcode 编译、签名或真机验证。以下为历史记录。

# LinguaBridge AI v0.9.11 · Build 110 · Stage 9M 开发审核版

相同方向的 Apple 语言包状态检查共享进行中的任务，允许每个调用方独立取消。

[审核报告](Tests/review-build110-stage9m.md) · [测试日志](Tests/build110-stage9m-test.log) · [开源研究](Tests/research-build110-stage9l.md)

iOS 18–27 为兼容目标。未进行正式 Xcode 编译、签名或真机验证。以下为历史记录。

# LinguaBridge AI v0.9.11 · Build 110 · Stage 9L 开发审核版

Apple 返回接译在进入前台时暂存单帧，降低主界面覆盖字幕造成的丢失。

[审核报告](Tests/review-build110-stage9l.md) · [测试日志](Tests/build110-stage9l-test.log) · [开源研究](Tests/research-build110-stage9l.md)

iOS 18–27 为兼容目标。未进行正式 Xcode 编译、签名或真机验证。以下为历史记录。

# LinguaBridge AI v0.9.11 · Build 110 · Stage 9K 开发审核版

实时语音握手计时器和连接回调共用同一截止时间。含 9E–9J 的浮窗、Apple 离线、请求优化、广播分段授权、OCR 语言适配和返回接译。

[审核报告](Tests/review-build110-stage9k.md) · [测试日志](Tests/build110-stage9k-test.log) · [开源研究](Tests/research-build110-stage9e.md)

iOS 18–27 为兼容目标。未进行正式 Xcode 编译、签名或真机验证。以下为历史记录。

# LinguaBridge AI v0.9.11 · Build 110 · Stage 9J 开发审核版

跨应用返回接译实验。选 Apple 离线并开启系统广播后，点击「下次返回时翻译一条字幕」。仅在回到前台后处理仍可用的离开期间末帧。

[审核报告](Tests/review-build110-stage9j.md) · [测试日志](Tests/build110-stage9j-test.log) · [开源研究](Tests/research-build110-stage9e.md)

iOS 18–27 为兼容目标。未进行正式 Xcode 编译、签名或真机验证。以下为历史记录。

# LinguaBridge AI v0.9.11 · Build 110 · Stage 9I 开发审核版

跨应用区域识别按设备支持的语言选择 Vision 模式，精确模式限制采样频率。

[审核报告](Tests/review-build110-stage9i.md) · [测试日志](Tests/build110-stage9i-test.log) · [开源研究](Tests/research-build110-stage9e.md)

iOS 18–27 为兼容目标。未进行正式 Xcode 编译、签名或真机验证。以下为历史记录。

# LinguaBridge AI v0.9.11 · Build 110 · Stage 9H 开发审核版

广播快速暂停并恢复后撤销旧授权，每个区域云端翻译分段发送前重新确认。

[审核报告](Tests/review-build110-stage9h.md) · [测试日志](Tests/build110-stage9h-test.log) · [开源研究](Tests/research-build110-stage9e.md)

iOS 18–27 为兼容目标。未进行正式 Xcode 编译、签名或真机验证。以下为历史记录。

# LinguaBridge AI v0.9.11 · Build 110 · Stage 9G 开发审核版

改进网络切换时的限次重连，限制 API 收包大小，拦截不确定重放。

[审核报告](Tests/review-build110-stage9g.md) · [测试日志](Tests/build110-stage9g-test.log) · [开源研究](Tests/research-build110-stage9e.md)

iOS 18–27 为兼容目标。未进行正式 Xcode 编译、签名或真机验证。以下为历史记录。

# LinguaBridge AI v0.9.11 · Build 110 · Stage 9F 开发审核版

Apple 离线翻译限制未退出的系统调用，拒绝取消、超时及编辑后的旧结果。

[审核报告](Tests/review-build110-stage9f.md) · [测试日志](Tests/build110-stage9f-test.log) · [开源研究](Tests/research-build110-stage9e.md)

iOS 18–27 为兼容目标。未进行正式 Xcode 编译、签名或真机验证。以下为历史记录。

# LinguaBridge AI v0.9.11 · Build 110 · Stage 9E 开发审核版

实时浮窗检查当前字幕所有者和最新 OCR 原文，复用同一已授权字幕的单张位图。

[审核报告](Tests/review-build110-stage9e.md) · [测试日志](Tests/build110-stage9e-test.log) · [开源研究](Tests/research-build110-stage9e.md)

iOS 18–27 为兼容目标。未进行正式 Xcode 编译、签名或真机验证。以下为历史记录。

# Build 110 Stage 8Q — development snapshot

Exact automatic resume context, consistent subtitle/playback boundaries and conservative native end evidence. See [Stage 8Q review](Tests/review-build110-stage8q.md). Native iOS build and device validation still required.

# Build 110 Stage 8P — development snapshot

Scoped, bounded local-media translation cache across pauses; immutable request preferences, resolved-provider consent, and retirement of canceled playback workers. See [Stage 8P review](Tests/review-build110-stage8p.md). Native iOS build and device validation still required.

# Build 110 Stage 8O — development snapshot

Native PiP audio-configuration conflict checks, bounded temporary renderer objects, idempotent broadcast pause/resume, and monotonic playback stall detection. See [Stage 8O review](Tests/review-build110-stage8o.md). Native iOS build and device validation still required.

# Build 110 Stage 8N — development snapshot

Native PiP asynchronous start deadline and background lifecycle hardening. See [Stage 8N review](Tests/review-build110-stage8n.md). Native iOS build and device validation still required.

# Build 110 Stage 8M — development snapshot

Foreground capture cloud-consent and engine identity hardening. See [Stage 8M review](Tests/review-build110-stage8m.md). Native iOS build and device validation still required.

# Build 110 stage 3 — development snapshot

Adds photo-library video import and private temporary-file ownership. See [Stage 3 review](Tests/review-v0911-build110-stage3.md). Still not a completed release; no GitHub upload, Apple SDK build or device test.

# Build 110 stage 1 — development snapshot

See [strict review and incomplete feature checklist](Tests/review-v0911-build110-stage1.md). This is not a completed release. No native Xcode compilation/signing was performed in this turn.

# Build 109 update (v0.9.11)

- Multipart translation preserves `.pause` without replaying successful earlier parts.
- Live credential sources accept case-insensitive official DNS hostnames; HTTPS, port, path and mode checks remain unchanged.
- See [Build 109 review](Tests/review-v0911-build109.md). Native iOS verification remains required.

# Build 108 update (v0.9.11)

- Fixed inconsistent streaming HTTP 429 handling for JSON error envelopes with missing or incorrect Content-Type. Retained the 64 KiB + sentinel limit, explicit rate-limit requirement, cancellation and conservative retry policy.
- Preserve suspected wrong-language final ASR text with a localized review marker, without automatically translating it. Credential filtering and caption ordering remain unchanged.
- No change to the audio gate, segmentation thresholds, retry delays or reconnect policy. See [Build 108 review](Tests/review-v0911-build108.md). Native iOS verification remains required.

# Build 107 update

See [Build 107 review](Tests/review-v0911-build107.md) for short-tail rescue and shared error-envelope classification.

# Build 106 update

See [Build 106 review](Tests/review-v0911-build106.md).

# Build 105 update

See [Build 105 review](Tests/review-v0911-build105.md).

# Build 104 update

Targeted Gemini Build 103 audit fixes: see [Build 104 review](Tests/review-v0911-build104.md). No Xcode or native-device verification has been performed.

# Build 103 update

Six optional feature additions and audit fixes: see [Build 103 review and device checklist](Tests/review-v0911-build103.md). No iOS build or native-device verification has been performed.

# LinguaBridge AI v0.9.11 审计加固版（build 102）

本轮基于 Final build 101 进行 Gemini 交叉审核修复：隐私清单、空音频帧、普通语音部分结果、时间戳分级判断、转换器尾部排空、收音排空竞争、异步用量统计、后台 OCR、模型迁移提示、资源释放及字幕节流。详细测试与尚未验证的 iOS 环节见 [Tests/review-v0911-hardened.md](Tests/review-v0911-hardened.md)。未提交 GitHub 或运行 Xcode 正式编译。以下是历史说明。

# LinguaBridge AI v0.9.11 — 指定语种同传增强审核版 / 待 Xcode 编译

基于未编译的 v0.9.11 初稿继续优化。参考开源语音识别项目的分段、最终字幕和翻译队列分离思路，采用本项目独立实现，不引入第三方源代码或语音模型。短帧能量分析、自然停顿优先、编号对应、有限上下文、文字翻译故障隔离及原文保留。不是神经网络 VAD，不能保证实际识别准确率或永不切断单词。仍然仅做离线测试和源码审核；尚未上传 GitHub、Xcode 编译或调用真实服务。详细改动与验收限制见 [Tests/review-v0911-enhanced.md](Tests/review-v0911-enhanced.md)。以下为历史版本 README，冲突时以增强版说明为准。

---

# LinguaBridge AI v0.9.5 — 实时同传双屏优化 / 待独立审查

基于用户提供的完整 v0.9.4 Xcode REVIEW 工程，仅优化实时同传实验页及其字幕缓冲。保留普通同传、翻译、相机、截图、历史、设置与原有 API/Keychain/数据格式、Bundle ID、最低 iOS 18.0。

- 按物理屏幕语言放置字幕：自己说话时原文在下、译文在上；对方说话时原文在上、译文在下。独立翻转按钮默认 180°，再次点击为 0°，记住设置，不改变语言路由。编辑对方文字时暂时取消翻转，结束编辑后恢复。
- 两侧麦克风和键盘入口；编辑时麦克风变发送箭头。实时语音停止后可直接打字，使用主页面普通文字翻译模型，保留复制、系统朗读、自动朗读与历史开关。实时音频期间不同时进行文字请求或系统 TTS，以免干扰音频会话。
- 中间互译按钮：未连接时改变下一次语音方向；连接中请求结束旧会话、接收尾部字幕/译音，再按反向语言新建连接（不声称无缝双向实时识别）。异常中断不直接重启反向会话，需用户重试；普通自动重连设置仍保留。
- 清屏仅移除可见字幕，不关闭实时连接、不重置10分钟或长度上限，完整字幕留在本次页面内存供手动保存。服务商延迟返回的旧句片段可能在清屏后出现；建议完整显示后再清屏。原/译文分别跟随最新增量滚动。方向切换的旧字幕以原语言对保留，最多20段待保存，关闭前确认。
- 实时 API 及模型设置移入设置弹窗，OpenAI/Gemini 使用同一布局。未修改实时协议、音频帧大小及模型 ID；真实首字延迟/末尾等待时间仍需实测。
- 仅执行 Swift 语法解析和静态包检查，未进行 Swift 类型检查、Xcode 编译、API 调用、测试执行、真机验证、云端上传或 IPA 生成。新增字幕缓冲与方向测试断言，待独立审查后执行。详见 Tests/review-v095.md。

---

# LinguaBridge AI v0.9.4 — Gemini 复审针对性修复 / 待编译

按用户要求，本版不运行 Swift/Xcode、测试程序或云端构建，不上传 GitHub。基于完整 v0.9.3 ZIP，保留界面、功能、最低 iOS 18.0、Bundle ID、密钥范围与数据格式。

- 历史初始化写保护改为默认关闭，读取/迁移成功后才开放持久化。Gemini 所述首次初始化必然触发 didSet 并不符合 Swift 初始化规则；本改动属于防御性加强。
- WebSocket 解析忽略显式 JSON error:null，同时保持真实 error 对象与 OpenAI type:error 的失败行为。新增五项未执行的协议断言。
- 多模型对比保留语言识别防抖，缓存绑定精确原文，点击时必要才同步检测；无法识别时提示手动选择。弹窗使用固定输入/语种快照，采用译文前复核原文与语种。
- 原始 Tests/APISmoke.swift 完整 538 行，未修改；Gemini 读取文本时截断不等于工程文件截断。新增损坏文件读取不改写原始字节的未执行存储断言。
- 详见 Tests/review-v094.md、Tests/verification-v094.txt。尚未证明本版本编译或运行成功。

---

# LinguaBridge AI v0.9.3 — 八类独立审查修复 / 待复审

**按用户要求：本版只修改和静态核对源码，不运行 Swift/Xcode 编译、测试程序或云端构建，不上传 GitHub、不生成 IPA。** 最低部署 iOS 18.0、Swift 5 语言模式和旧 Bundle ID 不变。基于 v0.9.2；旧 README 作为历史记录保留，冲突时以本节及 `Tests/review-v093.md` 为准。

- 保留五栏导航、白色卡片、双屏同传、双侧直接打字和麦克风自动切换发送箭头；草稿按侧/语言驻内存保存，输入侧布局优先级提升，增加近端发送键。
- Gemini 专用 Live Translate 增加 translationConfig；简/繁中文使用 zh-Hans/zh-Hant，意大利语 it；初始推荐 gemini-4-live-translate，旧保存模型不强制替换。已知 Gemini 4 文字模型使用 LOW thinking，排除专用媒体/转写模型，识别安全阻断提示。
- 修复 trim、空粘贴、语言检测重复计算、钥匙串反复读取、长文分段、斜杠转义等；新增同语种确认、数字/语言异常提示、连续会话有界上下文、语音断句及音频路由/引擎保护。
- 新外观偏好默认跟随系统，可手动选浅色；旧备份兼容新增外观、文字语言、风格字段；原有 Keychain、历史数据和文件保护保持。
- 详细逐项处理、保留风险和暂缓项目见 `Tests/review-v093.md`。本版静态文件检查见 `Tests/verification-v093.txt`。新增断言尚未执行，不能据此宣称编译通过或真机无 Bug。

---

# LinguaBridge AI v0.9.2 — 界面改版 / 待独立审查

**本版按用户要求不运行 Swift 编译、Xcode 编译、XCTest 或云端构建，不上传 GitHub，不生成 IPA。** 以 v0.9.1 源码为基础，合入此前云端构建 #2 成功使用的 App Intents 参数及 Darwin URLProtocol 请求体读取两项修复。最低部署版本 iOS 18.0，原 bundle ID 和钥匙串作用域保持不变。

## 本次源码变更
- 新增五栏原生 TabView：翻译、拍照、同传、历史、设置；默认进入独立文字翻译页，支持自动检测源语言、目标语言选择、粘贴、清空、自然/正式/口语风格、翻译、复制、朗读、分享及多模型对比。五个入口共用同一个 Store。
- 同传标签打开原有双面板口译页面，改用浅灰系统背景和白色卡片，保留对方屏幕180°翻转、双向录音、连续分段听译、实时音频入口及模型收藏。点击任一面板内文字或编辑按钮可直接使用系统键盘；对应侧麦克风变为发送箭头；发送时收起键盘并按该侧语言翻译给另一侧。编辑对方面板时暂时取消180°旋转，发送后恢复。输入中隐藏辅助状态行与底部 tab bar，待真机核实键盘布局。
- 真实云端实时音频模式仍由同传页的「实时同传」按钮打开独立白色页面；固定方向，使用独立 Model ID，不允许与文字输入同时操作。它不是将文字注入实时 WebSocket，也未实现自动双向连续音频识别。
- 统一浅色/深色/跟随系统外观，默认浅色；旧渐变主题设置仍保留在旧配置/备份中，但新版界面不使用它。新外观与文字页语言/风格尚不进入旧版备份格式。
- 拍照标签接入相机、相册和原有本地 OCR/截图位置翻译；快捷指令截图由根标签页路由至拍照页。历史、设置支持嵌入标签，也保留口译页内的快捷入口。
- Gemini 普通翻译模型列表继续依据服务商 generateContent 能力筛选，再排除已知转写、Live、TTS、专用图像/向量模型名称；手动输入已知不兼容 ID 会在发送前明确拒绝。未知未来 Model ID 保留手动输入能力。已有配置和 API Key 不自动替换，请在设置重新选择适用模型。Gemini Live 初始建议 ID 为 gemini-4-live，旧保存值不强制迁移，真实协议/账号权限仍需验证。
- HTTP 400 提供 Gemini 接口/模型/高级参数诊断，并仅显示固定白名单内服务端状态码；不显示原始 error.message、密钥或请求原文。仍保留旧版密钥绑定、HTTPS 和重定向保护。
- 新增模型过滤、拒绝转写模型的离线测试断言，尚未运行。标签切换/后台取消、键盘焦点和新 UI 的 SwiftUI 类型检查/真机测试未进行。

## 审查重点
见 `Tests/review-v092.md` 和 `Tests/verification-v092.txt`。历史 README 作为开发记录保留，旧版本测试记录不代表本版测试结果。

---

# LinguaBridge AI v0.9.1 — 编译准备与多窗口状态修复

最低部署 iOS 18.0，保留 iOS 27 支持目标。原 Bundle ID 不变。

- 服务商删除确认时重新验证实际配置及数量，拒绝删除最后一个服务商；若其他窗口修改或删除了原配置，拒绝旧编辑器继续保存、删除或启动新的连接测试。当前服务商查找增加空数组保护。注意：密钥单独变化而服务商配置不变时，尚无跨窗口版本冲突检测；文件与钥匙串也不是跨存储事务。
- 将 Entry 与 HistoryTools 从大型主界面移至独立文件，纳入 Xcode Sources；历史测试直接编译生产源码，不再使用 Python 裁剪。连续听译设置说明与当前实现同步。
- 新增 `Scripts/build-ios.sh`：在安装完整 Xcode 的 Mac 上执行 `bash Scripts/build-ios.sh`，分别尝试模拟器 Debug 和设备 Release 构建，即使前者失败也尝试后者；保留各自日志与 xcresult，仅在两者均成功后打包无签名 IPA。GitHub Actions 使用同一脚本并上传失败诊断。也可在 Mac 上运行 `swift test` 和 `bash Tests/run-linux-smoke.sh`。
- 本次 Linux 实际执行构建脚本，因缺少 Xcode/iOS SDK 以状态 2 退出。没有编译 iOS App，没有生成 IPA，没有上传至 GitHub 或运行云端工作流。
- 新增 7 项服务商删除及过期编辑断言通过；原有六组离线测试、8 项队列 XCTest、Swift 语法、plist、项目文件引用和 YAML 检查通过。最终版 SwiftUI 编辑器仍未进行 iOS 类型检查及真机测试。没有修改实时音频协议或声称彻底解决录音空档。

详细记录见 `Tests/verification-v091.txt`。历史版本说明如下，冲突时以上述最新说明为准。

---

# LinguaBridge AI v0.9.0 — 编译前回归修复版

最低系统：iOS 18.0，保留 iOS 27 支持目标。原 Bundle ID、原有主要功能及密钥存储机制不变。

- Claude 模型列表超过 100 页、缺少游标或游标重复时明确报错，不再将不完整列表当成功；Gemini 重复游标同样报错。
- Chat/Responses 即使返回表面完整文本，也拒绝明确的混合拒答或函数/工具调用；保留兼容接口缺少 finish_reason 的原有行为。模型的真实翻译准确率仍未验证。
- Gemini Live PCM MIME 使用精确参数解析，不接受错误采样率、非单声道、重复参数或格式错误的数据。缺少采样率继续按 24 kHz 输出约定处理。错误音频显式停止而非静默丢弃。严格参数校验可能拒绝未来新协议，需要真实接口验证。
- 服务商编辑器拥有连接测试/模型获取任务，在取消、离开页面或进入后台时取消；用任务 ID 防止旧结果修改新请求的界面状态。已提交的服务端请求仍可能计费。SwiftUI 生命周期行为未真机验证。
- API.swift 使用条件编译隔离 Keychain，Linux 与 CI 的 API、实时协议、用量、截图、备份测试直接编译生产源码，不再通过 Python 切除 KeyStore。历史数据模型仍使用原有测试提取脚本。
- 版本号统一为 0.9.0（build 90）。保留原云端构建工作流，尚未运行 Xcode 构建，不含 IPA。未进行完整 ViewModel 重构，也未消除语音识别重启空档。

测试：新增 4 项分页异常、5 项混合拒答/工具调用、12 项 Gemini PCM 检查通过；原六组离线测试与 8 项队列 XCTest 通过。Swift 语法、plist、项目格式与文件引用、YAML 检查通过。详见 Tests/verification-v090.txt 与 Tests/device-checklist-v090.md。

以下为历史版本记录；与当前行为冲突时以上述说明为准。

---

# LinguaBridge AI v0.8.9 — 任务生命周期与未完成原文保护

最低系统：iOS 18.0，保留 iOS 27 支持目标。原 Bundle ID、原有主要功能与密钥存储机制不变。

- 普通文字和相册 OCR 翻译共享同一操作 ID，翻译结束后释放任务引用；防止迟到任务清理新任务。待执行请求也锁定操作，单次录音启动任务独立于翻译任务。相册回调不再抢占其他活跃任务。
- 连续听译队列新增正在翻译的段落所有权。成功后才标记完成；网络失败、主动取消、后台或录音中断时保留已识别的未完成原文（含队列溢出时未接受的最后一段），附原语言方向。首页可打开、复制和明确清除；新连续会话需先清除旧未完成原文。未完成原文只保存在当前界面内存中，不写入磁盘，退出进程后消失；未完成系统识别的音频不在恢复范围。不会自动重试或重复计费。
- GitHub Actions 增加 Xcode 模拟器和设备构建日志上传步骤（含失败情况）。工作流未实际运行，生成 IPA 仍依赖成功构建及后续签名。
- 两项新增可移植 XCTest 覆盖处理中段落的恢复顺序和容量计算；总计 8 项队列测试、原六组离线测试通过。完整 Swift 文件语法解析通过，未进行 iOS SDK 类型检查、Xcode 编译、真实网络或真机验证。系统识别重启空档仍存在，没有声称无间断采音或完整 ViewModel 重构。详见 Tests/verification-v089.txt。

以下为历史版本记录；与当前行为冲突时以上述说明为准。

---

# LinguaBridge AI v0.8.8 — 连续听译队列与回归验证

最低系统：iOS 18.0，保留 iOS 27 支持目标。原 Bundle ID、原有主要功能及安全机制不变。

- 普通连续听译：将下一段系统语音识别的启动与上一段网络翻译分离，串行翻译已识别的文字；不再等待网络翻译完成后才开始下一段。队列最多 24 个待译段、总计 128 KiB UTF-8（另有一个正在处理的段）。识别最终回调及重新启动之间仍存在采音空档，不是连续原始音频采集或真正全双工同传。
- 点击停止录音会尝试完成当前识别并处理已进入队列的段；取消全部、后台、录音/API 失败或中断会停止并清除尚未处理的队列，提示未完成。队列只在内存中；请求取消不保证退款。满队列拒绝最新段并提示，不自动挤掉旧段。
- 正在识别的新内容与上一段翻译配对显示分开；已完成的段继续按原有历史开关保存。连续模式关闭自动朗读，避免回声。尚未实现滚动完整对话页面或真正不间断采音。
- 增加 SwiftPM XCTest target，直接编译应用使用的 SegmentQueue.swift，6 项测试覆盖 FIFO、方向、队列满、Unicode 字节、取消和重复操作；CI 在实际 iOS 编译前运行 `swift test`。这不是完整 iOS XCTest target，也不验证 SwiftUI/音频运行。
- 增加 12 条中意翻译质量人工验收用例，未实际调用模型或评分。原六组离线测试保留并重跑。
- 未实现完整 ViewModel 重构；当前环境缺少 Xcode/iOS SDK，不能完成 App 编译、IPA、真机录音及实际翻译质量验证。参见 Tests/verification-v088.txt、Tests/device-checklist-v088.md。

以下为历史版本记录；与当前行为冲突时以上述说明为准。

---

# LinguaBridge AI v0.8.7 — 兼容性与翻译安全修复

当前目标：iOS 18.0 及以上，包括 iOS 27。保留既有 Bundle ID、原有主要功能、界面与数据格式。不要求用户降低手机系统版本。CI 接受 iOS SDK 18+，增加 Debug 模拟器构建和原有 Release iPhone 构建。采用兼容的 `.allowBluetooth`（在新版 SDK 可能提示弃用），不依赖较新的 `.allowBluetoothHFP` 名称。

- 普通文字请求采用结构化 JSON 数据边界，系统指令只要求翻译指定字段；不能保证完全抵御提示词注入。位置翻译仍使用原有数组协议。
- 长文分段附带上一段原文和译文末尾各最多 300 个字符作为术语上下文；可能增加输入费用，真实一致性待实测。
- 实时字幕在解码后检查密钥回显，包含跨消息的完整匹配；检测到后隐藏该侧字幕并停止。音频 Base64 不再进行文本匹配；极短密钥的普通 API 回显误报仍未彻底解决，且不能保证部分密钥不会短暂显示。保持现有钥匙串、接口绑定和重定向拦截；实时连接明确禁用 Cookie、缓存和 URL 凭据存储。
- 移除实时输出音频格式强制解包，初始化失败时报告错误。
- 保留旧备份与数据迁移逻辑。连续听译空档、实际翻译质量和长期稳定性仍待进一步解决。

测试：Linux Swift 6.2.1 六组离线测试通过；新增结构化请求与跨段上下文模拟测试、4 项实时字幕匹配测试通过。完整 Swift 文件仅语法解析，尚未进行 Xcode/iOS SDK 编译、真实 API、真机验证或 IPA 生成。参见 Tests/verification-v087.txt 及 Tests/device-checklist-v087.md。

以下为历史版本记录（历史部署要求不代表当前版本）。

---

# v0.8.6 — 第四轮审查修复
最低系统：iOS 27.0（不降级）。本版仍为源码实验版，未进行 Xcode/iOS SDK 编译、真实网络或真机验证。

- 服务商、短语、模型收藏使用原子写入的受保护 JSON；读取失败不覆盖旧文件，限制配置持久化和密钥编辑。旧 UserDefaults 数据成功迁移后才移除。
- API 类型采用稳定英文 Codable 标识，兼容旧显示名和原钥匙串 scope；不更改实际接口地址绑定规则。
- 实时连接的本地 AppError 提示、启动存储错误提示、翻转图标、编辑服务商不自动激活。
- OCR 区域语言回退（中文简繁不混用）；截图导出 PNG 缓存。
- 普通语音最终识别等待至 8 秒，超时/失败拒绝不完整结果；连续分段最长 45 秒，仍有翻译期间的录音空档。
- 长文分段保留边界空白而非强制插入换行，跨段术语一致性仍未保证。
- 进入后台仍取消翻译，明确可能计费；地址变化仍清空草稿密钥，防止发错地址，并提供顺序提示。
- 保留密钥回显拒绝策略（短 Key 可能误报）；不显示原始服务端错误。未实现无间断录音队列、ViewModel 重构、XCTest target、多语言界面或 JSON schema。
- 新增 PrivacyInfo.xcprivacy 和系统加密出口声明，需在实际发布时检查归档与服务商隐私政策。
- 测试：详见 Tests/verification-v086.txt；完整 CI/Xcode 及真机待验证。

# LinguaBridge AI v0.8.5 — Lovable 审查修复版（iOS 27）

基于 v0.8.4 实际工程修改，保留原 Bundle ID、原有功能及双屏布局；最低系统 iOS 27.0。未生成 IPA。

## 本次修改

1. 普通文字长文按最多 4,000 UTF-8 字节的保守上限（自定义输出上限较低时进一步缩小）顺序分段，尽量在标点或空白处切分，不丢弃输入字符；最多 100 段，原文仍限 256 KB。主界面显示分段进度，可取消。单段失败不把部分译文作为成功结果保存，不自动重试。每段独立计费，取消不保证服务端停止计费。译文用换行合并，不保证原段落排版或跨段术语完全一致。位置对应截图 JSON 仍一次请求，避免拆坏结构。Claude 默认输出上限 8192，可在设置中调整；模型仍可能达到自己的限制。
2. HTTP 请求与资源超时均为 180 秒（每个请求，不是整个长文总时长）。明确截断、内容过滤、工具调用等异常结束仍拒绝。Chat 额外接受大小写 STOP、eos、end_turn、stop_sequence、end_of_sequence；未知非空状态不接受。Claude 接受 stop_sequence。
3. 本地 Chat 增加 .local 主机名、localhost/127.0.0.1、IPv6 回环及唯一本地地址，仍拒绝公开 IP 或公开域名的非加密连接。HTTP 禁止 API Key；HTTPS 仍验证证书。局域网明文传输存在隐私风险，不要在不可信网络使用；回环地址指手机自身。IPv6 链路本地带作用域地址未加入。iOS ATS/局域网实际连接须真机验证。
4. 实时译音允许 USB 音频输出类型（无法证明所有 USB 设备均为耳机；应使用耳机避免回声）。不默认允许 AirPlay 外放。麦克风权限调用与蓝牙 HFP 选项使用新系统接口；SwiftUI onChange 更新为双参数写法。Gemini Live 将长期 API Key 从 URL 移至 x-goog-api-key 请求头；不自动回退到 URL 密钥。依据官方 SDK https://github.com/googleapis/go-genai/blob/main/live.go 。临时令牌方案未实现，真实握手尚未验证。钥匙串作用域及重定向拦截保留。
5. 历史及用量记录由 UserDefaults 迁移至 Application Support/LinguaBridgeData 下的 JSON 文件，原子写入，iOS 使用 completeFileProtection。迁移写入成功后才移除旧数据；读取损坏或权限错误不会自动覆盖历史，提示错误。普通历史仍限 500 条，收藏不受该上限。用量限 2000 条。当前仍整体 JSON 序列化（历史写入仍在主线程），未改 SQLite；大量收藏时仍有性能风险。设置页明确提示清除历史会删除收藏。已有后台取消逻辑 stopContinuous() 包含 pending?.cancel()，保留原实现。
6. OCR 依据两侧所选语言和 Vision 实际支持的语言生成列表。拍照及相册统一将图片长边限制 1800 像素，照片/截图导入使用 ImageIO 有界缩略图解码（相册数据仍需先加载，原始相机图仍由系统交付）。语种实际识别、内存峰值和长截图清晰度须真机验证。
7. 旧备份中缺失的偏好字段使用默认值，非法值仍拒绝；当前服务商 ID 无效时恢复为有效服务商。统一版本号 0.8.5，全部 13 个生产 Swift 源文件及测试格式化。

## 验证边界

见 Tests/verification-v085.txt 和 Tests/device-checklist-v085.md。Linux Swift 6.2.1 编译可移植模块并运行六组离线测试；全工程仅语法解析和 plist/工程配置检查，没有 Xcode 27/iOS SDK、真实 API 密钥、真机或 IPA。不能保证实际编译成功、没有闪退或真实翻译准确率。勿将 API Key 发送给审查工具。

---
以下为历史版本说明，冲突处以 v0.8.5 为准。

# LinguaBridge AI v0.8.4 — 第二轮代码审查修复（iOS 27）

从 v0.8.3 ZIP 原始工程修复；最低部署版本仍为 iOS 27.0。未编译 IPA。

- OpenAI `session.closed` 和 Gemini `turnComplete` 在结束会话时共用译音排空流程。先停止麦克风和网络连接，保留播放器及音频会话，按待播放帧数加 5 秒设置有界等待；服务端结束响应最多等待 15 秒，超时后仍尝试播放已收到的音频并提示可能不完整。立即断开、后台、安全异常仍可直接停止。译音积压上限提高至 90 秒（24 kHz 单声道）；超过上限仍明确停止，避免无限内存增长。
- 音频通知切换到主队列；不再因一般路由配置变化直接停止。耳机拔出或无合适路由时停止。引擎已停止、采音格式未变且无待播音频时尝试恢复；采音格式变化或待播音频可能丢失时提示重新连接。以上均需真机测试。
- 官方 DeepSeek Chat API 默认模型为 `deepseek-flash`。旧 `deepseek-chat`、`deepseek-reasoner`、`deepseek-v4-flash`、`deepseek-v4-flash-vision-exp` 在现有服务商、模型收藏、备份导入及请求体中迁移，官方接口关闭思考模式以减少口译延迟。保留明确选中的 `deepseek-v4-pro`，因为无法区分它是否是 v0.8.3 错误迁移的结果；如曾使用 reasoner，请手动检查并改为 flash。自定义网关不变。参考 https://api-docs.deepseek.com/updates/ 与 https://api-docs.deepseek.com/guides/thinking_mode/ 。
- 普通历史最多 500 条，收藏不计入上限，不因新增记录自动删除；取消收藏后重新执行普通历史上限。收藏很多时会增加本地存储和序列化负担，建议定期导出。已经被旧版删除的记录无法恢复。
- 保持 v0.8.3 密钥绑定机制，正常升级不要求重新填写已正确保存的密钥；版本号统一为 0.8.4。

## 验证边界

`Tests/verification-v084.txt` 记录 Linux Swift 语法解析及可移植模块真实编译、离线模拟测试。没有 Xcode 27、iOS SDK、真机或真实 API 密钥。未证明完整 iOS 工程可编译，未验证实际音频播放、通知、钥匙串和翻译质量。详见 `Tests/device-checklist-v084.md`。

---
以下为历史版本说明，以 v0.8.4 为准。

# LinguaBridge AI v0.8.3 — Claude 审查修复版（iOS 27）

从实际 v0.8.2 ZIP 解压后修复，保留原版。最低部署版本 iOS 27.0。未生成 IPA。

- 拆分 Live.swift 与 BackupView.swift 五处多变量 @Published/@State 声明。语法检查不等于 SwiftUI 宏和 iOS SDK 类型检查。
- DeepSeek 官方端点退役别名迁移：deepseek-chat → deepseek-v4-flash；deepseek-reasoner → deepseek-v4-pro。保留 ID 与密钥作用域；自定义网关不自动改。导入旧备份也迁移。
- 服务商编辑：返回原接口重新读取匹配作用域的钥匙串；空输入不再删除同接口密钥，需明确开启删除选项并保存。换接口仍不继承旧密钥。
- 实时权限弹窗：仅进入后台才主动停止；真正音频中断仍停止。重连中的临时网络错误可触发第二次有限重连；非网络/证书/认证错误不自动重试。音频积压或格式异常显式停止，不静默丢弃；结束时有界等待播放队列；耳机/引擎变化时停止并提示手动连接。以上未真机验证。
- 历史满500条时保留新记录，优先淘汰较早未收藏条目；如旧条目全已收藏，淘汰最早收藏（界面提示）。两侧语言菜单互斥，旧重复选择在首页纠正。
- OCR 中文优先并开启自动语言检测；相册选择器移到页面修饰器；实机效果待验证。
- OpenAI 官方 Chat 使用 max_completion_tokens，兼容第三方保留 max_tokens；Responses 与 Gemini/Claude 原有参数映射不变。设置页与 Info.plist 版本号统一。

离线测试只覆盖可移植逻辑，不代表 iOS 编译或真实翻译通过。详见 Tests/verification-v083.txt。需要使用含 iOS 27 SDK 的 Xcode 执行实际 build，再进行 Keychain、首次权限、重连、耳机、中文 OCR、相册和中意翻译验收。

---
以下为历史版本说明（以 v0.8.3 为准）。

# LinguaBridge AI v0.8.2 — iOS 27 稳定性与安全版

基于 v0.8.1；部署目标 iOS 27.0，保留 Bundle ID、原有主要功能及双屏界面。不再支持 iOS 16–26。编译工作流检查 iOS SDK >= 27，若 CI 未提供合适 Xcode 会明确失败。

- 密钥与实际接口地址、端口、编码路径、认证协议一起保存在单个钥匙串条目中；不匹配即不读取。旧版无绑定密钥不自动迁移，升级后须重新填写一次，保存后替换旧条目。更改地址时编辑器再次检查，防止状态更新前复用旧密钥。
- 普通请求禁用 Cookie、缓存与 URL 凭据存储，资源超时 120 秒；仍拒绝重定向与非授权 HTTP 密钥请求。拒绝含控制字符的密钥及含歧义路径的地址；不展示服务端错误正文。若 JSON 响应包含完整明文密钥，拒绝显示和保存。不能防止用户主动向不可信服务商提交密钥，也不能保证识别被编码或拆分的密钥。
- OpenAI Responses、兼容 Chat、Claude 拒绝明确异常完成状态；Gemini 保留既有结束检查。兼容接口缺少状态字段仍允许解析。拒绝空白、超 256 KB 的输入及异常 JSON（接收完成后 8 MiB 解析限制，非流式内存上限）。加强翻译指令保留否定、数字、日期、单位、金额与语气，不能保证模型译文绝对准确。
- 实时：限制单条 WebSocket 消息 2 MiB；仅允许标准官方接口路径作为实时密钥来源，增加明文密钥回显检查；停止时释放任务引用，只停用自己已激活的音频会话。实时功能仍实验，未在真机验证。
- 本次离线回归 11 项新增检查及全部旧测试通过；Swift 语法、plist、项目文件检查通过。未验证 iOS 27 SDK 类型检查、钥匙串真实读写、真机音频、真实翻译精度或 IPA 安装，尚未生成 IPA。

## 真机验收重点

1. iOS 27 实际编译、安装、首次启动、锁屏/来电、反复录音、耳机拔插、断网、长时间连续使用。
2. 用真实中意双向语料检查否定、数字、日期、金额、专有名词、口语、嘈杂音频；不得把本地模拟测试当作翻译准确率实测。
3. 升级后密钥必须重新填入；修改 URL/模式、退出、重启、导入备份后检查密钥不误用；检查 Keychain 访问权限、日志及导出内容。
4. 真实 API 错误、权限、截断、取消和重复提交；检验返回译文及费用。

---

以下保留历史记录；系统兼容要求以 v0.8.2 为准。

# LinguaBridge AI v0.8.1 — Bug 修复版

基于 v0.8 实际源码修改；保留 Bundle ID、iOS 16.0 部署目标及原有功能。不新增收费或第三方依赖。

## 修复清单

- Gemini 普通翻译：拒绝 MAX_TOKENS 及其他非 STOP 的明确结束原因，不再将截断或被拦截的部分内容视为成功译文。缺少结束原因的兼容响应仍按原行为处理。
- API 密钥范围：使用 percentEncodedPath，而非解码后的 path，区分编码不同的接口路径。此修复并不意味着之前发生过密钥泄露。
- Gemini 模型列表：最多100页，支持取消，超限提示手动填写模型 ID。
- 主页面 OCR：相册加载和 OCR 开始时锁定操作，取消旧任务并检查请求 ID，避免旧结果覆盖；切换单个语言或开始识别时清理不匹配的旧译文。
- 截图页面：更改原文或方向同时清理文字译文及位置覆盖；进入后台取消请求。多模型页面进入后台也取消请求，修改原文清理旧结果。取消不能保证服务端停止处理或免除费用。
- 普通语音：新增朗读完成/取消回调，释放自身激活的音频会话，防止迟到的朗读回调释放新会话；录音启动过程防重入及取消检查，退出录音仅释放自身激活的录音会话。切换页面停止主页面朗读。连续分段识别空白时停止而非反复监听。
- 服务商及收藏：新配置数量最多50个，名称、地址及模型长度与备份校验一致；新增收藏最多200个，每个模型 ID 最长250字符。已经存在的超限数据不会自动删除，须手动整理。
- 实时字幕：达到单侧约20000字符时停止并提示保存，保留已有内容而不再静默删除开头；最后一段仍可能不完整。

## 验证

`bash Tests/run-linux-smoke.sh` 全部通过；新增4项实际 API 回归检查（Gemini 截断、安全结束、编码路径、分页上限）。`swiftc -frontend -parse LinguaBridge/*.swift`、Info.plist 与 project.pbxproj 语法检查通过。

没有 iOS SDK / Xcode，未验证 SwiftUI/AVFoundation 类型检查、真机录音及后台取消、界面状态、真实 API、IPA 安装。以上 UI/音频修复属于源码层面的修复，不能宣称已经通过真机测试。没有真实 API 调用或费用。建议下一步在 macOS 或已有 GitHub Actions 工作流中构建，优先修复真实编译错误，再测试 iOS 16.3.1 和新版设备。

## 真机回归清单

1. 两张截图快速切换；OCR 时取消或锁屏；修改原文和方向，旧译文应消失。
2. 多模型请求中进入后台；返回不应出现迟到的译文。
3. 朗读自然结束、手动停止、快速重复朗读、朗读后开始录音；其他 App 声音应恢复。
4. 连续听译无语音时应停止；来电/取消权限期间不得自动继续录音。
5. 切换语言后面板不应保留错配内容；连续识别时不应显示上一段译文。
6. 修改编码路径后旧密钥编辑框应清空；原服务商保存前仍保留原配置。
7. 长实时会话达到字幕限制，应明确提示停止，早期字幕仍保留。

---

以下为历史版本说明，若有冲突以 v0.8.1 为准。

# LinguaBridge AI v0.8 — 配置备份与有限断线恢复

基于 v0.7 增量开发，保持原 Bundle ID、iOS 16.0 部署目标、既有双屏设计和功能。

## v0.8 新增

- 设置 → 工具 → 配置备份与恢复：可导出 JSON，包括服务商地址、模型、参数、收藏和六项界面/朗读偏好；可选常用短语。不会读取钥匙串或导出 API Key、翻译历史、音频；文件未加密，服务商名称、地址、模型及短语中人为填写的隐私内容仍会出现在文件里。最多 2 MB。
- 导入先校验版本、地址、模型参数、数量和标识符，再展示待导入配置。确认后合并，不替换现有服务商或自动切换服务商。新配置分配新 UUID，不能继承现有密钥；相同配置只合并模型收藏。可选择恢复部分偏好。常用短语去重合并，最多保留 300 条；已有内容优先。
- 实时页面：默认关闭的网络中断自动重连。仅在已建立会话后出现指定 URLError 网络故障时重连，最多两次，分别等待 2 秒、4 秒；如果重连建立失败即停止。不重试认证/证书/模型错误，不补传断开期间音频；保留原文与译文并标注中断。结束、离开前台或关闭页面时取消等待和连接。原会话约 10 分钟时限不重置，结束时另有最多 5 秒收尾。重连可能产生额外费用。仍是实验功能。
- 实时密钥来源限定为对应的官方 HTTPS 主机、443 端口与兼容认证模式。

## 验证状态

已运行 `bash Tests/run-linux-smoke.sh`，原有 API、实时协议、用量、历史、截图/短语测试以及新增备份/重连策略 15 组断言均通过。`swiftc -frontend -parse LinguaBridge/*.swift` 及 plist、项目文件语法检查通过。Linux 环境不具备 Xcode/iOS SDK，因此未验证 SwiftUI/AVFoundation 类型检查和链接、真实服务端连接、文件选择器、自动重连的真机行为、IPA 安装。本版尚未实现原始音频双语自动识别。已有 GitHub Actions 无签名编译工作流，尚未运行。

下一步建议先在 macOS 或 GitHub Actions 运行实际 iOS 编译，取得编译日志后修复问题；不要将源码语法检查当作成功构建。下面保留历史版本说明，其中旧版限制不代表本版新增功能状态。

---

# LinguaBridge AI v0.7 — 位置截图翻译、短语与系统语音

基于 v0.6 增量开发，保持原 Bundle ID、iOS 16.0 部署目标、无第三方 SDK。

## v0.7 新增

- 截图页面：选择截图后进行本机 OCR，保存每个文字区域的归一化坐标。选择“按原位置翻译（实验）”发送一次结构化文字请求，严格验证译文 ID 后再显示覆盖图，可切换原图并分享 PNG。最多 40 个 OCR 区域，长译文会缩小显示；完整文本单独显示。若编辑 OCR 文本，请使用普通翻译。模型不返回有效 JSON 则不生成覆盖图。图片不上传；只有已确认的文字及行号发送给服务商。覆盖仅限本 App，不在 WhatsApp 上直接覆盖。截图先统一方向并缩放至最长边 1800 像素。
- 常用短语：默认 5 条中意短语，可新增、编辑、搜索、删除、朗读、复制及复用双屏译文；最多 300 条，保存在本机，不需要 API 调用。可将当前双屏内容保存为短语，保存前检查原文和译文方向。
- 设置 → 朗读设置 → 选择朗读声音：按语言选择已安装的系统声音，试听，设置独立保存；不改变 OpenAI / Gemini 实时音频声音。
- 新的蓝色双气泡 App 图标、面板对比度及阴影、小屏幕纵向间距、宽屏间距调整。
- 新增 15 项结构化译文验证和短语逻辑离线检查，纳入原有测试脚本和 GitHub Actions。

## 仍有的限制

本版本未进行 Xcode/iOS SDK 编译、真实 API 测试或 iPhone 安装。截图覆盖图、系统语音选取、界面与 App Intents 尚待真机验证。实时接口仍为实验功能；尚未加入原始音频双语自动识别或实时断线重连。没有生成 IPA。GitHub Actions 工作流是可选的无签名编译流程，必须由用户在自己的仓库启动；产物仍需适当签名或验证 TrollStore 兼容性。

## 测试与编译

Linux/macOS 可运行 `bash Tests/run-linux-smoke.sh`（需要 Swift 与 Python 3）；iOS 源码语法检查 `swiftc -frontend -parse LinguaBridge/*.swift` 不等同于 iOS 编译。Mac 上打开 `LinguaBridge.xcodeproj`，选择 LinguaBridge scheme，设置签名及设备，执行 Build；旧版说明和各功能详细使用说明保留如下。

---

# LinguaBridge AI v0.6 — 局域网模型与语音设置

在 v0.5 工程上增量开发。保持原 Bundle ID `com.linguabridge.ai.interpreter`、iOS 16.0 部署目标、双屏设计和已有功能。

## 本版新增

- 局域网本地 Chat：设置 → 添加 Ollama 或 LM Studio。将示例地址 `http://192.168.1.100:11434/v1` 或 `http://192.168.1.100:1234/v1` 中的 IP 换成实际电脑地址，开启电脑上的 OpenAI 兼容 API 服务，并允许手机在可信局域网访问。模型列表使用 `/models`，翻译使用 `/chat/completions`。支持普通翻译、OCR 文本翻译和多模型对比。需要在电脑预先安装模型；App 不内置模型。
- 本地模式只允许标准私有 IPv4（10/8、172.16/12、192.168/16）；HTTP 不发送密钥，HTTPS 可选填密钥。不要在公共 Wi-Fi 使用 HTTP 或传输敏感信息。不要将未认证的本地 API 暴露至互联网。云端接口仍需 HTTPS 和密钥；拒绝重定向；更改 API 路径也清空编辑框密钥。iOS 首次访问需允许本地网络权限。局域网模式不计入云端 API 费用统计。若服务端强制认证，应使用可信 HTTPS。
- 各服务商可选温度（0–1）和输出 Token 上限（16–32768）。默认不额外传入这些参数；Claude 保留默认 4096 输出上限。各协议分别映射到对应字段。某些模型不兼容可选参数，遇到 API 错误请关闭开关。Responses/Chat 增加不完整或长度截断提示。旧配置缺少可选字段仍可解码。
- 普通口译及连续分段模式新增系统语音处理开关（实验，默认关闭），在录音前开启 AVAudioEngine 语音处理；不保证降噪质量。仅本机识别开关（默认关闭）要求 Apple Speech 本机支持，否则显示错误，不回退到云端。翻译仍由选定的 AI 服务商处理。
- 语音翻译方向校正开关（实验，默认关闭）：对系统识别后的文字运行语言判断，置信度足够时修正翻译方向。仍需选择麦克风识别语言，不能自动识别原始音频中的两种语言，也不能保证修复选错识别语种造成的错误。
- iPad 主界面内容最大宽度 850pt；不等于已完成专用 iPad 布局。

## 本地验证和限制

Linux Swift 6.2.1 / Swift 5 模式：原有 API、实时协议、用量和历史离线测试通过；新增私有 IP 白名单、拒绝 HTTP 密钥、无密钥本地翻译和列表、各接口参数映射、旧服务商配置解码测试通过。Swift 语法检查、Info.plist 和工程配置检查通过。没有实际联网调用或产生费用。

未运行 Xcode/iOS SDK 编译、模拟器或真机；未生成 IPA。局域网连接、真实音频处理、快捷指令、实时 WebSocket 仍须实际验证。未实现双语原始音频自动识别、断线自动重连、跨 App 覆盖译文。之前已有 OpenAI/Gemini 实时功能仍为实验。

## 建议的真机验证顺序

1. Mac 或 GitHub Actions 执行构建；先确认 iOS 16 部署目标及 IPA 签名/安装方式。云端构建工作流位于 `.github/workflows/build-ios.yml`，需自行上传到 GitHub 仓库根目录并运行。不要上传 API Key。
2. 用 iOS 16.3.1 测试启动、设置、历史迁移、中文及意大利语录音、系统权限拒绝/恢复。
3. 用新版 iOS 测试 OpenAI/Gemini 普通及实时接口，测试网络断开、退出前台和来电。
4. 在可信局域网测试本地模型列表、翻译与多模型对比；确认 HTTP 不发送密钥。
5. 测试截图快捷指令、相册 OCR、iPad 竖屏与横屏。记录错误和耗时。

Apple 文档：https://developer.apple.com/documentation/avfaudio/using-voice-processing ；https://developer.apple.com/documentation/bundleresources/information-property-list/nsapptransportsecurity/nsallowslocalnetworking 。

---

## 历史文档（旧版本功能状态以本版说明为准）

# LinguaBridge AI v0.5 — 稳定性、Claude 与历史管理

在 v0.4 工程上增量开发，保持原 Bundle ID `com.linguabridge.ai.interpreter`、iOS 16.0 部署目标、双屏界面、五种主题和已有 API/实时协议。源码实验版，并非已签名或验证的 IPA。

## v0.5 新增

- Claude 原生 Messages API：设置 → AI 服务商 → 添加 Claude 原生服务商（新安装默认预置），填写自己的 Key，获取模型列表或手动输入 Model ID。使用 HTTPS、`x-api-key`、`anthropic-version: 2023-06-01`、`/v1/messages`；支持模型分页，保留文本块，拒绝达到输出上限的截断结果。原生 Claude 不需要 OpenRouter；普通翻译和多模型对比可使用。未新增 Claude 实时语音接口。使用量仍仅为估算，不含缓存费用。
- 历史记录：搜索原文、译文、模型、语言；收藏译文，切换全部/收藏；分享单条或筛选后的记录。删除按 UUID 匹配而不是过滤后的行号。旧记录缺少 starred 字段仍可解码。总记录上限 500，优先保留已收藏的记录；若 500 条均已收藏，新增未收藏记录不保存。清空全部会删除收藏。历史关闭后不新增记录，已有记录仍保留，需手动清空。
- API 密钥保护：编辑 HTTPS 主机、端口或认证协议时，清空编辑框的旧密钥及模型列表，需重新输入。旧密钥在未保存前仍留在钥匙串。仅更换同一服务商的模型无需重新输入。网络错误增加超时、连接、证书、频率限制提示，服务商错误消息会遮盖原样出现的密钥；不自动重试收费请求。
- 主界面翻译等待时可取消请求，丢弃迟到的结果。接到系统录音中断通知时，停止当前听译或实时会话，需用户主动重新开始。此设计避免无意持续上传音频和重复计费。取消请求不保证服务商停止处理或免除费用。
- GitHub Actions 配置在构建前运行离线测试，构建后检查 IPA ZIP 完整性。仍未实际执行云端构建。

## 验证

`bash Tests/run-linux-smoke.sh` 已在 Linux Swift 6.2.1 以 Swift 5 模式成功运行：原有 8 项普通 API 检查和 5 组新增 API/认证检查，15 项实时协议 fixture、8 项用量检查及 8 项历史迁移/搜索/收藏/删除检查。Swift 源码语法解析、Info.plist 与工程配置 plist 语法检查通过。没有真实 API 网络调用或费用。离线测试不验证 iOS SDK 类型、UI、麦克风和实时网络。Mac CI 未运行，IPA 未生成。请优先实际编译并验证真机。

仍未完成：语音自动切换两种语言、跨 App 覆盖译文、实际语音降噪质量验证、断线自动重连、局域网明文 HTTP 本地模型（当前保持 HTTPS 安全限制）、完整 iPad 界面优化。实时语音接口仍为实验功能。

参考 Claude 官方文档：https://platform.claude.com/docs/en/api/messages/create ；https://platform.claude.com/docs/en/api/models/list 。

---

## 历史版本文档（以下旧版本状态与上文不一致时以 v0.5 为准）

# LinguaBridge AI v0.4 — 截图翻译与模型收藏实验版

基于 v0.3 原工程增量修改，保留原 bundle ID、iOS 16.0 部署目标、双屏 UI、五种主题和已有实时接口。仅源码，不是 IPA。

## 新增功能及使用

1. 首页右下更多菜单 → 截图 / WhatsApp 翻译：从相册选择截图，在设备上 OCR（现有识别语言：意大利语、英语、简体中文）；预览原图、编辑识别文字、选择方向、点击翻译，复制或分享译文。图片不会直接发送给 AI。也支持从剪贴板粘贴文字。当前没有跨 App 覆盖译文功能。
2. 快捷指令：编入 AppIntent「导入截图翻译」，接收图片并打开 App。新建快捷指令，添加系统截屏操作，再添加该 App 操作并传入截屏；在系统设置 → 辅助功能 → 触控 → 轻点背面 → 轻点两下，选择此快捷指令。需手动设置并在真机验证，不包含预签名快捷指令。App 内打开截图页并确认发送文字。临时图片受文件保护，读取即删除；未读取图片在下一次访问时检查是否超过十分钟并清理。若快捷指令未显示 App 操作，可以手动从相册导入，或用打开 URL 动作 `linguabridge://screenshot` 进入页面（此 URL 不传入图片）。
3. 自动判断文字方向：使用 Apple NaturalLanguage 本机识别当前两种语言，置信度至少 0.65 时自动切换；不明确或两种语言相同则保留既定方向。适用于手动文字、OCR；不识别双方麦克风语种，不支持混合语言逐句自动切换。设置中可以关闭，截图页可以手动选方向。
4. 常用模型：已保存的服务商编辑页可收藏或取消收藏当前模型，主页底部星标菜单按服务商快速切换。密钥不复制，不改 API 地址，不限制手动输入新模型。收藏按钮即时保存，新服务商需要先保存再收藏。
5. API 用量：设置 → 工具 → API 用量与费用估算。最近 2000 个普通 API 成功 HTTP 响应的用量元数据（含连接测试及多模型请求）；不记录文字、音频或密钥。解析 OpenAI Responses/兼容 Chat/Gemini 原生用量，未提供的 token 标记未知。选择单个模型并手动输入每百万 token 的美元输入/输出价格（支持小数点或逗号），估算有完整元数据的请求。不能代表服务商真实账单，不计入实时音频、缓存折扣、额外费用、失败或取消请求。可清空本地记录。

## 测试与安装状态

- Swift 源码语法检查、Info.plist 与工程配置静态检查通过。
- 8 项普通 HTTP API 模拟测试、15 项实时协议 fixture 测试、8 项用量解析/估算测试通过。可运行 `bash Tests/run-linux-smoke.sh` 复查。没有真实网络 API 请求。
- Linux 环境无 iOS SDK / Xcode。未做 SwiftUI、AppIntents、Vision 类型检查及实际 iOS 构建，未验证真机识别、快捷指令、TrollStore 或真实实时 API。未生成 IPA。
- 截图自动覆盖、后台实时读取其他 App、语音自动切换双方语言暂未实现。普通 App 不可直接在 WhatsApp 上覆盖翻译，故采用系统快捷指令传入截图方案。
- 现有 GitHub Actions 配置可在用户自己的仓库手动触发 macOS 编译并打包无签名 IPA；该工作流尚未运行。安装说明见下面旧版文档。建议先验证编译，再进一步增加功能。

参考：Apple AppIntent / IntentFile 文档 https://developer.apple.com/documentation/appintents/appintent ；背面轻点 https://support.apple.com/en-euro/guide/shortcuts/apd897693606/ios 。

---

## v0.3 / v0.2 历史说明（功能与测试状态以 v0.4 为准）

# LinguaBridge AI v0.3 — 实时音频实验版

基于 v0.2 源码增量修改。iOS 部署目标保持 16.0；没有真实 iPhone 或 Xcode 构建验证。本包不是 IPA。

## v0.3 新功能

- 主界面新增「实时同传」入口，保留原来的蓝色双屏、五种主题和普通口译模式。
- OpenAI 专用 Realtime Translation WebSocket：默认模型 `gpt-realtime-translate`，目标语言使用语言代码，输入字幕使用 `gpt-realtime-whisper`；使用当前保存的官方 OpenAI 服务商密钥。不要将普通文字模型填入实时模型栏。
- Gemini Live WebSocket：手动填写当前账户具有权限的 Live 音频模型 ID（与普通文字模型分开），选择官方 Gemini 服务商密钥，使用输入/输出转写和模型音频。默认不猜测具体 Gemini 模型名称。
- 两种接口都使用真实流式音频协议：OpenAI 24 kHz、Gemini 16 kHz PCM16 单声道输入，24 kHz 输出。字幕持续累加。仅固定翻译方向，切换需先结束会话；Gemini 可能按语音活动分轮输出，并非保证逐字同传。
- 默认字幕模式，实时译音需要耳机；耳机断开时收到下一段音频会停止。设置连接超时、缓冲区上限、10 分钟会话上限、前台退出停止、立即断开和尝试接收末尾译文。结束时末尾音频可能截断。实时翻译与原有历史记录分开，用户主动保存本次字幕才写入历史（且需开启历史记录）。
- 设置新增自定义翻译偏好、系统朗读速度及音调。提示词用于普通文本、对比及 Gemini Live；OpenAI 专用翻译接口不支持自定义提示词。朗读设置不影响云端实时声音。

## 使用实时模式

1. 设置中选择官方 OpenAI 或 Gemini 服务商，填写自己的 API Key 并保存。原有普通模型配置不受影响。
2. 在双屏首页选择中文和意大利语，点「实时同传」。
3. 选择接口、密钥来源、实时模型 ID、翻译方向。需要实时声音时先连接耳机并打开播放。默认不播放声音，但仍会向云服务请求音频输出，可能产生相应费用。
4. 点开始，授权麦克风。看到连接成功状态后说话，观察原文和译文。点结束停止麦克风并尝试获取最后的译文；若需马上停止，点立即断开。每次最多 10 分钟。
5. 如需反向翻译，先停止再切换方向。两种中文书写变体在 OpenAI 语言代码中都映射到 zh，不能保证繁简体区分。

### 隐私与费用

音频会发送到选定的官方云端；使用自己的密钥并遵守服务商条款。Gemini WebSocket 使用官方 API key 查询参数认证；不要分享请求地址、日志或密钥。没有后台自动录音。API 服务可能持续计费，不代表免费。实验版不保证翻译准确性、回声抑制、音频路由或延迟。不要依赖于医疗、法律等高风险用途。

### 验证状态

- Linux `swiftc -frontend -parse LinguaBridge/*.swift`：通过（仅语法）。
- `bash Tests/run-linux-smoke.sh`：原有 8 项 HTTP 模拟用例、新增 15 项实时协议用例通过。无真实 API 调用；没有验证 WebSocket 服务端、音频硬件、SwiftUI/AVFoundation 类型检查或 iOS 构建。
- Info.plist / project.pbxproj：plutil 检查通过。
- `.github/workflows/build-ios.yml` 可手动触发 macOS runner 构建无签名 IPA；本次没有执行。需要在 GitHub 自己的仓库上传并触发，或使用 Mac Xcode 构建签名。无签名 IPA 并非普通 iPhone 可以直接安装的应用；TrollStore 兼容性未验证。
- WhatsApp 整屏实时覆盖、Share Extension、系统级截图快捷指令、自定义云端声音、多设备同传仍未实现。现有相册截图可做 OCR 翻译。

### 接口参考

- https://developers.openai.com/api/docs/guides/realtime-translation
- https://developers.openai.com/api/reference/resources/realtime/translation-client-events
- https://developers.openai.com/api/reference/resources/realtime/translation-server-events
- https://ai.google.dev/api/live

---

## v0.2 历史说明（下文保留，实时功能状态以 v0.3 为准）

# LinguaBridge AI — AI 随身翻译 0.2

原生 SwiftUI 独立原型，默认简体中文 ⇄ 意大利语。目标系统 iOS 16.0+，无第三方库，无应用内收费代码。

## 0.2 新增功能
- 连续分段听译：点击底部“单次口译”切换到连续模式，再按所需语言的麦克风。识别文字停止变化约 1–3 秒后（默认 1.5 秒）结束分段，自动翻译并重新开启录音；每段最多 20 秒。可以随时按同侧麦克风或“停止连续听译”结束，未完成请求可能已产生 API 费用。切到后台会停止监听。
- 连续模式在请求翻译期间暂停录音，可能漏掉此时说的话。此模式暂停自动朗读以减少回声；停止监听后可手动朗读。它不是全双工实时语音翻译，不能自动识别两方说话人或语种。单次口译仍支持自动朗读。识别效果依赖 iOS Speech。
- 多模型对比：主界面右下更多菜单，选择翻译方向，输入原文，选择两个或三个模型，可使用同一服务商的不同 Model ID，或不同服务商。并行发出独立请求，逐条显示译文、请求耗时及错误，可以复制或将译文应用到双屏。每个模型独立收费；原文发送至所选服务商。此页不会自动保存历史。
- 经典蓝、翡翠绿、暮光紫、深空灰、暖阳橙五种主题；设置里可切换。
- 新安装不硬编码 OpenAI 模型 ID；在设置中手动输入或从服务商获取。拒绝 HTTP、带用户凭据或查询串的 Base URL，以及自动 HTTP 重定向，减少密钥转发风险。

## 安装到 iPhone（有 Mac）
1. 解压，使用 Xcode 打开 `LinguaBridge.xcodeproj`（推荐 Xcode 16 或支持手机当前系统的更新版本）。
2. 选中 LinguaBridge target → Signing & Capabilities → 选择自己的 Apple ID / Team。如果 Bundle Identifier 冲突，请改为独有名称。若更新已安装的 0.1，请保持原 bundle ID 和签名身份一致。
3. 连接 iPhone，选择设备，按 Run。手机如要求开启开发者模式，请按系统提示操作。
4. 在设置中编辑 OpenAI（滑杆按钮），输入自己的 API Key，手动填写模型或获取列表，连接测试成功后保存。
5. 免费 Apple ID 的签名有效期通常为 7 天，届时需重新签名；也可使用合规的其他签名方式。

## 没有 Mac：可选 GitHub Actions 编译配置
ZIP 内含 `.github/workflows/build-ios.yml`，可将整个工程（包括隐藏的 `.github` 文件夹）上传至自己的 GitHub 私有仓库。进入 Actions → Build unsigned iOS package → Run workflow。成功后，在该运行页 Artifacts 下载 `LinguaBridge-unsigned-IPA`，解压得到 IPA。
- 工作流尚未实际运行，不能保证编译成功；如失败请查看编译日志。macOS runner 可能产生账户费用。不要将 API Key 写入仓库或工作流。
- 生成的是未签名 IPA，不可直接在普通 iPhone 上安装。需要合法的 iOS 签名或设备支持的安装方式。此项目没有针对 TrollStore 进行真机安装或权限验证。

## 常规使用
- 底部麦克风识别自己的语言，顶部麦克风识别对方语言。单次模式点击开始、再次点击结束录音并翻译。顶部文字默认倒转 180°，右上按钮切换方向。
- 点击面板铅笔可输入文字；语言可分别选择；中间箭头交换两种语言。
- 底部更多菜单支持拍照/相册文字识别（默认识别意大利语、简体中文和英语，按对方语言翻译到自己的语言）。图片本身不发送给模型。
- 支持 OpenAI Responses、OpenAI 兼容 Chat Completions、Gemini 原生 generateContent。DeepSeek、OpenRouter 使用 Chat Completions。自定义 Base URL 必须是可信的 HTTPS API 版本根路径（例如 https://api.openai.com/v1，而不是完整的 /responses）。可以添加多个供应商配置，切换后使用选定的模型。暂不支持 HTTP 局域网模型或原生 Claude Messages 接口。
- 模型列表由服务商返回；不保证所有模型支持当前 API，手动 ID 也须具有账号权限。连接测试会调用 API，可能产生费用。
- API Key 存在本机 Keychain；其他设置和历史存于 UserDefaults，可关闭新历史保存或清除历史。文字发送给选择的 API 服务商；系统语音识别可能使用 Apple 服务。没有自建服务器、广告或订阅代码。

## 测试状态和限制
这是源码原型，不是已签名 IPA，也未经过 Xcode 编译、iOS 模拟器或真机验证。当前环境为 Linux，无 Apple SDK。
- Swift 源文件通过 swiftc -frontend -parse 语法检查；工程配置与 plist 通过 plutil 静态检查。
- API 传输和解析模块通过 8 项离线模拟测试（Responses、Chat、Gemini、模型列表、分页、HTTP 401、拒绝 HTTP、缺失密钥）。测试不调用真实服务，不消耗 API 费用，不包含 iOS Keychain、语音、UI 或实际模型质量测试。可在 Linux 使用 `Tests/run-linux-smoke.sh` 重跑。
- 仍未实现 OpenAI Realtime API / Gemini Live API、后台全屏翻译、视频字幕、直接安装版 IPA。iOS 16.0 为配置目标而非经过实测的最低兼容版本。部分语言识别能力取决于系统及地区。
- 不含其他软件的代码、商标图标或 API Key。

## 真机验收建议
1. 分别用 OpenAI 和 Gemini 连接测试，验证获取列表与自定义 Model ID。
2. 中意两方向分别测试文字、语音、自动朗读，验证顶部倒转及复制。
3. 连续模式进行至少 5 轮停顿分段，检查停止、取消、网络错误、权限拒绝、后台切换。
4. 多模型对比验证两/三个模型、同服务商不同模型、错误显示和采用译文。
5. 检查拍照 OCR、五种主题、历史清除、重启后设置与钥匙串持久化。

## v0.9.6 自审修订

实时同传方向提示、清屏状态、关闭历史后的会话限制、批量历史保存与重试去重、结束/反向连接异常处理。验证结果及剩余限制见 `Tests/review-v096.md`。Linux 离线测试通过；尚未在 Xcode 或真机验证。

### Build 110 Stage 4（增量）
音视频翻译新增速度优先、智能平衡（默认）、准确度优先及保守二次识别。首遍字幕先显示；只有可靠修正及对应译文同时就绪才提交。真实引擎准确性及完整 iOS 编译尚待验证，切换 App 仍暂停。详见 `Tests/review-v0911-build110-stage4.md`。

### Build 110 Stage 5（增量，实验版）
加强外部文件私有复制与验证，WhatsApp 语音可保存到“文件”后导入；系统不能读取的 Opus/OGG 仍需转换。新增视频内嵌字幕 MP4 实验性导出（30分钟/600条、最高1080p级别、30fps），支持原文、译文、双语。未正式编译或真机验证；直接分享扩展、独立解码、PiP 和跨应用翻译待开发。详见 `Tests/review-v0911-build110-stage5.md`。

# Build 110 Stage 6A

Independent Apple Translation selection for audio/video batch processing and region/full/shortcut screenshots; see [incremental review](Tests/review-build110-stage6a.md). This is not a real-time screen or media translation implementation. No additional video decoder or iOS build.

# Build 110 Stage 6B

Foreground region OCR experiment and bounded subtitle scheduling; cross-app capture and PiP not implemented. See [Stage 6B review](Tests/review-build110-stage6b.md).

## Build 110 Stage 6C

ReplayKit region OCR capture diagnostic prototype; see [Stage 6C review](Tests/review-build110-stage6c.md) for signing requirements, test evidence, privacy and outstanding on-device gates. No background translation or PiP yet.

## Build 110 Stage 6D

Foreground broadcast OCR translation diagnostic, separate engine selection (Apple offline by default), explicit cloud consent, distinct-frame stability, bounded cache and cancellation. Background translation and cross-app subtitle overlay are NOT implemented. See [Stage 6D review](Tests/review-build110-stage6d.md).

### Build 110 Stage 6E — 独立原生字幕浮窗实验
在跨应用区域 OCR 页面新增原生 PiP 演示入口，只播放固定演示字幕，不执行实际录屏或后台翻译。系统广播和 PiP 实验分开运行；标记 LBPIP6E 命中时丢弃整个 OCR 帧，仅作为有限的反馈防护。前台采集轮询随场景状态切换。参见 `Tests/review-build110-stage6e.md` 和 `Tests/build110-stage6e-test.log`。未执行 Xcode 编译、签名和真机 PiP 测试。真实跨应用实时翻译、悬浮译文仍待验证和开发。

### Build 110 Stage 6F
在 Stage 6E 基础上加入真实译文的一次性原生字幕浮窗交接：当前原文匹配、采集帧不超过 4 秒、显式停止采集和翻译后显示、单条前台预览有效期 20 秒（不是视频长度限制）。保留独立演示模式；录屏和真实浮窗不并行，尚未验证跨应用连续后台翻译。详见 `Tests/review-build110-stage6f.md`。

### Build 110 Stage 7A — foreground video audio translation experiment

From 音视频翻译 → 视频翻译 → 边播放边翻译（实验版）. This is separate from the batch media translation, screen OCR, and PiP experiments. Select a local video through Files. Apple-native AVPlayerLayer displays original video and audio; a rolling 12-second window uses AVAssetExportSession (M4A), Apple file speech recognition and a selected text translation engine. Start with one translated window and prepare the following window during playback. The player is gated at each window end and may buffer/reseek between windows. Subtitles use source playback timestamps and are cleared at boundaries and cancellation. The live window timeline does not use the batch two-hour limit; existing batch/export limits remain unchanged. Apple offline translation and device-only speech recognition are default; cloud text translation requires explicit opt-in. Unsupported media and failures are explicit; after confirmation one failed window may play without subtitles. No added third-party decoder, no background/cross-app sound capture, no GitHub upload, no Xcode build. Current experiment supports single-audio-track native-decodable files only. Native playback gating, extraction, speech quality, subtitle alignment and power consumption require Xcode/device tests. See Tests/review-build110-stage7a.md.

### Build 110 Stage 7B — video audio rolling recognition improvements

12-second playback windows now use up to 1.5 seconds of recognition context on each side (maximum 15 seconds of extracted audio). Word midpoint ownership is quantized to source milliseconds and clipped to the playback window. This reduces boundary clipping and duplicate ownership for stable recognition timestamps, but cannot eliminate recognition jitter. Near-digital-zero decoded PCM across the entire padded excerpt can bypass speech recognition; music, ambient noise, uncertain recognition and decoder failures are not assumed to be silence. The per-run in-memory translation cache is bounded by 128 entries and 128,000 UTF-8 bytes of key/value content. Supported cloud language-model providers receive adjacent previous-cue context within 3 seconds; Apple translates each cue independently. An exact adjacent playback boundary can skip a redundant seek; buffering at the boundary remains possible. Existing duration limits for separate batch/export paths, consent rules and foreground-only playback remain unchanged. See `Tests/review-build110-stage7b.md`; Apple SDK build and real-device validation are still required.

### Build 110 Stage 7C — standalone foreground audio playback translation

From 音视频翻译 → 音频翻译 → 边播放边翻译（实验版）. Select a local audio file, including supported WhatsApp voice notes saved into Files. Audio and video have independent playback jobs, input track validation, source/target language preferences, text translation engine preferences, device speech settings and session consent. Existing video preference keys are preserved. Both use the same rolling recognition/translation pipeline, bounded cache and native playback gate from Stage 7B; the audio UI has original/translated/bilingual text and no video surface. No new decoder, no system audio recording or microphone capture, no background playback translation, no fixed total live duration limit. Native single-audio-track assets only; unsupported codecs or assets with a video track may be rejected. Interruptions and audio output route loss pause a running session and require manual continuation. Changing translation/speech settings invalidates a prior uncaptioned-window permission. Batch processing and region OCR remain separate. See Tests/review-build110-stage7c.md. Real Apple SDK and device verification remain required.

### Build 110 Stage 7D — standalone audio transcript and save protection

Audio mode now shows the latest six completed cues below the live caption; all collected cues are available in explicit history saves and bilingual timestamped TXT exports. Only cues whose end timestamp has been reached by the observed playback clock are collected. Exact same cue/time/language/engine replays are deduplicated; differing recognition or translation on replay may be retained, and records are in listening order, not a normalized subtitle track. No automatic persistence. Audio transcript collection is bounded (2,000 records / conservative 192,000 UTF-8 payload estimate, whichever comes first), with an early warning and explicit stop-collection warning; playback duration is not capped. Save and clear to collect additional records. Unsaved changes prompt before replacing the file or exiting; saved history uses a stable ID and successful TXT export acknowledges only the matching snapshot revision. The native playback transition keeps the intended seek position during asynchronous preparation/seek; audio and video modes and their preferences remain independent. Native Apple SDK/device behavior, exact subtitle timing, file-exporter and SwiftUI modal interactions remain unverified. See Tests/review-build110-stage7d.md.

### Build 110 Stage 8A — ReplayKit capture stability and fail-closed PiP checks

The existing region-capture extension now carries bounded evidence of two distinct, adjacent matching OCR frames (normalized text, increasing callback and sample presentation times, at most two seconds apart). A skipped mailbox read need not force an unnecessary extra frame before foreground translation. Duplicate sample presentation timestamps are ignored; backward or invalid timestamps, non-running states and slow OCR reset the tracker. Snapshot freshness uses callback time instead of OCR completion; results taking more than four seconds are discarded. The foreground consumer resets continuity across gaps, remains compatible with legacy snapshots, and retains existing request/cache/consent guards. Capture diagnostics distinguish waiting, stale, paused, wrong orientation and unavailable frames. PiP preparation checks actual configuration absence rather than treating decode/read failure as stopped; stop reports uncertain cleanup instead of claiming success. No background translation, concurrent capture/PiP, new network path, new permission or third-party media decoder has been enabled. Native Apple SDK/device behavior remains unverified. See Tests/review-build110-stage8a.md and Tests/build110-stage8a-test.log.

### Build 110 Stage 8B — synthetic coexistence diagnostic

A new explicitly started diagnostic-only system broadcast can run alongside the existing native PiP demo. The extension sends only fresh video-callback/lifecycle status via the App Group (no pixels read by Vision, no OCR text, audio or network); the PiP attempts to render a status and elapsed refresh clock. Old configuration or non-diagnostic configuration invalidates the probe. Ordinary capture and real-caption PiP remain mutually exclusive. This is a device-test harness, not implemented background OCR translation. See `Tests/review-build110-stage8b.md` and `Tests/device-checklist-build110-stage8b.md`. No Apple SDK build or iPhone validation has been performed.

### Build 110 Stage 8C (foreground real-caption relay)

Host-only caption relay adds generation/source matching, wall-clock and uptime freshness, duplicate-poll lease protection, best-effort exact-output feedback filtering and preflight checks before translation dispatch. Cloud consent is tied to capture session and selected engine. Existing one-shot real-caption PiP still requires capture shutdown and foreground; synthetic coexistence diagnostic remains isolated. Background real-caption streaming remains unfinished and needs native-device verification. See `Tests/review-build110-stage8c.md` and `Tests/build110-stage8c-test.log`.

### Build 110 Stage 8D (caption lease hardening)

The host caption relay retains a single in-memory last-accepted frame record even when the displayed caption is cleared. Within the same session and translation generation, an older or previously cleared frame cannot be republished, and a conflicting translation for the same frame is rejected. Monotonic expiry is now based on the remaining portion of the original four-second frame freshness window at acceptance, not a new four-second window. A fresh newer frame or full session reset permits recovery. No change to ReplayKit, permissions, native PiP restrictions, translation providers or build number. See `Tests/review-build110-stage8d.md` and `Tests/build110-stage8d-test.log`.

### Build 110 Stage 8E (synthetic capture/PiP lifecycle)

A diagnostic-only monotonic watchdog now requires a first video callback inside the original two-minute arming window. Each distinct fresh video callback renews a 12-second lease measured from frame age; repeated mailbox reads, lifecycle-only heartbeats and paused states do not extend it. A stopped event, replaced/revoked configuration, clock rollback, conflicting/reordered snapshot, or expired lease terminates the probe. No cumulative diagnostic runtime cap is introduced while callbacks continue. The host checks independently of renderer readiness and playback pause; cleanup is still subject to OS scheduling. A closed native preview refuses late attachment. This is not a real background OCR/translation bridge. See `Tests/review-build110-stage8e.md` and `Tests/device-checklist-build110-stage8e.md`.

### Build 110 Stage 8F (bounded real-caption consumer contract)

An isolated, foreground-only consumer now accepts the latest validated host caption for exactly one capture session and translation generation. It forwards only bounded translated text, never the OCR source, retains no queue or disk transcript, and cannot renew a frame's original monotonic deadline. Clearing, expiry and rejected oversized frames cannot be reversed by polling a previously seen frame; backgrounding, authorization loss, changed identity or backward clocks permanently end the consumer. This portable contract is not wired to native PiP, ReplayKit or a background service; existing one-shot and synthetic modes remain unchanged. See `Tests/review-build110-stage8f.md` and `Tests/build110-stage8f-test.log`.

### Build 110 Stage 8G (owned foreground caption display)

The existing foreground region-translation diagnostic now renders via the Stage 8F bounded consumer, with a unique per-start renderer owner. The existing translation-enable action authorizes this foreground display; no additional translation provider, recording permission, or native PiP mode is enabled. Both ordinary mailbox polling and accepted translation completion refresh the adapter, including when the relay clears. Stop, scene inactivity, configuration failure and view disappearance invalidate its owner and clear text. Stale owner updates and closes cannot affect a newer owner. The foreground diagnostic displays at most 120 Swift characters (and rejects input over 2048 UTF-8 bytes); the original relay and separate one-shot native caption handoff remain unchanged. The display is polled at the existing 300 ms cadence; a stalled main thread may delay visible clearing. Native PiP with ongoing real OCR remains unimplemented. See `Tests/review-build110-stage8g.md`.

### Build 110 Stage 8H — bounded feedback suppression and native display hygiene

The host caption relay retains up to eight distinct accepted translation outputs in memory and rejects exact normalized matches against full or displayed/truncated variants (including missing ellipsis or three dots). Clearing a caption preserves the bounded feedback set; explicit reset discards it. A different session/generation cannot mutate the live relay until its owner resets it. The native experimental PiP surface repeats the overlay marker at opposite edges and removes its last image on display-layer failure. This does not reliably identify arbitrary cropped or misrecognized overlays, and exact matching can suppress legitimate text. Real capture and real PiP remain mutually exclusive; the synthetic coexistence diagnostic remains unchanged. No extra decoder, permission, API traffic, GitHub upload or Apple SDK build. See `Tests/review-build110-stage8h.md` and `Tests/build110-stage8h-test.log` for validation and limits.

### Build 110 Stage 8I — revocable native caption authorization

The existing one-shot real-caption preview now uses a separate pending/authorized/revoked renderer contract. Explicit preparation authorizes only the remaining original 20-second foreground lifetime; capture restart, loss of foreground, invalid/backwards monotonic time and expiry irreversibly revoke it. Native rendering, start and start callback all consult this contract. The experimental renderer closes on audio interruption or media-services reset rather than auto-resuming; cleanup is idempotent and removes model-owned caption data. Synthetic probe behavior is still distinct; real simultaneous capture and PiP remain disabled. Apple SDK type-check and actual device behavior are unverified. See `Tests/review-build110-stage8i.md`.

### Build 110 Stage 8J — capture lifecycle and owned cleanup

The foreground host now monitors a 120-second start window and a 12-second distinct callback lease. Fresh running callbacks allow indefinitely long sessions; stale or paused capture cancels translation and pending cloud consent. Returning from host suspension can restore monitoring with a newer fresh running callback, but not translation authorization. Stopped, replaced, expired or clock-invalid sessions are terminal; normal cleanup only removes matching configuration. Explicit orphan cleanup is available when the system reports no capture. ReplayKit validates configuration before and after OCR and on pause/resume, with idempotent terminal cleanup. No real concurrent PiP/OCR or background translation is enabled. See `Tests/review-build110-stage8j.md`.

### Build 110 Stage 8K — isolated capture mailboxes and restart fencing

Each armed UUID has its own host-created mailbox directory. Revocation removes configuration before deleting capture artifacts; a racing old writer cannot recreate the directory or overwrite the next session. An atomic exclusive directory claim prevents a second ReplayKit instance from reusing an armed configuration, including a restart after a crash. Stop in Control Center and explicitly prepare a fresh session to recover. Old shared mailbox files are ignored and cleaned on arm/stop. The foreground-only translation and diagnostic-only concurrent PiP policies are unchanged. See `Tests/review-build110-stage8k.md` for limits and device-readiness cases.

### Build 110 Stage 8R — Apple translation and file speech terminal recovery

Single Apple offline translations now have a 90-second monotonic deadline, ID-scoped cancellation, and late-result rejection. Explicit language pack downloads are not subject to this deadline; native availability checks remain as before. File speech recognition retains its existing 90-second per-excerpt timeout and now arbitrates competing terminal callbacks, errors and timeouts with a single-result gate. No automatic provider fallback, retry or new playback duration limit. See `Tests/review-build110-stage8r.md` for test evidence and native limitations.

### Build 110 · Stage 8S review

Shared bounded Apple language-pack status checks, frozen batch resume plan, same-job cancellation drain, and private recognition scratch leases. See `Tests/review-build110-stage8s.md` and `Tests/build110-stage8s-test.log`. Native SDK and device verification remain pending.

### Build 110 · Stage 8T review

Process-wide token-owned media worker arbitration for batch/live media import and translation, plus burned subtitle export; cancellation waits for Swift worker exit before permitting replacement. Early recognition and per-window subtitle payload limits, without limiting total live playback duration or silently dropping subtitles. Native service termination and real memory use remain unverified. See `Tests/review-build110-stage8t.md` and `Tests/build110-stage8t-test.log`.

### Build 110 · Stage 8U review

Shared audio/media ownership for ordinary microphone recording, text-to-speech, cloud realtime interpretation and experimental native PiP, including owner-checked deactivation and refusal of conflicting starts. Existing media gate retained; text-only translation unaffected. Controller platform-mock tests and 8R–8T portable regressions passed; no Apple SDK compile or native device test. See `Tests/review-build110-stage8u.md` and `Tests/build110-stage8u-test.log` for details and limitations.

### Build 110 · Stage 8V
- Media-services reset protection for ordinary speech, realtime interpretation and live file playback; manual restart, preserve partial text/captions/checkpoint, invalidate previous callbacks.
- Explicit SSE task cancellation on exit and preflight/post-accounting cancellation checks. Interrupted HTTP transport warns of possible billing. Existing bounded retries unchanged.
- Four targeted portable smoke suites passed; 25 production Swift syntax checks and six shell syntax checks. No Xcode build, no GitHub push. See `Tests/review-build110-stage8v.md` and `Tests/build110-stage8v-test.log` for limitations and next-stage work.

### Build 110 · Stage 8W

Region OCR configuration snapshots now bind the selected provider, credential and terminology to the authorized run, with stale-configuration rejection at confirmation/request boundaries. Regional cancellation drains Swift worker handles before replacement within the view. Foreground region video also rejects superseded requests before dispatch. No automatic provider fallback or new network retry policy. See `Tests/review-build110-stage8w.md` and `Tests/build110-stage8w-test.log`. Five targeted portable suites passed; native SDK build, full historical regression and device tests remain pending.

### Build 110 · Stage 8X

Regional OCR main-app process ownership now uses the existing media gate with independently released child request tokens. File-open cancellation drains before replacement; foreground loss cancels pending open. Broadcast foreground translation and video-region OCR cannot overlap with another participating media worker while an old child drains. See `Tests/review-build110-stage8x.md` and `Tests/build110-stage8x-test.log`. Four portable suites and production syntax checks passed; no Apple SDK build or device tests. Native cross-process and PiP teardown remain unverified. No new playback-duration cap or decoder.

### Build 110 · Stage 9A

Host-side recent overlay fingerprints now handle Chinese/Japanese line wrapping, retain word boundaries and punctuation, precompute bounded full/clipped display keys, and expire after 15 monotonic seconds. No disk fingerprints or third-party source added. This is foreground feedback prevention, not continuous cross-app PiP translation. See `Tests/review-build110-stage9a.md` and `Tests/build110-stage9a-test.log`.

### Build 110 · Stage 9B
Bounded regular-file IPC reads and ordered terminal publication. See [Stage 9B review](Tests/review-build110-stage9b.md). Actual cross-app continuous captions and native verification remain pending.

### Build 110 · Stage 9C
Session-scoped SHA-256 digest lease for the actual foreground caption, with renderer-owner revocation, monotonic expiry and capture-side exact match suppression. No new clear-text caption file or concurrent real PiP authorization. See [Stage 9C review](Tests/review-build110-stage9c.md) and [test log](Tests/build110-stage9c-test.log). Native CryptoKit/device behavior still unverified.

### Build 110 · Stage 9D
Opt-in foreground continuous native PiP experiment reuses the already translated OCR caption via session/generation/freshness and shared digest readback; dedicated renderer child preserves media ownership until native retirement. No background authorization or second translation request. See [Stage 9D review](Tests/review-build110-stage9d.md) and [test log](Tests/build110-stage9d-test.log). Apple SDK/device behavior remains unverified.

### Stage 9O — 渲染边界 cue 身份检查
在完整 Stage 9N 上继续：采用 R4 的实际显示身份检查思路，参考 AndroidX Media3 字幕清理原则；原生浮窗在最终提交前重新校验 cue/run/owner/generation，保持单 raster 缓存。见 `Tests/review-build110-stage9o.md` 和 `Tests/build110-stage9o-test.log`。未进行 iOS SDK 编译、真机验证或 GitHub 上传。

### Stage 9P — 过期 OCR 请求取消与视频字幕身份隔离
参考 RxSwift switchLatest 和 Swift Async Algorithms 的设计，独立实现跨应用及 App 内视频 OCR 的旧任务取消；不提前释放工作槽、不缓存撤销译文、不引入第三方依赖或新增固定等待。已发送请求可能计费。见 `Tests/review-build110-stage9p.md` 和 `Tests/build110-stage9p-test.log`。未进行 iOS SDK 编译、真机验证或 GitHub 上传。

### Stage 9Q — 视频实际帧去重与新鲜度保护
在 9P 完整源码基础上，参考 Subtitle Edit 和 Swift Async Algorithms 的连续去重设计：仅用实际解码时间戳判重，不将同一画面重复计入两帧确认；暂停、时间跳跃及过期帧清除旧字幕，翻译提交前复查帧新鲜度。无新增播放器或依赖。见 `Tests/review-build110-stage9q.md` 和 `Tests/build110-stage9q-test.log`。未进行 iOS SDK 编译、真机验证或 GitHub 上传。

### Stage 9R — 视频取帧与 OCR 有界恢复
基于 9Q，参考 AndroidX Media3 错误分类与重试策略：仅对明确的本地临时错误重试，最多三次（0.45、0.9、1.8 秒），清除过期字幕并保留旧任务退出保护；两个有效不同帧确认恢复。不自动重试收费 API、不改变视频时长限制。见 `Tests/review-build110-stage9r.md` 和 `Tests/build110-stage9r-test.log`。未进行 iOS SDK 编译、真机验证或 GitHub 上传。

### Stage 9S — 本地原生操作超时监测
基于 9R，参考 Swift 协作式取消与 AVFoundation 取消机制，增加独立前台监测和单次操作 10 秒截止时间；过期字幕及时撤销，原生任务实际退出前不提前释放工作槽。无新增播放总时长限制、收费 API 重试或第三方依赖。详见 `Tests/review-build110-stage9s.md`、`Tests/build110-stage9s-test.log`。未进行 iOS SDK 编译、真机验证或 GitHub 上传。

### Stage 9T
基于 9S，参考 Media3 生命周期和 Apple 低内存通知、文件选择器取消机制。每次 OCR 独立创建取帧器；停止清理引用但不提前释放在途任务所有权；低内存时关闭视频、撤销选择并清空字幕，须重新选择视频。普通前后台切换保留播放器及位置，需手动恢复识别。详见 `Tests/review-build110-stage9t.md`、`Tests/build110-stage9t-test.log`。未进行 iOS SDK 编译、真机验证或 GitHub 上传。

### Stage 9U — 真实区域 OCR + 状态浮窗并行诊断
新增独立诊断入口：扩展执行所选区域真实 Vision OCR，但不读取识别结果，只通过 App Group 发布完成状态；浮窗不显示原文或译文，也不调用 API。原无 OCR 诊断保留。仅通过新的完成标识续期，防止普通帧心跳误报。跨 App 后台连续翻译仍未完成，需真机验证。详见 `Tests/review-build110-stage9u.md`。

### Stage 9V — 固定意大利语测试句 → 中文浮窗
基于 9U，借鉴 screen-translator 与 AFM Screen Translator 的扩展/主 App 分离架构，独立增加固定词表真机测试。系统广播授权后，扩展仅匹配完整测试句 `Buongiorno`、`Grazie mille`、`Il treno è in arrivo`；两次有效不同帧才发布枚举编号。浮窗显示预设中文，不是通用翻译，不访问网络。状态过期、变化时请求清除旧图，提交前重新检查。详见 `Tests/review-build110-stage9v.md`。任意文字的后台翻译、Apple 翻译接入与系统后台运行仍待真机验证，不增加第三方依赖。

### Stage 9W — Apple 动态离线字幕浮窗（独立实验）
- 基于 9V 完整源码新增 iOS 26+ 已安装语言包直接翻译入口：意大利语 → 简体中文，任意符合筛选的稳定原文，不再局限于三个预设句。
- 原文仅存于本机最新值邮箱；译文仅内存。两帧确认、单原生工作槽、过期取消、反馈保护、超时/低内存退出；不调用收费 API，不增加视频总时长限制。
- 不保证后台调度，未进行 Xcode/iPhone 验证；iOS 18 原部署目标和旧前台 Apple 翻译保留。详情及设备检查见 `Tests/review-build110-stage9w.md`，测试日志见 `Tests/build110-stage9w-test.log`。

### Stage 9X — Apple 动态字幕浮窗多语言与语言包检查
基于 9W，新增六种拉丁文字原文与简体/繁体中文的 12 种候选组合；开启前使用系统接口检查指定语言包，提供前台下载入口。会话锁定语言组合，旧检查结果不可授权新会话；原有离线接口、字幕保护和无云端回退保持。实际系统支持、后台运行和翻译质量仍待真机验证。详见 `Tests/review-build110-stage9x.md` 与 `Tests/build110-stage9x-test.log`。

### Stage 9Y — 动态字幕浮窗云端引擎（明确授权实验）
基于 9X 完整工程；复用已有 HTTPS 文本翻译服务（OpenAI Responses/Chat、Gemini、DeepSeek/兼容 Chat 等）。本次云端授权锁定会话、语言、服务、模型、密钥及术语偏好；采集扩展仅收到模式标志和区域 OCR 数据，不含 API Key 或服务端点。仅在系统确认浮窗播放、配置与当前字幕有效时提交请求；逐段与返回后检查授权，旧请求退出前不释放工作槽。不自动切换引擎或应用层重试。Apple 离线路径保留 iOS 26+ 检查，云端入口不依赖该 Apple API；旧系统实际兼容性及后台执行仍待 SDK 编译、签名与真机测试。详见 `Tests/review-build110-stage9y.md`。

### Stage 9Z — 动态字幕浮窗缓存及云端任务限速
基于 9Y 完整源码，参考公开屏幕翻译项目的 LRU 思路，独立实现同一授权、连续采集内的精确原文缓存（64 条、绝对 5 分钟，仅内存），每次复用重新绑定当前字幕身份。暂停播放、会话关闭及观察到采集段变化时清理；系统挂起可能延迟实际清理。新云端翻译任务启动间隔至少 1 秒，缓存命中与 Apple 离线不额外限速，不自动重试或切换。不是 HTTP 请求数或费用上限。详见 `Tests/review-build110-stage9z.md`、`Tests/build110-stage9z-test.log`。未进行 iOS SDK 编译、真实 API 请求、真机验证或 GitHub 上传。

### Stage 10A — 实时视频声音翻译字幕记录与 SRT 导出
基于 9Z 完整工程；参考 Subtitle Edit 的时间轴字幕和纯文本导出分离设计。实时视频声音翻译补齐已播放字幕记录、历史、双语 TXT、未保存确认及 SRT（原文/译文/双语）导出。SRT 按源视频时间排序，拒绝重叠、混合语言与冲突重播，不标记完整记录已保存；TXT 保留播放顺序及元数据。沿用记录容量保护，不新增播放总时长限制。见 `Tests/review-build110-stage10a.md`、`Tests/build110-stage10a-test.log`。未进行 iOS SDK 编译、真实 API 调用、真机验证或 GitHub 上传；核心功能综合审核未完成。

### Stage 10B — 指定语种同传短语音自动补救
基于 10A 完整工程；参考 WebRTC VAD 环形缓冲及 Silero VAD 静音确认设计。保留常规 60 ms 语音门限，两个连续完整 20 ms 有效窗口后若有至少 300 ms 静音且原始 PCM 仍在预缓冲中，允许自动提交一次；不扩大单次点击或离散窗口触发条件。保留手动停止补救及旧分段上限。仅影响指定语种转写路径，不代表所有翻译引擎或意大利语准确率已验证。见 `Tests/review-build110-stage10b.md`、`Tests/build110-stage10b-test.log`。未进行 iOS SDK 编译、真实 API 调用、真机验证或 GitHub 上传。

### Stage 10C — 自动双向同传语种判断
基于 10B 完整工程；参考 Google CLD3 可靠性和文字体系设计及 Apple NLLanguageRecognizer 候选概率接口，独立实现可测试的判断策略。加强中意语种隔离、异文字体系和相互矛盾候选的拦截；六个常用意大利语短答仅在系统候选支持时有限放宽。保留不确定原文供核对，不自动提交翻译。见 `Tests/review-build110-stage10c.md`、`Tests/build110-stage10c-test.log`。未进行 iOS SDK 编译、实际语言识别、API 调用、真机验证或 GitHub 上传。

### Stage 10D — 相邻同方向同传上下文
基于 10C；同方向、相邻且音频提交间隔不超过 30 秒的完整成功原文/译文才可作为上下文；限制体积并隔离失效、错误、换向。详见 `Tests/review-build110-stage10d.md` 与测试日志。未进行 iOS SDK 编译、实际 API 调用或真机验证。

### Stage 10E — 中意同传数字信息核对
在恢复的 10D 完整源码上继续；参考 Translate Toolkit 的数字一致性检查，独立增加本地明确欧元金额、单个标注电话、数字日期的双向核对。可疑译文保留并标记、不进入下一段上下文；相关固定语种段只显示最终译文，不增加 API 请求。不能验证口述数字、漏项、地址、姓名或原始语音准确率。见 `Tests/review-build110-stage10e.md` 和 `Tests/build110-stage10e-test.log`。未进行 Xcode/iOS SDK 编译、真机验证、真实 API 调用或 GitHub 上传。

### Stage 10F — 口述短金额、项目数量、门牌及证件编号核对
基于 10E 完整源码；参考 ICU 数字文字规则、Translate Toolkit QA 与 libpostal 地址字段拆分设计，独立增加中意双向明确欧元 0–99 整数词、完整简单金额列表数量、明确门牌及同类标注证件编号核对。可疑译文保留、标记、隔离上下文，不增加 API 请求。复杂口述数字、完全缺失金额、街名与人名音译、证件真实性不在核对范围。详见 `Tests/review-build110-stage10f.md` 与 `Tests/build110-stage10f-test.log`。未进行 Xcode/iOS SDK 编译、真实 API、真机验证或 GitHub 上传。

### Stage 10G — 复杂金额、计量、时间与限定肯否句核对
基于 10F 完整源码；参考 ICU/CLDR 数字规则及 WMT 翻译质量测试分类。增加明确欧元整数词（至 99,999，限支持的规范表达）、显式欧元与欧分组合、单个数字计量词组的等值单位换算、数字时刻及五类完整肯否短句核对。可疑候选保留并标记、隔离上下文，无新增 API 请求。复杂口述小数、通用否定句、人名街名音译等仍待完善；不改变原生实时音频翻译路径。详见 `Tests/review-build110-stage10g.md` 与 `Tests/build110-stage10g-test.log`。未进行 Xcode/iOS SDK 编译、真实 API、真机验证或 GitHub 上传。

### Stage 10H — 口述小数与会话术语
专业场景词表及自定义术语优先级、固定语种会话设置快照、有限中意口述小数核对。详见 `Tests/review-build110-stage10h.md`。

### Stage 10I — 双段有界上下文与口语保真提示
基于 10H 完整工程；参考 SimulStreaming 的有限历史和 SimulEval 的增量评估思路，最多保留两段相邻同方向的已接受原文/译文，30 秒窗口、4 KiB 原始 UTF-8 总预算，异常断链，历史与当前原文分开编码。指定语种转写后的 LLM 文本翻译增加不完整句、重复、自我纠正及歧义保真提示。不新增 API 请求、固定等待或依赖，但可能增加输入 Token 和响应时间；不代表真实翻译质量或延迟已经改善。详见 `Tests/review-build110-stage10i.md` 及测试日志。未进行 Xcode/iOS SDK 编译、真实 API、真机验证或 GitHub 上传。

### Stage 10J — 明确数值遗漏提示
基于恢复的 10I 完整工程；参考 Translate Toolkit 数字一致性检查，独立增加中意双向（方向性检测）的有限遗漏提示：明确金额、电话、日期、门牌、证件号及时间被译成同类空标签时提示核对、保留原文与候选、隔离上下文，不增加 API 请求。不能检测所有遗漏、隐含表达或真实语音识别错误。见 `Tests/review-build110-stage10j.md`、`Tests/build110-stage10j-test.log`。未正式 Xcode 编译、真实 API、真机验证或 GitHub 上传。

### Stage 10K — 专名保真与上下文隔离
基于 10J 完整工程；参考 Translate Toolkit 专名保留及 UOC 邮寄地址指南，独立增加明确标注的人名、城市及简单意大利街道拉丁字母拼写核对，限定同类字段变化或空标签遗漏提示。保留候选与原文、隔离疑似错误上下文（受现有语种及密钥保护规则约束），不增加 API 请求。口语 LLM 提示强化地址拼写保留和按当前语境选择术语；不验证中文音译、复杂地址、身份真实性或实际识别准确率。详见 `Tests/review-build110-stage10k.md` 与测试日志。未进行 Xcode/iOS SDK 编译、真实 API、真机验证或 GitHub 上传。

### Stage 10L — 时态、条件、肯否与确定性保真
基于 10K 完整源码；参考 WMT 对照测试及否定语义研究，独立增加十组完整明确短句的中意双向语义对照检查，保留疑似候选、隔离上下文；口语提示强化时态、否定范围、义务与禁止区别、条件及不确定性。不新增 API 请求或依赖，不代表通用语法检测或真实准确率改善。详见 `Tests/review-build110-stage10l.md` 及测试日志。未进行 Xcode/iOS SDK 编译、真实 API、真机验证或 GitHub 上传。

### Stage 11A — 动态字幕浮窗单图像缓存与撤销清理
基于 10L 完整工程；参考 UIPiPDemo 的公共 PiP 渲染架构及 Apple 队列背压、图像清理接口，独立为 Apple 动态离线和明确授权云端浮窗加入单图像缓存。按完整字幕身份复用不可变像素，仍逐次创建带时间戳的新样本、校验授权和字幕身份；字幕变化、暂停、关闭、授权失效时撤销旧画面并清理相应缓存。不增加请求、时长限制或依赖。20,000 次稳定字幕模拟刷新只构建一次缓存图像，不等于实测耗电或内存下降。详见 `Tests/review-build110-stage11a.md`、测试日志及 `Tests/device-checklist-build110-stage11a.md`。未进行 iOS SDK 编译、真实 API、Apple 原生翻译、真机验证或 GitHub 上传。

### Stage 11B — 前台视频区域 OCR 播放中断隔离
基于 11A 完整工程；参考 Apple AVPlayer `timeControlStatus` 的 KVO 播放/缓冲状态以及公开播放器观察方案，独立加入线程安全的播放代际令牌。暂停、缓冲及恢复后，旧取帧、OCR 证据和译文不再通过当前代际校验；原有串行所有权、超时、永久错误停止与两次新帧确认保持不变。保留 AVAssetImageGenerator 及其旋转和 1920 像素上限，不引入播放器或第三方库。不新增翻译请求、播放时长限制或后台能力；实际清屏时序仍依赖系统通知及主线程调度。详见 `Tests/review-build110-stage11b.md`、测试日志及真机检查清单。未进行 iOS SDK 编译、真实 API、Apple 原生翻译、真机验证或 GitHub 上传。

### Stage 11C — Apple 离线语言包真实状态与准备任务限流
基于 11B 完整工程；参考 Apple Translation 官方接口及 SwiftUITranslation 公共示例，独立修复准备接口在下载未完成时返回而被误报为已安装的问题。准备任务与翻译共用两个系统调用名额；取消后等待实际退出；准备后、界面翻译前独立检查语言包，不复用旧探测。无自动云端回退或新增依赖；额外状态探测可能增加延迟，系统状态仍可能在检查后变化。详见 `Tests/review-build110-stage11c.md`、测试日志及真机清单。未进行 iOS SDK 编译、真实 Apple 语言包/API、真机验证或 GitHub 上传。

### Stage 11D — 视频区域 OCR 画内字幕
基于 11C 完整工程；参考 VideoSubtitle 的原生播放器与字幕叠层设计，独立增加画内字幕显示开关及上下位置选择，原文/译文/双语共用同一经播放状态与双帧确认授权的快照；保留播放器下方完整文字，不新增 OCR 或翻译请求、不改变视频声音翻译和音频翻译路径。画内字幕仅限本页，不等于系统全屏或跨应用浮窗，实际字幕清除时序和布局需真机测试。详见 `Tests/review-build110-stage11d.md`、测试日志及真机检查清单。未进行 iOS SDK 编译、真实 API、真机验证或 GitHub 上传。

### Stage 11E — 应用内全屏视频与字幕样式、拖动恢复
基于 11D 完整源码；应用内同一播放器扩展显示、字幕字号和背景不透明度控制、拖动后播放代际隔离与自动恢复识别。详见 `Tests/review-build110-stage11e.md`。不等同于系统全屏或跨应用浮窗。

### Stage 11F — 新字幕二次确认加速与拖动通知保护
基于恢复并校验的 11E 完整源码；参考 Subtitle Edit 的采样精度与负载权衡，独立增加候选字幕自适应采样间隔（450 ms 启动间隔目标、150 ms 最短处理后休息），仅在正常播放且新字幕等待第二次确认时启用。暂停、稳定字幕、空白、错误恢复保持原节奏；延迟的拖动通知不清除已通过新播放代际验证的证据。双帧确认及单任务保护不变，不新增播放总时长限制或依赖。短字幕漏识别、实际延迟及功耗需真机测量，可能增加识别次数及实际翻译请求。详见 `Tests/review-build110-stage11f.md`、测试日志和真机清单。未进行 iOS SDK 编译、真实 API、真机验证或 GitHub 上传。

### Stage 11G — 视频区域 OCR 字幕偏好保存及全屏快捷调整
基于完整 11F 工程；参考 Apple AppStorage 和 VLC iOS 字幕偏好设计，独立增加本机保存的五项显示偏好（语言模式、显示开关、上下位置、字号及背景不透明度）、异常值保护、恢复默认设置及扩展播放时的快捷菜单。保留同一播放器及识别任务；无新增 API 请求、依赖或播放总时长限制。跨应用 PiP、直接视频取帧和进一步 OCR 去重暂未改动。详见 `Tests/review-build110-stage11g.md`、测试日志及真机清单。未进行 iOS SDK 编译、真实 API、真机验证或 GitHub 上传。

### Stage 11H — 实验性播放器直接取帧与兼容回退
基于完整 11G 工程；参考 Apple AVPlayerItemVideoOutput 与公开 AVBasicVideoOutput Swift 示例，独立增加默认关闭的原生取帧实验开关，仅适用于单轨、无旋转且画面几何一致的最长边不超过 1920 像素视频（其他继续使用原取帧，不限制播放）。核验新像素缓冲、实际显示时间戳和尺寸，串行渲染；三次缺帧或无效结果自动回退，切换时撤销旧证据，保留双帧确认及旧译文隔离。无新增依赖或播放总时长限制；CPU/功耗改善、画面方向、兼容性及真实 API 需真机测试，跨应用 PiP 未改动。详见 `Tests/review-build110-stage11h.md`、测试日志及真机清单。未进行 iOS SDK 编译、真实 API、真机验证或 GitHub 上传。

### Stage 11I — 稳定字幕完整像素比较与有界 OCR 跳过
基于完整 11H 工程；参考 OpenCV 精确数组差异及 Apple Core Graphics，独立增加默认关闭的实验开关。仅在已确认且有译文、无请求在途、旧证据仍有效时，比较同尺寸完整 8-bit sRGB RGBA 裁剪像素，一致才允许跳过一次 OCR；不刷新旧证据、不确认候选、不调用 API，下次相对上次真实 OCR 的新帧强制识别。缓存单一有界快照（4 MiB），播放代际、回退及异常隔离保持不变。颜色转换可能损失 HDR 差异，额外栅格化可能增加负担；实际功耗、漏字幕及识别次数待真机对照。原始 OCR 输入、翻译缓存、播放时长及跨应用能力不变。详见 `Tests/review-build110-stage11i.md`、测试日志及真机清单。未进行 iOS SDK 编译、真实 API、真机验证或 GitHub 上传。

### Stage 11J — 字幕浮窗渲染缓存、暂停清理及故障保护
基于完整 11I 工程；参考 Apple AVKit、AVSampleBufferDisplayLayer、Core Animation 与 Silo Aether Engine 的公开架构说明。普通演示、诊断和一次性预览使用单图像缓存，保留每帧授权检查与时间戳；真实及动态字幕暂停清除画面，内存警告释放本地缓存；10 秒滑动窗口内三次渲染失败停止实验，队列背压不算故障。保留现有同步清屏接口及播放授权，不新增请求、时长限制或依赖。未进行 iOS SDK 编译、真实 API、真机验证或 GitHub 上传；后台持续运行和实际闪烁、功耗仍待验证。详见 `Tests/review-build110-stage11j.md`、测试日志及真机清单。

### Stage 11K — 画中画字幕自动换行与字号适配
基于完整 11J 工程；参考 Apple NSString 多行文本测量与原生字幕架构，独立增加完整文本测量、20–56 pt 内部字号自适应、垂直居中、单词及字符换行、超长提示及尺寸分级缓存失效。保持 640×360 视频流及双防反馈标记，不更改真实字幕授权；超长提示不为未显示的动态译文续期反馈摘要。原有上游 120 字符限制、播放时长策略与翻译引擎不变。详见 `Tests/review-build110-stage11k.md`、测试日志及真机清单。Linux 便携测试不验证 UIKit 实际排版或系统浮窗大小回调；尚未进行 iOS SDK 编译、真实 API、真机验证或 GitHub 上传。

### Stage 11L — 浮窗字幕个性化与持久设置
基于完整 11K 工程；借鉴 Apple AppStorage/UserDefaults 与 VLC 公开字幕配置思路。新增自动/小/中/大/特大五档内部字号上限、四种高对比度配色、本机自动保存与一键恢复，两个浮窗入口共用设置。保持原有长句自适应排版、两条黑底灰字防反馈标记及清屏授权逻辑；设置在下一次有效刷新时生效，只失效像素缓存，不重启播放器或增加翻译请求。未引入依赖或新增播放时长限制。详见 `Tests/review-build110-stage11l.md`、测试日志及真机清单。Linux 便携测试与 Swift 语法检查不能替代 iOS SDK 编译、实际 UIKit/PiP 显示、OCR 防反馈、真实 API 和真机验证；未上传 GitHub。

### Stage 11M — 一次性浮窗长句安全分页
基于完整 11L 工程；参考 Subtitle Edit 长句拆分与标点断句思路，独立增加采集停止后的一次性前台译文预览分页。按真实布局测量，在可读字号无法容纳完整文本时优先按句末标点、短语标点、空格及完整 Unicode 字符拆分，最多四页，失败回退旧完整排版。每页成功入队后开始 2.5–6 秒估算停留时间，不跳页、不循环；暂停/故障停止计时，关闭清理。整句原始授权与 20 秒一次性预览有效期不变，不保证全部页能在有效期内显示；原有 120 字符上游限制保留。动态及连续采集仍整句显示，避免分页破坏防反馈摘要。无新增 API、OCR、依赖或播放总时长限制。详见 `Tests/review-build110-stage11m.md`、测试日志及真机清单。未进行 iOS SDK 编译、实际 UIKit/PiP 显示、真实 API、真机验证或 GitHub 上传。

### Stage 11N — 动态字幕安全分页及精确反馈检测
基于完整 11M 工程；参考 Subtitle Edit 长句拆分与 Apple Vision 识别候选接口，独立为既有拉丁语→中文动态画中画实验加入按完整字幕身份绑定的安全分页。仅每页含 CJK、无标记且可完整拼回原句时分页，否则整句排版；实际页面摘要先于 OCR 语种过滤核验，拒绝精确反馈或标记，保留原始整句授权及单图像缓存。旧页摘要被原子替换，不使用模糊或子串过滤，不保证纯拉丁局部裁剪或误识别不会反馈。原有 120 字符上游限制、前台连续字幕整句显示、时长策略与翻译引擎不变，无新增依赖。详见 `Tests/review-build110-stage11n.md`、测试日志及真机清单。Linux 模拟及语法检查不替代 iOS SDK 编译、实际 UIKit/PiP/OCR、真实 API 或真机验证；未上传 GitHub。

### Stage 11O — 动态浮窗双语言 OCR 与译文截断保护
基于完整 11N 工程，参考 Apple Vision 多语言优先级与公开 OCR 项目的能力探测设计。动态实验优先原文、同时配置目标简繁中文，在设备支持时选择快速或精确双语识别，其他模式不变；不增加第二次 OCR。修复长译文截断后全部 CJK 字符丢失的异常结果，原有 120 字符上限及授权保持不变。精确模式可能增加延迟及功耗，混合文字仍保守拒绝，纯拉丁局部反馈仍可能发生。详见 `Tests/review-build110-stage11o.md`、测试日志及真机清单。未进行 iOS SDK 编译、真实 API、真机验证或 GitHub 上传。

### Stage 11P — 前台实时字幕单次翻译截止时间与取消保护
基于完整 11O 源码；参考 Apple ContinuousClock、Task 协作式取消和 Swift Async Algorithms 的时钟设计。前台区域实时翻译新增 15 秒单次请求截止时间，覆盖 Apple 语言包状态检查及翻译、云端翻译授权检查；超时撤销当前授权、清理字幕、请求取消，待原任务实际退出后释放子任务槽，不自动重试或切换引擎。截止时间不是播放总时长限制；原有动态 PiP 10 秒策略、一次性接译及 120 字符限制不变。15 秒是本轮选择的保守参数，慢请求可能被停止；主线程阻塞时提示可能延迟，已发送 API 请求仍可能计费。详见 `Tests/review-build110-stage11p.md`、测试日志和真机清单。未进行正式 iOS SDK 编译、真实 API、真机验证或 GitHub 上传。

### Stage 11Q — 前台字幕自适应轮询及旧字幕错误隔离
基于完整 11P 工程，参考 Swift Async Algorithms 背压与节流设计。已授权连续翻译等待第二帧或存在翻译任务时，轮询从 300 ms 调整为 150 ms，其余保持 300 ms；保留双帧确认及单任务保护。旧字幕错误在核验新 cue 身份、新鲜帧、原广播代际、引擎和云端授权后仅丢弃旧请求，不停止当前授权会话；真实同一字幕错误及截止时间保护不变。可能增加共享文件读取和耗电；实际延迟未测量，旧字幕请求可能计费。120 字符动态浮窗限制、后台动态实验及一次性接译不变，无新增播放总时长限制或依赖。详见 `Tests/review-build110-stage11q.md`、测试日志及真机清单。未进行 iOS SDK 编译、真实 API、真机验证或 GitHub 上传。

### Stage 11R — 动态画中画长译文与安全分页上限分离
基于完整 11Q 工程；参考 libass Unicode 换行和既有原生分页设计，独立将动态译文总长度上限从 120 提至 240 个 Swift Character，单页仍最多 120，最多四页，保留 4096 UTF-8 字节上限和防反馈检查。完整分页不安全或不可行则回退到带省略号的安全短预览（仍可能显示原有超长提示），新字幕到达仍撤销旧页。仅新 cue 或字号改变时重新规划，不增加依赖、翻译请求或总播放时长限制。一次性预览和前台连续模式保持原有策略。真机布局、全部页面能否在 cue 有效期内显示、反馈和功耗仍待验证；未进行 iOS SDK 编译、真实 API、真机验证或 GitHub 上传。详见 `Tests/review-build110-stage11r.md` 及测试日志和真机清单。

### Stage 11S — 前台旧字幕超时隔离与有界任务退出
基于完整 11R 工程；参考 RxSwift switchLatest 与 Swift Async Algorithms 背压设计，独立区分当前字幕超时和已被新 cue 替换的旧请求超时。仍在 15 秒拒绝旧结果；仅在原广播代际、授权、引擎、云端配置、最新 OCR 与不同 cue 身份核验通过且消费者确实撤销旧请求时允许清理并保持会话。清理上限为原截止时间后 5 秒；旧任务未实际退出不得启动下一任务，超限停止并要求用户重新启用，不自动重试原请求或切换服务。动态 PiP、240/120 字符策略和播放总时长不变。详见 `Tests/review-build110-stage11s.md`。未进行 iOS SDK 编译、真实 API、真机验证或 GitHub 上传。

### Stage 11T — ReplayKit 重复帧调度与字幕缓存优化
基于完整 11S 工程，参考 Swift Async Algorithms 相邻去重和 Apple TN2445 有界视频处理原则。相同 PTS 的重复回调不占用 OCR 调度名额；独立节流检查广播配置，不刷新旧字幕或伪造稳定帧。保留 0.5/1 秒 OCR 最小间隔、250 ms 处理后冷却、无效/倒退 PTS 拒绝和暂停/恢复保护。字幕 LRU 已处于最新位置时跳过重复数组扫描，仍限制 128 条。不同 PTS 的相同图像不去重，未测真机功耗或延迟，不新增依赖、播放总时长限制、权限或云端重试。详见 `Tests/review-build110-stage11t.md`。未进行 iOS SDK 编译、真实 API、真机验证或 GitHub 上传。

### Stage 11U / 11V / 11W — 跨应用像素去重、运动退避和 OCR 容量保护
历史实现及验证记录见 `Tests/review-build110-stage11u.md`、`Tests/review-build110-stage11v.md`、`Tests/review-build110-stage11w.md`。原有文件完整保留。

### Stage 11X — 跨应用新字幕自适应二次确认
基于完整 11W 工程，参考 Subtitle Edit、subtitle-extract 的采样密度权衡及 Apple Vision 快慢识别路径。仅真实首次候选待确认且下一帧 PTS 严格递增时，快速/精确 OCR 最短启动间隔分别从 500/1000 ms 降为 375/750 ms；保留 250 ms 处理后冷却、两次真实帧确认、重复帧独立节流与原有授权和清屏规则。稳定、空白、错误、暂停、固定句及状态诊断保持原节奏。可能增加 OCR、实际翻译请求及耗电；未测真机延迟，无新增依赖、权限或播放总时长限制。详见 `Tests/review-build110-stage11x.md`、测试日志及真机清单。未进行完整历史回归、iOS SDK 编译、真实 API、真机验证或 GitHub 上传。

### Stage 12D — 指定语种同传任务退出与过期队列保护
基于恢复并校验的完整 12C 工程；参考 Swift Async Algorithms 背压、Swift 协作式取消和 Nuke 底层任务生命周期，独立增加指定语种/自动双向转写后的文字翻译单工作者退出保护。35 秒请求期限、5 秒取消清理期限、60 秒排队期限；超时原文保留，不重放已过期请求，真实重复讲话不去重。旧任务退出前不允许启动下一文字工作者；清理超限暂停文字翻译，仍保留原文。原有 24 段上限、原生实时音频及视频时长策略不变。完整历史回归环境中断，121 组中确认 25 组通过，另 12A/B/C 三组专项通过，最终控制器和便携工程复查通过。未正式 Xcode 编译、真实 API、真机验证或 GitHub 上传。详见 `Tests/review-build110-stage12d.md` 与回归日志。

### Stage 13A — 中意实时同传口语语义保护
基于完整 12D 源码，参考 Whisper 上下文失效思路；仅中意转写后 LLM 翻译添加口语语义指导，扩展既有封闭语义对比及提示机制（付款义务/禁止、预约时间及取消、订单与退款状态）。错误候选保留供核对，不继承为上下文，不新增请求或依赖。未改 ASR、VAD、原生实时语音协议、Apple 翻译。专项、模拟控制器、便携工程通过；历史回归本轮完成18组（其中17组为上轮未完成），累计覆盖42/121，剩余79组；未正式 Xcode 编译、真实服务/准确率或真机验证、GitHub 上传。详见 Tests/review-build110-stage13a.md。

### Stage 13B — 中意自动方向短句与混合语义保真
基于完整 13A 工程；参考 Lingua 的短文本及混合语言识别设计和 Apple NLLanguageRecognizer 候选置信度接口。仅中意自动双向新增 12 个精确意大利语多词短句的辅助判断（意大利语候选 >=0.65、优势 >=0.20），以及 7 个指定中文单字形式（中文 >=0.85、优势 >=0.30）；No 维持原强证据路径，OK/okay/hello 保留待核对。未知或方向不明的文本继续走原文保留路径。仅已通过路由的中意口语 LLM 翻译追加简短回复和混合语句保真提示，不更改 ASR/VAD/原生实时语音、Apple 翻译、其他语言对或新增 API 请求、依赖。阈值为未校准的设计选择；真实语言候选、口音识别、翻译准确率、延迟、token 及误拒绝率需真机/实际服务验证。详见 Tests/review-build110-stage13b.md 及相关测试记录。未正式 Xcode 编译、真实 API 或 GitHub 上传。

## Stage 13C — 语音断句与尾音保护
在 13B 基础上，指定语种/自动双向转写音频路径加入有句内停顿证据的长句断句缓冲（300→500 ms，普通 700 ms 与 12 秒上限不变），并补救保留在预录区而滚动计数过期的连续短语音。独立实现、不新增依赖。专项及剩余 39 组历史回归通过，跨版本累计 121/121；未执行正式 Xcode 编译及真机验证。详见 Tests/review-build110-stage13c.md、Tests/device-checklist-build110-stage13c.md、Tests/build110-stage13c-test.log。


### Stage 13D — 连续对话上下文隔离
基于完整13C，参考 Contextual-MT 及上下文翻译研究。明确中意换话题词清除旧参考；口语请求仅传完整有效上下文，分段请求不继承未经审核的译文；强化中意代词、礼貌称谓及纠正保真提示。保留2组/30秒/4 KiB保护，不增请求或依赖。专项、10D/10I、API、同传控制器及13A/B/C回归通过；未重跑完整历史回归、未正式Xcode编译或真机/真实API验证、未上传GitHub。详见 Tests/review-build110-stage13d.md。

### Stage 13E — 首个有效流式译文优先与重复刷新抑制
基于完整13D，参考 Swift Async Algorithms 节流/去重与 Apple SwiftUI 性能指南。按请求使用单调时钟及文本修订号，空事件不占首字预算，后续100ms事件驱动节流，保留完整最终译文及安全审核；指定语种同传首个非空临时译文优先刷新，后续仍合并，文本/口译界面去除相同赋值。不增加依赖、API请求或后台定时任务，流式实验默认关闭，自动双向及事实敏感句仍不显示未审核预览。九组相关专项/回归通过；未重跑完整历史回归，未正式Xcode编译、真机/真实API测试或GitHub上传。详见 Tests/review-build110-stage13e.md 和真机清单。

### Stage 13F — 翻译质量综合审核与同一版本回归
基于完整13E并校验SHA-256，借鉴MQM与WMT对照测试。统一中意肯否及语义反义的完整断言判定，省略号、连续句号、疑问及多行输入保守跳过；扩展不必付款/预约及预约延后等精确短语。新增112次正确/错误对照、144次未完成句防误报及32次完整标点检查；在13F生产源码上重新执行原121组历史回归及12A–12C、13A–13F共9组专项，最终130/130通过。首次11V测试执行器遗漏运行参数、12A批次超时未保存退出记录，分别修正/独立重跑后通过，保留初始日志。不新增依赖或API请求；未正式Xcode编译、真实API/真机准确率验证或GitHub上传。详见 Tests/review-build110-stage13f.md 及独立回归计划、日志、真机清单。

### Stage 14B — 实时音频缓冲复用（性能第一轮）
基于完整 14A 并校验原 SHA-256，参考 SwiftNIO 有界缓冲复用及 Apple AVAudioPCMBuffer/AVAudioConverter 文档；仅实时麦克风输出转换采用一代会话内单槽、精确容量复用，8192 帧以上仅临时分配，清零有效长度后转换，原有锁内独立 Data 拷贝、错误停止及独立尾音排空不变。模拟 60,000 次同容量回调仅一次 scratch 分配，1,000 次容量交替、边界及生命周期测试通过；相关9组回归通过（含便携工程）。OCR/视频/浮窗未修改，12A–12C 缓存专项重跑通过。实际内存、耗电、iOS SDK 编译、真机音频连续性和真实 API 未验证，未上传 GitHub。详见 Tests/review-build110-stage14b.md。

### Stage 14C — 原生实时同传弱网重连保护
基于完整14B，参考 RFC 6455 与 AWS 有界退避方案；自动重连等待从固定2/4秒变为2–3/4–5秒，最多两次及10分钟共享预算不变；延迟唤醒后再次核对预算，未成功握手的重连不重复追加断线标记，明确断线音频不会自动补传。指定语种及自动双向保持断线停止，429/503与不确定请求的重试政策未改变，不新增依赖。14C专项及9K回归通过，25个生产Swift文件语法、55个脚本语法与plist检查通过；其余计划回归因执行时限未完成，不视为通过。未正式Xcode编译、实际服务、网络切换或真机测试，未上传GitHub。详见 Tests/review-build110-stage14c.md。

### Stage 14D — 多引擎非流式译文完整性保护
基于完整14C并校验SHA-256，参考OpenAI、Gemini、DeepSeek及Claude官方接口规范，独立强化非流式文本响应的结束状态、候选数量、工具调用/非文字混合内容及Responses结构检查；兼容省略完成状态的旧接口，但拒绝显式无效状态。35个模拟HTTP响应（12接受、23拒绝）、原APISmoke及之前中断的9G回归通过；25个Swift生产文件、56个脚本语法和plist检查通过。其余并行回归再次超时，14A/B、locked-controller、stream transport及便携工程尚待补查。未修改Apple翻译、Google NMT、原生实时协议、流式解析、重试策略或依赖；未正式Xcode编译、真实API/真机测试或GitHub上传。详见 Tests/review-build110-stage14d.md。

### Stage 14E — 文字翻译页面生命周期保护（界面审核第一轮）
基于完整14D，参考Swift Composable Architecture及Apple SwiftUI任务、焦点和弹窗管理；文字翻译请求绑定输入/语言、服务商配置、风格及流式模式，离页/弹窗/模型切换取消待提交或活动任务，旧回调不再更新结果，确认同语言翻译必须匹配原上下文。新增4,288组策略组合及11项静态接线检查通过；14A–14D和流式传输回归通过，25个生产Swift及57个脚本语法、项目/plist检查通过。独立同传控制器回归超时，完整历史回归及SwiftPM未重跑；未正式Xcode编译或真机UI/真实API测试，未上传GitHub。面对面布局、IME、视频及浮窗等仍需交互验收。详见 Tests/review-build110-stage14e.md。

### Stage 14F — 编译前发布工程审核第一轮
基于完整14E，661项原SHA-256通过，25个生产Swift文件字节不变。补齐BroadcastOCR扩展独立隐私清单与资源接线；保留原130组历史测试并加入14A–14E，计划共135组，云端手动工作流按5批×27组执行，通过后才进入macOS双目标构建；构建产物在未签名IPA打包前新增主App与扩展的版本、可执行文件、App Group、ReplayKit元数据及隐私清单检查。20项模拟/静态测试通过；本版本18/135组已确认回归通过，剩117组未确认（12A打印PASS但超时未保留退出记录），13F的130/130为历史记录。工程检查及SwiftPM 8项通过。未正式Xcode编译、真实API/真机/签名或云端流程验证，未上传GitHub。详见 Tests/review-build110-stage14f.md 和设备清单。

### Stage 14F-2 — 完整回归补查与构建安全加强
完整接续14F，25个生产Swift文件及135组原测试命令不变。补跑117/117组通过（加上14F已确认18组，累计135/135覆盖），12A独立尝试中断未计入、批次20,000次检查及退出状态均通过。固定GitHub Actions完整提交SHA，回归目录防混用、逐组原子结果及汇总、构建目录防陈旧产物、重跑产物按attempt区分。新增10项执行器/供应链/构建目录测试及原20项打包检查通过；25个Swift语法、57个脚本语法、93个工程对象及8项SwiftPM测试重新通过。无Xcode正式编译、真机、签名、真实API或GitHub上传；依赖实际构建和许可证完整核验待完成。完整报告见 Tests/review-build110-stage14f2.md、设备清单及本轮回归日志。累计覆盖不是最终CI配置单次135组执行。

### Stage 15A — iOS SDK 兼容性预检
在14F-2完整源码上新增Apple SDK编译前探针，检查真机/模拟器SDK匹配、最低18.0及关键系统接口，以Swift 5进行typecheck。保留25个生产Swift文件及135组历史回归命令。新增9个模拟预检测试，旧10项执行器与20项打包测试通过。Linux只完成语法及模拟测试，实际Apple SDK预检、Xcode编译和真机验收仍未完成。报告：`Tests/review-build110-stage15a.md`。


## Build 110 Stage 15B — dependency and compilation risk review

Pinned VAD graph lock, explicit locked package resolution, clean checkout verification and main app compile guard added. No new dependencies or feature changes. Local checks pass; one Swift 6 migration warning and actual Xcode resolution/linking remain pending. See `Tests/review-build110-stage15b.md` and test logs.

### Stage 15C — 功能入口及操作生命周期核对
在完整15B基础上，参考Apple SwiftUI生命周期和Composable Architecture取消思路，增加拍照/面对面口译显式页面可见性与请求失效保护，根级屏幕翻译弹窗期间暂停底层口译；保留草稿和可见原文，手动截图延后至弹窗关闭后检查，拍照翻译绑定原文/语向/服务商及位置模式。新增135项策略断言、16项静态接线检查；14E的4288组合与11项接线、55项构建测试通过，25个生产Swift文件语法通过。历史135组未全量重跑；未正式Xcode编译、真机交互、真实API或GitHub上传。详见 Tests/review-build110-stage15c.md、Tests/device-checklist-build110-stage15c.md。

### Stage 16A / 16B-1 — 三份独立审核初步复核与 API 安全首批修复
保留完整 Stage15C 原始基准及 135 条原始报告台账（非已确认 Bug 总数）。实际修改 API.swift、Settings.swift：已解析 JSON 深度/节点限制（无 Key 同样适用）、局域网 HTTPS 短凭据前置提示和保守拒绝、Claude 新模型采样参数兼容、Google 官方 Argon → Carbon 精确迁移与提示、模型列表累计上限。未放松密钥检测或回退最新 OpenAI/DeepSeek 协议。新增 66 项生产 API/模拟 HTTP 断言通过、4 组旧回归及 55 项构建策略检查通过，25 个 Swift 语法通过。16A 未逐条复核完毕，16B-2 等后续修复、全量回归、Xcode 编译、真实 API、签名/真机均未完成。详见 Tests/stage16-audit-tracker.md 和 Tests/review-build110-stage16b1.md。

## Stage 16B-2 (Build 110)

Partial cross-audit API recovery/compatibility patch; see `Tests/review-build110-stage16b2.md` and `Tests/stage16-audit-tracker.md`. Local fixture tests only; not an Xcode or real API validation.

## Stage 16B-3
Bounded spoken transport, incremental streaming byte budget, conservative ASCII credential overlap, Gemini positioned schema for known official families. See `Tests/review-build110-stage16b3.md` and `Tests/stage16-audit-tracker.md`. Local/fixture checks only, no Xcode build or real API validation.

## Stage 16C-1
Atomic configuration snapshot and bounded configuration reads; legacy file migration, no fallback on corrupt snapshot. See `Tests/review-build110-stage16c1.md`. Keychain transactions, history limits, iOS UI/runtime and full regression remain open.

## Stage 16C-3
Backup field secret checks, merge capacity protection, validated configuration snapshots and retry-only local recovery. See `Tests/review-build110-stage16c3.md`. No Xcode or actual Keychain verification. Permanent-corruption recovery and encrypted export remain open.

## Stage 16D-2
WebSocket heartbeat and legacy capture liveness checks. No silence-triggered reconnect, no audio replay. See `Tests/review-build110-stage16d2.md`. Native socket and iOS validation pending.

## Stage 16D-3
Partial direction handoff mitigation: explicit skip of remaining synthesized audio and bilingual not-recording warning. Text finalization and ownership remain protected. Capture gap is not eliminated. See `Tests/review-build110-stage16d3.md`.

### Stage 16D-3B
Explicit queued direction switches can locally stage new-turn audio for up to 4 seconds/80 chunks after old-turn teardown; server-ready gates consumption, cancellation and overflow discard without replay. Old-turn drain gap remains. See `Tests/review-build110-stage16d3b.md`.

### Stage 16D-4
Native voice processing enabled and verified for simultaneous live synthesized audio; retain original text-only/locked recording mode and existing headphone route allowlist. Check all route-change notifications and playback transitions. Device validation remains required. C-03 old-turn capture gap is explicitly scheduled next (16D-4B). See `Tests/review-build110-stage16d4.md`.

### Stage 16D-4B
Text-only explicit opposite-direction handoff now stages new PCM while the old network/text turn drains. A single audio engine and owner remain; separate converter, capture accounting and bounded stream, validated direction/configuration, 12-second/240-chunk total staging limit, handshake-ready single transfer. Playback mode retains conservative handoff. Native continuity and real vendor tests remain pending. See `Tests/review-build110-stage16d4b.md`.

### Stage 16D-5
System interruption, inactive/background scene, audio services lost/reset, late permission and stopped engine recovery now stop live capture, cancel queued handoff/auto retry, preserve confirmed captions and require explicit manual restart. No automatic resume from shouldResume. 188 simulated lifecycle assertions passed, previous controller regressions passed, no actual iOS call/audio or Xcode validation. See `Tests/review-build110-stage16d5.md`. Playback-mode parallel capture remains open.

### Stage 16D-6
System speech recognition: continuous segmentation requires measured low-peak PCM silence and unchanged transcript, not merely slow partial callbacks. Capture watchdog and non-destructive stall warning, ordinary stop drain, and unsent-tail recovery. Conservative threshold may defer segmentation in noisy environments; original 45-second continuous request limit remains. See `Tests/review-build110-stage16d6.md`. Native speech recognition and actual iOS timing remain unverified; playback-mode parallel capture still open.

### Stage 16D-7
Explicit opposite-direction handoff with live synthesized audio now supports bounded local overlap for wired headphones and Bluetooth HFP when native voice processing is enabled. Reuse the same engine/player, retain old playback while staging a separate turn, and recheck duplex route and AEC before transfer. Other routes keep serial switching; cancel or failure discards staged data without replay. AEC is not proof of echo-free speech; real device timing, residual echo, and vendor handshake remain open. See `Tests/review-build110-stage16d7.md`.

### Stage 16E-1
Region broadcast authorization now has a producer-side 120-second video inactivity lease (not a total viewing duration limit). Unpaused video callbacks renew it; validation, paused callbacks and polling do not. Expired or regressed-clock sessions end on the next callback. iOS shared JSON writes request atomic complete file protection; the transient session directory is excluded from backup. Error termination attempts an empty terminal snapshot; device protection and cleanup after suspension/crash require real-device checks. See `Tests/review-build110-stage16e1.md`.

### Stage 16E-2 — PiP retirement recovery
Independent bounded retirement monitoring continues after view dismissal, retries an active non-suspended PiP at most twice per 15-second attempt, and offers a manual retry. Caption authorization is revoked at native willStop; audio gate release still requires terminal acknowledgement. Native stop animations, missing callbacks and suspension require device validation. See `Tests/review-build110-stage16e2.md`.

### Stage 16E-3 — Caption style refresh and freshness
Existing local PiP style settings now invalidate cached and queued images before playback/backpressure checks, and style controls request an immediate tick. Paused playback is not resumed. Foreground region captions reuse the strict published-text and lease validation. Native renderer behavior remains unverified. See `Tests/review-build110-stage16e3.md`.


### Stage 16E4 — Region engine and language linkage
Region broadcast now follows the screenshot-region engine by default, with the old independent selection available through an explicit override. Dynamic PiP follows the effective broadcast engine and region language pair by default, with separate opt-in overrides. Unsupported pairs or providers are rejected; there is no automatic cloud fallback or charge. Current provider, target/source, credentials and preferences are verified at authorization and publish boundaries. Native SwiftUI, Keychain and system PiP behavior still require Xcode/device verification. See `Tests/review-build110-stage16e4.md`.

### Stage 16E-5 — scene capture compatibility

Independent capture checks use current UIWindowScene capture traits, with unknown/no scene denied; SwiftUI scene capture changes trigger refresh. This is not a device-wide recording detector. ReplayKit remains the legacy broadcast entry. iOS 27 ScreenCaptureKit migration is explicitly pending native SDK and device verification. See `Tests/review-build110-stage16e5.md`.

### Stage 16E-6 — bounded OCR admission

App OCR now admits at most two serial worker jobs, retains slots until native cleanup, and rejects unsafe preprocessing fallback. Broadcast source geometry and known byte size are bounded before Core Image; stale OCR results are rejected before extraction. No native performance or memory claim. See `Tests/review-build110-stage16e6.md`. ScreenCaptureKit migration remains open.

### Stage 16F-3 — native media drain
File Speech cancellation/timeout now waits for native completed state before releasing the parent media gate; the 90-second result deadline is not an end-to-end cleanup guarantee. A nonresponsive native task remains quarantined; restart may be needed. Batch translation verifies source metadata before request and before publication. See `Tests/review-build110-stage16f3.md` for test scope and outstanding native checks.

### Stage 16F-4 — media preflight, authorization and native subtitle clock
Batch media configuration is committed only after permission, language and source checks succeed. Cloud text translation requires explicit consent; both media paths recheck frozen provider/credential identity before requests, API chunks and new results. Invalid/unready player clocks suppress captions rather than guessing from UI checkpoints. Existing completed subtitles are retained. Native authorization and playback behavior still require device verification; see `Tests/review-build110-stage16f4.md`. ScreenCaptureKit completion remains deferred at the user's request.

### Stage 16G-1 — Apple text and compare
Main text translation adds an explicit persistent Apple offline choice (default unchanged: current cloud model), distinct from the existing pack-management sheet. The compare page permits one Apple slot alongside selected cloud slots. Apple requests reuse the existing visible translation host and pack checks, never the third-party API path. Model result attribution, context invalidation and comparison validation are strengthened. Native behavior still requires Xcode/device verification. See `Tests/review-build110-stage16g1.md`. ScreenCaptureKit completion remains deferred at the user's request.

### Stage 16G-2 — Apple offline face-to-face and segmented listening

The interpreter model menu now offers an explicit Apple offline mode. It requires installed translation packs before speech capture, forces on-device recognition for the session including rotations, and reuses the visible Apple translation host for manual text, single utterances, OCR, and continuous segments. Direction follows the chosen microphone in offline speech mode. No fallback to paid cloud API; the separately labeled cloud realtime mode remains available. Native offline speech, system TTS voice availability, language pairs and UI still need device tests. See `Tests/review-build110-stage16g2.md`. ScreenCaptureKit completion remains deferred at the user’s request.

### Build110 Stage16H-1 — unified regression and native XCTest groundwork
- 169 planned portable regression groups across eight CI shards; no prior historical plan removed. Three previously relevant controller/scene groups rerun successfully.
- New hosted native XCTest target with five app-module tests, gated before packaging via `Scripts/test-ios.sh`. Local Linux typecheck only; native execution requires Mac/Xcode and simulator. 63 build-policy fixtures and 8 portable XCTest methods passed.
- See `Tests/review-build110-stage16h1.md`, `Tests/stage16h1-evidence/`, and the updated 135-entry audit tracker. Production app/extension sources unchanged.

### Stage 16H-2 — strict concurrency
- Enable complete Swift concurrency checking in all project and target configurations while retaining Swift 5. Portable strict warning gate covers nine production sources, and the 170-group regression plan includes a concurrent real-file storage check. See `Tests/review-build110-stage16h2.md` for exact verification scope; native SDK diagnostics still pending. ScreenCaptureKit follow-up remains deferred until the final repair stage.

### Stage16I-1 strict audit
See `Tests/review-build110-stage16i1.md` and `Tests/stage16-audit-tracker.md`. Strict bundle metadata checks, pinned Node24 actions, separate full experimental build (no IPA), six hosted XCTest gate. Native verification not performed. Default build remains ReplayKit; experiment is not enabled in the ordinary IPA.

### Stage16I-2A — native inbound boundary
Reject pre-ready content and malformed explicit PCM metadata; validate Gemini setupComplete object shape. Previously reported outstanding session resumption, configuration echo, language support and other audit issues remain open for the final three-AI cross-review per user instruction. 175 planned regression groups; see `Tests/review-build110-stage16i2a.md` and `Tests/stage16i2a-evidence/`. No native compile or IPA.

### Stage16I-3 — independent file and usage safety
Backup import uses bounded regular-file reads; strict usage metadata/count bounds and 16 MiB ledger limit. 176 planned regression groups; see `Tests/review-build110-stage16i3.md`. Known outstanding issues retained for final cross-review; no native compilation or IPA.

### Stage 16I-4B — 回归检查点
第二分片 22/22 组通过，累计 46/176 组通过、130 组未执行。保留原 135 项台账与 R01；新增关联复现 R02（旧配置先迁移后整体校验），等待交叉审核，不修改生产代码。详见 `Tests/review-build110-stage16i4b.md` 与 `Tests/stage16i4-evidence/progress.json`。下一 offset 44；不重复执行 174–175。未上传 GitHub、未原生编译。

### Stage 16I-4C — 回归检查点
第三分片 22/22 组通过，累计 68/176 组通过、108 组未执行。历史迁移独立探针3项通过（不计入176组）；保留 R01/R02 与原135项台账。详见 `Tests/review-build110-stage16i4c.md` 与 `Tests/stage16i4-evidence/progress.json`。下一 offset 66，不重复执行174–175。未修改生产代码，未上传 GitHub、未原生编译。

### Stage 16I-4D — 回归检查点
第四分片22/22组通过，累计90/176组通过、86组未执行。独立本地存储容量及写入失败保护探针5项通过（不计入176组）。R01/R02与原135项台账保留，见 `Tests/review-build110-stage16i4d.md` 与 `Tests/stage16i4-evidence/progress.json`。下一offset88，不重复执行174–175。未修改生产代码，未上传GitHub、未原生编译。

### Stage 16I-4E — 回归检查点
第五分片22/22组通过，累计112/176组通过、64组未执行。独立配置恢复及模拟密钥更新边界探针4项通过（不计入176组）。R01/R02与原135项台账保留，见 `Tests/review-build110-stage16i4e.md` 与 `Tests/stage16i4-evidence/progress.json`。下一offset110，不重复执行174–175。未修改生产代码，未上传GitHub、未原生编译。

### Stage 16I-4F — 回归检查点
第六分片22/22组通过，累计134/176组通过、42组未执行。独立读取探针3项保护通过，新增R03等长原地改写导致混合读取的复现（不计入176组）。原135项台账、R01/R02/R03均保留待交叉审核；见 `Tests/review-build110-stage16i4f.md` 与 `Tests/stage16i4-evidence/progress.json`。下一offset132，不重复执行174–175。未修改生产代码、未上传GitHub、未原生编译。

### Stage 16I-4G — 回归检查点
第七分片22/22组通过，累计156/176组通过、20组未执行。独立备份合并与密钥隔离探针5项通过（不计入176组）。原135项台账、R01/R02/R03均保留待交叉审核；见 `Tests/review-build110-stage16i4g.md` 与 `Tests/stage16i4-evidence/progress.json`。下一offset154，不重复执行174–175。未修改生产代码、未上传GitHub、未原生编译。

### Stage 16I-4H — 完整便携回归完成
最后20组通过，累计176/176、0失败/超时；28个运行目录逐组核验，无重复遗漏。原939个基准文件除README外938个逐字节一致；原135项台账和R01/R02/R03保留。详见 `Tests/review-build110-stage16i4h.md`、`Tests/stage16i4-evidence/progress.json`、`Tests/stage16i4-cross-review-instructions.md`。下一步为三个AI独立交叉审核及集中修复。无生产代码改动，无GitHub上传、原生编译、IPA或真机验证。

## Stage 16I-4 Fix 1（用户调整顺序：先修复自查确认 Bug）
- R01/R02：迁移语义校验前无写入副作用；配置整体只读收集后原子提交 canonical，并保留旧恢复源。
- R03：共享有界导入器检测普通同长度修改及路径替换；并非绝对稳定快照，原生文件提供者待验。
- 新增29项真实文件/defaults 检查通过，12个历史相关组重跑通过，共13组定向通过；原176组旧版证据保留，不声称修复后全部重跑。原135项台账保持不变，修复附录见 `Tests/review-build110-stage16i4fix1.md`。
- 未上传 GitHub、未编译 iOS、未生成 IPA。其余待确认问题继续复审及修复。

### Stage 16I-4 Fix 2 (Build 110)
- Directly fix verified native realtime protocol gaps: OpenAI target preflight and session.updated echo; Gemini GoAway bounded fresh reconnect (opt-in, no replay, not lossless). Preserve all previous audit records. 96 new protocol assertions + 7 source-wiring checks, 16 historical regression groups, Fix1 29 file/defaults cases, 26 production Swift frontend parses passed. See `Tests/review-build110-stage16i4fix2.md` for exact behavior, limits, and evidence. Native Xcode/real API/device checks and full post-fix regression remain pending.

### Stage16I4Fix3 — credential journal and explicit damaged-history recovery
- Durable credential intent with unique vault marker, startup reconciliation and fail-closed pending state. User-confirmed archive-before-replace for bounded corrupt canonical history; separate archive export/deletion. No entered API key in the intent. 69 new portable assertions and 7 targeted historical groups passed; broad aggregate interrupted and native test added but not executed. See `Tests/review-build110-stage16i4fix3.md` and `Tests/stage16i4fix3-evidence/`. All old review evidence and 135-item tracker retained; native Xcode/real API/device and full post-fix regression pending.

## Stage 16I-4 Fix 4

Reverse-turn capture now uses a bounded 60-second staging policy, remaining-time-aware handshake, and post-adoption queue accounting. See `Tests/review-build110-stage16i4fix4.md`. Native continuity is not yet verified.

## Stage 16I-4 Fix 5
Immediate explicit reverse handoff now swaps a per-turn capture endpoint on the same physical microphone tap. Independent converters, stream ownership, bounded staging and fail-closed interruption behavior are retained. New 11-assertion smoke (including 1000 replacements) and six targeted regression groups pass on Linux. See `Tests/review-build110-stage16i4fix5.md`. No claim of physical gapless capture until native iOS validation.

## Stage 16I-4 Fix 6
Bounded native reply deadlines for OCR and recording permissions; file Speech caller/native retirement split with retained child gate and scratch ownership. 261 portable assertions, 12 source wiring checks and nine historical groups confirmed, including strict portable concurrency. Borrowed file-provider URLs and genuinely hung native calls still require safe drain; no native build or forced native cancellation. See `Tests/review-build110-stage16i4fix6.md`.

## Stage 16I-4 Fix 7
PiP model-owned audio-reset observation across native retirement; stale reset tokens and deferred attachment fencing, explicit surface dismantle cleanup, contradictory start-failure retirement protection. 1011 portable assertions and 13 source checks passed; five targeted historical groups passed before final guard refinements; 26 production Swift frontend parses passed. See `Tests/review-build110-stage16i4fix7.md`. Native termination acknowledgement remains required, no forced release. No GitHub upload or native build.

## Stage 16I-4 Fix 8
Confirmed configuration checkpoints and explicit damaged-canonical recovery; archived raw originals, protected local checkpoint with preserved IDs, external backup recovery with fresh provider IDs, pending credential transaction fence. 59 real-file assertions, 14 source checks, 26 Swift frontend parses and four targeted historical groups passed. See `Tests/review-build110-stage16i4fix8.md`. No native build or GitHub upload.

## Stage 16I-4 Fix 9
Bounded two-lane OCR recovery, retained native-cancel ownership, live Speech no-progress recovery with measured signal and retry cap, local-only file Speech retry after confirmed native completion and fresh authorization. 3521 new portable assertions, 12 source checks, seven targeted historical regression groups and 26 production Swift frontend parses passed. See `Tests/review-build110-stage16i4fix9.md`. System-native calls cannot be forcibly terminated; borrowed provider URLs and both hung lanes remain fail-closed. No native build or GitHub upload.

## Stage 16I-4 Fix 10
Redundant protected credential intent journal, exact archive-before-recovery, explicit user-confirmed new credential identity rescue for unrecoverable legacy/double corruption, and bounded PhotosPicker provider wait separated from native borrowed-file lifetime. 95 new portable assertions, 14 source checks, eight targeted historical groups and 26 production Swift frontend parses passed. Native malformed Keychain fixture added, not executed. See `Tests/review-build110-stage16i4fix10.md`. No native build or GitHub upload; full post-fix regression and device validation remain pending.

### Stage 16I-4 Fix 11

Focused shared local JSON file reader hardening: descriptor validation, no-follow/nonblocking open, bounded reads and metadata checks. 20 real filesystem assertions and six targeted historical groups passed on Linux. See Tests/stage16i4fix11-evidence/review.md. Native iOS and full regression still pending.

### Stage 16I-4 Fix 11B
Single-winner native reply completion/cancellation/timeout arbitration. Completed native errors no longer initiate abandonment; cancellation callback invoked at most once, native ownership fences preserved. New strict-concurrency smoke and four targeted historical groups passed; comprehensive strict aggregate interrupted, not counted. See Tests/review-build110-stage16i4fix11b.md. Native iOS build and full post-fix regression pending.

### Stage 16I-4 Fix 11C
Bulk Files/Photos audio/video import now uses its own bounded provider admission, independent of the microphone/audio gate; cancellation and 10-minute caller deadline retain native ownership until actual completion. Coordinated I/O runs on GCD; one physical private copy at a time; late result fencing. 23 portable assertions, 10 source wiring checks and four targeted historical groups pass on Linux. See Tests/review-build110-stage16i4fix11c.md. Native iOS and full regression pending.

### Stage 16I-4 Fix 11D
Foreground live media and region video metadata opening now use a shared bounded provider domain separate from audio ownership. 120-second caller deadline, scoped file lifetime until real completion, explicit region open cancel, and generation-fenced commit. Live playback rejects failed/unready native clocks, preserves confirmed checkpoints, and rebuilds failed items on explicit authorized retry. 34 strict portable assertions, 11 source checks, four targeted historical groups and 26 production syntax parses passed. See `Tests/review-build110-stage16i4fix11d.md`. Native iOS and full regression pending.

### Stage 16I-4 Fix 11E
Region video OCR: bind evidence to a ready original player item, fail closed on inaccessible or changed credentials, and bound new cloud cue admissions to one per second per scan. Existing exact-frame reuse and two-frame confirmation retained. See Tests/review-build110-stage16i4fix11e.md.

### Stage16I4Fix12A — original audit re-review: Keychain availability
See `Tests/review-build110-stage16i4fix12a.md`. Stored credential failures no longer collapse into empty-key access at remaining production call sites. Original 135-entry tracker preserved; F-07/B-17 native verification and other issues remain open.

### Stage16I4Fix12B — original audit re-review: OCR languages and numeric inputs
Vision language discovery fails explicitly instead of inventing English support; supported IDs are normalized and prioritized, with explicit Chinese script distinctions. Positioned OCR validates and clips geometry before integer row sorting. Persisted text, subtitle, speech and crop controls are bounded on read/write; speech execution uses bounded values. Existing automatic language detection and mixed-language preferences retained. 2,042 strict portable assertions, 13 source wiring checks and four targeted historical groups passed. Native Vision language accuracy and UI behavior still need iOS verification. See `Tests/review-build110-stage16i4fix12b.md`.


### Stage 16I-4 Fix 12C
Bound native PCM callback sample rates and resampling capacity before allocating or converting to UInt32; reject changed audio formats before submitting to the old converter. Zero-frame callbacks carry no audio and are ignored. Reuse confirmed media playback clock and validate slider input before integer conversion. See Tests/review-build110-stage16i4fix12c.md and Tests/stage16i4fix12c-evidence/. Native route behavior and complete post-fix regression remain pending.

### Stage 16I-4 Fix 12D
Checked capture counters, word window bounds and exact ReplayKit orientation metadata. Focused 3,044 assertions and 4 source checks passed; Stage14A, Fix12C and Stage11T core passed. See `Tests/review-build110-stage16i4fix12d.md`. Native validation remains pending.

### Stage 16I-4 Fix 12E — HTTP retry guidance
Honor both Retry-After and retry-after-ms with conservative bounded retry admission; reject malformed veto/delay and do not automatically replay 503 without a machine-readable error signal. 408 focused assertions and three historical suites passed; see `Tests/review-build110-stage16i4fix12e.md`. Native/paid API tests and full regression remain pending.

### Stage 16I-4 Fix 12F — stream integrity and usage accounting
Reject malformed recognized SSE text/candidate structures, count Claude cache read/create input separately from uncached input, and prevent overflow or silently omitted complete receipts in the aggregate flat-rate cost estimate. 136 focused assertions and four historical suites passed; see `Tests/review-build110-stage16i4fix12f.md`. Existing receipts are unchanged; actual cache pricing/native and full regression validation remain pending.

### Stage 16I-4 Fix 12G — history consistency and comparison snapshots
Use checked legacy history loading and compare-before-commit under the shared local storage lock; stale or newly corrupt history is not overwritten. Deduplicate stable record IDs. Freeze prompt/glossary and language settings for a comparison, invalidate stale results, acknowledge adoption rejection without dismissing, and use monotonic elapsed time. 35 portable assertions and 13 source checks passed; four targeted historical suites passed. See `Tests/review-build110-stage16i4fix12g.md`. Native UI, performance, and full post-fix regression remain pending.

### Stage 16I-4 Fix 12H — draft deduplication and queued route protection
Claim automatic draft attempts before dispatch; preserve the manual retry route, bind previews and queued interpreter work to captured provider/languages/engine, recheck authorization per cloud chunk, and preserve original text during cancellation. 113 strict portable assertions, 29 source checks and five targeted historical suites passed. Fixed two historical SpeechController build-script dependencies, retaining initial failed test logs. See `Tests/review-build110-stage16i4fix12h.md`. Native SwiftUI, actual API and full regression remain pending.

### Stage 16I-4 Fix 12I — fresh WebSocket credential authorization
Revalidate the captured provider and current credential before opening a fresh connection, after permission suspension and before/after retry backoff. Refuse changed or inaccessible credentials, retain confirmed captions, and never replay old audio. Fixed-language mode checks the text provider too. 31 focused assertions, nine source checks, five historical suites and syntax parsing passed. See `Tests/review-build110-stage16i4fix12i.md`. Native, paid API and full regression still pending.

### Stage 16 consolidated repair (Build 110, after Fix 12I)
See `Tests/review-build110-consolidated.md` and `Tests/consolidated-audit-crosswalk.md`. The original 135-item tracker remains unchanged. This checkpoint includes bounded Gemini late-transcript drain and validation of known realtime transcript event shapes, 69 focused assertions and nine targeted historical regressions. The complete 176-group regression and native Xcode/real service/device gates remain open.

### Consolidated review checkpoint 2 (Build 110)
Model-list page shape, pagination cursor and transactional accumulator hardening; 19 new production-fixture checks and six historical groups passed on Linux. See `Tests/review-build110-consolidated2.md` and `Tests/consolidated2-audit-crosswalk.md`. Original 135-item tracker and previous crosswalk retained. Native build and complete post-fix regression remain pending.

### Consolidated · 第三检查点（v0.9.11 Build 110）
- 改善流式预览的密钥匹配复杂度，保留 Unicode 保护语义；拒绝 Claude 矛盾的 stop_details。
- 新增 3530 项专项断言、5组历史回归通过；原始135项台账保留，剩余源码/性能复核21项（不是已确认 Bug 数）。详见 `Tests/review-build110-consolidated3.md` 和 `Tests/consolidated3-audit-crosswalk.md`。未执行 Xcode 原生编译或全量回归。

### Consolidated · 第四检查点（v0.9.11 Build 110）
- 历史保存新增原始字节预检与逐条精确 JSON 编码边界，保留16 MiB限制、原子事务、磁盘快照和旧收藏。68项新增断言与4组历史回归通过（Linux）。
- B-07 部分补修仍保留；B-09/C-18/G-07 转真机测量门，非关闭。现18项源码/性能复核、40项已有措施待验证、66项原生/服务/构建验证、11项产品选择/未确认。详见 `Tests/review-build110-consolidated4.md` 和 `Tests/consolidated4-audit-crosswalk.md`。未运行完整回归、Xcode原生编译或上传GitHub。


### Build 110 — Consolidated 5
冻结文字翻译设置和密钥版本，校验分段及最终结果，并修复手动截图逐段授权。详见 `Tests/review-build110-consolidated5.md` 与 `Tests/consolidated5-audit-crosswalk.md`。便携专项及定向回归通过；未执行原生编译、真机及完整176组回归。

### Build 110 — Consolidated 7
Regional OCR lifecycle isolation, interprocess mailbox transaction lock and shared App Group configuration/fallback. 23 focused regression groups and 76 engineering/release gate tests passed; unified plan now contains 206 groups. Native Xcode/TSan, signer entitlement and device validation remain open. See `Tests/review-build110-consolidated7.md`.

### Build 110 — Consolidated 8
集中修复云端翻译授权遗漏、普通配置错误误锁、取消任务及计费提示（U-10/U-29/U-19）。新增77项专项断言、14组历史回归及85项工程门禁通过；统一回归计划207组。保留现有功能和历史台账。未执行 Xcode 原生编译、真机、真实 API 或完整207组回归。详见 `Tests/review-build110-consolidated8.md`。

### Build 110 — Consolidated 9
集中修复 Unicode 流式密钥检测边界与扫描、模型名称规范化及官方 OpenAI/OpenRouter 兼容策略（U-06/U-23/U-30，U-09 定向补修）。新增8,252项专项断言、8组历史回归及85项工程门禁通过，统一计划208组。保留既有完整密钥检查、DeepSeek迁移、原功能及历史台账。真实服务商兼容性、Xcode原生编译、真机和完整208组回归仍待验证。详见 `Tests/review-build110-consolidated9.md`。

### Build 110 — Consolidated 10
集中修改实时同传 U-07/U-08/U-14/U-15/U-22。新增 233,974 项专项模拟断言、12 组历史回归及 85 项工程门禁通过，统一计划 209 组。修正旧 Stage14C 授权测试夹具并补上授权撤销反例。U-08 无事件 ID/有限缓存边界及原生音频、真实服务商、SwiftUI SDK 编译、真机验证仍待确认。详见 `Tests/review-build110-consolidated10.md`。

### Build 110 — Consolidated 11
集中处理 U-05/U-11/U-12/U-13/U-24/U-16/U-31：历史后台串行提交、可选密码加密备份、残留密钥确认清理、短密钥提示、密钥事务持久化屏障、普通 JSON 分块接收及真实术语注入测试。73 项新断言、11 组历史回归及 85 项工程门禁通过；统一计划 210 组，原生强制测试 11 项（未执行）。配置同步 I/O、原生加密/Keychain/文件保护、SSE 分块迁移、真实 API、Xcode 编译、真机和完整回归仍待确认。详见 `Tests/review-build110-consolidated11.md`。

### Build 110 — Consolidated 12（集中收尾审核版）
U-04/U-18/U-20/U-21/U-25/U-26/U-27 已实施集中源码修改；31 项审核任务均有处理记录，不代表全部已彻底关闭。新增54项断言、19组历史回归、90项工程门禁通过；统一计划211组。保留所有原有文件及功能，未添加第三方依赖。仍需 Xcode 原生编译、11项 hosted XCTest、全量回归、App Group 签名、真实 API 和真机验证；完整配置异步化、SSE delegate 迁移等边界见 `Tests/review-build110-consolidated12.md`。

### Build 110 — Consolidated 13（Muse 交叉审核 P2 修复）
针对 C12 的 NEW-L1、R-01、CI-01：有符号长时音频漂移债务、可重试的共享邮箱锁超时、按目标解析的签名门禁。Linux 实跑：长时模拟、双进程锁、既有 LiveSmoke 和 97 项工程门禁通过。统一计划仍为 211 组，未全跑；11 项 hosted XCTest、Xcode、全能签实装、真实 API、真机验证仍待执行。目录 fsync 风险不未经真机验证而降级保护。见 `Tests/review-build110-consolidated13.md`。

### Consolidated 19 — 编译前四轮审核候选（未上传、未进行新一轮 Xcode 编译）
- 基线 C18 在 GitHub 的 Xcode 26.6 模拟器原生编译通过；211 组回归、98 项门禁、8 项便携 XCTest 通过，11 项原生 XCTest 实跑中 8 项通过、3 项 Keychain 测试失败（4 条失败记录，含 OSStatus -34018）。
- C19 仅修改原生测试、构建和验收门禁。模拟器 XCTest 启用本地 Ad Hoc 签名；实际 Security.framework 独立临时项增读删前置检查失败即阻止测试通过，不跳过任何原有用例。真机 Release 仍关闭签名，使用独立 DerivedData；主程序及广播扩展原有签名权限配置保持不变。
- 原生门禁逐项核对 11 个测试名称、开始和通过记录及最终汇总；IPA 候选先检查设备 ARM64 Mach-O 平台、包信息、签名权限与测试框架隔离，检查通过才发布 IPA 文件名。仅本地模拟/结构验证，不代表新 Xcode、钥匙串或全能签实装已验证。
- Linux 复核：105 项工程门禁、8 项便携 XCTest、27 个 Swift 文件语法、完整 shell 语法检查通过。211 组完整计划与 C18 完全一致，尚未对 C19 全跑。
- 全能签重签前须确认主 App 与 BroadcastOCR 扩展的 Bundle ID/应用标识及共同 App Group 都受证书和描述文件授权；若重签变更标识，必须同步实际 Info.plist、权限、扩展识别关系并真机验证。无须为了模拟器测试购买开发者账号。此阶段不承诺用户的证书支持 App Group 或真实设备安装。

### Consolidated 20 — Muse C19 集中修复（工程与 IPA 门禁）
- 修复 CI19-1 报告中的 IPA 完整性假绿：最终候选 ZIP 与原始已验真机构建目录逐文件核对清单、SHA-256、尺寸和执行位，同时检查隐私清单、许可证通知、编译资源、唯一广播扩展、包元数据、Mach-O 段/节边界与动态依赖。保留 C19 平台及签名隔离门；候选不通过则不发布正式 IPA 文件名。门禁不是代码签名、真正加载或安装验证。
- CI19-2/3/5/6：最小权限字典精确匹配、禁止工程签名覆盖、保留新诊断、提前依赖门禁、全部回归 runner 命名清单核验；CI19-4 对类属性作有限兼容，仍严格要求原生测试完整执行。
- 本地实跑 127 项 Python 门禁（C19 同机复跑 105 项）、20 项独立 CLI 对照探针、135 个 shell 语法检查、12 个 Python 文件语法检查均通过。模拟打包通过/拒绝均使用假 Xcode，未启动生产编译。211 组 Swift 回归计划和生产业务源码不变。
- 真正 Xcode 产物、11 项 hosted XCTest、全量回归、TSan、全能签重签、设备和真实 API 仍待验证；未上传 GitHub。详见 `Tests/review-build110-consolidated20.md`。

### Consolidated 21 — 同传与区域广播可靠性补修
- 保留 C19 有符号时间戳债务及原短窗限制，新增超过 2ms 的绝对间隙债务，避免平衡大间隙无限抵消；持续漂移与微小抖动回归保留。
- 广播锁预算新增孤立超时衰减，宿主反馈锁超时隐藏未保护字幕但不主动结束会话；准确区分领取失败原因；暂停在回调内进行第二次有界尝试，后续重试节流，终态锁等待增至 1 秒。持续竞争、真实失权和非超时错误仍按原安全策略处理。
- 127 项 Python 门禁、135 个 shell 语法、12 个 Python 语法检查及独立算法模型通过。新增 Swift 测试已接入现有 211 组计划，但本机无 swiftc/Xcode，未运行 Swift 或生产编译。未上传 GitHub。详见 `Tests/review-build110-consolidated21.md`。

### Consolidated 22 (Build 110)

延续 C21：修正广播生命周期登记/执行顺序、实时相机空语言集合、
短语保存失败仍关闭编辑器的问题；共享配置文件备份排除加强，
明确广播在宿主被关闭后仍可能继续识别。E-01 明文问题仅部分缓解，
E-02 宿主死亡自停未修；未更改后台持续授权策略或签名权限。
127 项 Python 工程测试通过；Swift/Xcode/真机/真实 API 未验证。
详情见 `Tests/review-build110-consolidated22.md`。

### Consolidated 23 (Build 110)

延续 C22：历史容量与整批保存收紧，保护已有收藏；近期保存失败提示
不被后续成功清除；超长事件 ID 在 CryptoKit 环境下以独立 SHA-256
标识去重；连续面对面口译使用两段完整上下文；备份读取/解密预检移出
主线程。未改变签名声明、安全门禁或生产 CI 计划。127 项 Python
测试通过；Swift/Xcode/真机/真实 API 未验证。详见
`Tests/review-build110-consolidated23.md`。

### Consolidated 24 (Build 110)

延续 C23：最近有效 OCR 原文保留（区域/全屏分开），面对面 OCR
原文可单独查看；配置备份增加可选自定义术语，显式勾选恢复及冲突保护；
SSE 按行或 4096 字节暂存解析写入（网络仍逐字节迭代）；术语正则
有界缓存、密钥错误分类及 SSE 诊断加强。127 项 Python 工程门禁通过。
未修改签名权限、生产 CI 或回归计划；Swift/Xcode/真机/真实 API 未验证。
详见 `Tests/review-build110-consolidated24.md`。

### Consolidated 25 (Build 110)

C24 收敛复核：Google NMT 三处统一规范化判据；设置术语文件有界读取
与格式检查移至 utility worker，取消/过期结果隔离，保留预览及确认密钥
复查。127 项 Python 门禁通过；新增 Swift 正反例未执行。无生产编译或
GitHub 上传，未改变签名声明或回归计划。详见
`Tests/review-build110-consolidated25.md`。

### Consolidated 26 (Build 110)

备份读取、加密导出及解密统一任务生命周期，取消后等工作退出才释放槽，
过期结果禁止发布；每次导入重新确认可选偏好恢复。备份页拆分类型推断
表达式。原加密、密钥复查、文件限制与配置恢复均保留。127 项 Python
测试通过；9 类源码守卫变异被拒绝，Swift/Xcode 尚未执行。
详见 `Tests/review-build110-consolidated26.md`。

### Consolidated 27 (Build 110)

原生实时同传完整双侧中断/恢复标记与重连容量预检；配置撤销时按
已有中断状态标记。广播扩展只在收到明确发布回执后清竞争预算，
拒绝快照不再假成功；保留原 Void 兼容入口。127 项 Python 门禁、
7 组源码守卫通过，9 类新增反向变异被拒绝；Swift/Xcode 未执行。
详见 `Tests/review-build110-consolidated27.md`。

### Consolidated 28 (Build 110)

备份与独立术语导入/导出统一密钥扫描，保留原始文本检查并逐个解码
有效百分号转义，避免无关畸形转义掩盖密钥；术语预检的钥匙串盘点
移入后台任务，服务商/凭据版本变化则拒绝过期预览，最终确认仍实时
复查。127 项 Python 工程门禁、11 类新增源码守卫变异通过，Swift/Xcode
未执行。详见 `Tests/review-build110-consolidated28.md`。
