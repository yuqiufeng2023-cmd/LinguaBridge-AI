# LinguaBridge AI v0.9.11 Build 110 · Stage 9G

接续 Stage 9F，保留 iOS 18.0 部署下限与 iOS 18–27 兼容目标。本阶段修改 `API.swift`、`Live.swift`、`LiveProtocol.swift`，保留既有引擎、密钥范围、授权、版本、权限和签名配置，未新增依赖。

## 发现与处理

1. **网络切换后首轮重连遇到 DNS 错误会提前结束。** 对已开启自动重连、先前已建立连接、第一轮重连尚未 ready 的普通同传，允许 `dnsLookupFailed` 和 `cannotFindHost` 使用原有的最后一次重连机会。保留 2 秒和 4 秒退避、最多两次。首次连接、指定语种转写、用户停止、证书异常、缺少时间预算均不放宽。保留已确认字幕，不重放已发送的音频或已翻译的段落。
2. **仅依赖系统日期计算会话到期时间，回拨时可能扩大重连预算。** 使用 `ContinuousClock` 和系统日期计算原有的 600 秒剩余时间，取较小值。重连不重置起点。排队重连须预留退避和 15 秒握手时间，恢复任务以及麦克风授权返回后复核剩余时间。普通和指定语种两条接收路径在启动录音前再次检查。握手与录音计时器按连续时钟的绝对截止点等待。
3. **非流式 JSON 先完整下载才检查长度。** iOS 改用 `URLSession.AsyncBytes`。按接收的实际字节计数，用 4 KiB 工作缓冲分批追加。成功正文上限为 8 MiB，错误正文上限为 64 KiB，越界时只额外读取一个哨兵字节，丢弃超长内容并请求取消底层任务。保留原有内容审查、用量记录和无重定向会话。
4. **响应中断和重试分类。** 已收到响应头后的断网不能按建连失败自动重放。普通 JSON 及 SSE 的 429、503 统一经过有界读取，超大 503 暂停，读取被打断不会自动重试。完整 503 仍遵循原策略，429 须明确为 `rate_limit_exceeded`。存在 `Retry-After` 时只接受值为 0 或 1 的 ASCII 十进制数字，拒绝 `+1`、`-0`、日期和混合值。沿用文字任务原有的退避、分段防重放及并发控制。

与 [DeepL SDK 的保守重试判据](https://github.com/DeepLcom/deepl-python/blob/c268f515520ef26b0db63f6cc3ff20fae529b62b/deepl/_http_client.py#L268-L284) 对照，本阶段区分响应前后故障，并按本项目已有服务商约束检查拒绝原因。未复制第三方源码。

## 验证与复现

运行 `bash Tests/run-stage9g-smoke.sh`。脚本提取生产控制器并复用音频模拟对象，在临时副本中启用 Apple 平台 JSON 和 SSE 逻辑，以惰性异步字节源替换网络。逐项断言实际读取次数、发起次数、取消调用、状态分类和字幕保留。覆盖 10,000 个时钟场景、30,000 个退避边界、96 个 DNS 组合、排队取消与延迟恢复、正文边界和超限、429/503 截断、证书、离线及取消。相邻回归使用 `bash Tests/run-stream-transport-smoke.sh` 和 `bash Tests/run-locked-controller-smoke.sh`。实际运行结果见同目录的阶段日志。

## 尚待验证

- Linux 的 FoundationNetworking 没有原生 AsyncBytes，常规 Linux 测试仍用缓冲下载。新脚本验证生产处理逻辑和模拟的取消调用，未实测苹果网络栈、取消确认、数据压缩、重定向或系统内部缓冲。
- 字节上限约束读取量，不能据此推算进程峰值内存或耗电。逐字节迭代和等待完整 503 错误体可能增加 CPU 开销或重试前等待时间。需在实机比较大包、慢响应和高频请求的时延、内存及能耗。
- 保留原有完整 503 的有限重试，无法保证服务端绝不重复收费。重连可能新建计费会话，不补发断网期间的语音。真实 Wi‑Fi 与蜂窝切换、系统挂起后的调度、麦克风和耳机生命周期仍需设备验证。未使用真实密钥、调用付费服务、进行正式 Xcode 编译、签名或上传 GitHub。

累计源码另执行 `bash Tests/run-build110-review.sh 8W 9E`、APISmoke、LiveSmoke。8 项 XCTest、静态检查、诊断和模拟传输结果均见 [阶段日志](build110-stage9g-test.log)。

## 归档复核

上阶段 9F ZIP SHA-256 为 `8dbdc746ddecb3ec0392ff5d0433ff9ddca8af207847e2c232fa26df081578e0`。保留上阶段全部 257 个文件路径。本阶段修改 5 个文件，新增 5 个文件（含清单）。工程、权限、隐私声明和工作流未改动。

修改文件

- `LinguaBridge/API.swift`
- `LinguaBridge/Live.swift`
- `LinguaBridge/LiveProtocol.swift`
- `README.md`
- `Tests/run-linux-smoke.sh`

本阶段清单 `Tests/build110-stage9g-sha256.txt` 包含除自身以外所有文件。在根目录执行 `sha256sum -c Tests/build110-stage9g-sha256.txt` 可核验。历史清单仅适用于对应阶段。
