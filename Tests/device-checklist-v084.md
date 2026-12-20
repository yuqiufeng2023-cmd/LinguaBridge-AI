# v0.8.4 真机验收清单（尚未执行）

1. Xcode 27 / iOS 27 SDK：执行 `xcodebuild -project LinguaBridge.xcodeproj -scheme LinguaBridge -configuration Debug -sdk iphoneos -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO build`，保存完整日志。签名后安装至 iPhone。
2. OpenAI 与 Gemini：分别使用有权限的真实模型；测试 5、15、60 秒中文和意大利语语音；最后一句结束后应继续播放已接收译音，直到队列清空；测试立即断开仍可即时停止。字幕和音频可能因服务端异常不完整，检查明确提示。
3. 音频：首次麦克风授权、启动时路由配置通知、插拔有线/蓝牙耳机、切换音频设备、电话中断、前后台转换。无耳机时不允许实时译音。检查无静默停录、无重复上传、无音频会话残留。超出 90 秒积压应明确提示而不是静默丢弃。
4. DeepSeek：旧版配置、旧备份和收藏别名迁移；保留 Pro 和自定义网关；真实翻译请求使用 thinking disabled；对比中意译文、金额、日期、否定、姓名。
5. 收藏：500 条已收藏时新增普通历史；超过 500 条普通历史时收藏保持不变；取消收藏、搜索、删除、导出；重启验证持久化。
6. 安全：密钥作用域、改地址再改回、空密钥保存、错误响应、重定向、备份不含 API Key。所有真实测试请避免将密钥写入日志。
