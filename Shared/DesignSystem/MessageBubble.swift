import SwiftUI

/// Chat bubble. Reasoning content is collapsed behind a toggle and never spoken.
public struct MessageBubble: View {
    let message: ChatMessage
    let isStreaming: Bool
    let voiceEnabled: Bool
    let onCopy: () -> Void
    let onSpeak: () -> Void
    let onStopSpeak: () -> Void
    let onRetry: (() -> Void)?

    @State private var reasoningExpanded = false

    public init(
        message: ChatMessage,
        isStreaming: Bool = false,
        voiceEnabled: Bool = false,
        onCopy: @escaping () -> Void = {},
        onSpeak: @escaping () -> Void = {},
        onStopSpeak: @escaping () -> Void = {},
        onRetry: (() -> Void)? = nil
    ) {
        self.message = message
        self.isStreaming = isStreaming
        self.voiceEnabled = voiceEnabled
        self.onCopy = onCopy
        self.onSpeak = onSpeak
        self.onStopSpeak = onStopSpeak
        self.onRetry = onRetry
    }

    public var body: some View {
        HStack(alignment: .bottom, spacing: 6) {
            if message.role == .assistant { avatarView }
            VStack(alignment: .leading, spacing: 4) {
                if message.role == .assistant {
                    headerRow
                }
                bubbleContent
                if let error = message.errorText {
                    errorBanner(error)
                }
                if message.role == .assistant && !message.content.isEmpty && !isStreaming {
                    toolbar
                }
            }
            .frame(maxWidth: .infinity, alignment: message.role == .user ? .trailing : .leading)
            if message.role == .user { avatarView }
        }
    }

    private var headerRow: some View {
        HStack(spacing: 6) {
            Text("AI")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
            if isStreaming {
                ProgressView()
                    .scaleEffect(0.6)
                    .tint(.secondary)
            }
        }
    }

    private var bubbleContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let reasoning = message.reasoningContent, !reasoning.isEmpty {
                // `DisclosureGroup` does not exist on watchOS, so the watch gets
                // a plain toggle button with the same collapsed-by-default
                // behaviour.
                #if os(watchOS)
                VStack(alignment: .leading, spacing: 4) {
                    Button {
                        reasoningExpanded.toggle()
                    } label: {
                        Label("思考过程", systemImage: reasoningExpanded ? "brain" : "brain.fill")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    if reasoningExpanded {
                        Text(reasoning)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .padding(.vertical, 4)
                    }
                }
                #else
                DisclosureGroup(isExpanded: $reasoningExpanded) {
                    Text(reasoning)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 4)
                } label: {
                    Label("思考过程", systemImage: "brain")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                #endif
            }
            SimpleMarkdownView(message.content, compact: false)
                .modifier(SelectableTextModifier())
        }
        .padding(AppSpacing.m)
        .background(
            message.role == .user ? AppColors.userBubble : AppColors.assistantBubble,
            in: RoundedRectangle(cornerRadius: AppRadius.medium)
        )
        .foregroundStyle(message.role == .user ? .white : .primary)
    }

    private var toolbar: some View {
        HStack(spacing: 12) {
            Button(action: onCopy) {
                Label("复制", systemImage: "doc.on.doc")
                    .font(.caption)
            }
            .buttonStyle(.plain)
            if voiceEnabled {
                Button(action: onSpeak) {
                    Label("播报", systemImage: "speaker.wave.2")
                        .font(.caption)
                }
                .buttonStyle(.plain)
            }
            if let retry = onRetry {
                Button(action: retry) {
                    Label("重试", systemImage: "arrow.clockwise")
                        .font(.caption)
                }
                .buttonStyle(.plain)
            }
        }
        .foregroundStyle(.secondary)
    }

    private func errorBanner(_ message: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
            Text(message)
                .font(.footnote)
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
    }

    private var avatarView: some View {
        Circle()
            .fill(message.role == .user ? Color.blue : Color.purple.opacity(0.6))
            .frame(width: 28, height: 28)
            .overlay {
                Text(message.role == .user ? "我" : "AI")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.white)
            }
            .accessibilityHidden(true)
    }
}

/// `textSelection` does not exist on watchOS, but this file is compiled into
/// the watch app and the complication extension. Keep the iOS affordance
/// without breaking the watch build.
private struct SelectableTextModifier: ViewModifier {
    func body(content: Content) -> some View {
        #if os(watchOS)
        content
        #else
        content.textSelection(.enabled)
        #endif
    }
}
