# v0.9.0 真机与 Xcode 验收

1. 使用具备 iOS 18 或更新 SDK 的 Xcode，打开 LinguaBridge.xcodeproj；选择 LinguaBridge scheme，先进行模拟器 Debug 构建，再进行 iPhone Release 构建。真实 Xcode 错误优先处理，不将 Linux 语法检查视作构建成功。
2. 如果使用 GitHub：将工程文件（含隐藏 .github 目录）放在仓库根目录，Actions → Build unsigned iOS package → Run workflow。下载 LinguaBridge-Xcode-diagnostics 日志；成功时才会出现 LinguaBridge-unsigned-IPA。无签名 IPA 不能直接正常安装，需要自行签名或合规安装方式。切勿将 API Key 放入仓库、日志或构建配置。
3. 设置页获取模型时立即取消、切后台、返回再打开、重复测试；确认取消后不会出现迟到的结果，不会将旧结果覆盖新请求。已提交请求可能计费。
4. 真实 OpenAI、Gemini、Claude、DeepSeek 短句/长句/拒答/输出截断，检查完整性、数字、否定、金额、专名；参照 translation-quality-zh-it-v088.tsv。
5. Gemini Live 及 OpenAI 实时模式：短句、长句、结束末尾、USB-C 耳机、断网、锁屏、权限、反复开始/停止；检查播放速度和完整性。实际 Gemini MIME 若有新参数，应先核对官方协议再调整，不要直接放宽安全校验。
6. 反复编辑服务商、改变地址、保存/取消、导入备份、查看日志和导出历史；检查 Keychain 密钥不误删、不发往错误接口，不将真实密钥交给审查工具。
7. 连续分段听译、网络中断、队列满、退出后台时，确认未完成原文保护正常；语音识别重新启动间仍可能漏音，需实测。
8. 在 iOS 18 和 iOS 27 分别进行真机测试，检查运行稳定性、内存、音频资源、崩溃日志；尚未完成。
