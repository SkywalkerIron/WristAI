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

    func testConnectivityRejectsAnHTMLSuccessPage() async throws {
        let url = try XCTUnwrap(URL(string: "https://example.com/v1/models"))
        let response = try XCTUnwrap(HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil))
        let transport = MockTransport(data: (Data("<html>Login</html>".utf8), response))
        let provider = APIProvider(name: "test", baseURL: url)
        do {
            _ = try await OpenAIClient(transport: transport).test(provider: provider, apiKey: "fixture-key")
            XCTFail("An HTML response cannot confirm a models endpoint")
        } catch let error as APIError {
            guard case .decodingFailed = error else { return XCTFail("Unexpected error \(error)") }
        }
    }

    func testProviderErrorRedactsExactCredential() async throws {
        let key = "fixture-short"
        let url = try XCTUnwrap(URL(string: "https://example.com/v1/models"))
        let response = try XCTUnwrap(HTTPURLResponse(url: url, statusCode: 400, httpVersion: nil, headerFields: nil))
        let transport = MockTransport(data: (Data("Service rejected \(key)".utf8), response))
        let provider = APIProvider(name: "test", baseURL: url)
        do {
            _ = try await OpenAIClient(transport: transport).fetchModels(provider: provider, apiKey: key)
            XCTFail("HTTP 400 must fail")
        } catch {
            XCTAssertFalse(error.localizedDescription.contains(key))
        }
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

    func testFetchModelsUsesNormalizedURLAndAuthHeader() async throws {
        let json = #"{"data":[{"id":"m1"}]}"#.data(using: .utf8)!
        let response = HTTPURLResponse(url: URL(string: "https://example.com/v1/models")!, statusCode: 200, httpVersion: nil, headerFields: nil)!
        let transport = MockTransport(data: (json, response))
        let client = OpenAIClient(transport: transport)
        // A pasted /v1 suffix must not turn into /v1/v1/models.
        let provider = APIProvider(
            name: "test",
            baseURL: URL(string: "https://example.com/v1")!,
            apiKeyReference: "test"
        )

        _ = try await client.fetchModels(provider: provider, apiKey: "test-key-1234567890")

        let request = try XCTUnwrap(transport.recordedRequests.first)
        XCTAssertEqual(request.httpMethod, "GET")
        XCTAssertEqual(request.url?.absoluteString, "https://example.com/v1/models")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer test-key-1234567890")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Accept"), "application/json")
    }

    func testUnauthenticatedModelsAndConnectivityOmitAuthorization() async throws {
        let url = try XCTUnwrap(URL(string: "https://example.com/v1/models"))
        let response = try XCTUnwrap(HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil))
        let transport = MockTransport(data: (Data(#"{"data":[{"id":"chat-model"}]}"#.utf8), response))
        let client = OpenAIClient(transport: transport)
        let provider = APIProvider(name: "test", baseURL: url)
        let models = try await client.fetchModels(provider: provider, apiKey: "")
        let result = try await client.test(provider: provider, apiKey: "")
        XCTAssertEqual(models.map(\.modelID), ["chat-model"])
        XCTAssertEqual(result.modelCount, 1)
        XCTAssertEqual(transport.recordedRequests.count, 2)
        for request in transport.recordedRequests {
            XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
        }
    }

    func testUnauthenticatedChatCompletesWithoutAuthorization() async throws {
        let url = try XCTUnwrap(URL(string: "https://example.com/v1/chat/completions"))
        let response = try XCTUnwrap(HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil))
        let data = Data(#"{"choices":[{"message":{"role":"assistant","content":"Hello"}}]}"#.utf8)
        let transport = MockTransport(data: (data, response))
        let client = OpenAIClient(transport: transport)
        let provider = APIProvider(name: "test", baseURL: url)
        let result = try await client.complete(request: ChatRequest(
            provider: provider, apiKey: "", model: ModelIdentifier(providerID: provider.id, modelID: "chat-model"),
            messages: [ConversationMessage(role: .user, content: "Hi")], parameters: .default, stream: false
        ))
        XCTAssertEqual(result.content, "Hello")
        XCTAssertNil(try XCTUnwrap(transport.recordedRequests.first).value(forHTTPHeaderField: "Authorization"))
    }

    func testAuthenticationFailuresDistinguishMissingAndInvalidKeys() async throws {
        let url = try XCTUnwrap(URL(string: "https://example.com/v1/models"))
        let provider = APIProvider(name: "test", baseURL: url)
        let cases: [(Int, String, APIError)] = [
            (401, "", .missingAPIKey), (403, "", .missingAPIKey), (401, "fixture-key", .unauthorized)
        ]
        for (status, key, expected) in cases {
            let response = try XCTUnwrap(HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil))
            let transport = MockTransport(data: (Data(), response))
            do {
                _ = try await OpenAIClient(transport: transport).test(provider: provider, apiKey: key)
                XCTFail("Expected HTTP \(status) to fail")
            } catch {
                XCTAssertEqual(error as? APIError, expected)
            }
        }
        XCTAssertEqual(APIError.missingAPIKey.errorDescription, "该服务需要 API Key，请在服务设置里填写")
    }
}
