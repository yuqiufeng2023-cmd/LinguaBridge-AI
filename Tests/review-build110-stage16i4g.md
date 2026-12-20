# LinguaBridge AI v0.9.11 Build 110 — Stage 16I-4G

## 实际回归
继承16I-4F的134组通过记录，1282项检查点SHA-256全部通过。本轮原计划索引132–153（含端点）22组全部通过，分8、7、7组三批；单组JSON、日志、run.json与summary.json位于 `Tests/stage16i4-evidence/shard07-part01` 至 `shard07-part03`。累计核对156个不同组的完整记录，156通过、0失败或超时、20未执行。覆盖Stage12A/B/C、15C、16B/B2/B3、16C1–C3、16D1/D2/D3/D3B/D4/D4B/D5/D6/D7、16E1 replay及smoke、16E2。下一offset154；174–175已提前执行，无需重复。原计划SHA-256不变，16I-3的939个文件中938个逐字节一致，仅README增加检查点记录；135项台账与原独立副本逐字节一致。组数不是单独断言数或原生iOS测试数。

## 定向复审：备份服务商合并与密钥隔离
新增 `Tests/stage16i4-evidence/BackupMergeBoundaryProbe.swift`，直接连接生产 API.swift、PositionedTranslation.swift、PhraseTools.swift、Backup.swift，使用纯虚构服务商及密钥文本，不访问网络或真实Keychain。5项独立测试通过：
- 相同UUID但不同服务商端点的导入记录重新分配ID，原服务商及其收藏不受影响。
- 规范化等价端点（主机大小写、默认HTTPS端口、末尾斜杠）匹配已有服务商，仅合并收藏。
- 温度参数不同则新建配置，不覆盖原记录。
- 百分号编码的已知密钥模式在导出时被拒绝。
- 显式提供的任意格式已知密钥在导出时被拒绝。

执行命令：`swiftc -swift-version 5 -warnings-as-errors LinguaBridge/API.swift LinguaBridge/PositionedTranslation.swift LinguaBridge/PhraseTools.swift LinguaBridge/Backup.swift Tests/stage16i4-evidence/BackupMergeBoundaryProbe.swift -o /tmp/backup_merge_16i4g && /tmp/backup_merge_16i4g`；实际日志 `Tests/stage16i4-evidence/backup-merge-boundary.log`。5项独立测试不计入176组。该范围未复现新的缺陷，不证明未知格式或多重编码的所有秘密均可被扫描识别；无真实Keychain操作。

## 后续
保留原135项台账与R01/R02/R03，待Gemini/Dola/Muse交叉审核后集中修复。下一阶段16I-4H执行最后20组并汇总。未修改生产代码、工程配置或原测试计划，未删除功能、未增加第三方依赖，未上传GitHub。Linux无Xcode/iOS SDK，未进行原生编译、实际iOS文件提供者验证、真实API请求或真机验证。完整源码复审仍未完成。
