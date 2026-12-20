# Build 110 · Consolidated 26 — backup operation lifetime convergence

C25 complete source ZIP baseline SHA-256:
`a345c56ebed40461c99fd9726f89b0bb2e37346e1312a159af054cf3180b4263`.
本轮不上传 GitHub、不 dispatch、不生产编译、不签名、不调用真实 API。

## 已确认的缺陷与修复

- C23 的备份读取/解密有 generation 检查，但加密导出未检查页面退出；
  加密完成的旧回调仍能设置 document/exporting 触发文件保存 UI。
  C26 导入、解密、加密统一使用 BackupOperationGate 和同一个
  WorkerResult 任务入口。主 actor 负责状态与 UI，utility detached worker
  只返回 Sendable 数据。成功/错误均验证当前 token 与未取消，过期 finish
  不能释放别的任务。取消/离开页面使当前结果立即失去发布权；任务真正退出
  才释放本页面任务槽，避免在同一页面连续取消重试造成任务堆积。
- 原有 security-scoped URL 生命周期、64 KiB 术语导入、备份文件
  2.8 MB 限制、普通文件/symlink/变更检测均保留。备份 reader 增加取消检查，
  KDF 前后及解密后检查取消。固定 PBKDF2/AES-GCM 参数和密码要求不变。
  KDF、钥匙串或系统文件提供者的同步调用不能保证即时中断，现只隔离
  结果而非声称强制终止系统操作；任务槽是页面状态级的，不是跨页面进程全局锁。
- 防止正在读取/加密/解密或文件选择/导出时提交配置恢复；每次新导入的
  UI/朗读偏好恢复和术语恢复默认不勾选，避免前次选择被无意继承。
  密钥复查、过期术语预览校验、配置成功后才应用偏好、原有合并及恢复路径保留。
  明文导出仍采用原同步编码/Keychain 检查，不能宣称 U-05 完全关闭。
- BackupView Form、导出 Section、导入 Section、预览分离为独立
  some View/@ViewBuilder 表达式，保留控制项、状态绑定、文件选择器挂载顺序，
  降低单个 SwiftUI 表达式的类型推断复杂度；未实际获得 Xcode typecheck 结果。

## 交叉校验与回归

- 在原计划的 Build110Stage16I3Smoke 中加入真实 Swift gate 正反例
  （并行 begin、取消保留槽、无关或旧 token、结束后复用、正常路径）。
  新增 Swift 用例尚未执行。
- 加强原 run-stage16i3-smoke 的源码接线断言，替换旧 generation 字符串
  检查为新的 token、取消、导入/解密/导出入口、密钥检查等守卫。
  独立临时副本 9 类禁用/破坏守卫的变异全部拒绝；是源码检查能力，
  不代表实际 SwiftUI 或 KDF 行为验证。
- 实跑 Python release 53、dependency 37、runner 28、SDK 9，
  合计 127/127；依赖静态及矩阵 exit 0，135 shell 与 12 Python 语法检查；
  6 组 smoke 源码守卫 exit 0；Python 独立模型含 C24/C25 保留样本和
  C26 任务正常、取消等待、旧完成、空闲取消时间线。
- 交叉核对 C20–25 若干重要新增类型与调用点（HistoryTools.mergingNew、
  PhraseBookMutation、RegionMailboxClaimResult、InterpreterSegmentContext、
  RetainedOCROriginal、SSE 分块、Google NMT），仅源码接口/引用核对，
  不声称已完成全部源码独立审计或编译。
- 135 原始台账原文保留，C19 原 26/86/15/8 判定不擅自改算；
  关闭级仍未取得实证。不删除任何文件，不修改工程、签名、工作流、211 回归计划。

## 验证边界与下一步

本机没有 swiftc/Xcode，211 组全量、11 XCTest、真实 unsigned IPA、
全能签重签、设备、真实 API 均未执行。App Group 证书值仍未确认；
E-01 邮箱明文、E-02 宿主死亡时不设总时长/独立心跳、N-1 目录 fsync
实机行为仍开放，不随意降低安全性。建议优先受控 Xcode 验证：
备份页导入/解密/加密/取消/离页、普通与加密备份往返、密码错误重试、
SwiftUI 页面及系统 fileImporter/fileExporter 实际生命周期；同时继续全量回归。
