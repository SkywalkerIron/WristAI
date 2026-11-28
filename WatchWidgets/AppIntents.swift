import Foundation
import AppIntents

/// App Intents for quick actions: start voice input, new chat, etc.
public struct StartVoiceChatIntent: AppIntent {
    public static let title: LocalizedStringResource = "开始语音对话"
    public static let description = IntentDescription("在手表上直接开始语音提问")

    /// An intent that only runs in the background has nothing to show; opening
    /// the app is the whole point of these shortcuts.
    public static var openAppWhenRun: Bool { true }

    public init() {}

    public func perform() async throws -> some IntentResult {
        // The complication's `wristai://dictation` URL is what lands directly
        // on the dictation sheet; this intent just brings the app forward.
        return .result()
    }
}

public struct NewChatIntent: AppIntent {
    public static let title: LocalizedStringResource = "新建对话"
    public static let description = IntentDescription("在手表上新建一个对话")

    public static var openAppWhenRun: Bool { true }

    public init() {}

    public func perform() async throws -> some IntentResult & ProvidesDialog {
        // Intents run in the extension process and have no shared container, so
        // they cannot create the session themselves; tell the user what will
        // happen and open the app on the home screen.
        return .result(dialog: "打开 WristAI，点按 + 新建对话")
    }
}
