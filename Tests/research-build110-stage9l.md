# Build 110 · 从 Stage 9K 接续的开源源码研究

以下四个公开项目共核对 15 个文件，含 8 份生产源码、3 份测试和 4 份根目录许可证。读取固定提交的 GitHub 树与文件，重算 Git blob SHA-1，15 项均与相应树条目一致。下文区分上游行为和本项目建议，具体交付以各阶段报告和源码为准。未运行第三方代码、引入依赖或上传本项目。

## 1. 同一请求的多个等待者

[Kingfisher 8.3.2，MIT](https://github.com/onevcat/Kingfisher/blob/7deda23bbdca612076c5c315003d8638a08ed0f1/LICENSE) · `7deda23bbdca612076c5c315003d8638a08ed0f1`

[ImageDownloader L368–382](https://github.com/onevcat/Kingfisher/blob/7deda23bbdca612076c5c315003d8638a08ed0f1/Sources/Networking/ImageDownloader.swift#L368-L382) 查找相同 URL 的下载任务。存在时追加回调，否则创建传输。[SessionDataTask L91–129](https://github.com/onevcat/Kingfisher/blob/7deda23bbdca612076c5c315003d8638a08ed0f1/Sources/Networking/SessionDataTask.swift#L91-L129) 为每个回调提供独立取消令牌，移除成功才发通知。[SessionDelegate L57–84](https://github.com/onevcat/Kingfisher/blob/7deda23bbdca612076c5c315003d8638a08ed0f1/Sources/Networking/SessionDelegate.swift#L57-L84) 在没有其他回调时才取消底层任务。[同文件 L112–125](https://github.com/onevcat/Kingfisher/blob/7deda23bbdca612076c5c315003d8638a08ed0f1/Sources/Networking/SessionDelegate.swift#L112-L125) 以实际任务标识复核 URL 对应的任务。[测试 L293–318](https://github.com/onevcat/Kingfisher/blob/7deda23bbdca612076c5c315003d8638a08ed0f1/Tests/KingfisherTests/ImageDownloaderTests.swift#L293-L318) 对同一 URL 发起两次下载，取消第一位，第二位仍要拿到图像。

**用于 Apple 语言包状态检查。** 9K 的 `ApplePackProbeGate` 限制并发操作数为 2。可以先查找相同方向、语言及书写系统的进行中操作，只有新建底层操作才消耗并发名额。合并状态查询无需保存原文。结束即移除，保证下次能察觉语言包卸载。检查任务编号、等待者编号和截止点应分别记录。只移除超时或取消的等待者，最后一人离开后禁止新加入并请求底层取消。如果系统忽略取消，仍应保留并发占位到实际退出。相同语言对重开时，旧任务晚到不能删除新任务或恢复其等待者。单独限制等待者数量可以避免把底层并发压力转移到计时器和 continuation。

**避免扩大共享范围。** 同一 URL 可能承载不同原文、模型、账户和云端许可。不能据此合并翻译 POST。不要共享 SwiftUI 视图所属的 TranslationSession 或语言包安装交互。需要测试同时入场、部分取消、全部取消、同键重开、一个请求超时与另一个完成争用、系统无响应及达到人数上限。

## 2. SSE 行边界和事件边界

[LaunchDarkly swift-eventsource 3.0.0，Apache-2.0](https://github.com/launchdarkly/swift-eventsource/blob/aa03131eb30bbc35513153609ed65209853603a7/LICENSE.txt) · `aa03131eb30bbc35513153609ed65209853603a7`

[UTF8LineParser L22–62](https://github.com/launchdarkly/swift-eventsource/blob/aa03131eb30bbc35513153609ed65209853603a7/Source/UTF8LineParser.swift#L22-L62) 见 CR 或 LF 就结束一行，跨输入块记录上一字符是否为 CR，只跳过紧随其后的 LF。保留可能尚未收齐的 UTF-8 码点。[EventParser L25–89](https://github.com/launchdarkly/swift-eventsource/blob/aa03131eb30bbc35513153609ed65209853603a7/Source/EventParser.swift#L25-L89) 在第一个冒号处分割，缺冒号时值为空，冒号后至多移除一个普通空格。多个 data 字段以换行连接，空行派发。[测试 L77–107](https://github.com/launchdarkly/swift-eventsource/blob/aa03131eb30bbc35513153609ed65209853603a7/Tests/UTF8LineParserTests.swift#L77-L107) 覆盖多字节字符跨块、混合行末和重置。

**用于 API.swift。** 9K 的 `TranslationSSEDecoder` 仅以 LF 断行并剥除末尾一个 CR，裸 CR 会积压到下一行或输入结束。可在字节层识别 CR、LF 和 CRLF，保留跨调用状态，完整一行后严格验证 UTF-8。按 ASCII 字节或 Unicode 标量解析字段前缀，避免 Swift 按字素删除冒号时误删紧邻的组合符。无冒号的 data 也要计入字段上限。吞掉的 LF 同样计入传输字节，保留 8 MiB 总量、512 KiB 行、1 MiB 事件与 4,096 字段限制。

**保留翻译业务校验。** 上游对部分非法编码填入替代字符，翻译结果应继续拒绝损坏内容。空 data 可以形成空载荷，后续供应商解析仍可拒绝它。事件成功分帧不能代表模型正常完成。保留 MIME、凭据过滤、结束标记、截断和用量检查。不要让服务器的 retry 或 id 字段自动触发付费 POST 重发。测试需覆盖连续 CR、CRLF 在两次调用中拆开、注释、包含冒号的 JSON 字符串、跨字节的中日韩字符、非法 UTF-8 及没有空行的截断事件。

## 3. 网络故障与重试权限

[Alamofire 5.10.2，MIT](https://github.com/Alamofire/Alamofire/blob/513364f870f6bfc468f9d2ff0a95caccc10044c5/LICENSE) · `513364f870f6bfc468f9d2ff0a95caccc10044c5`

[RetryPolicy L30–57](https://github.com/Alamofire/Alamofire/blob/513364f870f6bfc468f9d2ff0a95caccc10044c5/Source/Features/RetryPolicy.swift#L30-L57) 将默认重试次数、HTTP 方法和状态码分开配置，默认允许列表没有 POST。[L308–338](https://github.com/Alamofire/Alamofire/blob/513364f870f6bfc468f9d2ff0a95caccc10044c5/Source/Features/RetryPolicy.swift#L308-L338) 同时要求未超过次数上限且满足重试判据。先核对方法，再看状态码和底层 URLError，通过后按重试次数计算指数延时。[测试 L220–245](https://github.com/Alamofire/Alamofire/blob/513364f870f6bfc468f9d2ff0a95caccc10044c5/Tests/RetryPolicyTests.swift#L220-L245) 在相同网络错误下逐一检查方法对应的重试决定和延时。

**用于 TranslationRecovery。** 将故障是否可能恢复与该笔请求能否再次发送分别断言。网络恢复时仍需核查当前授权、已发分段、响应是否开始、等待是否取消。保留 9G 已有的响应中断不重放与明确限流判据。完整 503 即使可能恢复，也不能证明请求从未执行，保留重试会有重复计费风险。不要直接套用通用库的状态码、证书异常或重试间隔。对 JSON 和 SSE 同时注入 DNS 错误、连接后断流、限流、配额不足、503 与用户停止，分别记录实发次数和最终错误分类。

## 4. 翻译软件的选区识别与缓存

[LunaTranslator，GPL 第三版许可文本](https://github.com/HIllya51/LunaTranslator/blob/5b6601492b9771651578b63df99acfe647698233/LICENSE) · `5b6601492b9771651578b63df99acfe647698233`

[ocrtext.py L195–220](https://github.com/HIllya51/LunaTranslator/blob/5b6601492b9771651578b63df99acfe647698233/src/LunaTranslator/textio/textsource/ocrtext.py#L195-L220) 提交 OCR 时将选区修订编号与结果绑定。[L231–291](https://github.com/HIllya51/LunaTranslator/blob/5b6601492b9771651578b63df99acfe647698233/src/LunaTranslator/textio/textsource/ocrtext.py#L231-L291) 在识别前后检查选区快照。图像分析模式分别比较前一张图和上次送识别的图，区分尚未稳定与稳定但重复两种情况。另有定时模式和文本距离过滤。译文缓存独立于图像判断，[basetranslator.py L189–200](https://github.com/HIllya51/LunaTranslator/blob/5b6601492b9771651578b63df99acfe647698233/src/LunaTranslator/translator/basetranslator.py#L189-L200) 按源语言、目标语言及内容生成查询键，[L281–319](https://github.com/HIllya51/LunaTranslator/blob/5b6601492b9771651578b63df99acfe647698233/src/LunaTranslator/translator/basetranslator.py#L281-L319) 还将词典纳入相应输入，收齐生成器结果后写入缓存。

**用于 RegionSubtitleGate。** 9K 已有每次会话最多 128 项的最近使用顺序和每条原译文各 4,096 字节上限。若静态字幕连续命中最新项，可以跳过重复扫描和移动。若增加总字节预算，应同时计入原文及译文，更新同键先扣旧值，再按使用顺序淘汰到两项上限都满足。UTF-8 计数无法涵盖字典、字符串对象和系统缓冲区。显示译文仍需核对最新稳定帧、会话、连续段、引擎和授权，不要把缓存命中视作第二帧证据或延长旧字幕寿命。

**不适合直接移植的做法。** 桌面应用可以留存两份图像，ReplayKit 扩展受内存及隐私约束，诊断模式还必须完全避开像素。文本距离很小也可能是价格、日期或否定词发生变化。建议用同屏金额仅变一位、同文离开后再次出现、暂停复原、旧代次迟到、语言切换和高频换文验证。分别计数 OCR 调用、实际发包、缓存峰值及清屏时延，真机能耗另测。
