# Build 110 · Consolidated 27 — native reconnect annotations and publication receipt

C26 source archive SHA-256:
`23aebd0afbe2c217668537421c50e36751135faf3740f1347011eb58b8d621d6`.
No GitHub upload/CI dispatch, production compilation, signing or live API calls.

## 本轮源码修复

1. U-15：旧版原生实时同传的中断标记此前借用普通流式追加，容量不足
   会写入部分标记，也可能先修改原文再发现译文无法追加。新增纯
   LiveConnectionCaptionMarker 对双侧候选副本同时检查字符及 UTF-8 容量，
   合格后统一提交；空白侧不插入，清屏后仍不恢复可见旧字幕。实际语音
   delta 的逐字素截断行为不变。保留既有中断标记文案；成功握手及
   beginAudio 后新增完整恢复标记。失败握手重试保留本次断线状态而不
   重复标记，真正停止或新会话清除状态。重连前预检恢复标记空间，
   容量不足保留已写的完整中断标记并取消新连接；真实恢复时仍再查。
   配置/密钥不再授权的自动重连路径，在已有收音或待恢复中断时
   标注终止；容量不足只显示状态原因。初始连接未录音失败不污染旧字幕。
   未引入自动补传、未改变用户 opt-in、最多两次、预算限制或签名/授权。
   固定语种模式不自动重连，未改变其分段规则。非自动重连路径的所有
   配置变化/终止事件并未统一标注，因此 U-15 仍不能宣称完全关闭。

2. U-17 相关新增发现：RegionCaptureChannel.publishUnlocked 的
   guard 拒绝旧代际、无效内容/时间等输入时静默 return，扩展把正常返回
   当作已发布，清零锁竞争预算及 paused 待写标记。新增 publishResult
   明确 Bool：false 表示未接受；true 表示成功写入安全快照或已有相同
   快照（幂等）。原 publish Void 接口保留兼容旧调用方，不改变其
   stale no-op 语义。扩展改在收到正向回执后才清预算/暂停待写标记；
   拒绝路径清观察并结束旧会话，终态仍只影响匹配代际。终态写入不再
   将被 guard 拒绝的当前代际快照当作成功；已解除授权或已停止的同一
   会话保持原有 no-op/幂等语义。锁超时仍按既有短时丢帧及连续预算处理，
   损坏仍致命。暂停待重试路径先校验会话，再看 retry due。回执不是
   宿主已读/已翻译证明；没有更改共享容器内容、App Group 或签名。

## 实跑与测试边界

- Python release 53、dependency 37、runner 28、SDK 9，127/127。
  依赖静态及矩阵 exit 0，135 shell 与 12 Python 语法检查；
  7 组源码守卫实际执行 exit 0。新增 9 类源码守卫反向变异均拒绝；
  首次变异 harness 只接受 AssertionError，遇到预期 substring 不存在
  的 ValueError 后修正 harness 的接受条件，重新完整跑绿；不是生产
  Swift 运行结果。
- 原计划内真实 Swift 用例已增加：双侧标记全成或全不变、字符/UTF-8
  边界、空白与清屏保护、重试中断状态、配置撤销、恢复标记幂等及空间
  预检；真实文件邮箱写入/重复接受、陈旧 ID、早于 arm、无效状态文本、
  超长、真实双进程锁超时。全部待 Swift 环境执行。
- Python 独立简化模型保留此前 C24–26 检查，并加入双侧 ASCII/CJK
  容量边界 15 例；模型不等价于 Swift Unicode/控制器运行。
- 135 原始台账原文保留，C19 原 26/86/15/8 不擅自改算；关闭级不冒充。
  无文件删除，项目、工作流、entitlements、Info.plist、211 组计划未改。

## 待验证和未解决

无 swiftc/Xcode，真实 Swift smoke、211 组全量、11 XCTest、IPA 真产物、
全能签重签、真机、真实 API 未验。U-01 证书 App Group 未确认；
E-01 邮箱运行态明文、E-02 宿主死亡时无总时长/独立心跳、N-1 目录 fsync
实机行为仍未关闭；不擅自改变权限、隐私或长时使用策略。
实机重点：断线→重连失败→成功、双侧空白/清屏及容量临界、配置撤销、
后台切换、广播 claim/pause/resume/finish 与跨进程锁竞争。
