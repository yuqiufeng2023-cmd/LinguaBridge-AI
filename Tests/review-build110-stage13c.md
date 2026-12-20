# Stage 13C — 语音断句与尾音保护
基线 Stage 13B v0.9.11 Build110，原始 SHA-256 校验通过。

## 实现
- 参考 Silero VAD (https://github.com/snakers4/silero-vad/blob/master/src/silero_vad/utils_vad.py) 和 Faster Whisper (https://github.com/SYSTRAN/faster-whisper/blob/master/faster_whisper/vad.py) 中的静音与语音边界缓冲思路；独立 Swift 实现，不引入模型或依赖。
- LiveProtocol.swift / LockedAudioBoundary：语音段内出现 >=200 ms 静音后恢复语音，标记为可能存在犹豫停顿的长句。6 秒后的快速断句静音阈值由 300 ms 调整为 500 ms（仅该条件成立时）。常规 700 ms 阈值与 12 秒硬上限不变；每次提交清除标志，噪声估计保留。可能额外增加 200 ms 等待。并非语义断句算法。
- LockedSpeechGate：手动停止时，若滚动帧计数已丢失短语音证据，但仍保有至少两个连续完整 20 ms 语音窗且原始 PCM 未被移出预录缓冲，则救援一次并恢复语音统计。原有 40 ms 手动停止与 60 ms 常规门限保留，不扩大预录容量；未改变原有累计证据路径，不能保证所有噪声都被排除。
- 仅指定语种转写与自动双向转写共用的音频分段路径；不改变 Apple Speech、原生实时语音翻译、视频播放或其他引擎。未训练 VAD、未验证真实口音改善。

## 验证
13C 专项 20 轮普通/犹豫/重置/硬上限测试、4 次部分末帧尾音救援及静音、单击、分散脉冲、字节统计检查通过。LiveSmoke、10B 历史专项、生产同传控制器模拟、工程检查和 SwiftPM 8 项测试通过。13B 待完成 39 组历史回归全部在 13C 补跑通过；累计 121/121（跨版本覆盖，非全部当前版本重跑）。首次并行批次环境中断，已分批补齐；保留日志。未执行 Xcode/iOS SDK 编译、真实 API、真机、GitHub 上传。实际准确率、误断句率和端到端延迟仍待实测。
