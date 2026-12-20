# LinguaBridge AI v0.9.11 Build 110 — Stage 6C 采集原型

基线：Stage 6B REVIEW ZIP。未改版本号、最低 iOS 18、原有翻译 API 或解码器；未上传 GitHub、未运行 Xcode/iOS SDK 编译、签名或真机测试。

## 实际源码增量
- 新增 `BroadcastOCR` ReplayKit Broadcast Upload Extension，嵌入主 App 的 Xcode target、产品、源文件、依赖和 Embed App Extensions 阶段。使用系统 `RPSystemBroadcastPickerView` 由用户明确授权启动，不处理音频或麦克风缓冲、不写入屏幕图像、不访问网络或 API Key。
- `SampleHandler.swift` 在扩展进程中将屏幕视频帧转成正确方向的 CIImage，严格匹配横竖屏，先裁剪再识别；无方向信息或方向不匹配不执行 OCR。最多每 0.5 秒尝试一次，裁剪长边最多 1280 像素，最多 40 条 OCR 观察、原文最多 4096 字节。同步单帧处理，不积压视频帧。实际帧方向、OCR 速度、温度和受保护内容行为需真机确认。
- `RegionCaptureChannel.swift` 在 App Group 内使用原子写入的配置与最新文本两个文件；会话 UUID、启动前 120 秒授权准备窗口（不是视频长度限制）、4 秒读端新鲜度、32KiB 文件读取上限、4KiB 文本上限。旧会话数据不能被新会话接受。显式停止清理文件；突然终止或停止写入竞争可能残留最后一条文本，过期后不被接受，下次准备时清理。没有字幕历史、媒体文件或 API 密钥。屏幕系统广播暂停期间不处理帧，恢复后重新检查配置。
- 区域页面增加跨 App 系统广播采集诊断入口。沿用截图校准、语言与方向。它只能在主 App 前台查看共享通道当前识别的文字；返回主 App 时可能识别本页面。它不是跨 App 翻译成品，也没有实现后台翻译或 PiP。没有把 Apple 翻译会话复制到扩展或自动切换收费 API。
- 主 App 和扩展配置相同的 `REGION_CAPTURE_GROUP`（默认 group.com.linguabridge.ai.interpreter）和 entitlement。扩展 bundle ID 是主 App ID 加 `.BroadcastOCR`。实际开发者账号须注册并授权共同 App Group、两个 App ID 和匹配签名。若改 bundle ID，必须同步调整扩展 ID、group build setting 与 provisioning；第三方自签工具能否保留该权限未知。系统授权与 App Group 未验证，主 App 原有签名部署流程可能需要改变。停止应使用系统控制中心；App 内停止仅撤销配置并尝试清理，扩展在后续可用视频帧检测撤销并结束，不能确保无帧时立即停止系统广播。

## 已执行验证
- 生产通道独立测试通过：1,000 次最新文本原子替换、旧 UUID 拒绝、过期时间、暂停/停止、非法文本、超限文本、错误方向、非法配置与 120 秒启动准备窗口。
- Stage 6B 原有 OCR 调度测试通过（1,000 次重复观察、5,000 条不同字幕、缓存最多 128 条）。Stage 2 6,048 个裁剪组合及 4,000 条字幕时间轴测试通过。
- 23 个生产 Swift 文件通过 Linux 前端语法解析；Xcode pbxproj、主 App/扩展 Info.plist、双方 entitlement 通过 plutil 语法检查；工程对象 ID、扩展嵌入及共享 group 配置静态检查通过。
- 本次没有完整重跑所有旧功能，也没有 Apple SDK 类型检查、编译、签名、真机验证。测试没有真正调用 ReplayKit 或 Vision。

## 后续重点
1. 签名和真机运行：验证系统广播授权、横屏方向、切换其他播放器、屏幕锁定、无帧暂停、停止、应用崩溃及权限不足。不能保证 DRM 视频可采集。
2. 实时翻译消费端：独立 Apple/云端选择、稳定字幕去重、取消、后台生命周期；Apple Translation 的后台或扩展可用性需验证。不能依靠未验证的后台常驻能力。
3. 画中画可行性与真机原型：不是通用 iOS 悬浮窗；避免重新识别自己生成的字幕。没有完成前不标为可用。
4. 之后仍须独立完善视频/音频声音实时翻译与原生格式兼容，不增加 FFmpeg/libVLC。旧批量模式 2 小时限制仍在，实时 OCR 广播不限制视频长度。

官方 API 参考：https://developer.apple.com/documentation/replaykit/rpbroadcastsamplehandler 和 https://developer.apple.com/documentation/xcode/configuring-app-groups 。
