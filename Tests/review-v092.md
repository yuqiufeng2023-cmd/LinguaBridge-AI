# v0.9.2 独立代码审查清单

请对实际 Swift 源码做静态审查，不仅看 README。旧 v0.9.1 云端构建 #2 已成功，但本版本未经编译或运行。

1. LinguaBridgeApp.swift：MainTabs、TextTranslationPage、InterpreterView，检查 SwiftUI 类型/初始化器、FocusState 和动态 TextEditor、两侧输入方向、键盘遮挡、tab bar 显隐、取消任务、后台、标签切换、长文、旧结果是否会覆盖新内容、跨窗口 AppStorage 更新，以及录音和朗读冲突。
2. API.swift / Settings.swift：Gemini 专用模型分类是否过宽或过窄、手动模型 ID 兼容、模型列表筛选、错误状态白名单、是否会泄露密钥/原文。不要用真实 API Key 或外发私有源码。
3. Live.swift / LiveProtocol.swift：独立实时模型设置、实际 Gemini Live 协议和账号兼容、录音权限与停止行为、实时页面白色布局。真实 Gemini Live 仍需真机联网验证。
4. ScreenshotTools.swift：从相机、相册、快捷指令导入，标签切换、重复导入、OCR 取消和过期结果，确认位置翻译功能仍可用。
5. 验证旧 API Key scope、Provider 数据和历史文件的兼容性；没有更改 bundle ID。
6. 最后查找 SwiftUI 编译风险、iOS 18 可用性，以及先前成功编译的两项补丁是否保留。编译由用户同意后另行执行。

## 待真机验收
- 普通翻译页粘贴意大利语 -> 中文，源/目标交换，清空，切换模型；确认发送按钮/键盘/译文卡片。
- 同传下方输入中文 -> 上方意大利语；上方输入意大利语 -> 下方中文；键盘出现时面板不遮挡发送按钮；取消/清空/翻转；回到语音录入；语音任务中禁止编辑。
- Gemini 选择 gemini-3.5-transcribe：应本地报明确模型类型错误，不发翻译请求；从服务商模型列表换正常文字模型后测试真实 API。
- 真实实时模式选择有权限的 Live 模型，测试耳机、断网、停止和回声；真机校验旋转和双语字幕。
- 拍照、相册、快捷指令、历史、设置、切换浅/深色；退出后台及快速切换页面。
- 使用同一签名/Bundle ID 更新旧版，核实原配置和 Key 未丢失。
