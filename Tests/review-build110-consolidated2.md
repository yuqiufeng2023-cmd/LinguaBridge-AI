# LinguaBridge AI v0.9.11 Build 110 — 集中修复第二检查点

## 实际源码修改
- `LinguaBridge/API.swift`：模型列表分页结构校验；拒绝错误类型的列表、候选模型 ID、能力字段、分页标记；游标限制为8192 UTF-8 字节并拒绝控制字符；Claude 已开始分页后必须确认结束；Chat 兼容网关若明确声明还有下一页，不把第一页视为完整列表；模型 ID 总量/大小限制保留，整页校验后才提交累计状态；Gemini 仅剥离起始 `models/`。保留自定义 Claude 单页接口没有 has_more 的兼容方式，以及 Gemini 首次空响应的兼容处理。
- `.github/workflows/build-ios.yml`：增加专项测试入口，尚未运行 GitHub Actions。
- 参考：https://ai.google.dev/api/models ；https://platform.claude.com/docs/en/api/models/list ；https://github.com/openai/openai-python/blob/main/src/openai/pagination.py 。独立 Swift 实现，没有增加依赖。

## 实际测试
- 原 Consolidated 源码 + 新 HTTP fixture：实际复现三种不完整列表错误返回成功（`baseline.log`）。
- 新增19项测试通过：13种异常 HTTP fixture、5种正常/兼容 fixture、1项整页事务断言。使用 Swift 5 模式严格并发检查并将警告视为错误。
- 最终版六组历史回归：Stage16B (66断言)、16B2 (52)、16B3 (56，含20,000个小片段)、Fix12F (136)、APISmoke、Build110Smoke（Google API mock、字幕及双语会话）。退出码均0。
- 初次16B回归退出码132：测试要求超长 ID 的错误文案包含“大小”。修正提示语义（未改测试），复跑通过；初始日志保留。
- 26个生产 Swift 文件语法解析通过，非 iOS 原生编译。

## 台账
135条原台账保留。本次对6条的上述范围重新核对：B-11、D-09 新增修复证据但仍待其他能力和性能核对；D-12、D-15、O-01、O-02 转入已有措施待验证队列。剩余源码/性能复核24条（原28条）；已有措施待验证39条；原生/服务/构建验证门61条；产品选择/未确认11条。此分类不是关闭缺陷证明。

## 限制和决策
- 非规范网关可能返回部分列表或缺少终止标志。为避免错误报告成功，遇到无法确认的分页返回错误并保留手填 Model ID 的路径；没有为未知网关猜测下一页格式。Gemini 后续页省略 models 字段会拒绝（避免误报完整）；正常明确空列表仍允许。
- 未测试真实 API、Keychain、iOS 内存/网络性能、Xcode 编译及完整176组回归。未上传 GitHub，未发起真实付费 API 请求。
