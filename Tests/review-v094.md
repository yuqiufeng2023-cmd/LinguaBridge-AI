# LinguaBridge AI v0.9.4 — Gemini 复审处理报告

基础：v0.9.3 原始完整 Xcode ZIP。范围：仅针对 Gemini 具体发现的小补丁，未运行任何 Swift 编译、测试程序、Xcode、真实 API、云端构建，未上传 GitHub。

| 复审问题 | 判定 | 本版处理 |
|---|---|---|
| 1 历史初始化覆盖 | 首次直接初始化属性不触发 didSet；原报告的覆盖路径未证实 | 写入许可默认 false，读取成功才开放。原损坏文件和旧备份保持，不改存储格式或加密等级。 |
| 2 WebSocket error:null | 可由 JSON 解析语义确认的缺陷，真实服务是否发送该字段尚未验证 | 跳过 NSNull，保留真实 error 对象与 OpenAI type:error 分支；增加 5 项离线断言。 |
| 3 250ms 语言检测防抖 | 低风险：编辑会清除旧译文，主要影响检测未完成或低置信度情况下的对比入口 | 缓存按精确输入匹配；点击时必要才同步检测；无法识别则提示手选。对比 sheet 使用固定原文及语种快照，采用结果前复核。 |
| 4 APISmoke.swift 截断 | 审查文本读取范围不足，原 ZIP 中 538 行完整 | 无需修改该文件；与原 ZIP 字节一致。 |
| 音频/键盘/内存/iOS SDK | 潜在风险，缺少真机与 Xcode 验证 | 保留 v0.9.3 已有防护；不根据泛化建议重新重构。 |

## 修改文件
- LinguaBridge/LinguaBridgeApp.swift：Store 写保护和 TextTranslationPage 的比较请求。
- LinguaBridge/LiveProtocol.swift：过滤 NSNull。
- Tests/LiveSmoke.swift：两种 null 事件、两种真实 error 事件、OpenAI 显式 error 类型共五项新增断言，未执行。
- Tests/UsageSmoke.swift：损坏历史 JSON 与旧 defaults 数据不被读取失败覆盖的新增断言，未执行；这是存储层测试，不是 Store 初始化的端到端测试。
- LinguaBridge/Info.plist、LinguaBridge/Settings.swift、README.md：0.9.4 / build 94 版本和说明。

Swift 初始化规则：https://docs.swift.org/swift-book/documentation/the-swift-programming-language/initialization/

## 后续验证
1. Xcode 实际编译、swift test 和六组 smoke 测试；本版尚未执行。
2. 真机损坏历史文件读取与正常写入（使用隔离测试数据，不能破坏用户历史）。
3. 自动检测语言时快速翻译/对比、低置信度短句、对比期间修改原文及语言、采用译文。
4. 继续 v0.9.3 报告中的 Gemini Live 真接口、同传键盘、蓝牙切换、音频引擎、旧版本覆盖安装等验证。未完成的 v0.9.3 延后项继续保留，不声称本版为正式稳定版。
