# Stage 11Y · OCR 字形稳定性审核

v0.9.11 · Build 110。基于完整 11X 归档（SHA-256 `20b840f51e5b5388c59e94aaefc531a402321e201e8c26d383838aea80c01ed3`），原 540 项清单核验通过。

## 修改与约束
- 新增 RegionOCRTypography.canonical：只把两个受限拉丁字母之间的 U+2019 变为 U+0027；识别相邻预组合字母及可预组合重音字母。保持原始换行与其他字符，输入超过 4096 UTF-8 字节不转换。无模糊匹配、大小写折叠、删标点、同音修正或数字改写。
- 普通跨应用 OCR 在原始文本容量和浮窗标记检查后转换；动态 Apple/云端模式在原有来源准入和规范化路径转换；固定测试词和纯状态诊断不改变。
- 反馈摘要双方统一使用同一字形规则，避免转换绕过反馈拦截。反馈键因此扩大到该有限等价类，真实原文恰好与浮窗文本等价时也可能被拦截（原有精确反馈策略的保守取舍）。升级后需开启新采集会话，不复用旧版反馈摘要。没有更改会话、cue、两帧证据、缓存 TTL、限流、权限、像素去重或 API 入口。原文显示可能采用直撇号而不是原画面的弯撇号。
- 仅减少这一类字形抖动导致的重复翻译和浮窗撤销；不承诺修复一般 OCR 错字、句末标点或所有闪烁。
- 修复上版 README 首页仍标记 11W 的文档错误，补充 11X 入口并保留原历史记录。

## 公开参考
- Subtitle Edit [Fix Common Errors](https://subtitleedit.github.io/subtitleedit/features/fix-common-errors.html)：规范化和撇号纠错的设计思路。
- Unicode [Chapter 6](https://unicode.org/versions/Unicode17.0.0/core-spec/chapter-6/) 与 [UAX #29](https://www.unicode.org/reports/tr29/tr29-48.html)：直/弯撇号作为撇号的用法。独立实现保守子集，不引入第三方源码。

## 验证
- Linux Swift 5 语言模式专项：6 对等价、17 对不等价、20,000 个生成案例，包含幂等、容量、反馈键一致性、cue 与动态缓存生命周期。
- 实际 SampleHandler + 模拟 ReplayKit/Vision/共享通道四模式回放通过；字形交替稳定，问号改变重新确认，反馈拦截后须两帧恢复。
- 11X 专项与八模式回放通过；11W 容量/像素测试与四模式回放通过；11V 便携专项四组输出通过，串联运行在后续回放时超时终止，未完成 11V 全脚本与历史完整链。
- 25 个生产 Swift 文件及 Tests/Scripts shell 语法检查通过。未执行正式 Xcode/iOS SDK 编译、签名、真机、真实 Vision、真实 Apple/云 API、耗电/延迟/费用测量或 GitHub 上传。

复现 `bash Tests/run-stage11y-smoke.sh`；完整历史链 `bash Tests/run-stage11y-smoke.sh full`（未执行）。
