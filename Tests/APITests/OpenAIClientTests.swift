import Foundation
import XCTest

final class OpenAIClientTests: XCTestCase {
    func testFetchModelsParsesResponse() async throws {
        let json = """
        {
            "object": "list",
            "data": [
                {"id": "gpt-4o-mini", "owned_by": "openai"},
                {"id": "gpt-4o", "owned_by": "openai"}
            ]
        }
        """.data(using: .utf8)!
        let response = HTTPURLResponse(url: URL(string: "https://example.com/v1/models")!, statusCode: 200, httpVersion: nil, headerFields: nil)!
        let transport = MockTransport(data: (json, response))
        let client = OpenAIClient(transport: transport)
        let provider = APIProvider(name: "test", baseURL: URL(string: "https://example.com")!, apiKeyReference: "test")
        let models = try await client.fetchModels(provider: provider, apiKey: "sk-test")
        XCTAssertEqual(models.count, 2)
        XCTAssertEqual(models[0].modelID, "gpt-4o-mini")
    }

    func testFetchModelsParsesBareArray() async throws {
        let json = """
        [
            {"id": "model-a"},
            {"id": "model-b"}
        ]
        """.data(using: .utf8)!
        let response = HTTPURLResponse(url: URL(string: "https://example.com/v1/models")!, statusCode: 200, httpVersion: nil, headerFields: nil)!
        let transport = MockTransport(data: (json, response))
        let client = OpenAIClient(transport: transport)
        let provider = APIProvider(name: "test", baseURL: URL(string: "https://example.com")!, apiKeyReference: "test")
        let models = try await client.fetchModels(provider: provider, apiKey: "sk-test")
        XCTAssertEqual(models.count, 2)
    }

    func testCompleteParsesResponse() async throws {
        let json = """
        {
            "id": "chatcmpl-123",
            "choices": [
                {
                    "message": {"role": "assistant", "content": "Hello!"},
                    "finish_reason": "stop"
                }
            ],
            "usage": {"prompt_tokens": 10, "completion_tokens": 5, "total_tokens": 15}
        }
        """.data(using: .utf8)!
        let response = HTTPURLResponse(url: URL(string: "https://example.com/v1/chat/completions")!, statusCode: 200, httpVersion: nil, headerFields: nil)!
        let transport = MockTransport(data: (json, response))
        let client = OpenAIClient(transport: transport)
        let provider = APIProvider(name: "test", baseURL: URL(string: "https://example.com")!, apiKeyReference: "test")
        let request = ChatRequest(
            provider: provider,
            apiKey: "sk-test",
            model: ModelIdentifier(providerID: provider.id, modelID: "gpt-4o-mini"),
            messages: [ConversationMessage(role: .user, content: "Hi")],
            parameters: .default,
            stream: false
        )
        let result = try await client.complete(request: request)
        XCTAssertEqual(result.content, "Hello!")
        XCTAssertEqual(result.totalTokens, 15)
    }

    func testCompleteParsesReasoningContent() async throws {
        let json = """
        {
            "choices": [
                {
                    "message": {"role": "assistant", "content": "Answer", "reasoning_content": "Thinking..."},
                    "finish_reason": "stop"
                }
            ]
        }
        """.data(using: .utf8)!
        let response = HTTPURLResponse(url: URL(string: "https://example.com/v1/chat/completions")!, statusCode: 200, httpVersion: nil, headerFields: nil)!
        let transport = MockTransport(data: (json, response))
        let client = OpenAIClient(transport: transport)
        let provider = APIProvider(name: "test", baseURL: URL(string: "https://example.com")!, apiKeyReference: "test")
        let request = ChatRequest(
            provider: provider,
            apiKey: "sk-test",
            model: ModelIdentifier(providerID: provider.id, modelID: "deepseek-r1"),
            messages: [ConversationMessage(role: .user, content: "Hi")],
            parameters: .default,
            stream: false
        )
        let result = try await client.complete(request: request)
        XCTAssertEqual(result.content, "Answer")
        XCTAssertEqual(result.reasoningContent, "Thinking...")
    }

    func testCompleteParsesContentArray() async throws {
        let json = """
        {
            "choices": [
                {
                    "message": {"role": "assistant", "content": [{"type": "text", "text": "Hello"}]},
                    "finish_reason": "stop"
                }
            ]
        }
        """.data(using: .utf8)!
        let response = HTTPURLResponse(url: URL(string: "https://example.com/v1/chat/completions")!, statusCode: 200, httpVersion: nil, headerFields: nil)!
        let transport = MockTransport(data: (json, response))
        let client = OpenAIClient(transport: transport)
        let provider = APIProvider(name: "test", baseURL: URL(string: "https://example.com")!, apiKeyReference: "test")
        let request = ChatRequest(
            provider: provider,
            apiKey: "sk-test",
            model: ModelIdentifier(providerID: provider.id, modelID: "gpt-4o-mini"),
            messages: [ConversationMessage(role: .user, content: "Hi")],
            parameters: .default,
            stream: false
        )
        let result = try await client.complete(request: request)
        XCTAssertEqual(result.content, "Hello")
    }

    func testErrorMapping() async throws {
        let json = """
        {
            "error": {
                "message": "Invalid API key",
                "type": "invalid_request_error",
                "code": "invalid_api_key"
            }
        }
        """.data(using: .utf8)!
        let response = HTTPURLResponse(url: URL(string: "https://example.com/v1/chat/completions")!, statusCode: 401, httpVersion: nil, headerFields: nil)!
        let transport = MockTransport(data: (json, response))
        let client = OpenAIClient(transport: transport)
        let provider = APIProvider(name: "test", baseURL: URL(string: "https://example.com")!, apiKeyReference: "test")
        let request = ChatRequest(
            provider: provider,
            apiKey: "sk-bad",
            model: ModelIdentifier(providerID: provider.id, modelID: "gpt-4o-mini"),
            messages: [ConversationMessage(role: .user, content: "Hi")],
            parameters: .default,
            stream: false
        )
        do {
            _ = try await client.complete(request: request)
            XCTFail("Expected error")
        } catch let error as APIError {
            XCTAssertEqual(error, .unauthorized)
        } catch {
            XCTFail("Expected APIError, got \(error)")
        }
    }

    func testModelNotFoundError() async throws {
        let json = """
        {
            "error": {
                "message": "Model not found",
                "type": "invalid_request_error",
                "code": "model_not_found"
            }
        }
        """.data(using: .utf8)!
        let response = HTTPURLResponse(url: URL(string: "https://example.com/v1/chat/completions")!, statusCode: 404, httpVersion: nil, headerFields: nil)!
        let transport = MockTransport(data: (json, response))
        let client = OpenAIClient(transport: transport)
        let provider = APIProvider(name: "test", baseURL: URL(string: "https://example.com")!, apiKeyReference: "test")
        let request = ChatRequest(
            provider: provider,
            apiKey: "sk-test",
            model: ModelIdentifier(providerID: provider.id, modelID: "gpt-4o-mini"),
            messages: [ConversationMessage(role: .user, content: "Hi")],
            parameters: .default,
            stream: false
        )
        do {
            _ = try await client.complete(request: request)
            XCTFail("Expected error")
        } catch let error as APIError {
            XCTAssertEqual(error, .modelNotFound("unknown"))
        } catch {
            XCTFail("Expected APIError, got \(error)")
        }
    }

    func testTimeoutError() async throws {
        let response = HTTPURLResponse(url: URL(string: "https://example.com/v1/chat/completions")!, statusCode: 408, httpVersion: nil, headerFields: nil)!
        let transport = MockTransport(data: (Data(), response))
        let client = OpenAIClient(transport: transport)
        let provider = APIProvider(name: "test", baseURL: URL(string: "https://example.com")!, apiKeyReference: "test")
        let request = ChatRequest(
            provider: provider,
            apiKey: "sk-test",
            model: ModelIdentifier(providerID: provider.id, modelID: "gpt-4o-mini"),
            messages: [ConversationMessage(role: .user, content: "Hi")],
            parameters: .default,
            stream: false
        )
        do {
            _ = try await client.complete(request: request)
            XCTFail("Expected error")
        } catch let error as APIError {
            XCTAssertEqual(error, .timeout)
        } catch {
            XCTFail("Expected APIError, got \(error)")
        }
    }

    func testConnectivityTest() async throws {
        let json = """
        {
            "data": [
                {"id": "gpt-4o-mini"},
                {"id": "gpt-4o"}
            ]
        }
        """.data(using: .utf8)!
        let response = HTTPURLResponse(url: URL(string: "https://example.com/v1/models")!, statusCode: 200, httpVersion: nil, headerFields: nil)!
        let transport = MockTransport(data: (json, response))
        let client = OpenAIClient(transport: transport)
        let provider = APIProvider(name: "test", baseURL: URL(string: "https://example.com")!, apiKeyReference: "test")
        let result = try await client.test(provider: provider, apiKey: "sk-test")
        XCTAssertEqual(result.modelCount, 2)
        XCTAssertNotNil(result.latencyMilliseconds)
    }

    func testConnectivityTestHandles404() async throws {
        let response = HTTPURLResponse(url: URL(string: "https://example.com/v1/models")!, statusCode: 404, httpVersion: nil, headerFields: nil)!
        let transport = MockTransport(data: (Data(), response))
        let client = OpenAIClient(transport: transport)
        let provider = APIProvider(name: "test", baseURL: URL(string: "https://example.com")!, apiKeyReference: "test")
        let result = try await client.test(provider: provider, apiKey: "sk-test")
        XCTAssertEqual(result.modelCount, 0)
        XCTAssertNotNil(result.message)
    }
}
