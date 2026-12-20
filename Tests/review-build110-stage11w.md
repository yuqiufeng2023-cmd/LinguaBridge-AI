# LinguaBridge AI · Stage 11W 审核报告

v0.9.11 · Build 110 · 开发审核版

基于用户提供的 11V.zip（SHA-256 `dfcd612b4329cf4c37d2e87dd17bbda3a5e52bcf1097963c21a25e5be8bb92e9`），原 524 项清单核验通过。

## 修改

- `RegionCaptureChannel.swift` 新增 `RegionOCRTextCollector`：按现有 4096 UTF-8 字节预算逐条检查候选及换行，单条检查最多剩余额度加一字节。超限直接拒绝，不生成截断 cue，不再提取后续候选；合法内容保持原顺序和换行。普通模式保留前 40 条及缺候选跳过策略；动态与固定测试句模式仍拒绝超过 40 条或缺候选。状态诊断仍不提取文本。限制的是应用层拼接，不限制 Vision 内部已生成的字符串或观测数组。
- `SampleHandler.swift` 两种提取路径使用同一收集器；普通超限发布 unavailable，动态或固定诊断使用原有空结果清理逻辑。旧字幕证据撤销，恢复要求两个不同真实帧。未增加 API 请求、翻译限制、OCR 节奏或权限。
- `RegionPixelWindow.Plane.visit` 在地址计算前核验尺寸、像素字节数、选区上下界、非空范围、步长和原有 4 MiB 预算；异常布局不访问指针，按原策略回退 OCR。此检查不证明外部指针实际分配容量，仍依赖 Core Video 合法缓冲和读锁约定；不解决色彩元数据变化等其他去重限制。

## 参考

查阅 [Apple Vision 文本识别](https://developer.apple.com/documentation/vision/recognizing-text-in-images)、[Core Video 平面地址接口](https://developer.apple.com/documentation/corevideo/cvpixelbuffergetbaseaddressofplane(_:_:))、[Tesseract ResultIterator](https://github.com/tesseract-ocr/tesseract/blob/main/include/tesseract/resultiterator.h) 与 [SwiftNIO ByteBuffer 边界检查](https://github.com/apple/swift-nio/blob/main/Sources/NIOCore/ByteBuffer-multi-int.swift)。借鉴逐条访问与先检查后读取，独立实现，无引入第三方源码或依赖。

## 验证

Linux Swift 6.2.1 / Swift 5 模式。11W 20,000 个 Unicode/候选策略比较、11 个异常布局及四种采集模式回放通过。11V 运动、混合及回放专项和 11U 回放分别通过；25 个生产文件语法、37 个脚本语法、项目配置及 8 项队列测试通过。完整串联历史回归因执行时限中断，未标记为通过；首轮 11W 回放因固定测试句测试配置使用 it-IT 而非必需的 it 被拒绝，修正测试配置后通过。没有 Xcode/iOS SDK 编译、签名、真机、真实 API、耗电测量或 GitHub 上传。

复现：`bash Tests/run-stage11w-smoke.sh`；完整历史回归 `bash Tests/run-stage11w-smoke.sh full`；独立回放 `bash Tests/run-stage11w-replay.sh`。历史 SHA-256 清单只对应历史版本。
