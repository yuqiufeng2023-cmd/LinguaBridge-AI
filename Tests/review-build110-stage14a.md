# Stage 14A — 长会话同传资源边界与故障门控

基线：Stage13F 完整归档，原 SHA-256 清单验证通过。原13F 130/130为该版本测试结果，不作为14A同版本通过结果。

## 审核与实现
- `LiveCaptionBuffer.appendNative`：原生 OpenAI/Gemini 实时字幕每侧 20,000 字符与 80,000 UTF-8 字节双上限（后者为新保护）。容量不足时仅保留可容纳的完整 Swift Character 前缀，不切割 Unicode 扩展字素；不会跳过中间字符保留其后文字。原生增量、段结束换行、重连标记都走同一容量控制。停止原因在状态显示，不再将超限提示附加至已达容量的原生字幕历史；重连标记也可能被截短。这是设计选择，避免突破硬预算。跨增量字素合并时字符数估算偏保守，原字符数量策略基本保持。指定语种/自动双向的原文软上限和尾段硬上限、译文限额不变。
- `LiveCaptureLoss.mark`：第一处故障在同一个锁中关闭后续采集回调准入、撤销未开始的优雅尾音排空动作；已经进入回调的转换和输出在获取转换锁后/输出前检查失败与取消。故障已经发生后不会继续主动排空。已经进入系统转换/异步发送的操作无法保证瞬时取消，原错误状态、连接生命周期和原文保留路径继续发挥作用。正常手动停止仍可排空已进入的回调和转换尾音。
- 原有80个音频块的 AsyncStream 有界缓冲、缓冲溢出显式报错、单次600秒预算、12秒分段上限、重试上限保持。未改视频播放时长、ASR/VAD、模型或API请求策略；没有新增依赖/权限。

## 公开参考（仅借鉴设计，不引入代码或库）
- Swift AsyncStream buffering policy: https://developer.apple.com/documentation/swift/asyncstream/continuation/bufferingpolicy
- Swift Async Algorithms channel backpressure: https://github.com/apple/swift-async-algorithms/blob/main/Sources/AsyncAlgorithms/AsyncAlgorithms.docc/Guides/Channel.md
- SwiftNIO watermarks: https://github.com/apple/swift-nio/blob/main/Sources/NIOCore/ChannelOption.swift

## 本版本验证
新增专项：700次混合Unicode增量检查及巨大单字素、精确边界、清屏；60,000次模拟10ms回调（相当于600秒输入时间，非实时录音）；1,000轮故障/排空边界及8,000次故障后并发准入拒绝；正常排空通过。相关历史11组回归全部通过，见日志。未重跑剩余119组历史回归。便携Swift语法、配置及Swift Package检查通过；不代表iOS SDK构建。未运行Xcode、真实录音、API或真机性能测试，未上传GitHub。
