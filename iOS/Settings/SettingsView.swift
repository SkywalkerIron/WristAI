import SwiftUI
import Combine

/// App settings screen.
public struct SettingsView: View {
    @EnvironmentObject private var container: AppContainer
    @StateObject private var viewModel = SettingsViewModel()

    public init() {}

    public var body: some View {
        NavigationStack {
            List {
                Section("默认设置") {
                    Picker("默认模型", selection: $viewModel.defaultModelID) {
                        Text("未选择").tag(nil as ModelIdentifier?)
                        ForEach(viewModel.models) { model in
                            Text(model.displayName).tag(model.id as ModelIdentifier?)
                        }
                    }
                    .onChange(of: viewModel.defaultModelID) { _, newValue in
                        container.preferencesStore.update { prefs in prefs.defaultModelID = newValue }
                    }
                    Picker("默认助手", selection: $viewModel.defaultAssistantID) {
                        Text("未选择").tag(nil as UUID?)
                        ForEach(viewModel.assistants) { assistant in
                            Text(assistant.name).tag(assistant.id as UUID?)
                        }
                    }
                    .onChange(of: viewModel.defaultAssistantID) { _, newValue in
                        container.preferencesStore.update { prefs in prefs.defaultAssistantID = newValue }
                    }
                }

                Section("语音播报") {
                    Toggle("自动播报", isOn: $viewModel.voiceEnabled)
                        .onChange(of: viewModel.voiceEnabled) { _, newValue in
                            container.preferencesStore.update { prefs in prefs.voiceEnabled = newValue }
                        }
                    if viewModel.voiceEnabled {
                        Picker("语言", selection: $viewModel.voiceLanguage) {
                            Text("中文").tag("zh-CN")
                            Text("English").tag("en-US")
                        }
                        .onChange(of: viewModel.voiceLanguage) { _, newValue in
                            container.preferencesStore.update { prefs in
                                prefs.voiceSettings.language = newValue
                            }
                        }
                        Slider(value: $viewModel.voiceRate, in: 0...1, step: 0.05) {
                            Text("语速")
                        } minimumValueLabel: { Text("慢").font(.caption2) } maximumValueLabel: { Text("快").font(.caption2) }
                        .onChange(of: viewModel.voiceRate) { _, newValue in
                            container.preferencesStore.update { prefs in
                                prefs.voiceSettings.rate = newValue
                            }
                        }
                        Picker("播报方式", selection: $viewModel.speechChunkMode) {
                            ForEach(SpeechChunkMode.allCases, id: \.self) { mode in
                                Text(mode.displayName).tag(mode)
                            }
                        }
                        .onChange(of: viewModel.speechChunkMode) { _, newValue in
                            container.preferencesStore.update { prefs in
                                prefs.voiceSettings.chunking = newValue
                            }
                        }
                    }
                }

                Section("外观") {
                    Picker("主题", selection: $viewModel.appearance) {
                        ForEach(AppearanceMode.allCases, id: \.self) { mode in
                            Text(mode.displayName).tag(mode)
                        }
                    }
                    .onChange(of: viewModel.appearance) { _, newValue in
                        container.preferencesStore.update { prefs in prefs.appearance = newValue }
                    }
                }

                Section("上下文") {
                    Stepper(value: $viewModel.maxContextMessages, in: 1...100, step: 5) {
                        Text("最大消息数: \(viewModel.maxContextMessages)")
                    }
                    .onChange(of: viewModel.maxContextMessages) { _, newValue in
                        container.preferencesStore.update { prefs in prefs.maxContextMessages = newValue }
                    }
                    Stepper(value: $viewModel.maxContextTokens, in: 512...32000, step: 512) {
                        Text("最大 Token: \(viewModel.maxContextTokens)")
                    }
                    .onChange(of: viewModel.maxContextTokens) { _, newValue in
                        container.preferencesStore.update { prefs in prefs.maxContextTokens = newValue }
                    }
                }

                Section("数据") {
                    Toggle("流式输出", isOn: $viewModel.streamByDefault)
                        .onChange(of: viewModel.streamByDefault) { _, newValue in
                            container.preferencesStore.update { prefs in prefs.streamByDefault = newValue }
                        }
                    Button("导出聊天记录") {
                        viewModel.exportData()
                    }
                    Button("清除所有数据", role: .destructive) {
                        viewModel.clearAll()
                    }
                }

                Section("日志") {
                    NavigationLink("错误日志") {
                        ErrorLogView()
                    }
                }

                Section("关于") {
                    HStack {
                        Text("版本")
                        Spacer()
                        Text(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0")
                            .foregroundStyle(.secondary)
                    }
                    HStack {
                        Text("构建号")
                        Spacer()
                        Text(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "1")
                            .foregroundStyle(.secondary)
                    }
                    Link("隐私说明", destination: URL(string: "https://example.com/privacy")!)
                }
            }
            .navigationTitle("设置")
            .onAppear {
                viewModel.configure(with: container)
                viewModel.refresh()
            }
        }
    }
}

@MainActor
public final class SettingsViewModel: ObservableObject {
    @Published var models: [AIModel] = []
    @Published var assistants: [AssistantProfile] = []
    @Published var defaultModelID: ModelIdentifier?
    @Published var defaultAssistantID: UUID?
    @Published var voiceEnabled = true
    @Published var voiceLanguage = "zh-CN"
    @Published var voiceRate: Double = 0.5
    @Published var speechChunkMode: SpeechChunkMode = .sentence
    @Published var appearance: AppearanceMode = .system
    @Published var maxContextMessages = 20
    @Published var maxContextTokens = 8000
    @Published var streamByDefault = true

    private var container: AppContainer?

    public func configure(with container: AppContainer) {
        self.container = container
        let prefs = container.preferencesStore.preferences
        defaultModelID = prefs.defaultModelID
        defaultAssistantID = prefs.defaultAssistantID
        voiceEnabled = prefs.voiceEnabled
        voiceLanguage = prefs.voiceSettings.language
        voiceRate = prefs.voiceSettings.rate
        speechChunkMode = prefs.voiceSettings.chunking
        appearance = prefs.appearance
        maxContextMessages = prefs.maxContextMessages
        maxContextTokens = prefs.maxContextTokens
        streamByDefault = prefs.streamByDefault
    }

    public func refresh() {
        guard let container else { return }
        Task {
            let models = try await container.configurationStore.fetchModels()
            let assistants = try await container.configurationStore.fetchAssistants()
            await MainActor.run {
                self.models = models
                self.assistants = assistants
            }
        }
    }

    public func exportData() {
        guard let container else { return }
        Task {
            let exporter = DataExporter(chatStore: container.chatStore, configurationStore: container.configurationStore)
            let url = try await exporter.exportJSON(
                preferences: container.preferencesStore.preferences,
                voice: container.preferencesStore.preferences.voiceSettings
            )
            await MainActor.run {
                let activity = UIActivityViewController(activityItems: [url], applicationActivities: nil)
                let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene
                scene?.windows.first?.rootViewController?.present(activity, animated: true)
            }
        }
    }

    public func clearAll() {
        guard let container else { return }
        Task {
            try await container.chatStore.deleteAll()
            try await container.configurationStore.deleteAll()
            await MainActor.run {
                refresh()
            }
        }
    }
}

/// In-app error log viewer.
public struct ErrorLogView: View {
    @State private var entries: [InMemoryLogStore.Entry] = []

    public init() {}

    public var body: some View {
        List {
            ForEach(entries) { entry in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(entry.level)
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(entry.level == "ERROR" ? .red : .secondary)
                        Spacer()
                        Text(entry.date, style: .time)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    Text(entry.category)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Text(entry.message)
                        .font(.caption)
                }
            }
        }
        .navigationTitle("错误日志")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("清除") {
                    InMemoryLogStore.shared.clear()
                    entries = []
                }
            }
        }
        .onAppear {
            entries = InMemoryLogStore.shared.all()
        }
    }
}
