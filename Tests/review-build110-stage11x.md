# LinguaBridge AI · Stage 11X 审核报告

v0.9.11 · Build 110 · 开发审核版

基于完整 11W 工程，归档 SHA-256 `e451682029b09543399c96a9c710d14f719e3fca48b204b5d749a42545d5a629`，原 532 项清单核验通过。

## 修改

- `RegionFrameStability` 新增仅由真实 OCR 观察更新的等待确认状态；空白、标记、超限、无效或不递增时间以及显式重置清除状态。首次候选仍未授权翻译；第二次真实不同 PTS、相同规范化文字、时间间隔有效才确认。新句仍生成新的 cue ID；动态模式首次候选发布空字幕，普通模式发布未确认新候选，原有消费者及旧译文撤销策略未改动。
- `RegionCaptureFrameGate` / `RegionCaptureWorkGate` 仅在未暂停、已有待确认候选且 PTS 严格递增时缩短启动间隔：快速 500→375 ms，精确 1000→750 ms。保留处理完成后 250 ms 冷却、重复 PTS 的独立配置检查、无效/倒退 PTS 原节奏、串行处理。稳定、空白、错误、暂停、纯诊断、固定测试句保持原节奏。其他自定义间隔不缩短。连续不同候选可持续以较快节奏尝试，快速路径理论上最多约 2.67 次/秒启动，精确约 1.33 次/秒；处理冷却和系统交付可进一步降低频率。
- `SampleHandler` 接入该状态。没有新增翻译引擎、依赖、权限、自动重试、API 调用路径或播放总时长限制；更早确认更多有效 cue 可能增加实际 OCR 次数、耗电及云端翻译请求/费用。25% 仅为配置的最短启动间隔下降，不是实际识别、显示或翻译速度测量。没有更改 11W 像素摘要或容量保护、共享协议、PiP 分页、反馈或授权规则。

## 参考

[Subtitle Edit 视频 OCR](https://github.com/SubtitleEdit/subtitleedit/blob/main/docs/features/video-ocr.md) 的采样密度及短字幕过滤权衡，[subtitle-extract](https://github.com/ramcana/subtitle-extract) 的采样间隔/短字幕权衡及 [Apple Vision recognitionLevel](https://developer.apple.com/documentation/vision/vnrecognizetextrequest/recognitionlevel) 的快慢模式区分。独立实现自适应策略，未复制第三方代码。375/750 ms 是本轮保守选择，非公开项目或 Apple 推荐数值。

## 验证

Linux Swift 5 语言模式（Linux 编译器），新 20,000 回调边界测试和八种真实 handler / 模拟框架回放通过。11T 专项、11U/11V/11W 回放、11V/11W 便携专项、25 个生产 Swift 文件及所有 shell 脚本语法通过。首次回放测试将暂停/恢复设为相同模拟墙钟，原通道拒绝同时间不同快照；修正测试时钟后通过。首次独立运行 11T 忘记链接其 API 与 PositionedTranslation 源文件，使用原脚本的编译输入后通过。没有执行完整历史串联回归、Xcode/iOS SDK 编译、签名、真机、真实 Apple Vision/翻译、云端 API、实测耗电或 GitHub 上传。

复现：`bash Tests/run-stage11x-smoke.sh`；`bash Tests/run-stage11x-smoke.sh full` 可运行完整历史链（本次未执行）。历史清单仅适用于对应的旧版本。
