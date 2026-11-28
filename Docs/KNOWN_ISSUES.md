# WristAI 已知问题

> 最后更新：本轮静态审查（未编译、未运行）。修改记录见 [`REPAIR_NOTES.md`](REPAIR_NOTES.md)。

## 1. 尚未验证（最高优先级）

- **整个工程没有编译过**：当前环境没有 Xcode，`xcodegen` / `xcodebuild` / `swift` 都没有执行过。
  第一次在 Mac 上构建时请预期需要修编译错误，尤其是 Swift 6 严格并发相关的诊断。
- **单元测试没有运行过**：`Tests/` 下 99 个测试方法只是静态审查过，断言与 API 签名是对着
  `Shared/` 源码逐个核对的，但「能编译」和「能通过」都未经证实。
- 以下功能依赖真实 Apple 环境，只能真机验证：
  - WatchConnectivity 激活、可达性变化、`transferUserInfo` 分块投递
  - `AVSpeechSynthesizer` 在手表上的可用语音与打断行为
  - SwiftData `ModelContainer` 在 App 组内与 actor 隔离下的实际行为
  - WidgetKit 表盘复杂功能的 timeline 刷新
  - watchOS 系统听写在 `TextField` 上的实际交互

## 2. 功能缺口

- **iPhone 中继是 stub**：`WatchRelayClient`（`WatchOS/App/WristAIWatchApp.swift`）在
  `relayPreferred` 模式下直接抛 `APIError.relayUnavailable`，`sendInteractive` 也没有对端实现。
  Watch 目前只能用直连模式访问 API。
- **Watch 语音输入 = 系统听写，不是自建录音**：`WatchDictationView` 用 `TextField` 触发 watchOS
  自带听写，拿到文本后交给 `ChatService.turn(...)`。没有 `AVAudioEngine` / `SFSpeechRecognizer`
  录音链路，`SpeechRecognizing` 协议目前没有任何实现类（属于预留接口）。
- **表盘复杂功能是静态展示**：`WatchComplication` 只提供固定内容，不读取会话/模型状态。
- **`sendOnDictationComplete` / `confirmBeforeSend` 未接线**：两个偏好字段存在于
  `UserPreferences` 并在设置里可改，但没有任何代码读取它们。
- **流式播报按句子分块**（`SpeechChunker`），无法与 token 流严格同步；长回复的首句会有延迟。

## 3. 测试覆盖缺口

- **`OpenAIClient.stream(request:)` 没有单元测试**：`HTTPTransport.bytes(for:)` 返回
  `URLSession.AsyncBytes`，它没有公开构造器，`MockTransport` 无法伪造，因此流式请求的
  组装/取消/中断分支只能靠人工验证。
  当前替代方案是 `Tests/SSETests/SSEStreamPipelineTests.swift`：把「字节 → 行 → 事件」这段
  真正的解析逻辑按客户端同样的方式喂进去（分包、CRLF、split UTF-8、`[DONE]`、EOF flush）。
- **未覆盖**：增量同步（`ChatStore.changes(since:)` 有实现无测试）、API Key 同步往返、
  `DataExporter` 导出内容、`KeychainStore` 真实 Keychain 行为、`ModelParameters` 合并覆盖、
  `ChatService` 的完整 turn 流程、任何 SwiftUI 视图。
- `MockURLProtocol` 方案没有落地：`Docs/TEST_PLAN.md` 早期版本描述过，实际只有 `MockTransport`。

## 4. 工程 / 构建配置

- `project.yml` 是唯一配置源；`xcodegen generate` 会覆写四个 `Info.plist`。只改 plist 不改
  `project.yml` 会在下次 generate 时丢失。
- `SWIFT_DEFAULT_ACTOR_ISOLATION: nonisolated` 是 Xcode 26（Swift 6.2）才认识的设置；
  `codemagic.yaml` 固定 Xcode 16.4 时它会被忽略（Swift 6.0 默认就是 nonisolated，行为一致）。
- Watch App 与 Widget 扩展都设了 `SKIP_INSTALL=YES`，这是「作为内嵌内容随 iOS App 分发」的正确取值；
  代价是**不能单独归档出一个可分发的 Watch 包**，`watch-build` 工作流只做编译验证。
- XcodeGen 是否把 watchOS app 放进 `Watch/` 子目录（Embed Watch Content）需要在 Mac 上
  `xcodegen generate` 后检查 Build Phases，这一点无法在此环境确认。
- Codemagic 的签名（证书、描述文件、`ios_signing`）尚未配置，`release` 工作流目前只会在
  「检查签名变量」处失败并给出提示。
- App Icon 是脚本生成的占位 PNG（含 1024 图），上架前需要替换为真实设计稿。
- 两个 App 的 `Info.plist` 都声明了 `NSMicrophoneUsageDescription` /
  `NSSpeechRecognitionUsageDescription`，但当前**没有任何录音或语音识别代码**
  （Watch 用的是系统键盘听写，权限归系统键盘，不需要 App 申请）。上架前应删掉这两个键，
  或等自建语音输入落地后再保留，避免 App Review 追问「为什么申请麦克风」。

## 5. 已澄清的误诊（不要再当成 bug）

- `SettingsView` 里 `prefs.voiceSettings.language = newValue` 这类写法是**合法**的：
  它位于 `PreferencesStore.update { prefs in ... }` 的 `inout` 闭包内，不是对 `let` 常量赋值。
- `ContextBuilder` 的 system prompt 计数：`testPreservesSystemPrompt` 期望 3 条消息
  （system + 1 条历史 + 新输入）是正确的。
- `SSEParser` 只在**空行**派发事件，`feed(line: "data: ...")` 返回 `nil` 是符合 WHATWG 规范的行为，
  不是 bug。
