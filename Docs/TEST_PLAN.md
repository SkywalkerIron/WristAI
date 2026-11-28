# WristAI 测试计划

## 单元测试

### API 测试 (Tests/APITests)

- Base URL 规范化
- API 路径拼接
- 模型列表解析
- Chat Completions 响应解析
- SSE 正常数据流
- SSE 数据分包
- SSE 中文字符处理
- SSE 异常 JSON
- SSE 流中断
- API 错误映射

### SSE 测试 (Tests/SSETests)

- 单行数据流
- 多行数据流
- 空行处理
- 注释行处理
- `data: [DONE]` 处理
- 多字节 UTF-8 字符处理
- 分包处理
- 流中断处理

### 存储测试 (Tests/StorageTests)

- 聊天记录持久化
- 模型持久化
- 助手持久化
- 服务持久化
- 删除操作
- 更新操作
- 冲突处理

### 同步测试 (Tests/SyncTests)

- 同步数据编码和解码
- 同步数据冲突
- 重复消息去重
- 增量同步
- 完整同步
- API Key 同步

### 对话测试 (Tests/ConversationTests)

- 多轮对话上下文构建
- 消息顺序
- 模型唯一标识
- 模型参数覆盖
- 上下文窗口限制
- 推理内容分离

## 真机测试

### iPhone 测试

- 首次启动，添加 API 服务
- 获取模型列表
- 创建对话
- 发送消息
- 接收流式回复
- 语音播报
- 停止生成
- 重新生成
- 删除消息
- 会话搜索
- 模型切换
- 导出数据
- 清除数据

### Apple Watch 测试

- 首次启动，同步配置
- 模型切换
- 语音输入
- 发送消息
- 接收流式回复
- 语音播报
- 停止生成
- 历史记录
- 新建对话
- 删除对话

### WatchConnectivity 测试

- iPhone 和 Watch 配对
- 配置同步
- 聊天记录同步
- API Key 同步
- 离线同步队列
- 数据版本控制
- 冲突处理

## 网络测试

### MockTransport

使用 MockTransport 模拟网络请求，不依赖真实 API：

```swift
class MockTransport: HTTPTransport {
    var dataResponse: (Data, HTTPURLResponse)?
    var bytesResponse: URLSession.AsyncBytes?
    var error: Error?

    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        if let error { throw error }
        return dataResponse!
    }

    func bytes(for request: URLRequest) async throws -> URLSession.AsyncBytes {
        if let error { throw error }
        return bytesResponse!
    }
}
```

### URLProtocol

使用 URLProtocol 拦截网络请求：

```swift
class MockURLProtocol: URLProtocol {
    static var responses: [String: (Data, HTTPURLResponse)] = [:]

    override class func canInit(with request: URLRequest) -> Bool {
        return true
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest {
        return request
    }

    override func startLoading() {
        let key = request.url!.absoluteString
        if let (data, response) = MockURLProtocol.responses[key] {
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
        } else {
            client?.urlProtocol(self, didFailWithError: NSError(domain: "MockURLProtocol", code: 404))
        }
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
```

## 性能测试

- 流式回复的内存占用
- 语音播报的 CPU 占用
- SwiftData 的查询性能
- WatchConnectivity 的传输性能

## 安全测试

- API Key 不存储在 UserDefaults 中
- API Key 不出现在日志中
- 日志自动脱敏
- 数据导出不包含 API Key
- 清除数据同时删除 Keychain 条目
