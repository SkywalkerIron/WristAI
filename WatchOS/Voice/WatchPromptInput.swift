import SwiftUI
import WatchKit

@MainActor
enum WatchPromptInput {
    /// The system chooses which input modes are available for the device and locale.
    static func present(onResult: @escaping (String?) -> Void) -> Bool {
        guard let controller = WKApplication.shared().visibleInterfaceController else { return false }
        controller.presentTextInputController(withSuggestions: nil, allowedInputMode: .plain) { values in
            onResult(values?.compactMap { $0 as? String }.first)
        }
        return true
    }

    static func play(_ type: WKHapticType, preferences: UserPreferences) {
        guard preferences.hapticsEnabled else { return }
        WKInterfaceDevice.current().play(type)
    }
}

struct WatchDictationLink<Label: View>: View {
    @EnvironmentObject private var preferences: PreferencesStore
    @State private var router = DictationRouter()
    let prompt: String
    let onResult: (DictationRouter.Destination) -> Void
    @ViewBuilder let label: () -> Label

    var body: some View {
        let attempt = router.attemptID
        TextFieldLink(prompt: Text(prompt)) {
            label()
        } onSubmit: { result in
            if let destination = router.finish(result, attempt: attempt, preferences: preferences.preferences) {
                onResult(destination)
            }
        }
        .id(attempt)
        .accessibilityHint("打开系统输入并选择麦克风")
    }
}

struct WatchPromptEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State private var text: String
    @State private var confirming = false
    let title: String
    let onSend: (String) -> Void
    let requiresConfirmation: Bool

    init(title: String, draft: String = "", requiresConfirmation: Bool = false, onSend: @escaping (String) -> Void) {
        self.title = title
        self.onSend = onSend
        self.requiresConfirmation = requiresConfirmation
        _text = State(initialValue: draft)
    }

    var body: some View {
        NavigationStack {
            Form {
                TextField("问题", text: $text)
                if title == "文字输入" {
                    Text("点按问题栏选择键盘、手写或麦克风。")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Button("发送") {
                    if requiresConfirmation {
                        confirming = true
                    } else {
                        send()
                    }
                }
                .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .navigationTitle(title)
            .alert("发送这条消息？", isPresented: $confirming) {
                Button("发送") { send() }
                Button("继续编辑", role: .cancel) {}
            } message: {
                Text(text)
            }
        }
    }

    private func send() {
        let prompt = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prompt.isEmpty else { return }
        onSend(prompt)
        dismiss()
    }
}
