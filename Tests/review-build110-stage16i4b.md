# LinguaBridge AI v0.9.11 Build 110 — Stage 16I-4B

## 实际回归
继承 16I-4A 的 24/176 组通过证据。A 检查点 SHA-256 清单验证通过；原计划 SHA-256 不变。本轮使用原 runner 第二分片索引 22–43（含端点）22 组，全部通过。四批真实日志及 JSON 存在 `Tests/stage16i4-evidence/shard02-part01` 至 `shard02-part04`。累计核对所有 run.json、summary.json、单组 JSON 及日志存在性，46 个不同组通过、0 失败/超时、130 未执行；下一分片从索引 44 开始，174–175 已通过无需重复。组数不是单独断言数，也不是 iOS 原生测试通过数。

本轮覆盖 Stage10B/C/D、LiveSmoke、APISmoke、Stage11Z smoke 和 11U/V/W/X/Y/Z replay、BackupSmoke、Build110Smoke、Stage10A、Stage11A/B/D/E/F/G/H smoke。未修改生产代码、测试计划、原 135 项审核台账或工程配置，未上传 GitHub。

## 独立局部复审：配置迁移
- `Backup.swift` 中 ConfigurationBackup.decode 校验版本、偏好和快照字段，并扫描常见密钥格式；合并使用 credentialScope，新增服务商生成新 UUID；ConfigurationSnapshot.persisted 在写入 canonical 前校验。ConfigurationSnapshot.commit 使用先配置后凭据、失败补偿机制。跨存储进程终止窗口、孤儿密钥以及真正 iOS Keychain 行为仍待验证，原台账不关闭。
- **16I4-R02（建议中等，关联 R01 与 F-01/F-02）**：`ConfigurationSnapshot.load` 依次调用 `LocalJSONStorage.load` 迁移三个旧键，之后才调用 `legacy.persisted(in:)` 执行整体语义校验。如果旧收藏表包含不存在的服务商 ID，三份旧 UserDefaults 已被迁移为中间 JSON，旧键已删除，但 canonical 快照创建失败。独立探针 `LegacyConfigurationMigrationProbe.swift` 实际输出 `rejected=true, legacyRemoved=true, intermediateFilesCreated=true, canonicalAbsent=true, orphanRetained=true`，见对应日志。原值仍保留在中间 JSON，不能称为数据丢失。与 R01 的共同根因是语义校验晚于迁移副作用，但本例涉及三份配置的整体一致性。
- 建议集中修复时，先只读地收集三个旧值，完成联合校验，再原子写 canonical，成功后才清理旧键；保留可恢复的数据，覆盖非法关联、部分失败、重试及已存在 canonical 的用例。此次不修改生产代码，保留 R01/R02 交叉审核。独立探针是复现证据，不计入原 176 组的通过数。

## 剩余工作
130 组回归、完整源码复审、三 AI 交叉审核、集中修复、GitHub 上传及正式编译、IPA 真机验证。当前 Linux Swift 环境无 Xcode/iOS SDK，未进行原生编译、实际 API 付费请求或真机验证。
