# LinguaBridge AI v0.9.11 Build 110 — 集中修复第三检查点

## 实际源码修改
- `LinguaBridge/API.swift`：流式预览密钥后缀匹配使用 KMP 前缀表，保留 Unicode 的独立 String.contains 全文检测与 Character 等价比较；仅当密钥至少128 UTF-8 字节、全为可打印 ASCII 且译文全部 ASCII 时，使用单次字节 KMP 同时匹配完整密钥和未完成前缀。保持原先的安全遮蔽、预览频率与最终响应安全检查。此改动不是全部 Unicode 扫描成本优化。
- 普通 Claude 响应及 SSE message_delta 校验 stop_details。根据官方协议，非 null stop_details 仅用于 refusal；矛盾或错误类型拒绝，既有 refusal、max_tokens 等处理保持不变，不展示未经信任的 explanation，也不自动换模型或重发。正常 null 与缺省兼容。
- 新增专项测试及 CI 入口，尚未运行 GitHub Actions。独立 Swift 实现，不引入依赖。
- 参考：https://docs.swift.org/swift-book/LanguageGuide/StringsAndCharacters.html ；https://www.ncbi.nlm.nih.gov/books/NBK464187/ （KMP 原理）；https://platform.claude.com/docs/en/build-with-claude/handling-stop-reasons 。

## 实测
- 上一检查点生产源码编译加 HTTP/SSE fixture，复现矛盾的 stop_details 被当作成功（两条路径，输出 ciao）。
- 新增 3530 项专项断言全部通过：3000组混合 Unicode 差分、500组长 ASCII 差分、18项密钥边界和12项 HTTP/SSE 结束详情测试。Swift 5 模式、-O、严格并发检查、警告视为错误。差分与旧版实现比较，非证明覆盖所有 Unicode 情形。
- 压力样本：8192字符密钥/译文、仅最后字符不一致、5次匹配，旧版2.804277805秒，新版0.000435093秒。Linux 同容器 -O、单组样本，不等价于正常翻译速度或 iPhone 性能，未测内存峰值。长 Unicode 密钥完整检查仍可能昂贵。
- 5组历史脚本退出码均0：Stage13E、Stage14D、Stage16B3、Fix12F、Stage11Q（含Stage11P）。Stage16B3含20000个小片段；Stage11P含20000个模拟单调时钟样本。26个生产 Swift 文件语法解析通过。

## 台账
135条原台账完整保留。B-11/D-11 重审并补修；D-11 转入已有措施待回归验证，B-11 因混合 Unicode 与逐事件性能仍保留。B-08/E-21 复核现有轮询/绘制入口和策略回归后，转入真机性能验证门，不当作已关闭缺陷。剩余源码/性能复核 21 条，已有措施待验证 40 条，原生/服务/构建验证门 63 条，产品选择/未确认 11 条。B-09/C-18/G-07 仅初步阅读音频路径，未修改、未完成复核。

## 限制
未重跑完整176组回归，未执行原生 Xcode 编译、真实接口、Keychain、后台与蓝牙、Instruments 性能测试。未上传 GitHub。没有真实付费 API 请求。不能保证所有密钥变体泄露均已阻止；混合 Unicode 保留原有保护语义。
