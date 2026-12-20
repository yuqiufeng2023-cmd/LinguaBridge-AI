# Stage 11Z · 多行字幕与完整历史回归

基于 11Y 完整归档，原 548 项 SHA-256 清单验证通过；全部 549 个历史文件保留。版本仍为 v0.9.11 Build 110。

## 修改
- 检查发现生产侧和消费侧原本均将普通换行与空白规范成单空格。保留这一严格等价规则，不引入模糊匹配、行重排、连字符删除、词合并、数字/否定/问号折叠。新增换行、制表符、CRLF、NBSP 等价回归以及不同词边界、数字、问号和行顺序隔离测试。
- NFC（Unicode 正规化）可能因组合排除而扩大 UTF-8 字节数。RegionFrameStability 和 RegionSubtitleGate 在规范化后增加 4096 字节上限；RegionDynamicAppleText.source 在生成最终规范化来源后增加 512 字节上限。普通 SampleHandler 拒绝非空输入形成的空/超限身份，不将这类原文发入共享通道，清除稳定证据；须两帧恢复。不截断输入，不额外调用 API。普通模式新增一次有界规范化检查，实际性能影响待真机核验。
- 不改变像素去重、字幕采样间隔、翻译授权、旧任务回收、缓存 TTL、限流、现有两帧确认及视频播放时长。不新增依赖。位置变化仍使用现有文字身份规则，没有新增 OCR 空间排序或跨行内容重建。

## 公开参考
- Subtitle Edit [Merge Lines with Same Text](https://subtitleedit.github.io/subtitleedit/features/merge-same-text.html)、[Text Editor](https://subtitleedit.github.io/subtitleedit/features/text-editor.html)：分离显示换行和文字身份。
- Unicode [UAX #14](https://www.unicode.org/reports/tr14/) 和 [UAX #15](https://www.unicode.org/reports/tr15/)：换行与正规化，特别是 NFC 的组合排除。独立实现，并非完整 Unicode 算法重写或引入第三方源码。

## 完整便携历史回归
- Linux Swift 6.2.1，以 Swift 5 语言模式编译实际生产源码和历史测试；平台相关控制器及广播回放使用既有模拟框架。
- 新增独立测试调度器，汇总 run-linux-smoke、11U strict 及 11 系列历史脚本的独立测试，去除重复运行；包含 112 个旧/新 Smoke 源文件中的脚本覆盖及额外回放、混合策略、工程/SwiftPM 检查（总计 121 独立组）。不把重复包装器另算为测试组。可选的 11U 原始版本对照归档未提供，未运行该可选比较。
- 首次完整调度结果为 119/121。两个新增测试的最初样本使用连续 U+0344；本 Linux Foundation 对这类超长连续组合序列的实际输出并非预期长度，断言失败。用已验证的 U+1D15E 组合排除字符替换测试样本，生产源码未更改；两组重新执行均通过。保留失败日志与复测日志，最终 121/121 通过，无未执行计划组。
- 2,101 个容量生成案例、四种采集模式回放通过；历史 API、实时语音、媒体、区域 OCR、缓存、云端授权、生命周期、控制器、SwiftPM 与工程配置检查均完成。
- 尚未执行正式 Xcode/iOS SDK 编译、签名、真机测试、真实 Vision/Apple/云 API 调用或长时间资源测量。没有上传 GitHub。

复现专项：`bash Tests/run-stage11z-smoke.sh`；完整历史回归：`LB_REGRESSION_JOBS=4 bash Tests/run-stage11z-smoke.sh full /tmp/lb11z-regression`。完整原始日志见 `build110-stage11z-regression-logs.zip`，汇总见 `build110-stage11z-test.log`。
