# LinguaBridge AI v0.9.11 Build 110 · Stage 9O

基线为完整 Stage 9N REVIEW ZIP，逐文件 SHA-256 清单验证通过。保留所有历史文件路径。版本、iOS 18 最低部署版本、API、权限、原生视频解码器、离线返回接译的历史单条显示语义均不变。

## 参考与选择
- R4 候选 README 强调实际渲染边界的所有权和 revision 检查，而非仅验证上游发布；9N 已合并 R5/R6 的部分 cue revision 思路，本阶段独立接入现有实际浮窗，不覆盖新版代码，不照搬 R4 的 100ms watchdog 或四秒历史接译显示策略。
- 公开 AndroidX Media3 CueGroup 定义（https://github.com/androidx/media/blob/release/libraries/common/src/main/java/androidx/media3/common/text/CueGroup.java）将字幕组与显示时间分开；PlayerView（https://github.com/androidx/media/blob/release/libraries/ui/src/main/java/androidx/media3/ui/PlayerView.java）在旧播放器切换时清除字幕。参考公开搜索可见的源码片段和变更说明（https://github.com/androidx/media/releases）中的旧字幕清理设计；未完整审计上游源码。只借鉴原则，独立实现，不复制第三方代码、不引入依赖或新播放器。

## 实际修改
- RegionCaptureChannel.swift 新增可测试的 RegionLiveRenderCue 和 RegionLiveRenderGate，身份包括采集 run、宿主 generation、renderer owner、生产者 cue ID 和显示文本。不把相同译文当成相同 cue。像素缓存独立于身份，仍限一个 raster。
- RegionCaptureView.swift 把完整身份传入已有原生浮窗。currentCaption 追加实际 App 前台状态和 OCR 自反馈检查，保持 9N 的共享文件、采集段、cue ID、摘要验证。
- RegionPiPPreview.swift 即使同译文但身份改变也清空已排队画面；即使暂停或背压也执行首轮失效检查。绘制及样本分配后、真正 enqueue 前再次读取当前 cue 与权限；不匹配即清除旧帧并丢弃该样本，待下一 tick。相同像素仍可复用。独立单条真实预览也在提交前重新核对授权。最后核对 layer、generation、背压；关闭时重置身份及缓存。
- 新增生产便携逻辑测试并接入完整回归脚本，保留原测试。

## 验证
9O 真实文件邮箱在绘制前后替换、授权撤销、空字幕、renderer/run/generation 隔离，20,000 次模拟 cue 变化仅一次同文 raster 构建，通过。9E、9L、9N 独立回归通过，所有生产 Swift 文件及 Shell 脚本语法通过。具体输出见 build110-stage9o-test.log。未重跑完整历史回归，也未做 Apple SDK 类型检查、Xcode 编译、签名、iPhone 测试、真实 API 调用或 GitHub 上传。

## 限制和后续
读邮箱与系统实际呈现仍不是跨进程原子事务；系统可能继续显示已提交帧，清除效果和延迟需真机验证。额外的提交前文件读取有 CPU/IO 成本，模拟的 raster 复用不是原生内存或耗电实测。仍是前台浮窗实验，不表示后台持续跨应用翻译已实现。R2–R6 仍未完整合并，尤其离线返回接译有意保留 9L 的历史单条行为。下一阶段 9P 优先审查快速切换时在途云端请求的物理退出与授权、前台状态变更以及实际原生显示边界，不增加视频总时长限制。
