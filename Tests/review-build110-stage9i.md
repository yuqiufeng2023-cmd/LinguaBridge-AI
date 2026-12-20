# LinguaBridge AI v0.9.11 Build 110 · Stage 9I

## ReplayKit 区域 OCR 语言适配

先前扩展把界面语言 ID 直接写入固定为 `.fast` 的 Vision 请求。若设备以 `zh-Hans`、`zh-Hant` 命名，或者仅在 `.accurate` 支持指定语言，原有请求可能一直失败。主应用已有的 `ImageOCR.supportedLanguages` 提供了中文映射思路。区域识别只选一个与原文一致的语言，不附加默认备选语言。

- `RegionCaptureChannel.swift` 新增可独立测试的语言选择逻辑。每个识别级别优先匹配精确标签，兼容大小写与下划线。简体和繁体只匹配对应书写系统，单独的 `zh` 不足以判断。其余界面语言在精确匹配失败后优先使用通用代码，再考虑同一语种的其他地区。返回 Vision 列表原有的拼写。
- `SampleHandler.swift` 在广播开始后按会话选择一次识别模式。先查快速模式，仅在有可靠支持列表但没有匹配项时查精确模式。两个列表都非空且均无匹配时，发布停止状态并以可见错误结束该次广播。任一需要的探测抛错或结果为空时，保留原始快速请求和原语言 ID，此时仍可能识别失败。无法确认设备能力时不据此中止整场广播。
- 自动识别保留原有快速模式和自动检测。无文字诊断与自动识别都跳过支持列表查询，诊断不触发 Vision。暂停再恢复沿用同一配置，结束和异常退出清除选择，下一次广播重新探测。每帧最多执行一次识别，不做双重 OCR。
- 精确模式的相邻处理开始时间至少间隔 1 秒。快速、自动及诊断模式仍为 0.5 秒，保留每次 OCR 后 0.25 秒冷却。保留图像裁剪及缩放、两帧稳定条件、超时丢弃和单槽共享通道。本阶段没有增加后台权限、外部依赖、识别图像存储、翻译 API 调用或会话总时长限制。

## 验证

使用 Linux Swift 6.1.2 和生产代码运行 `Build110Stage9ISmoke` 与 `Build110Stage8ZSmoke`，同时解析扩展源码。可在项目根目录执行以下命令。

```sh
set -eu
out=$(mktemp -d)
for stage in 9I 8Z; do
  swiftc -warnings-as-errors LinguaBridge/RegionCaptureChannel.swift "Tests/Build110Stage${stage}Smoke.swift" -o "$out/check"
  "$out/check"
done
swiftc -frontend -parse BroadcastOCR/SampleHandler.swift
```

新增测试覆盖 13 个现有语言 ID、中文脚本隔离、同语种地区优先级、明确不支持、探测失败、无探测分支、无效计时和慢处理冷却。模拟 24 小时，每秒给 4 次回调机会，每次工作 0.125 秒，快速和精确模式分别放行 172,800 和 86,400 次。该结果只验证调度条件。支持列表由测试注入，未验证任何设备实际支持的语言，不能从放行次数推算耗电变化。

## 风险和真机验收

- 精确模式单次耗时及峰值内存可能更高，采样较慢也可能漏掉短字幕。地区变体会影响少数识别结果，探测失败后的旧快速路径可能继续返回不可用帧。需验证快速模式、精确模式与自动识别对相同字幕的错误率、延迟、峰值内存、温度和电池影响。
- 在 iPhone 上分别检查中文简繁、意大利语、自动识别、仅精确模式支持的语言和不支持的语言。复核暂停恢复、系统结束、配置替换和无文字诊断。检查设备是否展示扩展错误以及重新准备流程是否可用。
- iOS 18–27 仍为兼容目标。未进行 Apple SDK 类型检查、正式 Xcode 编译、签名、真机运行或真实 API 调用。跨应用采集仍受系统广播权限和系统调度限制，不能由这些测试推断后台连续翻译已经可用。未上传 GitHub。

## 累计源码回归

合并 9H 连续段校验后运行 `bash Tests/run-build110-review.sh full`，一次连续执行返回成功。包括 25 个生产 Swift 文件语法、Shell 语法、6 份配置校验、工程引用与版本、8 项 XCTest、`Tests/run-linux-smoke.sh` 内的 53 个直接编译运行入口和 6 个辅助脚本。SwiftPM 提示用户目录只读，禁用了用户级缓存，使用临时构建目录。详见[原始日志](build110-stage9i-test.log)。此处的完整回归指该脚本当时列出的全部便携任务，不含原生测试或所有历史人工检查。

## 归档复核

上阶段 9H ZIP SHA-256 为 `38daa1e12c52f868dd821c1a95b3f5e058e772c30f17cc8e61dcfe1e9f85c056`。保留上阶段全部 266 个文件路径。本阶段修改 4 个文件，新增 4 个文件（含清单）。工程、权限、隐私声明和工作流未改动。

修改文件

- `BroadcastOCR/SampleHandler.swift`
- `LinguaBridge/RegionCaptureChannel.swift`
- `README.md`
- `Tests/run-linux-smoke.sh`

本阶段清单 `Tests/build110-stage9i-sha256.txt` 包含除自身以外所有文件。在根目录执行 `sha256sum -c Tests/build110-stage9i-sha256.txt` 可核验。历史清单仅适用于对应阶段。
