# LinguaBridge AI v0.9.11 Build 110 — Stage 6E

基线：Stage 6D REVIEW ZIP。未改版本号、最低 iOS 18、原有媒体解码器、引擎默认选择。未上传 GitHub，未运行 Xcode/iOS SDK 编译、签名或真机测试。

## 实际源码增量
- 在跨应用区域 OCR 诊断页新增独立的原生字幕浮窗实验页 `RegionPiPPreview.swift`，使用 AVKit 的 AVPictureInPictureController、AVSampleBufferDisplayLayer、系统画中画控制；每 0.5 秒最多生成一个 640×360 的黑底白字演示帧，三条固定中文字幕轮换，不含个人内容。检查设备支持、系统允许启动状态、渲染队列容量及单调帧时间；用户主动准备、启动和停止，禁用自动启动。支持系统暂停/恢复、停止和启动失败回调，启动超时 8 秒。实验停止、页面关闭或未启动 PiP 而退到后台时清理画面及音频会话。已连接 Xcode 主目标及声明 audio 后台模式用于 PiP 试验，未向采集扩展增加此模式。
- 仅在用户主动准备时尝试设置 AVAudioSession 为 playback + mixWithOthers；遇到录音类别拒绝，清理时尽可能恢复先前类别/模式/选项。系统音频状态不能完整查询、混音与恢复行为尚未真机验证，不应与其他同传或录音同时测试。没有静音音频保活、没有隐蔽录屏、没有后台网络翻译请求。
- 原型只使用固定演示字幕，启动前停止已有采集配置，实验页不启动录屏，也不会将真实 OCR、API Key、音频或图片送进 PiP。系统广播可能需用户在控制中心主动结束。
- 新增 `RegionOverlayGuard` 和 `.overlayDetected` 状态。ReplayKit 扩展识别到实验标记 `LBPIP6E` 时丢弃整帧；共享通道写入及读取时再次检测，容忍大小写、空白和标点拆分；标记命中时只发送空文本状态。主 App 清除原有字幕及防止过期请求回写。若标记位于裁剪区域之外或 OCR 识别不到，不能保证排除浮窗内容；不能据此开放录屏与浮窗并行。此机制尚未覆盖任意真正译文。
- 采集轮询 task 的身份包含 scenePhase 和会话 ID；切换前后台时取消旧轮询，只有活跃状态启动前台翻译诊断。保持 Stage 6D 的会话、云端授权及缓存上限逻辑。

## 验证证据
- 新 Stage 6E 测试：标记变体、1000 次浮窗帧拦截、普通字幕、标记命中后旧译文拒绝、旧版邮箱写入防护、停止及迟到写入拒绝，全部通过。已纳入项目 Linux 回归脚本。
- Stage 6B、6C、6D 独立回归全部通过；24 个生产 Swift 文件通过 Linux 语法解析；Xcode 工程 plist、主 App/扩展 Info.plist、双方 entitlement 语法检查通过。未重跑完整早期版本回归。
- Linux 不包含 UIKit/AVKit/AVFoundation/ReplayKit/Translation iOS SDK。PiP 部分只做了语法检查和静态审核；其 API 类型检查、渲染、后台生命周期、系统音频行为、App Group 签名均需 Xcode 和真机验证。不能称为可用的跨应用实时字幕成品。

## 下一阶段建议
先以真机分别验证系统广播、PiP 测试画面及音频不干扰外部播放器。验证 App 是否能在 PiP 播放时持续调度，以及 Apple Translation 在该生命周期中是否可用。真实字幕渲染通道需要独立的授权/会话隔离、源字幕与译文时效校验及更可靠的覆盖排除机制。之后独立开发实时音频翻译和视频声音翻译，保持原生 AVFoundation/AVKit，不增加 FFmpeg/libVLC。若平台无法支持持续后台翻译，应保持明确降级方案，不伪造可用状态。

参考：Apple WWDC21 What's new in AVKit：https://developer.apple.com/videos/play/wwdc2021/10290/ （系统 sample-buffer PiP API、播放状态和后台模式要求）。
