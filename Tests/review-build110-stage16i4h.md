# LinguaBridge AI v0.9.11 Build 110 — Stage 16I-4H 最终便携回归报告

## 实际执行与完整证据
- 上轮16I-4G的1337项SHA-256全部通过；本轮执行原计划索引154–173（20组，7+7+6），全部通过。索引174–175在16I-4A已经优先执行，未重复计数。
- 累计28个实际运行目录的run.json、summary.json及176份单组JSON逐项核对，所有组名与原计划一一对应、无重复无遗漏；每组日志存在，结果全部passed。176通过、0失败或超时、0未执行。不是176个原生XCTest，也不是所有功能的覆盖率。
- 原计划SHA-256: d575546b77b360bd200d1f09c6d4370b3522e24a63fefbf2677269c9e9bfa9ac。
- 原16I-3的939个文件：938个与原ZIP逐字节一致，仅README追加检查点说明；135个原审核编号保留（Muse 121、Gemini 8、Dola 6），台账与独立原副本逐字节一致。未修改生产代码、配置、构建脚本、原计划或原台账。
- 本轮最后20组日志：Tests/stage16i4-evidence/shard08-part01 至 shard08-part03；累计清单：Tests/stage16i4-evidence/progress.json。所有原测试结果保存于同一证据目录。环境为Linux x86_64、Swift 6.2.1、Python 3.13.5；无Xcode/iOS SDK。

## 定向复审结论及新增问题（独立于176组）
- R01（中等，建议评级）：API.swift 的 LocalJSONStorage.load / UsageLedger.read 旧Token用量先迁移后语义校验。独立探针 LegacyUsageMigrationProbe.swift，日志 legacy-usage-migration.log。无效记录未显示，旧键已移除且无效新文件存在；没有证明数据丢失。
- R02（中等，建议评级）：Backup.swift 的 ConfigurationSnapshot.load 旧服务商、收藏、短语分别迁移后才整体校验。探针 LegacyConfigurationMigrationProbe.swift，日志 legacy-configuration-migration.log。非法关联导致canonical创建失败，旧值保留在中间文件，不称为数据丢失。
- R03（中低，建议评级）：PositionedTranslation.swift 的 OCRPhotoImport.read 未检测读取期间等长原地改写。探针 FileImportMutationProbe.swift，日志 file-import-mutation.log。在普通临时文件复现混合字节读取；未证明真实iOS文件提供者可重现或混合JSON通过语义校验。16I-3报告已注明同大小改写限制，16I-4F提供独立复现。
- 额外定向通过：历史迁移3项、存储限额5项、配置恢复4项、文件读取3项、备份合并与密钥隔离5项，共20项正向/保护检查；另3项问题复现。详见16I-4A至4G各报告、7个Swift探针和对应日志。以上不计入176组，也不能替代全面源码复审。

## 必须保留给三个AI独立交叉审核的事项
Gemini session resumption/goAway、OpenAI session.updated输出配置回显与目标语言限制、网络切换和录音连续性、12秒反向采集边界、配置/Keychain跨存储崩溃间隙、损坏文件隔离恢复、原生OCR/Speech/PiP长时间阻塞、同步IO与主线程负载、ScreenCaptureKit实验路径原生SDK/后台/PiP、实际隐私披露及VAD上游许可。原台账所有ID均保留，不把135个条目当作135个独立已确认Bug。请独立按源码核实、归并同根因，保留误报或证据不足项。

## 发布状态
便携回归完成，不代表源码复审全部完成或可正式发布。未执行Xcode原生编译、6个hosted XCTest、签名/Entitlements实际验证、真实API请求/Keychain、真机权限及后台/PiP测试；未上传GitHub，未生成IPA。默认仍为ReplayKit，新版ScreenCaptureKit路径是显式实验开关。按用户原计划：先交给Gemini、Dola、Muse独立审核，再统一修复已确认问题，复跑受影响测试，正式构建与真机验证。
