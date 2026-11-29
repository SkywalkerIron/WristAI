# WristAI 开发报告

开发和构建使用 GitHub 的 `origin/master`。

## v2.1 定向修复

- **API Key 可选。** 保存、测试连接、拉取模型和聊天都允许无鉴权。发送无鉴权请求时省略 `Authorization`。同一 origin 编辑时留空保留原 Key，点「清除 Key」并保存后移除；域名、协议或端口发生变更时按无鉴权处理，除非输入新 Key。无 Key 的 401 和 403 会引导填写 Key，有 Key 的 401 提示凭证无效。两端同步配置时仅通过实时消息传输非空 Key，清除状态随配置同步。
- **局域网 HTTP。** 两个工程的 iPhone 和 Watch target 都声明本地网络用途及 `NSAllowsLocalNetworking`。字面 IP 地址使用限定网段的 ATS 例外。应用只允许本地名称、私有 IPv4、loopback 和 link-local 使用明文 HTTP，公网地址要求 HTTPS，系统 TLS 校验照常。连接局域网失败时会显示本地网络设置路径。 [Apple ATS 文档](https://developer.apple.com/documentation/bundleresources/information-property-list/nsapptransportsecurity/nsallowslocalnetworking) · [IP 网段例外](https://developer.apple.com/documentation/bundleresources/information-property-list/nsapptransportsecurity/nsexceptiondomains)
- **语音与文字独立。** iPhone 用 Speech 框架识别并更新可编辑草稿，优先在设备上识别，设备或语言不支持时可由 Apple 在线识别。停止、离开对话、后台和音频中断都会释放麦克风。Apple Watch 使用系统输入，首页主按钮随默认方式切换，对话页保留两个入口。新配置默认启用语音入口，听写完成后先编辑。旧配置保留已保存的发送偏好。直接发送与发送前确认独立于自动朗读。 [Apple 设备端语音识别文档](https://developer.apple.com/documentation/speech/sfspeechrecognitionrequest/requiresondevicerecognition)

### 真机待验证

iPhone 首次本地网络、麦克风和语音识别权限，设备端识别与 Apple 在线回退，音频中断和后台清理。配对 Watch 的局域网直连和路由，系统听写与键盘选择，实际 WatchConnectivity 和侧载安装也需要真机验证。 [已知限制](KNOWN_ISSUES.md)

### v2.1 云端构建记录

| Build ID | 工作流 | Commit | 结果 |
| --- | --- | --- | --- |
| `6b0b9f479491bc104972fa8d` | `validate` #19 | `496e43a` | iOS、watchOS 编译通过；121 个单元测试，0 失败 |
| `6b0ba04c9491bc104972fab3` | `ipa-sideload` #4 | `496e43a` | 免签名 IPA 归档成功 |

IPA：`WristAI-v2.1-unsigned.ipa`，2,549,469 字节，SHA-256 `468e9fabed82966d628f75267ac7abb27b7578e00602e6b8caf4bcaedfba173e`。包内 `Payload/WristAI.app/Watch/WristAIWatch.app` 存在，iPhone / Watch bundle id 分别为 `com.skywalkeriron.wristai` / `com.skywalkeriron.wristai.watch`，最低系统版本 18.0 / 11.0。

## v2 历史记录

## 旧版不能完成首次提问的证据

| 旧版路径 | 代码结论与修复 |
| --- | --- |
| 手表无本地配置 | `e7dfed7` 中的 `WatchHomeView.swift` 只在本机读取模型。模型为空时只能等待同步。现在手表可新增和编辑服务、录入凭证、测试连接和保存手填模型，由本机 URLSession 发出请求。 |
| iPhone 首启空白 | 旧 `ConversationListView` 直接提示新建空会话。现在无可用模型时进入新手表单，测试 `/models` 或手填 ID，保存后打开新会话。 |
| 听写及无流式显示 | 旧 `WatchDictationView.send()` 消费完整个流后才退出输入面板，另一条文本发送分支也只处理完成后的历史。现在 `TextFieldLink` 获取用户确认的系统转写，回复页逐事件更新，语音和文字调用同一个对话服务。 |
| SwiftData 降级 | 两个容器原来把失败写日志，UI 继续显示正常。现在显示持久化警告，临时存储可供本次使用，接收端不会确认未落盘的配置。 |
| Keychain | 原来将 OSStatus 作为普通错误上抛。现在可区分 `-34018` 和设备锁定，错误包含重签或解锁操作。配置只有在 Keychain 操作成功后保存，失败时回滚凭证。 |
| WatchConnectivity | 旧 `WatchLink.send` 一提交消息或 application context 就记录同步成功。新实现等待接收端保存配置和凭证后逐项确认，后台投递与已确认状态分开显示。 |
| 朗读 | `SpeechQueue` 用带前缀的临时 ID 管理队列，却把不带前缀的请求 ID 传给合成器。完成回调无法匹配，已修正并加回归测试。 |
| SideStore 装表 | 源码与已知旧 IPA 证明 Watch bundle 已嵌入。SideStore 的官方文档只涵盖手机签名、安装和刷新。缺少 Watch 真机安装记录时，不能将已嵌入或手机已启动推断为手表已安装。参照 [签名指南](SIGNING_GUIDE.md)。 |

缺少旧版设备诊断日志，所以无法确定用户设备上 Keychain、SwiftData 或侧载安装中的哪一项实际发生过。上表区分了源码可见的缺陷和需要设备复现的条件。

## 实现与技术决策

| 模块 | 已实现源码 |
| --- | --- |
| `Shared/API` 与 `Conversation` | OpenAI 兼容模型列表、流式和非流式 Chat Completions、SSE 分包、中文增量、推理分离、会话上下文、错误与取消。可选参数只在设置后发出。用户决定是否重试聊天 POST。 |
| `Shared/Storage` 与 `Security` | SwiftData 沙盒持久化，Keychain 存凭证，服务与初始模型在同一数据库操作保存，提供临时存储警告、数据导出和清理。旧 HTTP 配置需改用 HTTPS，两个 spec 恢复系统 ATS。 |
| `Shared/Connectivity` | 版本与时间戳、接收去重、实时凭证、配置回执、已完成会话的增量、会话删除记录。手表未安装或暂不可达时，iPhone 聊天和手表已有本地配置可独立工作。 |
| `iOS/` | 首启三步引导，多服务与手填模型，模型搜索、收藏、隐藏、重命名、排序和参数覆盖。聊天支持文字及键盘听写、多轮、会话搜索与重命名、按会话选择助手、Markdown、重试及朗读。 |
| `WatchOS/` | 语音按钮是首页主入口。系统输入使用 watchOS 的 `TextFieldLink`，文字编辑面板为第二入口。确认和直接发送开关已接线。回复页支持停止、重试、推理折叠、朗读、历史及返回阅读。 |
| `WatchWidgets/`、`WatchOS/App` | WidgetKit 表盘和智能叠放用深链接打开语音提问。Watch App Intents 打开语音输入或新建聊天。侧载工程省略 Widget 以减少签名目标。 |
| `Tests/`、XcodeGen、Codemagic | 模拟器测试覆盖 API、SSE、存储、同步、上下文和语音队列。完整工程和两目标侧载工程共享相同 App 源码。 |

### 仍有边界的功能

- iPhone 中继已移除。手表仅使用直连，设备生命周期和第三方 API 可达性由真机验证。
- Widget 显示明确的语音动作。它不读取模型或会话，也不在扩展中触发听写。
- 对端可以恢复仍存在于其存储中的服务或单条消息。本机服务与单条消息删除的跨设备删除记录尚未实现。
- Anthropic、Gemini、Responses API、MCP 工具、额外后端同步、连续收音、云端 STT/TTS 属于后续范围。
- 本次包未在真机上运行。真机验证覆盖系统听写、音频路由、签名过期与续签、Keychain、旧版数据迁移、WatchConnectivity、Widget 和 App Intents。见 [测试计划](TEST_PLAN.md)。

## 审查与云端记录

静态审查覆盖两端 UI 到对话服务的接线、Keychain 数据流、SwiftData 降级、签名设置、同步冲突和目标归属。Linux 上 `git diff --check` 及 `scripts/check_signing.py` 的 127 项全部通过。Codemagic MCP 的工作流校验通过，识别 5 个工作流。

| Build ID | 工作流 | Commit | Codemagic 结果 | 通过测试 |
| --- | --- | --- | --- | --- |
| `6b0b910a9491bc104972f796` | `validate` #10 | `8dcb761` | iOS、watchOS 编译与 XCTest 通过 | 98 |
| `6b0b91f89491bc104972f7c4` | `validate` #11 | `3d8727f` | Watch App Intents 元数据失败，应用名称插值修复 | 单元测试结果未作为验收 |
| `6b0b934b9491bc104972f80f` | `validate` #12 | `97868db` | 工程检查缺少 PyYAML，已在 CI 的 venv 安装 | 未运行 |
| `6b0b942d9491bc104972f846` | `validate` #13 | `ac252b6` | iOS、watchOS 编译成功，朗读队列未推进的断言失败 | 107 / 108 |
| `6b0b95579491bc104972f88d` | `validate` #14 | `e8c2de3` | iOS、watchOS、Widget 编译和测试通过，生成测试摘要 | 109 / 109 |
| `6b0b960e9491bc104972f8b5` | `ipa-sideload` #3 | `e8c2de3` | 免签名归档与嵌套校验通过 | 工作流不运行 XCTest |
| `6b0b96ca9491bc104972f8d6` | `validate` #15 | `8e298a3` | iOS、watchOS、Widget 编译通过。新增的 SwiftData 磁盘重开测试通过 | 110 / 110 |

连接 Codemagic MCP 的预设启动环境最初收到 HTTP 401。改为使用工作区中现有凭证启动同一 MCP 的 stdio 入口后成功，工具授权只覆盖 `master` 的 `validate` 和 `ipa-sideload`，并且同一时间只运行一个构建。#14 的 XCTest 摘要记录 `passedTests: 109`、`failedTests: 0`。

## 下载与包内核对

免签名 IPA 已从 Codemagic MCP 下载到 `/home/skywalkeriron/Downloads/WristAI-v2-unsigned.ipa`，大小为 2,471,018 字节。重新读取了归档，确认两个可执行文件、iPhone 的 `com.skywalkeriron.wristai`（最低 iOS 18.0）、Watch 的 `com.skywalkeriron.wristai.watch`（最低 watchOS 11.0）以及双向 Bundle ID 引用。手表位于 `Payload/WristAI.app/Watch/WristAIWatch.app`。包内查验的 Widget、签名资源和嵌入描述文件数量均为 0。

SHA-256 为 `d17ed4566847142eee4a031bbec6035d87c78d4f4bd03c7c995be4203052affe`。MCP 下载回执、本机副本和 ZIP 校验一致。

## Git 与后续构建

用于侧载验证的产品代码位于 `e8c2de3`。随后的提交仅增加测试并更新报告。记录 #15 结果的提交只修改文档，本次 IPA 对应的产品源码和工程设置一致。与提交对应的验证见 Codemagic 的 `master` 构建历史。 [WristAI 构建历史](https://codemagic.io/app/6b0ac233c35baddb623ee7f3/builds)

## 后续构建和签名

首次构建从 `validate` 开始，核对工作流日志中的 commit 和测试摘要，再用 `ipa-sideload` 归档同一 commit。两个工作流均不需代码签名变量。正式签名另需 `TEAM_ID`、三目标证书和描述文件。可选 TestFlight 参数与双端安装、7 天续签步骤见 [签名指南](SIGNING_GUIDE.md)。本任务没有触发 `release`、签名或发布。
