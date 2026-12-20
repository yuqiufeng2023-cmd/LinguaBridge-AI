# LinguaBridge AI v0.9.11 · Build 110 · Stage 9H

## 广播暂停、旧授权和请求分段

9G 的共享通道只保存最新帧。如果扩展在两次前台轮询之间暂停再恢复，下一次轮询可直接读到相同原文的运行帧。仅核对会话 UUID 或原文，不能证明这段采集未被打断。

本阶段在扩展的每次真实暂停切换连续段 UUID。恢复及后续回调携带新值，重复暂停或恢复均不重置。会话、连续段共同约束待确认云端授权、翻译启动、请求发起、结果接收、单次浮窗交接和连续浮窗读回。广播可继续，跨段授权必须由用户重新开启。前台失活通知提前触发撤销，关键异步边界另查实际应用状态。旧格式仍可诊断，缺少连续段不能开启翻译，需要配套的新扩展。历史 9E 测试加上新字段和必填参数，保留原断言。

区域云端翻译分段发送前复核服务配置、凭据、偏好、请求所有者、实际前台和采集段。若中途失去授权，后续分段停止且不重放已经完成的部分。无流式预览时不再重复拼接每一段之前的全部译文。其他入口默认沿用原路径。权限检查与实际发包无法成为一个原子操作，已交付网络栈的内容无法撤回，仍可能收费。额外读取有成本。

## 验证

- `bash Tests/run-build110-review.sh 9H 9E 8J 8M 8O 8W 6E`，并执行 `bash Tests/run-stream-transport-smoke.sh` 和 `bash Tests/run-stage9g-smoke.sh`。详见[日志](build110-stage9h-test.log)。
- 真实临时共享目录覆盖 500 次遗漏暂停状态、恢复后原文相同且摘要有效的情况。检查重复事件、旧格式、时效和浮窗权限。URLProtocol 模拟聊天和 Google 两种路径，第一个分段被撤权时发送 0 次，第二个分段被撤权时仅发送 1 次。
- iOS 18–27 仍为兼容目标。测试限于便携 Swift 和模拟传输。未执行 Xcode、签名、真机验证、实际服务请求或 GitHub 上传。需真机检查广播通知顺序、系统弹窗失活、快速切应用、云端确认期间暂停、换文时的清屏和连续多段计费。主 App 仍不会在后台运行翻译。

补充边界：同一连续段内正常换文不会撤销已提交的整条原文。仍按先前行为完成分段供同一会话缓存使用，显示前检查当前原文。快速换文时仍可能消耗额度。

## 归档复核

上阶段 9G ZIP SHA-256 为 `1d27335d76e8ab229b8e133302ca9ea2013c4db5b85958b2cbb087befb85aa61`。保留上阶段全部 262 个文件路径。本阶段修改 7 个文件，新增 4 个文件（含清单）。工程、权限、隐私声明和工作流未改动。

修改文件

- `BroadcastOCR/SampleHandler.swift`
- `LinguaBridge/API.swift`
- `LinguaBridge/RegionCaptureChannel.swift`
- `LinguaBridge/RegionCaptureView.swift`
- `README.md`
- `Tests/Build110Stage9ESmoke.swift`
- `Tests/run-linux-smoke.sh`

本阶段清单 `Tests/build110-stage9h-sha256.txt` 包含除自身以外所有文件。在根目录执行 `sha256sum -c Tests/build110-stage9h-sha256.txt` 可核验。历史清单仅适用于对应阶段。
