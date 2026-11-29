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

struct WatchPromptEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State private var text: String
    let title: String
    let onSend: (String) -> Void

    init(title: String, draft: String = "", onSend: @escaping (String) -> Void) {
        self.title = title
        self.onSend = onSend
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
                    onSend(text.trimmingCharacters(in: .whitespacesAndNewlines))
                    dismiss()
                }
                .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .navigationTitle(title)
        }
    }
}
