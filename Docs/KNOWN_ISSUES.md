# WristAI 已知限制

## 需要设备确认

- 云端 `validate` 使用 iOS 和 watchOS 模拟器编译，单元测试使用 iPhone 模拟器。签名成品的启动、手表听写的输入选项、手表扬声器及蓝牙音频路由、真实 WatchConnectivity 投递、表盘和快捷指令都需真机验证。
- SideStore 官方的安装和刷新流程覆盖 iPhone。内嵌手表是否能安装取决于侧载工具是否支持配对 Watch 的签名、描述文件和安装通道。若在手表找不到 WristAI，按 [签名与安装指南](SIGNING_GUIDE.md) 用 Xcode 安装。免费描述文件每 7 天续签。
- 手表大按钮使用 SwiftUI 的 `TextFieldLink` 请求 watchOS 系统输入。从系统显示的输入方式选麦克风，系统决定是否支持当前设备和语言的听写。从快捷指令或表盘进入时，若 WatchKit 的可见控制器暂不可用，会显示可打开系统输入的面板。
- 第一次配置使用 OpenAI 兼容 HTTPS 服务。旧版保存的 HTTP、带账号密码或查询参数的端点必须改成 HTTPS Base URL。服务没有 `/models` 时可以手填模型 ID，最终以首次聊天请求确认模型和凭证。

## 同步范围

- 手表管理页只有在接收端实际保存并回应后才显示「上次确认」。对端不可达时后台可以投递配置，Key 等到对端可达时从 Keychain 重新读取并发送。
- 整个会话的删除支持同步删除记录。单条消息删除和服务删除为本地操作，对端已有的副本可能在后续全量同步重新出现。清空本机数据后历史同步保持关闭，需要两端分别清空各自数据。
- 超出 WatchConnectivity 容量时会提示同步错误。此时可在手表手动录入模型 ID。
- 未实现 iPhone 中继。手表请求使用自己的网络和服务配置。
- 表盘和智能叠放提供语音快捷入口，免签名侧载包省略 Widget。用户需要在系统界面完成听写。
- 支持 OpenAI Compatible Chat Completions。`ProviderAdapter` 为适配接口。Anthropic、Gemini、Responses API、自建同步服务器、云端 STT/TTS 和连续监听未实现。
