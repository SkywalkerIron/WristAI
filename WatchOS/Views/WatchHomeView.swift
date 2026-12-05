import SwiftUI
import Combine

struct WatchHomeView: View {
    @EnvironmentObject private var container: WatchContainer
    @EnvironmentObject private var preferences: PreferencesStore
    @EnvironmentObject private var sync: SyncCoordinator
    @ObservedObject private var shortcuts = WatchQuickActions.shared
    @State private var model: AIModel?
    @State private var assistant = AssistantProfile.builtInDefault
    @State private var sheet: HomeSheet?
    @State private var activeSession: ChatSession?
    @State private var draft: String?
    @State private var initialPrompt: String?
    @State private var shortcutDictation: DictationRouter.Destination?
    @State private var creatingSession = false
    @State private var loading = true
    @State private var configurationError: String?
    @State private var error: String?
    @State private var quickAction: WatchQuickActions.Action?
    @State private var refreshID = UUID()
    @State private var lastSyncHaptic = Date.distantPast

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: AppSpacing.m) {
                    if let warning = container.persistenceWarning {
                        Label(warning, systemImage: "externaldrive.badge.exclamationmark")
                            .font(.caption2)
                            .foregroundStyle(.orange)
                    }
                    if loading {
                        ProgressView("载入配置")
                    } else if let model {
                        readyContent(model)
                    } else {
                        VStack(spacing: AppSpacing.s) {
                            Label("先配置 API 服务", systemImage: "server.rack")
                                .font(.headline)
                            Text(configurationError ?? "填写服务地址和模型 ID，即可用手表提问。API Key 可选。")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                            Button("手动配置") { sheet = .services }
                                .buttonStyle(.borderedProminent)
                            Button("从 iPhone 同步") { sync.requestResync(force: true) }
                                .font(.footnote)
                        }
                    }

                    HStack {
                        Button {
                            sheet = .history
                        } label: {
                            Label("历史", systemImage: "clock")
                        }
                        Button {
                            sheet = .settings
                        } label: {
                            Label("设置", systemImage: "gearshape")
                        }
                    }
                    .font(.caption2)
                }
                .frame(maxWidth: .infinity)
                .padding(.bottom, AppSpacing.s)
            }
            .navigationTitle("WristAI")
            .navigationDestination(item: $activeSession) { session in
                WatchChatView(session: session, initialPrompt: initialPrompt)
            }
            .onChange(of: activeSession) { _, session in
                if session == nil {
                    initialPrompt = nil
                    runQuickAction()
                }
            }
            .sheet(item: $sheet, onDismiss: finishSheet) { item in
                switch item {
                case .models:
                    NavigationStack { WatchModelPickerView() }
                case .history:
                    NavigationStack { WatchHistoryView() }
                case .services:
                    NavigationStack { WatchServiceListView() }
                case .settings:
                    NavigationStack { WatchSettingsView() }
                case .text:
                    WatchPromptEditor(
                        title: "文字输入", requiresConfirmation: preferences.preferences.confirmBeforeSend
                    ) { draft = $0 }
                case .dictation:
                    VStack(spacing: AppSpacing.s) {
                        WatchDictationLink(prompt: "说出你的问题") { result in
                            shortcutDictation = result
                            sheet = nil
                        } label: {
                            Label("打开听写", systemImage: "mic.fill")
                        }
                        .buttonStyle(.borderedProminent)
                        Text(WatchPromptInput.dictationHint)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    .padding()
                case .confirmation(let text):
                    WatchPromptEditor(title: "确认听写", draft: text) { draft = $0 }
                }
            }
            .task(id: refreshID) {
                await refresh()
                if !Task.isCancelled { runQuickAction() }
            }
            .onChange(of: preferences.preferences.defaultModelID) { refreshID = UUID() }
            .onChange(of: preferences.preferences.defaultAssistantID) { refreshID = UUID() }
            .onChange(of: sync.lastSyncAt) {
                refreshID = UUID()
                if Date().timeIntervalSince(lastSyncHaptic) > 3 {
                    lastSyncHaptic = Date()
                    WatchPromptInput.play(.success, preferences: preferences.preferences)
                }
            }
            .onReceive(shortcuts.$action) { action in
                guard action != nil else { return }
                Task {
                    if let action = shortcuts.take() { queueQuickAction(action) }
                }
            }
            .onOpenURL { url in
                guard url.scheme == "wristai" else { return }
                switch url.host {
                case "new-chat": queueQuickAction(.newChat)
                case "dictation", "voice": queueQuickAction(.dictation)
                default: break
                }
            }
            .alert("无法继续", isPresented: Binding(
                get: { error != nil },
                set: { if !$0 { error = nil } }
            )) {
                Button("好", role: .cancel) {}
            } message: {
                Text(error ?? "")
            }
        }
    }

    private func readyContent(_ model: AIModel) -> some View {
        VStack(spacing: AppSpacing.s) {
            Button {
                sheet = .models
            } label: {
                Label(model.displayName, systemImage: "cpu")
                    .font(.caption)
                    .lineLimit(2)
            }
            .buttonStyle(.plain)
            Text(assistant.name)
                .font(.caption2)
                .foregroundStyle(.secondary)

            if preferences.preferences.defaultInputMode == .voice {
                voiceInput(primary: true)
                    .buttonStyle(.borderedProminent)
                textInput(primary: false)
            } else {
                textInput(primary: true)
                    .buttonStyle(.borderedProminent)
                voiceInput(primary: false)
            }
            Text(WatchPromptInput.dictationHint)
                .font(.caption2)
                .foregroundStyle(.secondary)

            Button {
                preferences.update { $0.defaultInputMode = $0.defaultInputMode == .voice ? .keyboard : .voice }
            } label: {
                let next: InputMode = preferences.preferences.defaultInputMode == .voice ? .keyboard : .voice
                Label("默认改用\(next.displayName)", systemImage: "arrow.left.arrow.right")
                    .font(.caption2)
            }
            .buttonStyle(.plain)
            .disabled(creatingSession)

            HStack {
                Button {
                    createSession()
                } label: {
                    Label("新建", systemImage: "plus")
                }
                .disabled(creatingSession)
                Spacer(minLength: 2)
                Label(
                    container.hasNetwork ? "手表直连" : "网络离线",
                    systemImage: container.hasNetwork ? "network" : "wifi.slash"
                )
                .foregroundStyle(.secondary)
            }
            .font(.caption2)
        }
    }

    private func voiceInput(primary: Bool) -> some View {
        WatchDictationLink(prompt: "说出你的问题", onResult: acceptDictation) {
            inputLabel("语音输入", image: "mic.fill", primary: primary)
        }
        .disabled(creatingSession)
    }

    private func textInput(primary: Bool) -> some View {
        Button {
            sheet = .text
        } label: {
            inputLabel("文字输入", image: "keyboard", primary: primary)
        }
        .disabled(creatingSession)
    }

    @ViewBuilder
    private func inputLabel(_ title: String, image: String, primary: Bool) -> some View {
        if primary {
            VStack(spacing: 6) {
                Image(systemName: image).font(.system(size: 30, weight: .semibold))
                Text(title).font(.headline)
            }
            .frame(maxWidth: .infinity, minHeight: 76)
        } else {
            Label(title, systemImage: image)
        }
    }

    private func refresh() async {
        let services = ServiceConfiguration(store: container.configurationStore, secrets: container.secrets)
        do {
            let models = try await services.availableModels()
            let assistants = try await container.configurationStore.fetchAssistants()
            guard !Task.isCancelled else { return }
            let settings = preferences.preferences
            model = models.first(where: { $0.id == settings.defaultModelID })
                ?? models.first(where: \.isFavorite) ?? models.first
            assistant = assistants.first(where: { $0.id == settings.defaultAssistantID })
                ?? assistants.first(where: \.isDefault) ?? .builtInDefault
            configurationError = nil
        } catch {
            guard !Task.isCancelled else { return }
            model = nil
            configurationError = error.localizedDescription
        }
        loading = false
    }

    private func acceptDictation(_ destination: DictationRouter.Destination) {
        WatchPromptInput.play(.success, preferences: preferences.preferences)
        switch destination {
        case .edit(let text): sheet = .confirmation(text)
        case .send(let text): createSession(prompt: text)
        }
    }

    private func finishSheet() {
        refreshID = UUID()
        if let result = shortcutDictation {
            shortcutDictation = nil
            acceptDictation(result)
            return
        }
        guard let text = draft else { return }
        draft = nil
        createSession(prompt: text)
    }

    private func createSession(prompt: String? = nil) {
        guard let model, !creatingSession else { return }
        creatingSession = true
        Task {
            defer { creatingSession = false }
            let session = ChatSession(modelID: model.id, assistantID: assistant.id)
            do {
                try await container.chatStore.createSession(session)
                initialPrompt = prompt
                activeSession = session
            } catch {
                self.error = error.localizedDescription
                if let prompt { sheet = .confirmation(prompt) }
            }
        }
    }

    private func queueQuickAction(_ action: WatchQuickActions.Action) {
        quickAction = action
        if sheet != nil { sheet = nil }
        if activeSession != nil { activeSession = nil }
        refreshID = UUID()
    }

    private func runQuickAction() {
        guard let action = quickAction, sheet == nil, activeSession == nil else { return }
        quickAction = nil
        guard model != nil else {
            sheet = .services
            return
        }
        if action == .newChat { createSession() } else { sheet = .dictation }
    }

    private enum HomeSheet: Identifiable {
        case models, history, services, settings, text, dictation, confirmation(String)

        var id: String {
            switch self {
            case .models: return "models"
            case .history: return "history"
            case .services: return "services"
            case .settings: return "settings"
            case .text: return "text"
            case .dictation: return "dictation"
            case .confirmation: return "confirmation"
            }
        }
    }
}
