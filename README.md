# WristAI
# iPhone + Apple Watch 原生 AI 对话客户端

## 项目概述

WristAI 是一个原生 iOS + watchOS AI 对话客户端，支持：

- 在 iPhone 上配置多个 OpenAI 兼容 API 服务（Base URL、API Key、模型参数）
- 自动获取模型列表，支持收藏、隐藏、手动添加模型
- iPhone 完整聊天体验（文字输入、流式回复、语音播报、多轮对话）
- Apple Watch 独立语音对话（语音输入、模型切换、流式回复、语音播报）
- WatchConnectivity 双向同步（配置、聊天记录、API Key）
- SwiftData 本地持久化 + Keychain 安全存储

## 快速开始

### 1. 生成 Xcode 工程

```bash
brew install xcodegen
cd WristAI
xcodegen generate --project . --spec project.yml
```

### 2. 打开工程

```bash
open WristAI.xcodeproj
```

### 3. 配置签名

- 在 Xcode 中选择你的 Apple Developer Team
- iPhone App 和 Watch App 都需要分别签名
- 免费 Apple ID 也可以编译和真机安装（7 天有效期）

### 4. 首次运行

- 在 iPhone 上添加一个 OpenAI 兼容 API 服务（如 OpenRouter、DeepSeek 等）
- 获取模型列表并收藏常用模型
- 开始聊天

## 架构

```
WristAI/
├── Shared/          # 公共业务逻辑（模型、网络、存储、同步、语音、设计系统）
├── iOS/             # iPhone App
│   ├── App/         # 入口和依赖注入
│   ├── Views/       # 对话列表
│   ├── Chat/        # 聊天界面
│   ├── ModelManager/# 模型管理
│   ├── Providers/   # API 服务管理
│   ├── Assistants/  # AI 助手管理
│   ├── WatchManager/# 手表管理
│   └── Settings/    # 设置
├── WatchOS/         # Apple Watch App
│   ├── App/         # 入口和依赖注入
│   └── Views/       # 手表界面
├── WatchWidgets/    # 表盘复杂功能 + App Intents
└── Tests/           # 单元测试
```

## 构建

### 验证构建（本地）

```bash
# 安装 xcodegen
brew install xcodegen

# 生成工程
xcodegen generate --project . --spec project.yml

# 运行测试
xcodebuild test -scheme WristAI -destination "platform=iOS Simulator,name=iPhone 16"

# 编译 iOS
xcodebuild build -scheme WristAI -destination "generic/platform=iOS" -configuration Release

# 编译 Watch
xcodebuild build -scheme WristAIWatch -destination "generic/platform=watchOS" -configuration Release
```

### Codemagic 云端构建

```bash
# 推送到 Codemagic
git remote add codemagic git@bitbucket.org:your-repo.git
git push codemagic main
```

Codemagic 会读取 `codemagic.yaml`，手动触发以下工作流：

- `validate`: 安装 XcodeGen → 生成工程 → 运行测试 → 编译 iOS + Watch
- `release`: 归档 → 导出 IPA
- `watch-archive`: 单独归档 Watch App

### 需要填写的 Codemagic 参数

在 Codemagic 控制台 → 项目 → 环境变量 中添加：

| 变量 | 用途 | 获取方式 |
|------|------|----------|
| `TEAM_ID` | Apple Developer Team ID | Apple Developer 账号 → Membership |
| `PROVISIONING_PROFILE` | 描述文件 UUID | Xcode → Signing & Capabilities |
| `CERTIFICATE_PASSWORD` | 签名证书密码 | 导出证书时设置 |
| `APPSTORE_API_KEY` | App Store Connect API Key | App Store Connect → Users and Access → Keys |
| `APPSTORE_KEY_ID` | API Key ID | 同上 |
| `APPSTORE_ISSUER_ID` | Issuer ID | 同上 |

## 签名说明

### 免费签名（7 天有效期）

- 使用 Xcode 登录 Apple ID
- 选择 "Personal Team"
- 可以编译和真机安装
- 7 天后自动过期，需要重新编译

### 正式签名（Apple Developer Program）

- 需要付费 Apple Developer 账号（$99/年）
- 在 Apple Developer 网站创建 App ID 和描述文件
- 在 Xcode 中选择 "Automatically manage signing"
- 上传 TestFlight 后 7 天内有效，之后需要重新上架

## 隐私

- API Key 存储在设备 Keychain 中，不会上传到任何服务器
- 聊天记录保存在本地 SwiftData 数据库中
- 语音输入使用系统原生功能，音频数据由系统处理
- 不引入第三方分析统计 SDK

## 已知限制

- 流式播报按句子分块，无法完全做到逐 token 同步
- iPhone 中继模式尚未完整实现，目前仅支持直连
- 表盘复杂功能为静态展示

## 贡献

请参考 `AGENTS.md` 了解代码贡献指南。
