# LinguaBridge AI v0.9.11 Build 110 — Stage 16I-4F

## 实际回归
继承16I-4E的112组通过记录，1227项检查点SHA-256全部通过。本轮原计划索引110–131（含端点）22组全部通过，分8、7、7组三批；单组JSON、日志、run.json与summary.json位于 `Tests/stage16i4-evidence/shard06-part01` 至 `shard06-part03`。累计核对134个不同组的完整记录，134通过、0失败或超时、42未执行。覆盖Stage9Q–9Z、Feature103、History、Polish、Stage11VMix、Usage、Apple桥接、Speech控制器及Stage9F/G/J/K/M。下一offset132；174–175已提前执行，无需重复。原计划SHA-256不变，生产、工程、构建脚本、原生/便携测试、135项台账及原计划与16I-3逐字节一致。组数不是单独断言数或原生iOS测试数。

## 定向复审：备份导入文件读取
新增独立 Swift 探针 `Tests/stage16i4-evidence/FileImportMutationProbe.swift`，直接连接生产 API.swift、PositionedTranslation.swift、PhraseTools.swift、Backup.swift，使用独立临时普通文件。正常文件读取、读取中缩短、读取中增长3项保护测试通过；额外复现新发现 R03（非176组回归的一部分）。

**16I4-R03：等长原地改写未被检测（建议中低风险，待交叉审核）。** `OCRPhotoImport.read` 在 `PositionedTranslation.swift:53–80` 通过文件类型、长度、EOF和fstat长度限制读取，未核对修改时间或其他内容稳定性标志。探针在1.5MB临时文件读取第一个1MiB块后，使用现有check回调确定性模拟另一个写入者，将整个文件改写为不同但等长的字节。读取返回前一版本首块与后一版本剩余块的混合内容且未报错。此为底层读取器的实际可复现缺陷，不等同于真实iOS文件提供者可重现，也未证明混合JSON通过备份语义校验、API密钥泄漏或用户数据损坏。OCR及备份共享读取器；建议后续评估文件描述符元数据、协调读取、稳定快照以及原生文件提供者限制，避免把元数据检查当作绝对原子性保证。原有R01/R02不关闭。

执行命令：`swiftc -swift-version 5 -warnings-as-errors LinguaBridge/API.swift LinguaBridge/PositionedTranslation.swift LinguaBridge/PhraseTools.swift LinguaBridge/Backup.swift Tests/stage16i4-evidence/FileImportMutationProbe.swift -o /tmp/file_import_16i4f && /tmp/file_import_16i4f`；实际日志 `Tests/stage16i4-evidence/file-import-mutation.log`。本探针的3项通过及1项缺陷复现均不计入176组。

## 后续
保留原135项台账、R01/R02/R03，按约定待Gemini/Dola/Muse交叉审核后集中修复。下一阶段16I-4G继续回归。未修改生产代码、工程配置或原测试计划，未删除功能、未增加第三方依赖，未上传GitHub。Linux无Xcode/iOS SDK，未进行原生编译、实际iOS文件提供者验证、真实API请求或真机验证。完整源码复审仍未完成。
