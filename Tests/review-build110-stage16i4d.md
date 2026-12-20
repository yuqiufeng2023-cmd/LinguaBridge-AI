# LinguaBridge AI v0.9.11 Build 110 — Stage 16I-4D

## 实际回归
继承 16I-4C 68/176 组通过证据。C 检查点1117项 SHA-256 全部通过。本轮原计划索引66–87（含端点）22组全部通过，分8、7、7组三批；日志、单组JSON、run.json和summary.json保存于 `Tests/stage16i4-evidence/shard04-part01` 至 `shard04-part03`。累计核对90个不同组的完整记录，90通过、0失败/超时、86未执行。覆盖Stage6的5组、Stage7的4组、Stage8A–8M的13组。下一offset88（Build110Stage8NSmoke）；174–175已通过，无需重复。原计划SHA-256不变，原始16I-3生产/构建/原生与便携测试相关文件、135项审核台账及计划共51个文件逐字节一致。组数不是单独断言数或原生iOS测试数。

## 定向复审：本地 JSON 存储容量边界与失败保护
核对 `LocalJSONStorage` 的 existing/load/save 及生产调用点：用量、历史、配置读取及写入均传入对应容量限制；有界读取多读最多1字节以发现超限；写入完成才删除旧键。R01/R02 的语义验证顺序问题未因此解决。

新增独立 Swift 探针 `Tests/stage16i4-evidence/StorageLimitBoundaryProbe.swift`，直接连接生产 API.swift 的存储实现，使用独立临时目录与 UserDefaults suite。5项实际通过：超限旧数据保留且不创建新文件；恰好容量限制的旧数据成功迁移；超限 canonical 拒绝回退且保留旧数据与文件；超限写入拒绝并保留两份数据；目录创建失败不移除旧数据。命令 `swiftc -swift-version 5 LinguaBridge/API.swift Tests/stage16i4-evidence/StorageLimitBoundaryProbe.swift -o /tmp/storage_limit_16i4d && /tmp/storage_limit_16i4d`，日志 `storage-limit-boundary.log`。这5项额外证据不计入176组。定向复审未发现新增已确认缺陷，但不证明所有I/O故障、进程崩溃间隙、iOS文件保护或损坏恢复均安全。`existing` 不检查内部文件类型，常规应用沙盒之外的非普通文件或符号链接场景未验证，不将其宣称为可利用漏洞。

## 后续
R01/R02及原135项台账保留，待Gemini/Dola/Muse交叉审核后集中修复。继续86组回归及完整源码复审，再交叉审核、集中修复、GitHub上传及正式编译、IPA真机验证。本轮未修改生产代码、工程配置或测试计划，未删除功能、未增加第三方依赖，未上传GitHub。Linux无Xcode/iOS SDK，未进行原生编译、真实API请求或真机验证。
