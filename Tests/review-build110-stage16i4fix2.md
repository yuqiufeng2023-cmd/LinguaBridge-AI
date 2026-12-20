# LinguaBridge AI v0.9.11 Build 110 — Stage 16I-4 Fix 2

以 Fix1 完整源码为基准，按用户新指示直接修复已确认问题；不等待三 AI 报告。原135项台账按字节保留，新增修复在本报告及 README 追踪。未上传 GitHub，未编译 IPA。

## 修复
- D-02：对官方已知 gpt-realtime-translate 精确模型 ID 实施13种目标 base code 预检（es/pt/fr/ja/ru/zh/de/ko/hi/id/vi/it/en）。简繁中文沿用 zh，葡萄牙语区域沿用 pt，不保证输出书写变体。未来未知模型及 Gemini 不套用此白名单。LiveView 开始/排队反向及控制器启动前均预检；在保存/重置旧字幕、打开新连接前拒绝不支持的目标。指定语种转写+文字翻译模式不使用此限制。依据 https://developers.openai.com/cookbook/examples/voice_solutions/realtime_translation_guide 。
- D-05：原生 OpenAI translation session.updated 必须是 translation 会话且 session.audio.output.language 与本次发送的不可变目标 code 匹配（大小写不敏感）；裸 ack、缺失字段、错误目标及错误会话类型不再 ready。session.created 不授权录音，旧事件去重及 pre-ready 内容拦截保留。反向预采集仍可按既有条件本地暂存，但失败不上传。锁定转写协议不变。依据 https://developers.openai.com/api/reference/resources/realtime/translation-server-events 。未声称完成所有服务器错误细分类、模型回显及其他可选参数验证。
- D-07/C-07：Gemini goAway.timeLeft 解析 protobuf 非负秒数（至多9位小数、合理上限），无效通知失败关闭。已 ready、用户启用自动重连、未 finishing、前台且无音频中断、共同会话预算与2次总重连限制允许时，立即关闭旧连接并沿现有退避路径建立新会话，保留字幕及断线标记，不补传旧 PCM、不额外并行建连；关闭自动重连时停止并提示。当前选择立即关闭而非耗尽 timeLeft，可能舍弃待返回的尾音/未播放音频；不保证无缝。尚未实现通用 Gemini 历史会话令牌恢复；官方 Gemini 4 Live Translate 不需要手动 sessionResumption，结束预告可打开新会话。依据 https://aistudio.google.com/docs/live-api/session-management 与 https://aistudio.google.com/docs/live-api/live-translate 。D-16：官方确认初始 systemInstruction 合法，保留原功能，真实指令效果待验。

## 验证（本修复版实际运行）
- 新增 Tests/Build110Stage16I4Fix2Smoke.swift + run-stage16i4fix2-smoke.sh：96个协议断言通过，Swift 5 strict-concurrency=complete warnings-as-errors；另7个源码接线断言通过（不是 iOS 执行）。两份历史测试的裸握手/GoAway fixture 更新为新协议契约，其他既有断言保留。
- 16个不同历史回归组全部通过，focused 与 remaining 分别4和12组；实际结果 JSON、编译运行日志见 Tests/stage16i4fix2-evidence。含全部15个计划中直接编译 LiveProtocol.swift 的组及16I2A脚本。新测试加入既有 CI，未执行远程 CI。
- Fix1 的29项真实文件/数据迁移测试在本版重新通过；26个生产 Swift 文件（含扩展）frontend parse 通过。不是完整 Apple SDK typecheck 或原生编译。
- Fix1 ZIP CRC 检查通过，原有文件无缺失，除本报告完成后的 README 外，恰好2个生产 Swift 文件、2份历史测试及1份 workflow 内容变更；原135项台账 byte-identical。
- 176组完整历史回归仅16组本轮重跑通过，其余160组不是此版新结果。Fix1的其余定向结果及 Stage16I4H 全部回归为历史证据。

## 后续
继续确认并修复 Keychain 跨存储事务与错误传播、录音连续性及12秒反向上限、损坏文件恢复、OCR/Speech/PiP 任务结束与释放等。无法证实的缺陷不关闭；真实 API、前后台/录音/播放器切换、Keychain、Xcode SDK 编译、iOS 真机均待验证。保留用户手动确认授权及原有功能，不新增依赖。自动重连不宣称无缝恢复，不将真实服务兼容性当作已验证。之后重新完成所有回归并交叉审核。
