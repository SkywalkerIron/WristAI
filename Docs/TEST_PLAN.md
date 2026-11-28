# WristAI 测试计划

> **状态：测试尚未运行。** 本文档描述的是 `Tests/` 目录里**实际存在**的用例，以及**明确没有覆盖**的部分。
> 所有断言都只做过静态核对（对着 `Shared/` 的签名与实现读），没有任何一次 `xcodebuild test` 执行记录。
> 修改记录见 [`REPAIR_NOTES.md`](REPAIR_NOTES.md)。

## 0. 怎么跑

```bash
xcodegen generate --project . --spec project.yml

xcodebuild test -project WristAI.xcodeproj -scheme WristAI \
  -destination "platform=iOS Simulator,name=iPhone 16" \
  -parallel-testing-enabled NO
```

测试 target（`WristAITests`）是**逻辑测试**：它自己编译一份 `Shared/`，没有 `TEST_HOST`，
所以不需要先构建 App，也不会因为 App 启动失败而全部报错。

`codemagic.yaml` 的 `validate` 工作流跑的是同一条命令，并用 `-resultBundlePath` 保留 `.xcresult`。

## 1. 已实现的单元测试（99 个方法）

### API（Tests/APITests，23）

| 覆盖点 | 用例 |
|--------|------|
| Base URL 规范化（补 https、去尾斜杠、保留自定义路径） | `testNormalizesPlainDomain`、`testStripsTrailingSlash`、`testKeepsV1Path`、`testCustomPathIsPreserved` |
| 端点拼接不重复 `/v1` | `testChatEndpointDoesNotDuplicateV1`、`testChatEndpointAddsV1`、`testModelsEndpointAddsV1` |
| 非法 / 非 loopback HTTP 拒绝 | `testRejectsInvalidURL`、`testRejectsNonLoopbackHTTP`、`testAllowsLoopbackHTTP`、`testAllowsLoopbackIPHTTP` |
| `/models` 解析（`{"data":[...]}` 与裸数组） | `testFetchModelsParsesResponse`、`testFetchModelsParsesBareArray` |
| `/chat/completions` 解析（普通、`reasoning_content`、content 数组） | `testCompleteParsesResponse`、`testCompleteParsesReasoningContent`、`testCompleteParsesContentArray` |
| 错误映射（401 / 404 model_not_found / 408） | `testErrorMapping`、`testModelNotFoundError`、`testTimeoutError` |
| 连通性测试（200 与 404 降级） | `testConnectivityTest`、`testConnectivityTestHandles404` |
| 请求形态（URL、`Authorization`、`Accept`、GET） | `testFetchModelsUsesNormalizedURLAndAuthHeader` |
| 缺 API Key 时在发请求前失败 | `testMissingAPIKeyFailsBeforeHittingTransport` |

### SSE（Tests/SSETests，26）

- `SSELineDecoderTests`（8）：单行/多行、跨包拆行、中文、中文被拆到两个字节包、CRLF、`flush`、`reset`。
- `SSEParserTests`（13）：单行、多行 `data:` 拼接、`event`/`id` 字段、注释行、未知字段、
  `data: [DONE]`（先返回 `nil`，空行派发后 `isDone == true`）、`flush`、中文、BOM（剥离后**继续解析该行**，
  不再整行丢弃）、空行，以及**空行派发语义**：无数据时空行不派发、派发后 `flush()` 返回 `nil`、
  `feed(lines:)` 批量喂入。
- `SSEStreamPipelineTests`（5）：按 `OpenAIClient.stream` 的方式把**字节**逐个喂进
  `SSELineDecoder` + `SSEParser`，覆盖完整 chunk 序列 + `[DONE]`、split UTF-8 + CRLF、
  EOF 时未以空行结尾的事件、keep-alive 注释、空流。

> **`SSEParser` 的关键语义**：`feed(line: "data: …")` 永远返回 `nil`，事件只在**空行**时派发。
> 早期测试没有喂空行就直接断言事件，属于测试写错（已修）。

### 存储（Tests/StorageTests，19）

- `SwiftDataChatStoreTests`（6）：会话创建/查询、消息追加、顺序、删除会话级联、同 id 去重、乱序插入后按 `order` 排序。
- `SwiftDataConfigurationStoreTests`（5）：provider 保存/查询、删除 provider 级联模型、助手保存、
  默认助手唯一、同 modelID 跨 provider 不合并。
- `PreferencesStoreTests`（2）：跨实例持久化（`@MainActor` 测试方法内构造）、新 suite 回落到默认值。
- `SecretRedactorTests`（6）：Bearer/`sk-` 脱敏、`mask` 保留后 4 位、短 key 不泄露、敏感请求头、
  32+ 字符 token 识别、重复脱敏稳定。

### 同步（Tests/SyncTests，8）

- `SyncCodecTests`（6）：信封编解码、拒绝更高 `schemaVersion`、WatchConnectivity 字典往返、
  `ConfigurationSnapshot` 编解码、配置快照不含 `sk-` 明文、`SyncAck` 往返。
- `SyncCoordinatorTests`（2）：revision 更高的远端会话覆盖本地、同 id 消息不重复插入。
  用轮询（`waitUntil`）而不是固定 sleep，避免时序抖动。

### 对话（Tests/ConversationTests，23）

- `ContextBuilderTests`（15）：system prompt 拼装、无 system、按条数裁剪、按 token 裁剪、
  保留最近消息（`Message 20…29` + 新输入）、regenerate（`input == nil`）、过滤 streaming/空消息、
  system prompt 计数为 3、历史中的 system 消息不重复注入（调用方没给 prompt 时回落到历史里最后一条）、
  超预算时至少保留最新一条、**尾部重复输入不重复发送**（重试场景）、
  丢弃「已停止生成」占位与带 `errorText` 的失败消息。
- `ModelIdentifierTests`（4）：`providerID::modelID` 构造与解析、拒绝畸形 key。
- `TokenEstimatorTests`（4）：英文按 4 字符 1 token 向上取整、中文 1 字 1 token、中英混排、空串。

## 2. 明确**没有**覆盖的部分

| 缺口 | 原因 | 建议 |
|------|------|------|
| `OpenAIClient.stream()` 端到端 | `HTTPTransport.bytes(for:)` 返回 `URLSession.AsyncBytes`，**没有公开构造器**，`MockTransport` 造不出来 | 若要覆盖，需要把协议改成返回 `AsyncThrowingStream<UInt8, Error>`（属于 Swift 源码改动，本轮未做）；目前用 `SSEStreamPipelineTests` 覆盖解析层 |
| 流中断 / 取消 / `streamInterrupted` 分支 | 同上，需要能注入字节流 | 人工在弱网下验证 |
| 增量同步 `ChatStore.changes(since:)` | 没有用例 | 后续补：写入两条消息、按时间切分断言 |
| API Key 同步往返（`applyKeys`） | 没有用例（只测了「配置快照不含密钥」） | 后续补：`InMemorySecretStore` + `apiKeys` 信封 |
| 配置合并（`applyConfiguration` 字段级合并） | 没有用例 | 后续补：本地/远端 `updatedAt` 不同的 provider |
| `MockURLProtocol` 方案 | 早期文档提过，**没有落地**，仓库里只有 `MockTransport` | 若需要真实 `URLSession` 行为再引入 |
| `DataExporter` / `KeychainStore` / `ModelParameters.merged` | 没有用例 | 后续补 |
| `ChatService.turn` 全流程 | 需要 fake `AIChatProviding`，目前只有 `MockTransport` 这一层 | 后续补一个 `FakeChatClient` |
| 任何 SwiftUI 视图、Preview | 无法在 CI 里稳定断言 | 走真机/模拟器人工验证 |

## 3. 人工 / 真机测试清单

### iPhone

- 首次启动 → 添加 API 服务 → 获取模型列表 → 收藏模型
- 发送消息 → 流式回复 → 停止生成 → 重新生成
- 推理模型（DeepSeek-R1 等）的 `reasoning_content` 折叠显示
- 语音播报、语速/音色设置、后台中断
- 手动添加模型（`/models` 返回 404 的服务）
- 导出数据、清除全部数据（确认 Keychain 条目也被删除）

### Apple Watch

- 首次启动后能否拿到 iPhone 同步过来的 provider / 模型
- 直连模式发消息（Watch 单独联网，iPhone 不在身边）
- 系统听写输入 → 发送 → 流式回复
- 模型切换、历史列表、新建/删除对话
- `relayPreferred` 模式：当前预期是**报错 `relayUnavailable`**，不是可用功能

### WatchConnectivity

- 配对后配置同步、聊天记录分块投递（>100KB 的多条消息）
- 对端不可达时 API Key 进入内存 outbox，恢复可达后重发
- 冲突：两端同时改同一会话（revision 高者胜）
- 数据版本（`dataVersion`）不回退

## 4. 性能 / 安全（手工）

- 长对话（100+ 条）下 `ContextBuilder` 裁剪是否仍把最新一轮带上
- 流式回复时的内存增长（`pending` 缓冲上限 1MB）
- 日志中不出现 API Key（`SecretRedactor` + `InMemoryLogStore`）
- 导出的 JSON 不含密钥、不含 `Authorization` 头
