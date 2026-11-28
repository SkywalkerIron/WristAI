# WristAI 架构说明

## 整体架构

```
┌─────────────────────────────────────────────────────────────────┐
│                          iPhone App                             │
│  ┌──────────┐  ┌──────────┐  ┌──────────┐  ┌──────────┐        │
│  │  对话    │  │  模型    │  │  手表    │  │  设置    │        │
│  │  页面    │  │  管理    │  │  管理    │  │  页面    │        │
│  └────┬─────┘  └────┬─────┘  └────┬─────┘  └────┬─────┘        │
│       └─────────────┴─────────────┴─────────────┘               │
│                         SwiftUI                                  │
│  ┌──────────────────────────────────────────────────────────┐  │
│  │                    AppContainer (DI)                     │  │
│  │  secrets / chatStore / configStore / client / sync       │  │
│  └──────────────────────────────────────────────────────────┘  │
│                         Shared Layer                             │
│  ┌──────────┐  ┌──────────┐  ┌──────────┐  ┌──────────┐        │
│  │  API     │  │  存储    │  │  同步    │  │  语音    │        │
│  │  客户端  │  │  (SwiftData)│  │  (WatchConnectivity)│  │  系统    │        │
│  └────┬─────┘  └────┬─────┘  └────┬─────┘  └────┬─────┘        │
│       └─────────────┴─────────────┴─────────────┘               │
│                         Foundation                               │
│  ┌──────────┐  ┌──────────┐  ┌──────────┐  ┌──────────┐        │
│  │  Keychain│  │  URLSession│  │  WatchConnectivity│  │  AVFoundation│  │
│  └──────────┘  └──────────┘  └──────────┘  └──────────┘        │
└─────────────────────────────────────────────────────────────────┘
                                    ↑
                         WatchConnectivity
                                    ↓
┌─────────────────────────────────────────────────────────────────┐
│                        Apple Watch App                          │
│  ┌──────────┐  ┌──────────┐  ┌──────────┐  ┌──────────┐        │
│  │  语音    │  │  聊天    │  │  模型    │  │  历史    │        │
│  │  输入    │  │  界面    │  │  选择    │  │  记录    │        │
│  └────┬─────┘  └────┬─────┘  └────┬─────┘  └────┬─────┘        │
│       └─────────────┴─────────────┴─────────────┘               │
│                         SwiftUI                                  │
│  ┌──────────────────────────────────────────────────────────┐  │
│  │                  WatchContainer (DI)                     │  │
│  │  secrets / chatStore / configStore / client / sync       │  │
│  └──────────────────────────────────────────────────────────┘  │
│                         Shared Layer (同上)                      │
│  ┌──────────┐  ┌──────────┐  ┌──────────┐  ┌──────────┐        │
│  │  API     │  │  存储    │  │  同步    │  │  语音    │        │
│  │  客户端  │  │  (SwiftData)│  │  (WatchConnectivity)│  │  系统    │        │
│  └────┬─────┘  └────┬─────┘  └────┬─────┘  └────┬─────┘        │
│       └─────────────┴─────────────┴─────────────┘               │
│                         Foundation                               │
│  ┌──────────┐  ┌──────────┐  ┌──────────┐  ┌──────────┐        │
│  │  Keychain│  │  URLSession│  │  WatchConnectivity│  │  AVFoundation│  │
│  └──────────┘  └──────────┘  └──────────┘  └──────────┘        │
└─────────────────────────────────────────────────────────────────┘
```

## 模块说明

### Shared 公共层

| 模块 | 职责 | 技术 |
|------|------|------|
| Models | 共享数据模型（APIProvider、AIModel、ChatMessage、ChatSession、AssistantProfile、VoiceSettings、UserPreferences、SyncEnvelope） | Codable + Hashable + Sendable |
| Protocols | 协议接口（SecretStore、ChatStore、ConfigurationStore、AIChatProviding、SpeechSynthesizing、SpeechRecognizing、WatchLinking） | Protocol |
| API | OpenAI 兼容客户端、SSE 解析器 | URLSession + AsyncThrowingStream |
| Providers | Provider Adapter 接口 | Protocol |
| Storage | SwiftData 存储、Preferences、导出 | SwiftData + Actor |
| Security | Keychain 封装 | Security framework |
| Connectivity | WatchConnectivity 封装、同步协调器 | WatchConnectivity + Combine |
| Conversation | 聊天服务（上下文构建、流式回复、自动标题） | AsyncThrowingStream |
| Voice | 语音合成、播报队列、分句器 | AVFoundation |
| DesignSystem | 设计系统（颜色、字体、按钮样式、空状态、错误状态、消息气泡） | SwiftUI |

### iOS 层

| 模块 | 职责 |
|------|------|
| App | App 入口、依赖注入、根 Tab |
| Views | 对话列表 |
| Chat | 聊天界面（消息气泡、流式回复、输入栏） |
| ModelManager | 模型列表、收藏、隐藏、手动添加 |
| Providers | API 服务列表、编辑、连通性测试 |
| Assistants | AI 助手列表、编辑 |
| WatchManager | 手表连接状态、同步控制 |
| Settings | 设置（默认模型、语音、外观、数据导出、日志） |

### WatchOS 层

| 模块 | 职责 |
|------|------|
| App | 手表 App 入口、依赖注入 |
| Views | 主界面（语音按钮、模型选择、历史记录） |

### WatchWidgets 层

| 模块 | 职责 |
|------|------|
| WatchComplication | 表盘复杂功能 |
| AppIntents | 快捷操作（开始语音对话、新建对话） |

## 数据流

### 聊天流程

```
用户输入 → ChatViewModel.send()
  → ChatService.turn()
    → ContextBuilder.build() (构建上下文)
    → ChatRequest (构建请求)
    → OpenAIClient.stream() / complete()
    → SSE 解析 → ChatEvent (contentDelta / reasoningDelta)
    → ChatViewModel.handle() (更新 UI)
    → ChatService.run() (持久化到 SwiftData)
```

### 同步流程

```
iPhone: SyncCoordinator.pushConfiguration()
  → SyncEnvelope (configuration)
  → WatchLink.send() (updateApplicationContext)
  → Watch: WatchLink.didReceiveApplicationContext
  → SyncCoordinator.applyConfiguration()
  → 保存到本地 SwiftData + Keychain

iPhone: SyncCoordinator.pushChatHistory()
  → SyncEnvelope (chatHistory, 分块)
  → WatchLink.send()
  → Watch: applyChat()
  → 保存到本地 SwiftData
```

## 并发模型

- **SwiftData**: 所有数据库操作通过 `SwiftDataExecutor` actor 隔离，避免 `@MainActor` 限制
- **网络**: 使用 `AsyncThrowingStream` + `Task`，支持取消
- **UI**: 所有 ViewModel 使用 `@MainActor`，保证 UI 更新在主线程
- **存储**: 内存存储使用 `actor`，保证线程安全

## 平台差异

- **iOS**: 使用 `UIDevice.identifierForVendor` 作为设备 ID
- **watchOS**: 使用 `WKInterfaceDevice.current().identifierForVendor` 作为设备 ID
- **共享代码**: 使用 `#if os(iOS)` / `#if os(watchOS)` 条件编译处理平台差异

## 依赖关系

- **iPhone App** 依赖: Shared 层所有模块
- **Watch App** 依赖: Shared 层所有模块
- **Watch Widget** 依赖: Shared 层 (Models, Utilities, DesignSystem)
- **Tests** 依赖: Shared 层所有模块
