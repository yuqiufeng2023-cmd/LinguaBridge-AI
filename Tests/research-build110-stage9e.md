# Build 110 · Stage 9E 起的开源源码研究

以下对照以 Stage 9D 为基线。通过 GitHub 公开仓库读取三个固定版本的源码及根目录许可证。下列 12 个文件均按 Git blob SHA-1 与相应树条目核对。没有运行外部项目，没有复制源文件、引入依赖或上传本项目。方案建议与实际交付分开记录，已实施变更和实测范围见各阶段审核报告。

## 屏幕识别与悬浮字幕

**AFM Screen Translator**，提交 `d114d567b248eaca1b3745c0f7a8e897f1ba8f6d`，[MIT 许可证](https://github.com/Chedrian07/afm-screen-translator/blob/d114d567b248eaca1b3745c0f7a8e897f1ba8f6d/LICENSE)。

- [FrameGate.swift L25–69](https://github.com/Chedrian07/afm-screen-translator/blob/d114d567b248eaca1b3745c0f7a8e897f1ba8f6d/Sources/AFMScreenTranslatorKit/Capture/FrameGate.swift#L25-L69) 复用两个 16×16 的亮度采样数组，用上次获准处理的画面作为比较基准，同时要求达到最小时间间隔和变化阈值。缓慢累积的变化有机会超过阈值，但小字、金额或一位数字的改变可能一直落在采样点之间。
- [TranslationPipeline.swift L81–179](https://github.com/Chedrian07/afm-screen-translator/blob/d114d567b248eaca1b3745c0f7a8e897f1ba8f6d/Sources/AFMScreenTranslatorKit/Pipeline/TranslationPipeline.swift#L81-L179) 处理忙时放弃新帧，切换语言或重置时改变代次，识别和翻译返回后再次检查代次。先显示缓存命中项，仅翻译未命中项。[TranslationCache.swift L23–58](https://github.com/Chedrian07/afm-screen-translator/blob/d114d567b248eaca1b3745c0f7a8e897f1ba8f6d/Sources/AFMScreenTranslatorKit/Translate/TranslationCache.swift#L23-L58) 以指纹和目标语言分组，按最近使用顺序淘汰，固定条目数无法直接限制文本字节数。
- [EchoFilter.swift L14–47](https://github.com/Chedrian07/afm-screen-translator/blob/d114d567b248eaca1b3745c0f7a8e897f1ba8f6d/Sources/AFMScreenTranslatorKit/Translate/EchoFilter.swift#L14-L47) 给输出指纹设置期限和容量。[发布端 L192–205](https://github.com/Chedrian07/afm-screen-translator/blob/d114d567b248eaca1b3745c0f7a8e897f1ba8f6d/Sources/AFMScreenTranslatorKit/Pipeline/TranslationPipeline.swift#L192-L205) 特意跳过原译文指纹相同的结果，以免屏幕上的网址或人名被当成自己的回声。

**对照 LinguaBridge**　`BroadcastOCR/SampleHandler.swift` 已先裁剪再识别，并按真实采样时间判定稳定度。若尝试静态画面节流，应只在裁剪范围内工作，确保定期复查微小变动，丢帧不能伪造第二帧证据或延长旧字幕寿命。诊断模式仍应完全跳过像素。优先减少同一已授权字幕的重复排版和分配，同时每次都重新确认归属、时效及撤销状态。静态字幕节流不能阻碍暂停、过期或失去授权时的清屏。

`RegionCaptionRelay` 和 `RegionFeedbackLease` 各自承担主进程和扩展的回声检查。整段原译文相同是可复现的误判风险。直接豁免又会放过自识别回路，尤其在允许按次计费的引擎下。可用相同数字、混合原文与浮窗、换行后的译文三类素材，分别统计错误抑制、回声漏检和额外请求次数。不要因为第三方项目展示 PiP，就推断 iOS 18–27 保证后台常驻或允许任意跨应用覆盖。

## Apple 离线翻译

**Easydict**，提交 `96635adc0a698b59b844b98ff34ef0ca5efc9582`，[GPL 第三版许可文本](https://github.com/tisfeng/Easydict/blob/96635adc0a698b59b844b98ff34ef0ca5efc9582/LICENSE)。

- [AppleTranslation.swift L134–168](https://github.com/tisfeng/Easydict/blob/96635adc0a698b59b844b98ff34ef0ca5efc9582/Easydict/Swift/Service/Apple/AppleTranslation/AppleTranslation.swift#L134-L168) 有指定源语言时按语言对检查，无源语言时按文本检查，以 `.installed` 判断可用性。该项目是 macOS 实现，其窗口管理方案无法直接迁移到 iPhone。
- [TranslationView.swift L14–29](https://github.com/tisfeng/Easydict/blob/96635adc0a698b59b844b98ff34ef0ca5efc9582/Easydict/Swift/Service/Apple/AppleTranslation/TranslationView.swift#L14-L29) 用 SwiftUI 的 `.translationTask` 提供系统会话。[TranslationManager.swift L22–62](https://github.com/tisfeng/Easydict/blob/96635adc0a698b59b844b98ff34ef0ca5efc9582/Easydict/Swift/Service/Apple/AppleTranslation/TranslationManager.swift#L22-L62) 通过配置失效触发后续工作，管理器只存一个等待结果的 continuation。多任务调用时需要额外保证串行和请求归属。

**对照 LinguaBridge**　保留 `OfflineTranslation.swift` 的显式语言对选择、逐请求标识、单调时钟截止点和取消路径。语言包可在使用中被卸载，长期缓存“已安装”会掩盖此变化。如要消除重复检查，可优先考虑合并同一方向、同时尚未完成的状态查询，并独立处理每个等待者取消、全部取消后的底层占位和超时后迟到的结果。缺包时明确提示，由用户主动选择下载，不自动切换云端。

## API 调度和网络恢复

**DeepL Python SDK**，提交 `c268f515520ef26b0db63f6cc3ff20fae529b62b`，[MIT 许可证](https://github.com/DeepLcom/deepl-python/blob/c268f515520ef26b0db63f6cc3ff20fae529b62b/LICENSE)。

- [请求准备和重试循环 L135–196](https://github.com/DeepLcom/deepl-python/blob/c268f515520ef26b0db63f6cc3ff20fae529b62b/deepl/_http_client.py#L135-L196) 在重试循环前准备请求。[重试判定 L268–284](https://github.com/DeepLcom/deepl-python/blob/c268f515520ef26b0db63f6cc3ff20fae529b62b/deepl/_http_client.py#L268-L284) 先检查次数上限，按调用场景区分一般请求和只重试未处理请求的保守模式。后者需要未发出请求的证据或 HTTP 429，不能把任意 5xx 当作未执行。[退避计时器 L27–60](https://github.com/DeepLcom/deepl-python/blob/c268f515520ef26b0db63f6cc3ff20fae529b62b/deepl/_http_client.py#L27-L60) 对间隔设上限并加入随机抖动。
- [离线测试 L16–79、L127–188](https://github.com/DeepLcom/deepl-python/blob/c268f515520ef26b0db63f6cc3ff20fae529b62b/tests/offline/test_http_client.py#L16-L188) 模拟服务端响应与客户端异常，检查请求次数、超时参数与不可重试错误。仅阅读测试源码，未运行该 SDK。

**对照 LinguaBridge**　`API.swift` 的 `TranslationRecovery` 已区分 DNS 或连接建立失败、TLS 错误、明确限流和其他故障。不同提供商的 429 也可能代表配额耗尽，不能全量重放。基线允许 503 重试，仍有服务端已执行的潜在风险。网络重新可达只说明可以再次尝试连接，无法证明上一笔请求未扣费。测试应观察真实发起次数，覆盖流式已返回部分结果后断线、超长或歧义 `Retry-After`、等待期取消、配置或会话变化、分段请求前段已成功等情况。日志只记合成事件、次数和耗时，不记录凭据或屏幕文字。

## 验证边界

源码对照能确认条件分支和数据结构，无法推断真实节电、延迟或计费结果。后续可在同一台设备、亮度和温度条件下对照静态画面、滚动字幕、频繁切换前后台，记录每分钟 Vision 调用数、浮窗重绘数、扩展和主进程峰值内存、能耗和字幕过期后残留时长。必须单独覆盖锁屏、系统中止广播、PiP 被关闭及语言包移除。
