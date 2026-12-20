# Stage 13B 真机验证清单（未执行）
- [ ] iOS 18+ 真机，简体/繁体中文与意大利语自动双向，交换语言两侧分别验证。
- [ ] 不同讲话人、不同口音及环境：Va bene, D'accordo, Non lo so, Mi scusi, Non ancora, Un attimo, Ho capito, Non ho capito, Per favore, Come no, Va benissimo, Ci vediamo。
- [ ] 中文单字“嗯、好、对/對、是、不、行”：记录最终 ASR 文本、系统语言候选及是否正确路由；不能用注入测试代替真实 NLLanguageRecognizer 测量。
- [ ] No（强/弱识别证据）、OK、数字、人名、英语和日语；歧义段保留原文，确认其未发送给文字翻译服务。
- [ ] 中意混合讲话：中文加 Prato/姓名，意大利语加完整中文短语，验证现有保守拒绝规则及已通过路由的混合原文翻译保真。
- [ ] 指定语种模式不改变路由；使用真实 API 对照短句、语气、语义、延迟、请求计数及 token 开销。
- [ ] 长时间讲话、结束、重复讲话、超时后资源释放、旧任务隔离。
