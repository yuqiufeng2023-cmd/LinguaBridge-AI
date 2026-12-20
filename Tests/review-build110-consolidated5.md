# LinguaBridge AI v0.9.11 Build 110 — 集中修复第五检查点

## 修复范围（E-10，部分补修）
- 基准 Consolidated4 原始1956文件ZIP。普通文字、面对面口译、同传键盘及手动截图入口原有请求身份未完整包含全局提示词、场景和术语表；修改同一服务商的钥匙串密钥也不一定改变 Provider。手动截图原先没有 `authorizePart`，可能在配置或源内容变化后继续提交后续段。
- 参考 Apple AppStorage https://developer.apple.com/documentation/swiftui/appstorage 和 Android 不可变 UI 状态 https://developer.android.com/topic/architecture/ui-layer；独立 Swift 实现。API.swift 新增 CloudTextSettings，显式冻结提示词、场景、术语及内存密钥版本；复用已有 TranslationPreferences.Snapshot。KeyStore 新增字节精确比较及使用系统 CryptoKit 的临时指纹（不持久化）。Store 在密钥编辑尝试或配置恢复后更换非秘密版本 UUID；保守地使当前云端请求失效，包括无关服务商的密钥编辑。该版本不是外部 Keychain 变化的持续监控。
- LinguaBridgeApp.swift、Live.swift、ScreenshotTools.swift：传入冻结的 preferenceSnapshot；提交后续分段及接受最终译文前重新读取、比较密钥；已完成的自动键盘草稿复用前校验密钥指纹。AppStorage 变化使旧任务身份失效。手动截图单独跟踪翻译任务 ID，避免仅修改提示词时取消正常 OCR；切换图片使旧翻译任务失效。
- 保留原文与已有历史；不自动重传已发送请求。Apple 离线口译的身份不依赖云端密钥及提示词，普通文字页保留原有其他取消规则。已完成普通文字译文仍按原引擎标签保留，不把历史译文伪装成新配置的结果。

## 实测（Linux，非 iOS 原生）
- 最终新增207项冻结设置、语言路由、离线隔离、真实 UserDefaults 测试及密钥字节比较断言，32项源码接线检查；Swift 5、-O、严格并发检查、警告视为错误。此处未调用真实 Keychain 或 API。
- 6组历史定向回归退出码均0：Stage14E（8577断言，11接线）、Stage15C（135断言，16接线）、Stage16G1（515断言，17接线）、Stage16G4（338断言，16接线）、Fix12A（18断言，10接线）、Fix12H（113断言，29接线）。前3组中 Stage16G1 最初因旧代码字符串位置检查失败，保留日志；更新静态检查以验证新的密钥读取和分支顺序。Stage15C 静态检查同步跟进新的截图授权路径。未降低策略断言。新增专项接入现有CI配置，未运行GitHub Actions。
- 26个生产 Swift 文件 frontend 语法解析通过；这不是原生类型检查、构建或真机执行。最终日志在 Tests/consolidated5-evidence/，旧版历史日志原样保留。

## 台账
- E-10 上述4类入口部分补修，仍保留源码/性能复核；E-09 复跑Stage16G4真实文件/路由回归后转入原生验证，非关闭。B-16跨进程竞争仍待复核。原135项台账保留，17项源码/性能、40项已有措施待验证、67项原生/服务/构建验证、11项产品选择/未确认。

## 限制和后续
- 密钥每段及最终结果重新读取可能增加同步 Keychain I/O；未实测 iPhone 性能。流式预览通过版本和设置匹配过滤，不对每个增量重新读取 Keychain；外部变化可能在最终拒绝前短暂产生预览。不能保证跨进程设置读取的原子性，也未涵盖所有屏幕/媒体入口和已连接的语音 WebSocket 会话。正在执行的已发请求可能计费；不声称绝对阻止重复计费。
- 尚未改动网络逐字节读取、配置编码内存、跨进程邮箱原子性等其他17项。原生 CryptoKit/Keychain、SwiftUI AppStorage 变化回调、真机、完整176组回归及原生编译待验证。未删除功能、未增加外部依赖、未上传GitHub。
