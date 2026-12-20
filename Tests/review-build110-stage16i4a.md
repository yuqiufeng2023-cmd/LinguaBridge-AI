# LinguaBridge AI v0.9.11 Build 110 — Stage 16I-4A 回归检查点

## 基准与范围
恢复 Stage16I3_REVIEW.zip（939 个文件，CRC 检验通过）；基准 manifest 938 项 SHA-256 全通过。26 个生产 Swift 文件通过 `swiftc -frontend -parse`。135 个原审核 ID 与独立台账逐字节一致。未修改生产 Swift、原台账、工程配置或回归计划；仅追加本轮报告、日志、探针、进度及新 manifest。

## 本轮实际回归
176 组原计划未改变。首分片 0–21 共 22 组全部通过；另优先复跑索引 174–175（16I2A、16I3）2 组通过。合计 24/176 组通过、0 组失败、152 组未执行。不是原生 Xcode 测试；历史组含 Swift 便携测试、模拟或静态检查，不能代替真机。`Tests/stage16i4-evidence/` 保存每组日志、JSON、分批 summary 和 `progress.json`。下一段从 offset 22 开始（第二分片），执行至索引 173 为止，避免重复计算已通过的末尾两组。

## 独立源码复审（局部，非完整）
- BackupView.swift → OCRPhotoImport.read：复核 2 MB 限制、普通文件、O_NOFOLLOW/O_NONBLOCK、读取前后大小检查，解码发生在读取成功后；同大小并发变更不能保证检测，iOS 文件提供商的物化与访问尚待原生测试（旧问题保留）。
- UsageReceipt：复核 CFBoolean 拒绝、负数/小数/越界拒绝、Gemini thoughts 加和上限、费率检查。UsageLedger 保留串行 I/O、16 MiB 上限、先落盘再缓存、无效磁盘文件拒绝显示。现有解析基于 Foundation 数字精度。
- 新复现问题 16I4-R01（建议中等，归入 B-17 / F-02 数据恢复边界，不改变 135 原 ID）：`UsageLedger.read` 先调用 `LocalJSONStorage.load`，该函数先解码旧 UserDefaults 数据并 `save` 为新文件、删除旧键，之后才由 ledger 校验 `hasValidCounts`。若旧记录含负数等可解码但语义非法的 Token，迁移仍会发生，之后才拒绝展示并报错。独立探针实际输出 `error=true, empty=true, legacyRemoved=true, invalidFileCreated=true`；非法记录仍在新文件中，不宣称数据已丢失。建议交叉审核后先语义校验再迁移，迁移失败保留旧键和原数据，增加正常/异常/失败迁移用例。此次未修复，不关闭原问题。

## 尚未完成
152 组原回归、完整源码复审、Gemini/Dola/Muse 交叉审核、此前暂缓的协议/录音连续性/配置与 Keychain/原生 OCR/Speech/PiP 等问题的集中修复。Linux 无 Xcode/iOS SDK，未进行原生编译、API 实际付费请求、GitHub 上传、IPA 或真机验证。
