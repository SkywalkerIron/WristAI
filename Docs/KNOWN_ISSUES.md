# WristAI 已知问题

## 尚未验证
- 本项目的所有代码尚未经过编译验证，可能存在编译错误。
- 所有 SwiftUI 页面和 WatchConnectivity 同步逻辑尚未在真机上验证。
- 以下功能依赖真实 Apple 环境，无法在代码中验证：
  - WatchConnectivity 激活和消息传输
  - AVSpeechSynthesizer 在手表上的表现
  - SwiftData 的 ModelContainer 初始化
  - WidgetKit 复杂功能

## 已知限制
- 流式播报按句子分块，无法完全做到与流式输出逐 token 同步。
- iPhone 中继模式（`relayPreferred`）尚未实现完整的双向流式转发，目前返回 `relayUnavailable`。
- 表盘复杂功能只提供静态展示，不包含动态数据更新。
- 导出功能使用 UIActivityViewController，依赖系统分享服务。
- 在 `SettingsView` 中 `voiceSettings` 的修改方式可能有语法问题，需要编译时验证。

## 需要后续处理
- 正式构建前需要创建真实的 App Icon（1024×1024 PNG）。
- Codemagic 配置中的签名参数（TEAM_ID、PROVISIONING_PROFILE 等）需要用户在 Codemagic 控制台填写。
- 需要测试 SwiftData 的 `@Model` 宏与 actor 隔离是否正确。
- 需要验证 SwiftUI Preview 与 Actor 隔离是否冲突。
