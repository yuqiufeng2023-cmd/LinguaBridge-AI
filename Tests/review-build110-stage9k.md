# LinguaBridge AI v0.9.11 · Build 110 · Stage 9K

## 实时同传握手超时

9G 把会话剩余预算绑定到连续时钟，但只靠一个计时任务执行 15 秒握手超时。在主线程受阻、系统恢复或多个回调同时可运行时，迟到的 ready 事件有可能先执行并开始录音。

本阶段在 WebSocket 恢复前确定本次连接的单调时钟截止点。发送配置前、发送完成后、普通同传和指定语种转写准备启动录音时，复查同一截止点。等于截止点即拒绝。超时走原故障处理，过期代次不得再次占用重连次数。已经进入录音的连接不会被旧握手检查结束。未更改原来 600 秒同传预算、两次重连上限、麦克风许可、采样、后台能力或字幕保留逻辑。静态屏幕采集会话没有新增 600 秒限制。

## 验证

运行 `bash Tests/run-build110-review.sh 9K 9G 9J 9I 9H 9F 9E`、`bash Tests/run-locked-controller-smoke.sh` 以及 `swiftc -swift-version 5 LinguaBridge/API.swift LinguaBridge/LiveProtocol.swift Tests/LiveSmoke.swift -o "$work/live" && "$work/live"`（work 为临时目录）。详见[原始日志](build110-stage9k-test.log)。专项从正式控制器抽取相同的私有方法，替代音频 SDK。测试时钟边界、迟到消息、旧代次、保留字幕、最后一次重连排队以及用户取消。9I 运行了完整 Linux 回归，9J、9K 各运行相关回归子集。当前快照可用 `bash Tests/run-build110-review.sh full` 复跑全部任务。

## 交接

- 从本包根目录和 `Tests/build110-stage9k-sha256.txt` 继续 9L。不要把各历史源码快照相互覆盖。项目文件、签名权限及工作流保留 9D 版本，尚未授权 GitHub 上传或正式 Xcode 编译。
- 优先核实 SwiftUI 与 ReplayKit 在应用切换时的事件顺序，以及捕获和原生 PiP 能否共存。返回接译只读最新一帧，可能已被覆盖。可测量返回时错失率和切回后识别宿主页面的比例，避免新增无明确授权的历史文件。按同一设备同一素材对比静态浮窗、密集换文、弱网、精确模式的内存与能耗。
- 两个 Apple 调用都未返回时会暂时拒绝新请求。相同采集段内换文仍会完成原请求用于会话内缓存，完整 503 保留有限重试，无法排除费用。录音前的门控不能强制操作系统准点调度、保证网络包撤回或中断已进入的同步系统调用。需真机测试睡眠后恢复、切网、延迟确认和短暂断线。
- 兼容目标 iOS 18–27。Linux Swift 解析和模拟测试不能替代 Apple SDK 类型检查、签名、iPhone 验证、真实离线包、真实 API 或耗电测量。本轮未做上述操作，没有上传项目。

## 归档复核

上阶段 9J ZIP SHA-256 为 `201f67088678ded155c22b0f8618236ae8bc0bcb0771b23d9a54d9858503afb8`。保留上阶段全部 275 个文件路径。本阶段修改 4 个文件，新增 5 个文件（含清单）。工程、权限、隐私声明和工作流未改动。

修改文件

- `LinguaBridge/Live.swift`
- `README.md`
- `Tests/run-build110-review.sh`
- `Tests/run-linux-smoke.sh`

本阶段清单 `Tests/build110-stage9k-sha256.txt` 包含除自身以外所有文件。在根目录执行 `sha256sum -c Tests/build110-stage9k-sha256.txt` 可核验。历史清单仅适用于对应阶段。
