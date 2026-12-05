import SwiftUI

struct WatchSettingsView: View {
    @EnvironmentObject private var container: WatchContainer
    @EnvironmentObject private var preferences: PreferencesStore
    @EnvironmentObject private var sync: SyncCoordinator
    @State private var clearing = false
    @State private var confirmingClear = false
    @State private var clearStatus: String?

    var body: some View {
        List {
            NavigationLink {
                WatchServiceListView()
            } label: {
                Label("API 服务", systemImage: "server.rack")
            }

            Section("输入") {
                Picker("默认输入方式", selection: binding(\.defaultInputMode)) {
                    ForEach(InputMode.allCases, id: \.self) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                Toggle("听写后直接发送", isOn: binding(\.sendOnDictationComplete))
                Text("关闭时，系统听写结果会打开编辑器，点发送才提交。")
                    .font(.footnote).foregroundStyle(.secondary)
                Toggle("发送前确认", isOn: binding(\.confirmBeforeSend))
                Text("开启后，听写结果需要检查确认，文字输入也会在发送前询问。")
                    .font(.footnote).foregroundStyle(.secondary)
            }

            Section("朗读") {
                Toggle("朗读回复", isOn: binding(\.voiceEnabled))
                Toggle("自动朗读", isOn: binding(\.voiceSettings.autoSpeak))
                    .disabled(!preferences.preferences.voiceEnabled)
                Picker("语言", selection: binding(\.voiceSettings.language)) {
                    Text("简体中文").tag("zh-CN")
                    Text("English").tag("en-US")
                }
            }

            Section("同步") {
                Toggle("同步聊天记录", isOn: binding(\.syncChatHistory))
                Button("请求同步") { sync.requestResync(force: true) }
                if let date = sync.lastSyncAt {
                    Text(date, style: .relative)
                        .font(.caption)
                }
            }

            Section("本机数据") {
                Button("清除本机数据", role: .destructive) { confirmingClear = true }
                    .disabled(clearing)
                if let clearStatus { Text(clearStatus).font(.footnote) }
            }
        }
        .navigationTitle("设置")
        .alert("清除手表本机数据？", isPresented: $confirmingClear) {
            Button("清除", role: .destructive) { clearLocalData() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("此手表上的对话、服务和 API Key 会被删除。")
        }
    }

    private func clearLocalData() {
        clearing = true
        clearStatus = nil
        Task {
            defer { clearing = false }
            do {
                container.watchLink.cancelPendingMessages()
                preferences.update { $0.syncChatHistory = false }
                try container.secrets.removeAll(withPrefix: SecretStoreKeys.apiKeyPrefix)
                try await container.chatStore.deleteAll()
                try await container.configurationStore.deleteAll()
                preferences.update {
                    $0 = .default
                    $0.syncChatHistory = false
                }
                clearStatus = "本机数据已清除。"
            } catch {
                clearStatus = error.localizedDescription
            }
        }
    }

    private func binding<Value>(_ path: WritableKeyPath<UserPreferences, Value>) -> Binding<Value> {
        Binding(
            get: { preferences.preferences[keyPath: path] },
            set: { value in preferences.update { $0[keyPath: path] = value } }
        )
    }
}

struct WatchServiceListView: View {
    @EnvironmentObject private var container: WatchContainer
    @State private var providers: [APIProvider] = []
    @State private var error: String?

    var body: some View {
        List {
            if let error {
                Text(error).foregroundStyle(.orange)
                Button("重试") { Task { await reload() } }
            }
            if providers.isEmpty {
                Text("输入服务商提供的地址和模型 ID。API Key 可选。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            NavigationLink {
                WatchServiceEditor(onSaved: refresh)
            } label: {
                Label("添加服务", systemImage: "plus.circle")
            }
            ForEach(providers) { provider in
                NavigationLink {
                    WatchServiceEditor(provider: provider, onSaved: refresh)
                } label: {
                    VStack(alignment: .leading) {
                        Text(provider.name)
                        if let host = provider.baseURL.host {
                            Text(host).font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        .navigationTitle("API 服务")
        .task { await reload() }
    }

    private func refresh() {
        Task { await reload() }
    }

    private func reload() async {
        do {
            providers = try await container.configurationStore.fetchProviders()
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }
}

struct WatchServiceEditor: View {
    @EnvironmentObject private var container: WatchContainer
    @Environment(\.dismiss) private var dismiss
    @State private var id: UUID
    @State private var name: String
    @State private var baseURL: String
    @State private var modelID: String
    @State private var streaming: Bool
    @State private var apiKey = ""
    @State private var clearSavedKey = false
    @State private var busy = false
    @State private var status: String?
    @State private var isError = false
    @State private var showingDelete = false
    let provider: APIProvider?
    let onSaved: () -> Void

    init(provider: APIProvider? = nil, onSaved: @escaping () -> Void) {
        self.provider = provider
        self.onSaved = onSaved
        _id = State(initialValue: provider?.id ?? UUID())
        _name = State(initialValue: provider?.name ?? "")
        _baseURL = State(initialValue: provider?.baseURL.absoluteString ?? "")
        _modelID = State(initialValue: provider?.defaultModelID ?? "")
        _streaming = State(initialValue: provider?.supportsStreaming ?? true)
    }

    var body: some View {
        Form {
            Section {
                TextField("名称", text: $name)
                TextField("服务地址", text: $baseURL)
                SecureField("API Key（可选）", text: $apiKey)
                if let provider {
                    if case .success(let url) = BaseURLNormalizer.validate(baseURL),
                       !ServiceConfiguration.sameOrigin(provider.baseURL, url) {
                        Text("地址已更改，如需鉴权请重新输入 Key。").font(.footnote)
                    } else if clearSavedKey {
                        Text("保存时将清除已保存的 API Key。").font(.footnote)
                    } else {
                        Text("留空保留已保存的 Key。").font(.footnote)
                    }
                    if !clearSavedKey {
                        Button("清除 Key", role: .destructive) {
                            apiKey = ""
                            clearSavedKey = true
                        }
                    }
                }
                TextField("模型 ID", text: $modelID)
                Toggle("流式回复", isOn: $streaming)
            }
            .disabled(busy)

            if let status {
                Label(status, systemImage: isError ? "exclamationmark.triangle" : "info.circle")
                    .font(.footnote)
                    .foregroundStyle(isError ? Color.orange : Color.secondary)
            }

            if busy { ProgressView() }
            Button("测试连接") { run(test: true) }
                .disabled(busy)
            Button("保存并选用") { run(test: false) }
                .disabled(busy)
            if provider != nil {
                Button("删除服务", role: .destructive) { showingDelete = true }
                    .disabled(busy)
            }
        }
        .navigationTitle(provider == nil ? "添加服务" : "编辑服务")
        .alert("删除此服务？", isPresented: $showingDelete) {
            Button("删除", role: .destructive) { delete() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("此手表上的服务、模型和 API Key 都会被移除。")
        }
    }

    private func run(test: Bool) {
        guard !busy else { return }
        busy = true
        status = nil
        Task {
            defer { busy = false }
            do {
                let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
                let modelName = modelID.trimmingCharacters(in: .whitespacesAndNewlines)
                let url = try BaseURLNormalizer.validate(baseURL).get()
                guard !title.isEmpty, test || !modelName.isEmpty else {
                    status = "请填写服务名称和模型 ID。"
                    isError = true
                    return
                }

                let store = container.configurationStore
                let services = ServiceConfiguration(store: store, secrets: container.secrets)
                var draft = provider ?? APIProvider(id: id, name: title, baseURL: url)
                draft.name = title
                draft.baseURL = url
                draft.supportsStreaming = streaming
                if draft.apiKeyReference.isEmpty {
                    draft.apiKeyReference = SecretStoreKeys.apiKeyReference(for: id)
                }
                draft.updatedAt = Date()

                if test {
                    let key = try services.credential(
                        for: draft, entered: apiKey, previousURL: provider?.baseURL, clearSavedKey: clearSavedKey
                    )
                    let result = try await container.client.test(provider: draft, apiKey: key)
                    status = result.message ?? "服务已响应，返回 \(result.modelCount) 个模型。"
                    isError = false
                } else {
                    draft.defaultModelID = modelName
                    let identifier = ModelIdentifier(providerID: id, modelID: modelName)
                    var model = try await store.fetchModels().first(where: { $0.id == identifier })
                        ?? AIModel(id: identifier, isManual: true)
                    model.isHidden = false
                    model.modifiedAt = Date()
                    try await services.save(
                        draft, enteredKey: apiKey, previousURL: provider?.baseURL, clearSavedKey: clearSavedKey, models: [model]
                    )
                    apiKey = ""
                    container.preferencesStore.update { $0.defaultModelID = identifier }
                    onSaved()
                    dismiss()
                }
            } catch {
                status = error.localizedDescription
                isError = true
            }
        }
    }

    private func delete() {
        guard let provider else { return }
        busy = true
        Task {
            defer { busy = false }
            do {
                try container.secrets.remove(provider.apiKeyReference)
                try await container.configurationStore.deleteProvider(id: provider.id)
                if container.preferencesStore.preferences.defaultModelID?.providerID == provider.id {
                    container.preferencesStore.update { $0.defaultModelID = nil }
                }
                onSaved()
                dismiss()
            } catch {
                status = error.localizedDescription
                isError = true
            }
        }
    }
}
