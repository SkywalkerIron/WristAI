import SwiftUI
import Combine
import UIKit

/// App settings screen.
public struct SettingsView: View {
    @EnvironmentObject private var container: AppContainer
    @StateObject private var viewModel = SettingsViewModel()
    @EnvironmentObject private var preferences: PreferencesStore
    @AppStorage("chat.lastInputMode") private var lastInputMode = ""

    public init() {}

    public var body: some View {
        NavigationStack {
            List {
                Section("服务与助手") {
                    NavigationLink {
                        ProviderListView()
                    } label: {
                        Label("API 服务", systemImage: "server.rack")
                    }
                    NavigationLink {
                        AssistantListView()
                    } label: {
                        Label("AI 助手", systemImage: "sparkles")
                    }
                }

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
                    if viewModel.models.isEmpty {
                        Text("还没有模型，请先在「API 服务」中添加服务并获取模型列表。")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }

                inputSettings

                Section("语音播报") {
                    Toggle("启用朗读", isOn: $viewModel.voiceEnabled)
                        .onChange(of: viewModel.voiceEnabled) { _, newValue in
                            container.preferencesStore.update { prefs in prefs.voiceEnabled = newValue }
                        }
                    if viewModel.voiceEnabled {
                        Toggle("自动朗读", isOn: $viewModel.autoSpeak)
                            .onChange(of: viewModel.autoSpeak) { _, value in
                                container.preferencesStore.update { $0.voiceSettings.autoSpeak = value }
                            }
                        Picker("语言", selection: $viewModel.voiceLanguage) {
                            Text("中文").tag("zh-CN")
                            Text("English").tag("en-US")
                        }
                        .onChange(of: viewModel.voiceLanguage) { _, newValue in
                            container.preferencesStore.update { prefs in
                                prefs.voiceSettings.language = newValue
                            }
                        }
                        Picker("音色", selection: $viewModel.voiceIdentifier) {
                            Text("系统默认").tag(nil as String?)
                            ForEach(viewModel.voices.filter { $0.language == viewModel.voiceLanguage }) { voice in
                                Text(voice.name).tag(Optional(voice.id))
                            }
                        }
                        .onChange(of: viewModel.voiceIdentifier) { _, id in
                            container.preferencesStore.update { $0.voiceSettings.voiceIdentifier = id }
                        }
                        Slider(value: $viewModel.voiceRate, in: 0...1, step: 0.05) {
                            Text("语速")
                        } minimumValueLabel: {
                            Text("慢").font(.caption2)
                        } maximumValueLabel: {
                            Text("快").font(.caption2)
                        }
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

                Section("网络") {
                    NavigationLink("请求设置") { ProviderListView() }
                    Toggle("流式输出", isOn: $viewModel.streamByDefault)
                        .onChange(of: viewModel.streamByDefault) { _, newValue in
                            container.preferencesStore.update { prefs in prefs.streamByDefault = newValue }
                        }
                }

                Section("数据") {
                    Picker("本机对话保留", selection: $viewModel.historyRetentionDays) {
                        Text("永久").tag(nil as Int?)
                        Text("30 天").tag(Optional(30))
                        Text("90 天").tag(Optional(90))
                        Text("一年").tag(Optional(365))
                    }
                    .onChange(of: viewModel.historyRetentionDays) { _, days in
                        container.preferencesStore.update { $0.historyRetentionDays = days }
                    }
                    Text("旧对话在启动时清理。开启历史同步时，删除会传给手表。")
                        .font(.footnote).foregroundStyle(.secondary)
                    Button {
                        viewModel.exportData()
                    } label: {
                        HStack {
                            Label("导出聊天记录", systemImage: "square.and.arrow.up")
                            if viewModel.isExporting {
                                Spacer()
                                ProgressView()
                            }
                        }
                    }
                    .disabled(viewModel.isExporting)
                    Button("清除所有数据", role: .destructive) {
                        viewModel.showClearConfirmation = true
                    }
                }

                if let loadError = viewModel.loadError {
                    Section {
                        Label(loadError, systemImage: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundStyle(.orange)
                        Button("重新加载") {
                            viewModel.refresh()
                        }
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
                    NavigationLink("隐私说明") {
                        List {
                            Text("对话和服务配置保存在本机。API Key 保存在钥匙串。提问时，所选服务接收消息和认证信息。")
                            Text("语音输入优先在设备上识别。设备或语言不支持时，Apple 可能在线处理音频。WristAI 不保存录音文件，也不把音频发到自建服务器。")
                            Text("启用手表历史同步后，已完成的聊天会发给已配对设备。")
                            Text("手动导出的聊天包含完整记录。仅在你选择分享或保存时离开 App。")
                        }
                        .navigationTitle("隐私")
                    }
                }
            }
            .navigationTitle("设置")
            .onAppear {
                viewModel.configure(with: container)
                viewModel.refresh()
            }
            .sheet(item: $viewModel.exportFile) { file in
                ActivityView(activityItems: [file.url])
            }
            .alert("错误", isPresented: $viewModel.showError) {
                Button("好", role: .cancel) {}
            } message: {
                Text(viewModel.errorMessage ?? "未知错误")
            }
            .confirmationDialog(
                "确定要清除所有数据吗？",
                isPresented: $viewModel.showClearConfirmation,
                titleVisibility: .visible
            ) {
                Button("清除全部数据", role: .destructive) {
                    viewModel.clearAll()
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("删除这台 iPhone 上的对话、模型、助手和 API Key。配对手表的数据需在手表上单独清理。")
            }
        }
    }

    private var inputSettings: some View {
        Section("输入") {
            Picker("默认输入方式", selection: Binding(
                get: { preferences.preferences.defaultInputMode },
                set: { mode in
                    preferences.update { $0.defaultInputMode = mode }
                    lastInputMode = ""
                }
            )) {
                ForEach(InputMode.allCases, id: \.self) { mode in
                    Text(mode.displayName).tag(mode)
                }
            }
            Toggle("听写后直接发送", isOn: inputSetting(\.sendOnDictationComplete))
            Text("关闭时，听写文字留在输入框，可编辑后再点发送。")
                .font(.footnote).foregroundStyle(.secondary)
            Toggle("发送前确认", isOn: inputSetting(\.confirmBeforeSend))
            Text("开启后，每条消息在发送前都需要确认。")
                .font(.footnote).foregroundStyle(.secondary)
            Text("支持时在设备上识别语音。设备或语言不支持本地识别时，Apple 可能在线处理音频。")
                .font(.footnote).foregroundStyle(.secondary)
        }
    }

    private func inputSetting(_ path: WritableKeyPath<UserPreferences, Bool>) -> Binding<Bool> {
        Binding(
            get: { preferences.preferences[keyPath: path] },
            set: { value in preferences.update { $0[keyPath: path] = value } }
        )
    }
}

/// Wraps an exported file so it can drive `.sheet(item:)`.
public struct ExportFile: Identifiable {
    public let id = UUID()
    public let url: URL

    public init(url: URL) {
        self.url = url
    }
}

/// Minimal share sheet host.
struct ActivityView: UIViewControllerRepresentable {
    let activityItems: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: activityItems, applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

@MainActor
public final class SettingsViewModel: ObservableObject {
    @Published var models: [AIModel] = []
    @Published var assistants: [AssistantProfile] = []
    @Published var defaultModelID: ModelIdentifier?
    @Published var defaultAssistantID: UUID?
    @Published var voiceEnabled = true
    @Published var autoSpeak = true
    @Published var voiceIdentifier: String?
    @Published var voices: [SpeechVoice] = []
    @Published var historyRetentionDays: Int?
    @Published var voiceLanguage = "zh-CN"
    @Published var voiceRate: Double = 0.5
    @Published var speechChunkMode: SpeechChunkMode = .sentence
    @Published var appearance: AppearanceMode = .system
    @Published var maxContextMessages = 20
    @Published var maxContextTokens = 8000
    @Published var streamByDefault = true
    @Published var isExporting = false
    @Published var exportFile: ExportFile?
    @Published var loadError: String?
    @Published var showError = false
    @Published var errorMessage: String?
    @Published var showClearConfirmation = false

    private var container: AppContainer?

    public func configure(with container: AppContainer) {
        self.container = container
        let prefs = container.preferencesStore.preferences
        defaultModelID = prefs.defaultModelID
        defaultAssistantID = prefs.defaultAssistantID
        voiceEnabled = prefs.voiceEnabled
        autoSpeak = prefs.voiceSettings.autoSpeak
        voiceIdentifier = prefs.voiceSettings.voiceIdentifier
        voices = container.speechCoordinator.availableVoices()
        historyRetentionDays = prefs.historyRetentionDays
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
            do {
                let models = try await container.configurationStore.fetchModels()
                let assistants = try await container.configurationStore.fetchAssistants()
                self.models = models
                self.assistants = assistants
                self.loadError = nil
            } catch {
                self.loadError = "加载配置失败：\(APIError.from(error).errorDescription)"
            }
        }
    }

    public func exportData() {
        guard let container, !isExporting else { return }
        isExporting = true
        Task {
            do {
                let exporter = DataExporter(
                    chatStore: container.chatStore,
                    configurationStore: container.configurationStore
                )
                let url = try await exporter.exportJSON(
                    preferences: container.preferencesStore.preferences,
                    voice: container.preferencesStore.preferences.voiceSettings
                )
                self.exportFile = ExportFile(url: url)
            } catch {
                self.presentError("导出失败：\(APIError.from(error).errorDescription)")
            }
            self.isExporting = false
        }
    }

    public func clearAll() {
        guard let container else { return }
        Task {
            do {
                container.watchLink.cancelPendingMessages()
                container.preferencesStore.update { $0.syncChatHistory = false }
                try container.secrets.removeAll(withPrefix: SecretStoreKeys.apiKeyPrefix)
                try await container.chatStore.deleteAll()
                try await container.configurationStore.deleteAll()
                DataExporter.removeAllExports()
                InMemoryLogStore.shared.clear()
                container.preferencesStore.update {
                    $0 = .default
                    $0.syncChatHistory = false
                }
                self.configure(with: container)
                self.refresh()
            } catch {
                self.presentError("清除数据失败：\(APIError.from(error).errorDescription)")
            }
        }
    }

    private func presentError(_ message: String) {
        errorMessage = message
        showError = true
    }
}

/// In-app error log viewer.
public struct ErrorLogView: View {
    @State private var entries: [InMemoryLogStore.Entry] = []

    public init() {}

    public var body: some View {
        List {
            if entries.isEmpty {
                Text("暂无日志")
                    .foregroundStyle(.secondary)
            }
            ForEach(entries) { entry in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(entry.level)
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(entry.level == "ERROR" ? Color.red : Color.secondary)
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
