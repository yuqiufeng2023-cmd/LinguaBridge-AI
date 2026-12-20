# LinguaBridge AI · Stage 11U 源码核对报告

**v0.9.11 · Build 110 · 开发审核版**

## 1. 底包与交付范围

本阶段直接修改上传的 Stage 11T 完整工程。原 ZIP 的 SHA-256 为 `a8140864f04747a8c3c3f2323305c4c31cdeda95dadda59e2bec8a13c34d2b51`。共 507 个文件，解压前检查了路径、大小写重名、符号链接及 CRC。底包清单 506 个独立条目逐项匹配，唯一未列入的是该清单自身。底包原样运行 11T 专项测试通过。

11U 保留 507 个原路径，503 个文件内容不变，修改 3 个生产文件和 README，新增 9 个测试、脚本、报告和校验文件。总计 516 个文件，当前清单包含除自身外的 515 项。历史清单仅适用于各自底包。主应用和扩展均维持 v0.9.11 (110)，最低部署目标 iOS 18.0。未改工程、权限、依赖版本、签名、GitHub 工作流、云端授权或翻译服务。未上传 GitHub。

## 2. 功能与使用

打开“跨应用区域 OCR”，在准备系统广播或动态浮窗之前打开 **相同画面减少识别（实验）**。默认关闭，旧配置缺少该字段也视为关闭。选择在准备时写入本次会话，不能在采集中途生效。适用普通区域 OCR 与动态 Apple / 云端字幕的快速识别。精确模式、仅帧诊断、仅 OCR 完成诊断、固定词表诊断均沿用原节奏。未改本地视频的 11I 实验。

| 生产文件 | 变化 |
|---|---|
| LinguaBridge/RegionCaptureView.swift | 提供实验开关，配置普通区域和动态浮窗。 |
| LinguaBridge/RegionCaptureChannel.swift | 新增可选开关、方向与平面映射、单次去重判断。摘要没有加入共享快照。 |
| BroadcastOCR/SampleHandler.swift | 将判断接入串行 ReplayKit 采集与真实 Vision 请求之前，处理读取失败、重新检查反馈，统一清理会话。 |

- 延续 11T 的同 PTS 拦截、启动间隔和 250 ms 冷却。快速模式最小间隔 0.5 秒，精确模式 1 秒。稳定证据要求两次真实 OCR 的时间及 PTS 差分别不超过 2 秒。精确模式跳一帧再遇到抖动容易超限，所以暂不启用。
- 首次识别或尚无连续匹配时不会为新基准读取像素。双帧确认后才保留上一次稳定识别的选区 SHA-256、会话与时间信息及用于检查反馈的文本摘要。下次准入需同一会话和连续采集段，墙钟、单调时钟、PTS 各自前进且增量均不超过 0.75 秒，方向、源尺寸、区域、像素格式及摘要一致。若检测到新的显示反馈则发布遮挡状态。
- 命中时不提交 Vision、不写入新字幕或完成心跳、不延长稳定证据。每次判断消耗基准，不能连续跳过两次。暂停、恢复、异常、停止、重开与配置撤销会清理相关状态。OCR 失败、空文本不建立基准。
- 对 32BGRA、420v、420f 按有效行处理。NV12 同时检查亮度和所覆盖 2×2 块的交错色度。忽略行尾填充，单次最多读取 4 MiB 有效像素数据。该数字是摘要输入上限，非扩展内存上限。只以只读方式锁定，完成读取后立即解锁。原始帧不入队、不复制进持久缓存、不写盘。比较不支持、区域超预算或读取失败时回到原 OCR 路径。

## 3. 验证与边界

详见同目录 `build110-stage11u-test.log`。Swift 6.0.3/Linux，按工程的 Swift 5 模式验证。完整回归与补充套件按组运行，严格复跑脚本将同一组命令串联起来。SwiftPM 提示用户级缓存不可写，构建使用临时目录。XCTest 的 8 个队列测试通过，Swift Testing 显示 0 项是另一个测试框架的单独摘要。

- 25 个生产 Swift 文件通过语法解析，33 个 shell 脚本语法通过。检查 91 个 Xcode 对象与引用、主应用 24 个编译源、扩展 2 个编译源、Scheme 标识、扩展嵌入、App Group、Info.plist、entitlements 和应用隐私清单。工程文件与底包相同。SwiftUI 界面和系统框架接口未在 Apple SDK 下完成类型检查。
- 8 个方向共 233,280 次像素归属判断，包含非整数边缘、奇数分辨率、色度覆盖和带行填充的输入。时序测试覆盖非法时间、退回、间隔过大、会话替换、失效、格式或字节变化及跳过后强制复查。
- **模拟值**：静态、快速、理想 0.5 秒间隔的 172,800 次准入，产生 86,401 次执行 OCR 的判定、86,399 次跳过。不含真实 Vision、解码和系统调度开销，不能作为实测速度或耗电数据。
- 10 种回放场景编译实际 SampleHandler 的方法体和真实文件通道，覆盖两个动态模式、普通、禁用、精确、三种诊断以及未知格式和超大选区。替换 ReplayKit、Vision、Core Image、Core Video 和时钟。Linux 的测试适配层使用 OpenSSL SHA-256，校验标准 abc 向量，产品使用 CryptoKit。对该回放程序启用 AddressSanitizer，首次受沙箱进程检查限制，随后在可运行泄漏检查的环境复测通过。
- 摘要比较覆盖指定的原始字节。颜色空间、传递函数等附加元数据不在比较范围内，色度插值也可能受相邻像素影响。区域内部背景运动可能导致每次都执行 OCR，同时增加锁定与计算开销。真实省电幅度、延迟、漏识率及长期内存变化未知。
- 未完成 Xcode 编译、签名、归档、真实 API / 真机测试。主工程开发团队留空，隐私清单位于宿主，扩展资源阶段为空。发布前应核对签名、App Group 及归档隐私报告。参见 `device-checklist-build110-stage11u.md`。

## 4. 复核步骤

在解压后的工程根目录运行。Linux 回放需要 Swift、Python 3、Bash 及 OpenSSL 开发头文件。ASan 的泄漏检查需要系统允许进程检查。

```bash
sha256sum --strict -c Tests/build110-stage11u-sha256.txt
bash Tests/run-stage11u-smoke.sh
bash Tests/run-stage11u-strict.sh
REPLAY_ASAN=1 bash Tests/run-stage11u-replay.sh
```

macOS 可用 `shasum -a 256 -c Tests/build110-stage11u-sha256.txt` 核对文件，用 `bash Scripts/build-ios.sh` 运行未签名构建。当前 GitHub 工作流未自动调用新专项脚本。

## 5. 开源参考

查阅 [FFmpeg n7.1 showinfo](https://github.com/FFmpeg/FFmpeg/blob/n7.1/libavfilter/vf_showinfo.c) 的平面有效行宽与行距处理、[mpdecimate](https://github.com/FFmpeg/FFmpeg/blob/n7.1/libavfilter/vf_mpdecimate.c) 的连续跳帧上限，以及 [Swift Crypto 3.10.0](https://github.com/apple/swift-crypto/blob/3.10.0/Sources/Crypto/Digests/HashFunctions.swift) 的增量摘要接口。自主实现，没有复制上述项目代码或引入新的应用依赖。
