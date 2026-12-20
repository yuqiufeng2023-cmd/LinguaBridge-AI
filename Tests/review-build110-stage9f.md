# LinguaBridge AI v0.9.11 Build 110 · Stage 9F 审核

承接 Stage 9E。保持主程序与扩展的 iOS 18.0 部署下限，iOS 18–27 仍需真机兼容验证。未更改权限、签名、第三方依赖和云端供应商。未上传 GitHub，未运行 Xcode。

## 发现与处理

- Stage 8S 限制的是并发语言包状态检查。取消或超时可以先结束 Swift 调用方等待，旧的 Apple 翻译却可能仍在执行。跨页面重试时，先前缺少覆盖实际 `session.translate` 调用的统一并发限制。
- 在 `LinguaBridge/OfflineTranslation.swift` 加入主线程隔离的 `AppleTranslationCallGate`，主 App 进程内最多允许两个未返回的 Apple 文本翻译调用。选择两个槽是为了在单个旧请求退出较慢时仍保留一次新请求机会。以任务 UUID 防重，且只在调用实际返回或抛错后释放。达到上限立即提示稍后重试，不排队、不触发云端回退、不建立新翻译缓存。独立的语言包探测限制保持不变。
- 同一翻译任务的等待方、超时监视器和实际翻译调用共用单调截止时间。保留默认 90 秒。核对进入和返回时的取消、截止时间及任务归属，阻止过期结果覆盖新请求。独立离线页还检查原文和语言对，避免延迟输入更改后显示或记录错配的结果。安装任务自身不再保存原文，页面输入仍保留。显式语言包安装不占用文本翻译槽，继续使用系统下载交互，无新增安装超时。
- 保留 `TranslationSession` 的 SwiftUI 生命周期。传给并发控制器的是非逃逸闭包，控制器仅记录执行中的 UUID。没有增加后台保活、系统会话跨页面复用或新的外部代码。

## 测试与复现

在项目根目录执行以下命令，Swift 6.1.2 Linux，Swift 5 语言模式。运行结果见 `Tests/build110-stage9f-test.log`。

```bash
bash Tests/run-stage9f-smoke.sh
bash Tests/run-apple-feature-bridge-smoke.sh
swiftc -frontend -parse LinguaBridge/OfflineTranslation.swift
```

- 新脚本从正式代码抽取任务、并发控制器和 worker，使用 SwiftUI 与 Translation 模拟对象手动驱动闭包。检查四类语言包状态与安装/翻译共八种组合，重复回调、过期任务、语言映射、原文变更和安装任务不留原文。两个模拟调用忽略取消时，2,000 次额外尝试均未进入操作。随后验证恢复、逾期启动和晚到结果拦截，以及 10,000 次成功、异常、取消、空结果交替退出。
- 更新已有 Apple 桥接测试，用真实任务结构替代旧的简化结构。保留原测试断言，覆盖探测容量和超时、取消、串行化、迟到回调、超时重试、旧任务与新请求隔离。

## 验证边界与遗留风险

- 并发上限约束本进程中尚未返回的 Swift 翻译调用。底层系统服务何时回收不可由此证明。两个调用若始终不返回，需要等待系统恢复或重启进程。显式包下载与系统许可仍须由用户管理。未测量 CPU、能耗或内存降幅。
- Linux 模拟不验证 Apple SDK 类型、SwiftUI 调度、真实语言包可用性、安装提示及 Apple 翻译质量。建议真机复核缺包时明确下载、飞行模式已装包翻译、准备中离开页面、重复打开多个入口、快速取消再试、剪贴板输入延迟、锁屏切回及多小时字幕工作负载。未进行真实 API 请求或设备测试。

本次合并后另执行 `bash Tests/run-build110-review.sh 6 8R 8S 9E`，覆盖项目与静态检查、8 个 XCTest 及相邻回归。SwiftPM 提示用户级缓存目录只读，测试采用独立临时目录。

## 归档复核

上阶段 9E ZIP SHA-256 为 `c98fd30aba3b5b06dc97411dd9ba90af80c1c31849d15a95afbe977f37a26ee7`。保留上阶段全部 252 个文件路径。本阶段修改 4 个文件，新增 5 个文件（含清单）。工程、权限、隐私声明和工作流未改动。

修改文件

- `LinguaBridge/OfflineTranslation.swift`
- `README.md`
- `Tests/run-apple-feature-bridge-smoke.sh`
- `Tests/run-linux-smoke.sh`

本阶段清单 `Tests/build110-stage9f-sha256.txt` 包含除自身以外所有文件。在根目录执行 `sha256sum -c Tests/build110-stage9f-sha256.txt` 可核验。历史清单仅适用于对应阶段。
