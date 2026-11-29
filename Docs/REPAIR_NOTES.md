# 本轮修复记录（静态审查，无编译）

> 此文档保留上一轮的静态审查记录。当前验证状态见 [开发报告](DEVELOPMENT_REPORT.md)。

> 环境限制：本机是 Linux，没有 Xcode / Swift 工具链，`xcodegen`、`xcodebuild`、`plutil`、`swift` 都**没有执行过**。
> 下面所有「已修」都指代码/配置/文档层面的修改，**不代表已验证可编译或测试通过**。

## 1. 测试（Tests/）

| 文件 | 问题 | 处理 |
|------|------|------|
| `Tests/ConversationTests/ContextBuilderTests.swift` | `testPreservesRecentMessages` 断言 `messages[9] == "Message 28"`，实际保留 20…29，最后一条是 29 | 改成 `"Message 29"`，并补 `messages[0] == "Message 20"` |
| 同上 | 所有 `ChatMessage` 都用默认 `order`（= 当前时间），排序靠 `Date` 分辨率与 uuid 兜底，理论上可抖动 | 每个用例显式传 `order:` |
| 同上 | 缺少「历史里存了 system 消息」「超预算时至少留一条」的用例 | 新增 `testIgnoresSystemMessagesStoredInHistory`、`testKeepsAtLeastOneHistoryMessageWhenOverBudget` |
| `Tests/StorageTests/StorageTests.swift` | `private var container/store: Any?` + `guard let store = store as? SwiftDataChatStore else { return }`：类型擦除后一旦转型失败测试**静默通过** | 改为 `private var store: SwiftDataChatStore!`，`setUp` 直接抛错，删掉 5 处 `as?` 守卫 |
| 同上 | `PreferencesStore` 是 `@MainActor`，用例在 `MainActor.run` 闭包里构造，`UserDefaults` 需要 `Sendable` 才能跨进去 | 用例方法标 `@MainActor` 并 `async`，直接构造，不再依赖 `MainActor.run` |
| 同上 | `SecretRedactor` 用例的假密钥只是随便写的字符串，`mask` 的 `hasSuffix("f456")` 与 `sk-` 正则是否匹配没有互相印证 | 统一成 `fakeKey = "sk-abc123def456"`（`sk-` + 12 字符，能命中正则），断言改成「不含明文 + 含掩码 + 长度 12」，另加短 key 与幂等性用例 |
| 同上 | 缺少消息排序用例 | 新增 `testFetchMessagesAreOrderedByOrder`（乱序插入后按 `order` 排序） |
| `Tests/TestSupport/MockTransport.swift` | `dataResponse!` / `bytesResponse!` 强制解包，缺桩时崩在测试进程里，报错信息不可读 | 改为抛出 `MockTransport.Failure.noStubbedResponse`；`bytes(for:)` 明确抛 `streamingNotStubbable` 并写清原因 |
| 同上 | 无法断言请求形态 | 新增 `recordedRequests`，记录经过 transport 的每个 `URLRequest` |
| `Tests/APITests/OpenAIClientTests.swift` | 没有任何用例检查最终 URL / `Authorization` / `Accept` | 新增 `testFetchModelsUsesNormalizedURLAndAuthHeader`、`testMissingAPIKeyFailsBeforeHittingTransport` |
| `Tests/SyncTests/SyncTests.swift` | `messages??.count`：`try?` 作用在返回 `[ChatMessage]`（非可选）的函数上只产生一层可选，`??.` 编译不过 | 改为 `(try? …) ?? []` 再取 `.count` |
| 同上 | 用固定 `Task.sleep(100ms)` 等 detached `Task` 生效，CI 上易抖动 | 换成 `waitUntil(timeout:)` 轮询（20ms 一次，2s 超时） |
| 同上 | `_ = coordinator` 掩盖「变量其实在用」 | 删除 |
| `Tests/SSETests/SSEParserTests.swift` | 缺少空行派发语义、`feed(lines:)` 的用例 | 新增 3 个用例 |
| `Tests/SSETests/SSEStreamPipelineTests.swift` | `stream()` 零覆盖，且 `URLSession.AsyncBytes` 无法构造 | **新增文件**：按 `OpenAIClient.stream` 的方式把字节逐个喂进 `SSELineDecoder`+`SSEParser`，覆盖 chunk 序列 + `[DONE]`、split UTF-8 + CRLF、EOF 未以空行结尾、keep-alive、空流 |

测试方法总数：99（静态统计，未执行）。

审查过程中 `Shared/` 仍在被其他改动修改，以下断言是**对着当时的实现**重新核对过的：

- `ContextBuilder` 新增了「尾部重复输入不重复发送」「调用方无 prompt 时回落到历史里最后一条 system」
  「丢弃 `ChatPlaceholder.stopped` 与带 `errorText` 的消息」「单条超预算时裁剪而非丢弃」，
  因此 `testPreservesSystemPrompt` 改用不重复的 input，并新增 4 个用例覆盖这些行为。
- `SSEParser` 改为「剥离 BOM 后继续解析该行」，原来的 `testParsesBOM` 断言（整行丢弃）已不成立，
  改名为 `testStripsBOMInsteadOfDroppingTheLine`。
- `OpenAIClient` 改为经 `fetchData(attempts:)` 重试，`complete` 明确 `attempts: 1`（不重试），
  错误映射路径未变，原有 401/404/408 用例仍然成立。

## 2. 工程配置（project.yml / Info.plist / entitlements）

| 位置 | 问题 | 处理 |
|------|------|------|
| `project.yml` | iOS target 同时声明 `sources: iOS` 和 `resources: iOS/Resources`，资源会被加两次（`multiple commands produce` 风险）；Watch 同理 | 删除两个 `resources:` 段（`sources` 已包含） |
| `project.yml` | iOS App 直接 `embed` 了 watchOS 的 Widget 扩展，扩展应只嵌在 Watch App 里 | 从 `WristAI` 的 dependencies 移除 `WristAIWatchComplication` |
| `project.yml` | `ENABLE_TESTING` 不是真实 build setting | 改为 Debug 配置下的 `ENABLE_TESTABILITY` |
| `project.yml` | Watch App 缺 `WKApplication`，`WKWatchOnly: false` 对伴侣 App 无意义 | 加 `WKApplication: true`，去掉 `WKWatchOnly` |
| `project.yml` | Watch 的 Info.plist 没有 ATS 键，但 Watch 会直连用户填的 Base URL（含 loopback http） | 两个 App 都加 `NSAppTransportSecurity.NSAllowsLocalNetworking` |
| `project.yml` | scheme 的 `build.targets` 列了 Watch/Widget，导致 `xcodebuild test -destination iOS Simulator` 顺带构建 watchOS target | 只列 `WristAI`（Watch 是它的 target dependency，会自动构建） |
| `project.yml` | `test.targets: WristAITests` 是标量，XcodeGen 期望数组 | 改为列表，并加 `gatherCoverageData: true` |
| `project.yml` | 缺方向键、加密声明；Watch/Widget 未设 `SKIP_INSTALL` | 加 `UISupportedInterfaceOrientations(~ipad)`、`ITSAppUsesNonExemptEncryption: false`、`SKIP_INSTALL: YES`（内嵌 target） |
| 四个 `Info.plist` | 缺 `CFBundlePackageType`/`CFBundleExecutable`/`CFBundleName`/`CFBundleInfoDictionaryVersion`，被当作静态文件用时不是合法 bundle | 按产品类型补齐（APPL / XPC! / BNDL） |
| `WatchOS/Info.plist` + `project.yml` | Watch App 用 `wristai://` 深链（表盘 `widgetURL` + `WatchHomeView.onOpenURL`），但 URL scheme 只写在 plist 里，`xcodegen generate` 会把它冲掉 | 把 `CFBundleURLTypes` 同步进 `project.yml` 的 watch `info.properties` |
| `iOS/WristAI.entitlements` | 空字典 | 保持为空（当前没有需要声明的 capability），已确认不会阻碍签名 |

## 3. CI（codemagic.yaml / exportOptions.plist）

| 问题 | 处理 |
|------|------|
| 未固定 Xcode 版本，`iPhone 16` 在旧镜像上不存在 | 三个工作流都写 `environment.xcode: 16.4`，测试前打印 `simctl list` 便于定位 |
| `sed -i '' "s/CURRENT_PROJECT_VERSION: \"1\"/…/"` 引号/转义脆弱，匹配不到时静默沿用 1 | 换成 `python3` 正则替换，命中 0 处直接 `exit 1` |
| `sed "s/\$TEAM_ID/$TEAM_ID/" exportOptions.plist` 依赖 `$` 转义，`TEAM_ID` 为空时写出空 teamID | 改用 `/usr/libexec/PlistBuddy -c "Set :teamID …"` 写副本 |
| archive 没有 `-allowProvisioningUpdates`，自动签名在 CI 上拿不到描述文件 | 已加 |
| `validate` 用 `generic/platform=iOS` 构建，未签名时会因缺 Team 失败 | 改模拟器 destination + `CODE_SIGNING_ALLOWED=NO` |
| `watch-archive` 声称能单独归档 Watch App，但 Watch 是内嵌内容（`SKIP_INSTALL=YES`） | 改名 `watch-build`，只做编译验证，并说明不能单独分发 |
| artifacts 里 `build/*.app.dSYM.zip` 永远不存在 | 改为 `build/WristAI.xcarchive/dSYMs` |
| 签名变量缺失时报错含糊 | 加「检查签名变量」步骤，`TEAM_ID` 为空立即失败并指向 SIGNING_GUIDE |
| 没有证书导入 / App Store Connect 集成步骤 | `ios_signing` 与 `publishing.app_store_connect` 以**注释形式**给出，并标注「待填」 |
| `exportOptions.plist` 缺 `destination`、`manageAppVersionAndBuildNumber`；`compileBitcode` 已废弃 | 补前两者，删 `compileBitcode` |

## 4. 文档

- `README.md`：TestFlight 有效期 7 天 → **90 天**；删掉指向不存在的 `AGENTS.md`；重写「已知限制」；
  补齐「未编译验证」声明、Codemagic 工作流表、`xcodegen` 会覆写 Info.plist 的提醒。
- `Docs/SIGNING_GUIDE.md`：TestFlight 90 天；Codemagic 变量表改为「`TEAM_ID` 必需 + ASC 可选」，
  说明 `PROVISIONING_PROFILE`/`CERTIFICATE_PASSWORD` 已不读取；修正 `security find-identity`
  的错误参数；说明 Watch App 不能单独归档。
- `Docs/TEST_PLAN.md`：重写为「实际存在的 99 个用例 + 明确未覆盖项」，删掉未落地的
  `MockURLProtocol` 声称，补 `SSEParser` 空行派发语义与 `SSEStreamPipelineTests` 的说明。
- `Docs/KNOWN_ISSUES.md`：删除 `voiceSettings` 语法误诊；写清 Watch 语音=系统听写、
  中继仍是 stub、表盘静态、`stream()` 无单测、两个偏好字段未接线。
- `Docs/BUILD_GUIDE.md`：工作流列表/变量表与 `codemagic.yaml` 对齐，补 Xcode 16.4 与
  `SWIFT_DEFAULT_ACTOR_ISOLATION` 的说明。

## 5. 仍未完成 / 需要在 Mac 上确认

1. **编译**：Swift 6 严格并发下的诊断未知，尤其 `@MainActor` 测试方法、`InMemoryChatStore` 的
   actor 调用、`SyncCoordinator` 的 `@MainActor` 初始化。
2. **跑测试**：99 个用例一次都没跑过；断言是对着实现读出来的。
3. **XcodeGen 行为**：
   - watchOS app 是否被放进 `Watch/` 子目录（Embed Watch Content）；
   - `info.path` 生成是否会覆写现有 plist 的键顺序（会，属预期）；
   - `sources` 是否会正确排除各 target 的 `Info.plist`。
4. **签名链路**：`ios_signing` / `-allowProvisioningUpdates` / `PlistBuddy` 导出需要真实证书才能验证。
5. **WatchConnectivity**：`transferUserInfo` 分块、outbox 重发、`sendInteractive` 的 ack 往返都需要两台真机。
6. **流式测试**：要真正覆盖 `stream()`，需要把 `HTTPTransport.bytes(for:)` 的返回类型改成
   `AsyncThrowingStream<UInt8, Error>`（Swift 源码改动，本轮按要求未动）。

## 6. 复现步骤（在有 Xcode 的机器上）

```bash
brew install xcodegen
xcodegen generate --project . --spec project.yml
xcodebuild -list -project WristAI.xcodeproj
xcodebuild test -project WristAI.xcodeproj -scheme WristAI \
  -destination "platform=iOS Simulator,name=iPhone 16" -parallel-testing-enabled NO
xcodebuild build -project WristAI.xcodeproj -scheme WristAI \
  -destination "generic/platform=iOS Simulator" CODE_SIGNING_ALLOWED=NO
xcodebuild build -project WristAI.xcodeproj -scheme WristAIWatch \
  -destination "generic/platform=watchOS Simulator" CODE_SIGNING_ALLOWED=NO
```
