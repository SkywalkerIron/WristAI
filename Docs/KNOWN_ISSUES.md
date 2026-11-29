# WristAI 已知限制

## 需要设备确认

- 云端 `validate` 使用 iOS 和 watchOS 模拟器编译，单元测试使用 iPhone 模拟器。签名成品的启动、手表听写的输入选项、手表扬声器及蓝牙音频路由、真实 WatchConnectivity 投递、表盘和快捷指令都需真机验证。
- SideStore 官方的安装和刷新流程覆盖 iPhone。内嵌手表是否能安装取决于侧载工具是否支持配对 Watch 的签名、描述文件和安装通道。若在手表找不到 WristAI，按 [签名与安装指南](SIGNING_GUIDE.md) 用 Xcode 安装。免费描述文件每 7 天续签。
- iPhone 上需验证首次麦克风和语音识别授权、设备端识别与 Apple 在线回退、音频中断及退到后台时的麦克风释放。
- 手表语音入口调用 watchOS 系统输入。从系统面板选择麦克风，可用方式取决于设备与语言。从快捷指令或表盘进入时，若 WatchKit 的可见控制器暂不可用，文字编辑器中的问题栏仍可打开系统输入。语音和文字入口、直接发送及编辑确认流程需用配对手表验证。
- iPhone 连接局域网服务时，需要在「设置 → 隐私与安全性 → 本地网络」允许 WristAI。Apple 的本地网络授权机制适用于 iPhone。手表使用自己的网络，局域网路由以及 HTTP 字面 IP 和 `.local` 主机名的连接行为仍需真机验证。两端的 `localhost` 都指向当前设备，连接同网 Mac 或 PC 上的 Ollama、LM Studio 等服务时，使用该电脑的局域网地址。 [Apple 本地网络权限说明](https://developer.apple.com/documentation/technotes/tn3179-understanding-local-network-privacy)
- API Key 可留空。公网服务使用 HTTPS。局域网 HTTP 的 ATS 设置包含 `NSAllowsLocalNetworking` 和限定 IP 网段的例外，保留系统 TLS 校验。服务没有 `/models` 时可手填模型 ID，再用聊天请求确认服务和模型。

## 同步范围

- 手表管理页只有在接收端实际保存并回应后才显示「上次确认」。对端不可达时后台可以投递配置，Key 等到对端可达时从 Keychain 重新读取并发送。
- 整个会话的删除支持同步删除记录。单条消息删除和服务删除为本地操作，对端已有的副本可能在后续全量同步重新出现。清空本机数据后历史同步保持关闭，需要两端分别清空各自数据。
- 超出 WatchConnectivity 容量时会提示同步错误。此时可在手表手动录入模型 ID。
- 未实现 iPhone 中继。手表请求使用自己的网络和服务配置。
- 表盘和智能叠放提供语音快捷入口，免签名侧载包省略 Widget。用户需要在系统界面完成听写。
- 支持 OpenAI Compatible Chat Completions。`ProviderAdapter` 为适配接口。Anthropic、Gemini、Responses API、自建同步服务器、应用自建云端语音服务和连续监听未实现。
