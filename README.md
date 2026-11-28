# WristAI

iPhone + Apple Watch 原生 AI 对话客户端（iOS 18 / watchOS 11，Swift 6 严格并发）。

> **当前状态：已通过云端验证构建（Codemagic，2026-11-28）。** 构建 #8 在 macOS 构建机上跑通
> `xcodegen generate` → iOS 模拟器编译 → watchOS 模拟器编译 → 单元测试：**99 个测试全部通过（0 失败）**，
> 耗时约 3 分 20 秒，产物 `TestResults.xcresult` 已校验 SHA-256。
> 仍未验证的部分：真机运行、签名/归档（`release` 工作流需要 `TEAM_ID` 与代码签名配置）、TestFlight 上传。
> 已知限制见 [`Docs/KNOWN_ISSUES.md`](Docs/KNOWN_ISSUES.md)，修复记录见 [`Docs/REPAIR_NOTES.md`](Docs/REPAIR_NOTES.md)。

## 功能概览

- 在 iPhone 上配置多个 OpenAI 兼容 API 服务（Base URL、API Key、模型参数、自定义请求头）
- 自动获取模型列表，支持收藏、隐藏、手动添加模型
- iPhone 完整聊天体验（文字输入、流式回复、推理内容折叠、语音播报、多轮对话）
- Apple Watch：直连 API 的对话界面，语音输入走**系统听写**（watchOS 自带的文本输入），回复可流式显示
- WatchConnectivity 同步（配置、聊天记录、API Key 经实时通道传输后立即写入 Keychain）
- SwiftData 本地持久化 + Keychain 安全存储

## 快速开始

### 1. 生成 Xcode 工程

```bash
brew install xcodegen
cd WristAI
xcodegen generate --project . --spec project.yml
```

`project.yml` 是工程配置的唯一来源：**每次修改后都要重新 generate**，它还会覆写
`iOS/Info.plist`、`WatchOS/Info.plist`、`WatchWidgets/Info.plist`、`Tests/Info.plist`。
不要只改 plist 而不改 `project.yml`。

### 2. 打开工程并配置签名

```bash
open WristAI.xcodeproj
```

- 在 Xcode → target → Signing & Capabilities 里选择你的 Team（`project.yml` 故意不写死 `DEVELOPMENT_TEAM`）
- 三个 target 都要能签名：`com.wristai.app`、`com.wristai.app.watchkitapp`、
  `com.wristai.app.watchkitapp.watchcomplication`
- 免费 Apple ID 也能编译并装到真机，但**个人团队签名 7 天过期**，需要重新编译安装

### 3. 首次运行

- 在 iPhone 上添加一个 OpenAI 兼容 API 服务（OpenRouter、DeepSeek、自建网关等）
- 获取模型列表并收藏常用模型，或手动填写模型 ID
- 开始聊天

## 架构

```
WristAI/
├── Shared/          # 公共业务逻辑（模型、网络、存储、同步、语音、设计系统）
├── iOS/             # iPhone App（App / Views / Chat / ModelManager / Providers / Assistants / WatchManager / Settings）
├── WatchOS/         # Apple Watch App（App / Views）
├── WatchWidgets/    # 表盘复杂功能（WidgetKit）+ App Intents
└── Tests/           # 单元测试（逻辑测试，直接编译 Shared，不依赖宿主 App）
```

`Shared/` 会被 iOS、watchOS、Widget 扩展和测试 target 分别编译一次，因此其中不能出现
`#if os(...)` 之外的单平台 API。

## 构建

### 本地验证

```bash
xcodegen generate --project . --spec project.yml

# 单元测试（逻辑测试，跑在 iOS 模拟器上）
xcodebuild test -project WristAI.xcodeproj -scheme WristAI \
  -destination "platform=iOS Simulator,name=iPhone 16" -parallel-testing-enabled NO

# 编译 iOS（模拟器，免签名）
xcodebuild build -project WristAI.xcodeproj -scheme WristAI \
  -destination "generic/platform=iOS Simulator" -configuration Debug CODE_SIGNING_ALLOWED=NO

# 编译 Watch（模拟器，免签名）
xcodebuild build -project WristAI.xcodeproj -scheme WristAIWatch \
  -destination "generic/platform=watchOS Simulator" -configuration Debug CODE_SIGNING_ALLOWED=NO
```

### Codemagic 云端构建

`codemagic.yaml` 里有五个**仅手动触发**的工作流（`triggering.events: []`，推代码不会自动跑）：

| 工作流 | 作用 | 需要签名 |
|--------|------|----------|
| `validate` | 生成工程 → 跑单元测试 → 编译 iOS/Watch（模拟器，免签名） | 否 |
| `ipa-unsigned` | 归档 → 打包**含表盘扩展**的免签名 IPA（`WristAI-unsigned.ipa`） | 否 |
| `ipa-sideload` | 用 `project-sideload.yml` 归档 → 打包**不含表盘扩展**的侧载 IPA（`WristAI-sideload-unsigned.ipa`） | 否 |
| `release` | 写入 `CM_BUILD_NUMBER` → 归档 iOS+Watch → 导出 IPA | 是（`TEAM_ID` + 证书/描述文件） |
| `watch-build` | 单独编译 Watch App，仅做编译验证 | 否 |

### 侧载（iLoader / WatchBridge / SideStore）

免费个人团队每 7 天只能注册 10 个 App ID，侧载工具会为每个嵌套 bundle 各注册一个：

```
com.skywalkeriron.wristai                      iPhone 主程序
com.skywalkeriron.wristai.watch                Watch 程序
com.skywalkeriron.wristai.watch.complications  表盘扩展（只有 ipa-unsigned 才有）
```

第三个 ID 常触发 `Developer error 9400: An App ID ... is not available`。所以侧载请用
`ipa-sideload` 工作流的产物：它只包含前两个 bundle，iPhone 配置、WatchConnectivity、
模型选择、语音输入、AI 对话全部保留，只是暂时没有表盘复杂功能。

```bash
xcodegen generate --project . --spec project-sideload.yml   # 生成 WristAISideload.xcodeproj
python3 scripts/check_signing.py                            # 静态校验（53 项）
```

`release` 在 Codemagic 控制台需要配置：

| 变量 | 用途 | 必需 |
|------|------|------|
| `TEAM_ID` | Apple Developer Team ID | 是 |
| `APPSTORE_KEY_ID` / `APPSTORE_ISSUER_ID` / `APPSTORE_API_KEY_PATH` | 上传 TestFlight 用（当前 `publishing` 段是注释状态） | 否 |

另外需要在 Codemagic → 项目 → 代码签名里配置分发证书和描述文件（`codemagic.yaml` 中
`ios_signing` 段已写好但被注释，取消注释即可）。没有这些配置时 `release` 会在「检查签名变量」步骤明确失败。

## 签名说明

### 免费签名（7 天有效期）

- 使用 Xcode 登录 Apple ID，选择 "Personal Team"
- 可以编译和真机安装
- 7 天后自动过期，需要重新编译

### 正式签名（Apple Developer Program）

- 需要付费 Apple Developer 账号（$99/年）
- 在 Apple Developer 网站创建 App ID 和描述文件，或在 Xcode 中开启 "Automatically manage signing"
- **TestFlight 构建的有效期是 90 天**：每个上传的构建在 90 天后过期，测试者需要更新到新构建；
  过期后重新上传即可，不需要「重新上架」

## 隐私

- API Key 存储在设备 Keychain 中，不会上传到任何服务器
- 聊天记录保存在本地 SwiftData 数据库中
- 语音输入使用系统听写，音频由系统处理；语音播报使用 `AVSpeechSynthesizer`
- 不引入第三方分析统计 SDK

## 已知限制

完整清单见 [`Docs/KNOWN_ISSUES.md`](Docs/KNOWN_ISSUES.md)，要点：

- **未编译验证**：本仓库没有在 Xcode 下构建过，第一次构建大概率需要修错
- **iPhone 中继仍是 stub**：`watchNetworkingMode = relayPreferred` 目前直接抛 `relayUnavailable`，
  Watch 只能用直连模式
- **Watch 语音输入不是自建录音**：用的是 watchOS 系统听写（`TextField` 触发的键盘听写），
  没有 `AVAudioEngine` 录音链路；`SpeechRecognizing` 协议目前没有实现类
- **表盘复杂功能是静态展示**，不读取真实数据
- **流式播报按句子分块**，做不到逐 token 同步
- **`OpenAIClient.stream()` 没有单元测试**：`URLSession.AsyncBytes` 无法构造，
  测试只覆盖到 SSE 解析层（见 `Docs/TEST_PLAN.md`）
- `sendOnDictationComplete` / `confirmBeforeSend` 两个偏好字段目前没有被 UI 读取
- App Icon 是脚本生成的占位图，上架前需要替换

## 贡献

代码风格与提交流程见 [`Docs/BUILD_GUIDE.md`](Docs/BUILD_GUIDE.md) 与
[`Docs/MODULE_INTERFACES.md`](Docs/MODULE_INTERFACES.md)（本仓库没有单独的 `AGENTS.md`/`CONTRIBUTING.md`）。
