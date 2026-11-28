import Foundation
import AppIntents

/// App Intents for quick actions: start voice input, new chat, etc.
public struct StartVoiceChatIntent: AppIntent {
    public static let title: LocalizedStringResource = "开始语音对话"
    public static let description = IntentDescription("在手表上直接开始语音提问")

    public init() {}

    public func perform() async throws -> some IntentResult {
        // Opens the app and lands on the dictation screen.
        return .result()
    }
}

public struct NewChatIntent: AppIntent {
    public static let title: LocalizedStringResource = "新建对话"
    public static let description = IntentDescription("在手表上新建一个对话")

    public init() {}

    public func perform() async throws -> some IntentResult {
        return .result()
    }
}
