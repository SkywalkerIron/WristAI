import AppIntents
import Combine
import SwiftUI

@MainActor
final class WatchQuickActions: ObservableObject {
    static let shared = WatchQuickActions()
    @Published private(set) var action: Action?

    enum Action: Equatable {
        case dictation, newChat
    }

    func request(_ action: Action) {
        self.action = action
    }

    func take() -> Action? {
        defer { action = nil }
        return action
    }
}

struct StartVoiceChatIntent: AppIntent {
    static let title: LocalizedStringResource = "开始语音对话"
    static let description = IntentDescription("打开 WristAI 的系统输入。")
    static var openAppWhenRun: Bool { true }

    @MainActor
    func perform() async throws -> some IntentResult {
        WatchQuickActions.shared.request(.dictation)
        return .result()
    }
}

struct NewChatIntent: AppIntent {
    static let title: LocalizedStringResource = "新建对话"
    static let description = IntentDescription("打开 WristAI 的新对话。")
    static var openAppWhenRun: Bool { true }

    @MainActor
    func perform() async throws -> some IntentResult {
        WatchQuickActions.shared.request(.newChat)
        return .result()
    }
}

struct WristAIShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: StartVoiceChatIntent(),
            phrases: ["用 \\(.applicationName) 语音提问", "Start a voice chat with \\(.applicationName)"],
            shortTitle: "语音提问",
            systemImageName: "mic.fill"
        )
        AppShortcut(
            intent: NewChatIntent(),
            phrases: ["在 \\(.applicationName) 新建对话", "Start a new chat with \\(.applicationName)"],
            shortTitle: "新建对话",
            systemImageName: "plus.bubble"
        )
    }
}
