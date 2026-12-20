# LinguaBridge AI v0.9.11 Build 110 — Stage 16I-4 Fix 1

## 修复范围及变更
用户改为先修复自己已确认的缺陷，再进行三 AI 交叉审核。以 Stage 16I-4H 为基准，1387 项基准 SHA-256 校验通过。保留所有生产功能、版本及既有135项台账；历史测试日志是旧版本证据，并非修复版本的完整回归结果。

- R01（B-17/F-02）：API.swift 的 LocalJSONStorage.load 增加同一锁内验证回调，UsageLedger 在语义校验通过前不迁移；非法记录、读取或写入失败时保留原始数据，正常迁移仍先原子写入再移除旧键。错误类型的旧 UserDefaults 值也不再当作缺失（适用于此迁移和配置只读迁移路径）。
- R02（F-01/F-02）：Backup.swift 的 ConfigurationSnapshot.load 在同一存储实例递归锁下只读收集三个旧值，验证整体配置后仅原子写入 canonical。既有中间 JSON 仍优先；旧 defaults 与中间 JSON 原样保留为恢复源（有意不同于旧迁移的逐项写入及清除策略）。canonical 存在时仍禁止损坏/非法快照静默回退。原始 Stage16C1 测试相应更新两项预期，以验证不创建多余中间文件且保留旧 defaults；保留原测试中的恢复、容量、写失败、canonical 优先等断言。未实现跨进程事务或跨 Keychain 崩溃事务。
- R03（F-04/B-06）：PositionedTranslation.swift 的 OCRPhotoImport.read 读取后比较 fstat 的 dev/ino/mode/size 和纳秒级 mtime/ctime，并在最终取消检查后校验路径 lstat 的身份和元数据，拒绝一般等长原地改写、路径替换、截断、增长。恢复 mtime 后仍能检测普通 ctime 变化。保留 O_NOFOLLOW/O_NONBLOCK、原大小限制与取消检查。该机制非原子快照，不能保证低精度时间戳、特殊文件系统、恶意并发者等所有变化均被检测；iOS Darwin 分支及文件提供者仍待原生验证。

## 实际验证
- 新增 Tests/Build110Stage16I4Fix1Smoke.swift + run-stage16i4fix1-smoke.sh：29个真实临时文件与 UserDefaults 回归案例全部通过（Swift 5 模式、strict-concurrency=complete、warnings-as-errors）。含 R01/R02 非法旧值、正确迁移、失败保留、R02 中间文件/优先顺序、R03 等长改写、mtime 恢复、最后检查回调、原子路径替换等。
- 定向计划13组通过：历史176组中12组（BackupSmoke、HistorySmoke、PolishSmoke、UsageSmoke、16C1、16C2、16C3、16E6、16F2、16G4、16H2、16I3）+ 新组1。初次批量执行因外层工具超时未落盘最后16H2结果；12个已完成 JSON 保留，16H2 单独重跑通过并写出独立结果。合计13个不同组结果全部为 passed；不伪造初次 summary。日志和结果见 Tests/stage16i5-evidence/，其中原始复现探针和旧176组日志仍在原目录，不能当作新版本结果。新的专项测试也加入现有 GitHub workflow 最后一分片的独立步骤，未运行 CI 或上传。
- 9个便携生产文件 strict typecheck 及 Stage16H2 竞争测试通过；26个生产 Swift 文件（含扩展）逐文件 frontend parse 通过；不是 Apple SDK 编译。
- 上一版176组全通过；本修复版12个原组重新通过，其他164个历史组未重新执行。完整回归仍需继续。未运行 Xcode/iOS SDK、真实 API、Keychain、iOS 文件保护或真机。

## 保留事项
R01/R02/R03 已在便携环境修复并复测，不关闭原始135个广泛审核条目。其他尚未证实或需要独立协议/原生测试的问题不擅自判为已修复，包括 Gemini goAway/resume、OpenAI session.updated 回显目标语言、录音连续性与反向采集上限、配置/Keychain 崩溃间隙、损坏文件恢复及原生 OCR/Speech/PiP 阻塞。后续继续逐项确认和补修，然后对新版本执行完整回归，交叉审核，最后上传及原生构建。未修改 UI、删除功能或新增第三方依赖，未上传 GitHub，未生成 IPA。
