# Build 110 · Consolidated 25 — C24 convergence and remaining targeted fixes

基线 C24 完整源码 ZIP SHA-256：
`25b0da7c04d62b76ce6ac4e552757bcdd73616364972a6cbf6adb56e8acd662c`。
本轮不上传 GitHub、不 dispatch、不生产编译、不签名、不调用真实 API。

## 本轮实际修复及边界

1. **Muse API N-3 / U-09 局部**：Google Cloud Translation 的编辑、文本模型预检、请求三处使用同一 `supportsGoogleNMT` 判据。保留现有去首尾空白语义且严格区分大小写；只接收规范化后的 nmt；不放行 base、NMT 或别名；请求体仍固定 nmt，原 HTTPS、域名、凭据、长度、语言、段数保护均保留。Store.update 已通过 migratingRetiredModel 规范化保存，无需重复修改。其他模型能力问题不算关闭。
2. **NEW-L4 / U-05 局部**：术语 UTF-8 文件读取、格式检查移至 utility worker；security scope 在 worker 内打开并 defer 关闭，沿用 64 KiB、有界无 symlink/文件变更检查的读路径。读取任务单槽，取消为协作式，在返回前仍占槽，防止连续取消重试造成任务堆积。回到主线程后必须匹配任务 ID、未取消、原术语未变才检查全部现有/残留密钥和打开确认；确认时再次验证原术语及密钥，失败保留旧术语。离开设置期间请求取消；文件提供者若阻塞，不能保证即时取消。导出及最终 Keychain 检查仍同步，故 U-05 仍部分，不能声称消除所有主线程 I/O。确认文案只计算一次 review；主界面去重计数与 review 原始计数语义不同，保留二者。
3. **E-01/E-02/N-1**：核对 C24 终态通过带空文本 stopped 快照替换 OCR 文本，C25 保留。C22 备份排除缓解未变；运行态共享邮箱仍明文且持锁失败可能无法写入终态，未加密。宿主死亡后扩展无固定时长/独立心跳，保留明确披露，未关闭。目录 fsync 不擅自降级，无真机证据。证书 5 条 App Group 值未确认。

## 新增回归证据

- Build110Smoke：现有 URLProtocol 模拟真实 API 路径测试扩展为三个允许字符串、六个不允许字符串，拒绝例不得发出请求；其他模式不能通过 NMT 属性。
- Build110Stage16I3Smoke：同生产有界文件读器/术语解析器真文件正反例，覆盖 UTF-8、取消、symlink、空、无效 UTF-8、无效术语、超限，失败源文件保持原状。
- run-stage16i3-smoke：增加源码接线断言（不等同 SwiftUI 行为）；保留原断言。新增代码依旧位于原 211 组计划内。

实际执行：Python release 53、dependency 37、runner 28、SDK 9，合计 127/127；依赖静态及计划矩阵检查 exit 0；135 shell 及 12 Python 语法检查；六组原 smoke 源码守卫 exit 0；独立 Python 差分/边界模型与 C24 保留检查，新增 NMT/异步预览决策模型。模型不等于 Swift 执行。swiftc/Xcode 不可用，所有 Swift smoke、新增正反例、211 全量和 11 原生 XCTest 未执行，真实 IPA、全能签、设备、真实 API 未验证。

## 累计交叉核对及发布门

证据包含 C24→C25 差异、C19→C25 文件 SHA/权限差异索引、C25 源文件清单、135 编号索引、原始日志和退出码。C19 原表 26/86/15/8（关闭 0/135）只是原 Muse 口径，不能因若干新代码修改自动上调，也未冒充重新独立逐项审核全部 135 项。C20–C24 详细改动见各原 review。C25 不修改签名权限/工程结构/工作流/回归计划，不删功能。

建议冻结此快照，先做独立审核及受控 Mac/Xcode 测试（生产编译另行授权），对签名、真机隐私/长时行为、API 做实证。正式发布仍未通过验收门。
