# LinguaBridge AI v0.9.3 — 八类独立审查意见处理报告

基线：v0.9.2 完整审查版。新版本包含 v0.9.1 云端构建 #2 的既有修复，但 **本次修改没有经过 Swift 编译、Xcode 编译、XCTest、离线 Swift smoke tests、云端构建、真实 API 或真机验证**。下文“已修改”只表示补丁写入源码，不表示已通过测试。按用户要求不上传 GitHub，不生成 IPA。

## 1. 编译与系统兼容

- 已修改：`InterpreterView.mic` 和 `sendDraft` 中三目表达式显式使用 `EditSide.local/remote`，避免可选枚举成员推断歧义。
- 保持：Xcode project 的部署目标 iOS 18.0、Swift 5 语言模式、Bundle ID `com.linguabridge.ai.interpreter`、所有原有生产源码引用均不变。
- 暂缓：Swift 6 音频 tap 隔离重构；`allowBluetoothHFP` 与 `supportedModes` 的 SDK/可用性迁移；App Intents 静态属性重构。这些是审查提出的升级风险，不是本版已验证的编译错误。需要 Apple SDK 验证后处理，避免在当前尚未编译的版本引入额外风险。

## 2. B1–B10 功能问题

| 编号 | 处理状态 | 修改或取舍 |
|---|---|---|
| B1 | 已修改 | 文字页采用对比译文时，原文双方统一 trim 比较。 |
| B2 | 已修改 | 草稿按面板侧+语言暂存在共享 Store，切后台、离开页、取消编辑后可重新打开；发送/明确清空时删除对应草稿。仅驻内存，不进入磁盘/备份，进程被杀仍可能丢失。 |
| B3 | 已修改 | 自动语言检测取前 500 字，250 ms 防抖；缓存结果，发送时重新检测；置信度不足时继续使用自动识别。 |
| B4 | 已修改 | 对比页缓存可用密钥的布尔状态（不缓存密钥内容）；出现、回前台、配置变更和发送时刷新，实际请求前再核查权限、模型和密钥。 |
| B5 | 已修改 | 空白提示词过滤；API 层 trim 并限制最多 2000 字符。 |
| B6 | 已修改 | 结构化文本输入 JSON 加 withoutEscapingSlashes，保留 URL 等文字中的斜杠表达。 |
| B7 | 已修改分段算法 | 分段边界按空行、句末、空白降级选择；仍保留 4000 UTF-8 字节保守上限及用户输出 token 约束，未直接增到 16 KB。 |
| B8 | 已修改 | 文字页、截图页剪贴板没有有效文本时不覆盖原文。仍可能出现 iOS 系统粘贴权限提示。 |
| B9 | 已修改 | Live 页存在活动会话或未保存字幕时禁用下滑退出，关闭按钮弹确认，用户可继续并先停止保存。重新开启新会话覆盖旧字幕仍需用户先保存。 |
| B10 | 部分修改 | 收藏迁移变化立即保存；截图读取后的解码失败明确提示。历史导出在 body 中计算、旧 TextInputView/InterpreterTheme 等死代码清理暂缓；保留旧代码便于兼容性审查。 |

## 3. 同传页键盘、发送与双向逻辑

- 白色/系统卡片设计、五栏导航、上下双方直接编辑、对应麦克风变发送箭头、上方 180° 翻转均保留。
- 编辑时给当前面板更高布局优先级，另一侧最大高度 70 pt；增加面板内发送按钮；焦点设置前 Task.yield；编辑中的草稿按面板语言保存。
- 按输入方向执行翻译；长达至少 12 字的输入防抖检测另一侧语言并提示，不自动交换方向，不阻止用户发送。
- 硬件键盘隐藏、TabBar 动画、小屏布局和 VoiceOver 需真机。未使用后台宽限任务；后台仍停止麦克风并取消请求，以保持原有明确的隐私/计费行为。外接键盘收起后仍可使用取消按钮退出编辑。

## 4. Gemini / API

- G1 已修改：专用 `live-translate` 模型在 WebSocket `setup.generationConfig.translationConfig` 中传 `targetLanguageCode` 和 `echoTargetLanguage: false`；仍允许通用 Live 模型按原协议使用。新用户初始推荐 `gemini-4-live-translate`，已保存自定义 ID 不覆盖，请手动更换。中文目标使用 Google 文档的 `zh-Hans`/`zh-Hant`；葡萄牙语保留地区；意大利语使用 `it`。专用 Live 只收音频，打字仍走独立普通文本 API。
- G2 已修改：针对已知 Gemini 4 Hydrogen/Neon/Carbon 家族在 GenerateContent 使用 `thinkingConfig.thinkingLevel = LOW`，不发送温度/topP/topK；界面提示。旧模型和未知未来模型保持现有逻辑。实际费用、延迟、输出上限仍需真实 API 验证。
- G3 部分修改：新增 Imagen、Veo、Embedding、Lyria、Omni 专用模型前缀排除；服务商列表继续依据 generateContent 能力筛选，未知手动模型保留。未增加每次首次使用自动 GET models/{id}，避免自定义端点兼容性和额外请求/延迟，后续可在明确的模型连接测试中增加能力检测。
- G4 已修改：识别 promptFeedback.blockReason，显示固定安全/策略阻断提示，不直接展示服务端原始错误内容。
- 位置翻译：Gemini 增加 responseMimeType: application/json；OpenAI 结构化输出暂缓，保留现有 JSON 验证，避免强制所有兼容模型支持 schema。
- OpenAI 实时事件、DeepSeek ID 迁移与关闭 thinking 保留，未进行额外协议替换。
- 核对资料：Google Live Translation 官方 WebSocket 示例与语言代码列表 https://aistudio.google.com/docs/live-api/live-translate ；Gemini 4 Hydrogen 模型说明 https://aistudio.google.com/models/hydrogen 。查询文档不等于验证账号权限或 API 实际响应。

## 5. API Key 与隐私

- 保留 Keychain/服务商作用域、HTTPS、禁止自动重定向、本地 HTTP 不携带 Key、固定错误提示、响应密钥防护。新模型功能未修改网络认证/密钥存储路径。新增草稿和会话上下文仅存内存；配置备份新字段不包含 Key。
- 截图仍使用原有文件保护、10 分钟有效期与访问时清理；App 挂起时无法保证准时清理。未添加后台常驻任务。
- 不降低 `.completeFileProtection`。锁屏时可能需要解锁重启；保留错误保护，避免误覆盖旧文件。
- 未改变 iCloud/设备备份策略，未自动排除历史与配置，避免未经用户确认影响恢复。后续可提供独立的隐私选择。
- 静态变更未证明整个 App 无泄露风险，仍需独立审查和真机验证。

## 6. 异步与崩溃

- Live `scheduleBuffer` 与 `play` 前检查 `engine.isRunning`，异常时安全停止并保留已有字幕；只能降低音频路由变化风险，检查与播放之间仍存在系统异步竞态，不能保证不闪退。
- 捕获缓冲从 24 到 40 块；仍限制积压、丢块时停止，不静默吞掉音频，不无限积压或补发。原有可选网络重连继续保留。
- 语音识别监听音频路由丢失及本录音引擎配置变化，异常时明确停止；监听与会话 ID 绑定，取消时移除订阅。换耳机时当前尚未最终确认的部分文字仍需真机检查。
- 耳机检查仍位于音频会话激活后；提前检查可能误判尚未激活的蓝牙路由。多 SpeechController 全局音频会话所有权仲裁、Swift 6 tap 重构暂缓，需完整生命周期测试。

## 7. 旧功能兼容

- 默认外观仅在未保存偏好时跟随系统；浅色（白色卡片）、深色选项继续可用，已有用户保存的外观不强制重置。旧渐变主题只作为历史兼容字段。
- 旧 version=1 配置备份增加可选 appearance、textSource、textTarget、textStyle 四字段。旧备份缺字段时不覆盖新设置；导入语言 ID 在 UI 层核对，目标与源语言重复时恢复 auto。仍不包含 Key。
- 工程 Bundle ID、Swift 版本、部署目标、Keychain 代码、原有存储键、旧备份合并规则、历史/拍照/截图/常用短语/模型收藏等保留；覆盖安装与数据读写仍需验证。

## 8. 准确率与稳定性

- 普通文字页发送时传可信自动检测源语言；同语种时在请求前确认，允许用户覆盖错误识别。
- 连续听译仅在同一活跃会话、同一服务商配置和同一方向时，将上一成功段的末尾原文/译文（各最多 300 字符）作为结构化参考发送给同一服务商；停止时清除，不跨模式、会话或不同配置传递。普通手动双屏不自动发送旧对话；每段文本仍单独译出。
- 单次语音与连续听译提示模型原文可能含识别错误，不凭空补全；使用普通翻译页的正式/口语风格，正式时提醒意大利语 Lei / 中文 您，保留原文语气。
- 文字页与同传页对目标语言和 ASCII 数字串变化作非阻断提示。仅启发式比较，不能核实语义、日期、金额、单位或识别所有本地化格式；可能误报/漏报。绝不自行改写译文。
- 语音识别增加 addsPunctuation 与 dictation。未自动把整个用户提示词当成 ASR 词表；自定义词表、SpeechAnalyzer、OCR 段落合并、历史异步写入暂缓，需性能/权限/语言专项测试。
- 429/5xx 不自动重试普通付费翻译请求，保留用户手动重试，防止重复计费。

## 新增回归断言（未执行）

- `Tests/LiveSmoke.swift`：四种 locale 目标码与专用模型 translationConfig，通用模型不被误加专用配置。
- `Tests/APISmoke.swift`：URL 不转义斜杠，专用媒体模型排除，Gemini 4 低思考档及温度移除，单段可接收上一段有界上下文。
- `Tests/BackupSmoke.swift`：新外观/语言/风格往返、无效外观拒绝、旧字段兼容。

## 后续独立审查与真机验收

优先审查新 SwiftUI 状态/任务生命周期、音频 Combine 订阅与 Swift actor 隔离、Gemini 4 的实际 GenerateContent 和 Live 会话协议、备份兼容、旧版本覆盖安装。建议再检查新加入的草稿键、数字启发式和连续上下文边界。先完成独立源码审查，收到用户确认后才运行编译。
