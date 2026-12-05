import SwiftUI
import Combine

/// API provider list and editor. Pushed from 设置, so it deliberately does not
/// create its own `NavigationStack`.
public struct ProviderListView: View {
    @EnvironmentObject private var container: AppContainer
    @StateObject private var viewModel = ProviderListViewModel()
    @State private var showingAdd = false

    public init() {}

    public var body: some View {
        Group {
            if viewModel.isLoading && viewModel.providers.isEmpty {
                LoadingStateView()
            } else if viewModel.providers.isEmpty {
                EmptyStateView(
                    title: "还没有 API 服务",
                    subtitle: "添加一个 OpenAI 兼容的接口地址，就可以开始对话了。",
                    icon: "server.rack",
                    actionTitle: "添加服务",
                    action: { showingAdd = true }
                )
            } else {
                listContent
            }
        }
        .navigationTitle("API 服务")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                if !viewModel.providers.isEmpty {
                    EditButton()
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showingAdd = true
                } label: {
                    Image(systemName: "plus")
                }
            }
        }
        .navigationDestination(for: APIProvider.self) { provider in
            ProviderEditView(provider: provider, onSaved: { viewModel.refresh() })
        }
        .navigationDestination(isPresented: $showingAdd) {
            ProviderEditView(provider: nil, onSaved: { viewModel.refresh() })
        }
        .onAppear {
            viewModel.configure(with: container)
            viewModel.refresh()
        }
        .alert("错误", isPresented: $viewModel.showError) {
            Button("好", role: .cancel) {}
        } message: {
            Text(viewModel.errorMessage ?? "未知错误")
        }
    }

    private var listContent: some View {
        List {
            ForEach(viewModel.providers) { provider in
                NavigationLink(value: provider) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(provider.name)
                            .font(.headline)
                        Text(provider.baseURL.absoluteString)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        HStack(spacing: 4) {
                            if viewModel.keyedProviderIDs.contains(provider.id) {
                                Image(systemName: "lock.fill")
                                    .font(.caption2)
                                    .foregroundStyle(.green)
                            }
                            if !provider.supportsStreaming {
                                Text("非流式")
                                    .font(.caption2)
                                    .padding(.horizontal, 4)
                                    .background(.secondary.opacity(0.15), in: Capsule())
                            }
                        }
                    }
                }
                .swipeActions {
                    Button("删除", role: .destructive) {
                        viewModel.delete(provider)
                    }
                }
            }
            .onMove { viewModel.move(from: $0, to: $1) }

            Section {
                Button {
                    showingAdd = true
                } label: {
                    Label("添加服务", systemImage: "plus")
                }
            }
        }
        .refreshable { viewModel.refresh() }
    }
}

@MainActor
public final class ProviderListViewModel: ObservableObject {
    @Published var providers: [APIProvider] = []
    /// `apiKeyReference` is always non-empty; only a Keychain lookup proves a
    /// key exists. Cache the result for the list rows.
    @Published var keyedProviderIDs: Set<UUID> = []
    @Published var isLoading = false
    @Published var showError = false
    @Published var errorMessage: String?

    private var container: AppContainer?

    public func configure(with container: AppContainer) {
        self.container = container
    }

    public func refresh() {
        guard let container else { return }
        isLoading = true
        Task {
            do {
                let providers = try await container.configurationStore.fetchProviders()
                var keyed: Set<UUID> = []
                for provider in providers {
                    let stored = try? container.secrets.get(provider.apiKeyReference)
                    if let stored, !stored.isEmpty {
                        keyed.insert(provider.id)
                    }
                }
                self.providers = providers
                self.keyedProviderIDs = keyed
            } catch {
                self.presentError("加载服务失败：\(APIError.from(error).errorDescription)")
            }
            self.isLoading = false
        }
    }

    public func delete(_ provider: APIProvider) {
        guard let container else { return }
        Task {
            do {
                try container.secrets.remove(provider.apiKeyReference)
                try await container.configurationStore.deleteProvider(id: provider.id)
                self.providers.removeAll { $0.id == provider.id }
                self.keyedProviderIDs.remove(provider.id)
            } catch {
                self.presentError("删除服务失败：\(APIError.from(error).errorDescription)")
            }
            self.refresh()
        }
    }

    public func move(from source: IndexSet, to destination: Int) {
        providers.move(fromOffsets: source, toOffset: destination)
        guard let container else { return }
        let ordered = providers
        Task {
            for index in ordered.indices {
                var updated = ordered[index]
                updated.sortOrder = index
                updated.updatedAt = Date()
                do {
                    try await container.configurationStore.saveProvider(updated)
                } catch {
                    self.presentError("保存排序失败：\(APIError.from(error).errorDescription)")
                    break
                }
            }
        }
    }

    private func presentError(_ message: String) {
        errorMessage = message
        showError = true
    }
}

/// Provider editor form.
public struct ProviderEditView: View {
    @EnvironmentObject private var container: AppContainer
    @Environment(\.dismiss) private var dismiss
    @StateObject private var viewModel = ProviderEditViewModel()

    let provider: APIProvider?
    let isNew: Bool
    let onSaved: (() -> Void)?
    let onReady: ((AIModel) -> Void)?

    @State private var showingAdvanced = false

    public init(provider: APIProvider? = nil, onSaved: (() -> Void)? = nil, onReady: ((AIModel) -> Void)? = nil) {
        self.provider = provider
        self.isNew = provider == nil
        self.onSaved = onSaved
        self.onReady = onReady
    }

    private var navigationTitleText: String {
        isNew ? "添加服务" : "编辑服务"
    }

    public var body: some View {
        Form {
            Section(onReady == nil ? "基本信息" : "1. 填写服务") {
                TextField("名称", text: $viewModel.name)
                TextField("Base URL", text: $viewModel.baseURLString)
                    .keyboardType(.URL)
                    .textContentType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                SecureField("API Key（可选）", text: $viewModel.apiKey)
                    .textContentType(.password)
                    .autocorrectionDisabled()
                Group {
                    if viewModel.originChanged {
                        Text("地址已更改，如需鉴权请重新输入 Key。")
                    } else if viewModel.clearSavedKey {
                        Text("保存时将清除已保存的 API Key。")
                    } else if !isNew {
                        Text("留空保留已保存的 Key；该服务不需要鉴权时请点“清除 Key”。")
                    } else {
                        Text("不需要鉴权的服务可留空。")
                    }
                }
                .font(.caption2)
                .foregroundStyle(.secondary)
                if !isNew && !viewModel.clearSavedKey {
                    Button("清除 Key", role: .destructive) {
                        viewModel.apiKey = ""
                        viewModel.clearSavedKey = true
                        viewModel.resetSetupModels()
                    }
                    .accessibilityLabel("清除已保存的 API Key")
                }
                Toggle("支持流式输出", isOn: $viewModel.supportsStreaming)
            }
            .disabled(viewModel.isTesting || viewModel.isSaving)

            if onReady != nil { setupModelSection }

            if onReady == nil {
                Section("模型参数") {
                    Toggle("覆盖 Temperature", isOn: $viewModel.overrideTemperature)
                    if viewModel.overrideTemperature {
                        Slider(value: $viewModel.temperature, in: 0...2, step: 0.1) {
                            Text("Temperature \(viewModel.temperature, format: .number.precision(.fractionLength(1)))")
                        }
                    }
                    Toggle("覆盖 Top P", isOn: $viewModel.overrideTopP)
                    if viewModel.overrideTopP {
                        Slider(value: $viewModel.topP, in: 0...1, step: 0.01) {
                            Text("Top P \(viewModel.topP, format: .number.precision(.fractionLength(2)))")
                        }
                    }
                    Toggle("覆盖最大输出", isOn: $viewModel.overrideMaxTokens)
                    if viewModel.overrideMaxTokens {
                        Stepper("最大输出 \(viewModel.maxTokens)", value: $viewModel.maxTokens, in: 1...100_000, step: 100)
                    }
                }

                Section {
                    DisclosureGroup("高级设置", isExpanded: $showingAdvanced) {
                        Stepper(value: $viewModel.timeoutSeconds, in: 5...300, step: 5) {
                            Text("超时时间 \(Int(viewModel.timeoutSeconds)) 秒")
                        }
                        Toggle("推理模型", isOn: $viewModel.isReasoningCapable)
                        Toggle("有 /models 接口", isOn: $viewModel.modelsEndpointAvailable)
                        TextField("此服务的默认模型 ID", text: $viewModel.providerDefaultModelID)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        TextField("推理强度（可留空）", text: $viewModel.reasoningEffort)
                            .textInputAutocapitalization(.never)
                        Picker("发送思考开关", selection: $viewModel.enableThinking) {
                            Text("省略").tag(nil as Bool?)
                            Text("开启").tag(Optional(true))
                            Text("关闭").tag(Optional(false))
                        }
                        TextField("自定义请求头", text: $viewModel.customHeaders, axis: .vertical)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        Text("每行一个「名称: 值」，只用于非敏感元数据。API Key 请填在密码框。")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }

                Section {
                    Button {
                        Task { await viewModel.testConnectivity() }
                    } label: {
                        HStack {
                            Label("测试连通性", systemImage: "network")
                            if viewModel.isTesting {
                                Spacer()
                                ProgressView()
                            }
                        }
                    }
                    .disabled(viewModel.isTesting)

                    if let result = viewModel.testResult {
                        Label(
                            result.message ?? "测试通过",
                            systemImage: result.message == nil ? "checkmark.circle.fill" : "exclamationmark.triangle.fill"
                        )
                        .foregroundStyle(result.message == nil ? Color.green : Color.orange)
                        if let latency = result.latencyMilliseconds {
                            Text("延迟 \(latency) ms").font(.caption)
                        }
                        if result.modelCount > 0 {
                            Text("发现 \(result.modelCount) 个模型").font(.caption)
                        }
                    }
                }

            }

            if let error = viewModel.error {
                Section {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red)
                }
            }
        }
        .onChange(of: viewModel.baseURLString) { viewModel.resetSetupModels() }
        .onChange(of: viewModel.apiKey) { viewModel.resetSetupModels() }
        .navigationTitle(navigationTitleText)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                if onReady == nil {
                    Button("保存") {
                        Task {
                            if await viewModel.save() {
                                onSaved?()
                                dismiss()
                            }
                        }
                    }
                    .disabled(!viewModel.isValid || viewModel.isSaving)
                }
            }
        }
        .onAppear {
            viewModel.configure(with: container)
            if let provider {
                viewModel.load(from: provider)
            }
        }
    }

    private var setupModelSection: some View {
        Section("2. 测试连接并选择模型") {
            Button {
                Task { await viewModel.loadSetupModels() }
            } label: {
                HStack {
                    Label("测试并获取模型", systemImage: "network")
                    if viewModel.isTesting {
                        Spacer()
                        ProgressView()
                    }
                }
            }
            .disabled(viewModel.isTesting || !viewModel.isValid)

            if !viewModel.setupModels.isEmpty {
                Picker("模型", selection: $viewModel.selectedSetupModelID) {
                    Text("手动输入").tag(nil as ModelIdentifier?)
                    ForEach(viewModel.setupModels) { model in
                        Text(model.displayName).tag(Optional(model.id))
                    }
                }
            }
            if viewModel.selectedSetupModelID == nil {
                TextField("模型 ID", text: $viewModel.manualModelID)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Text("服务没有模型列表时，填写服务商提供的模型 ID。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Button("开始对话") {
                Task {
                    guard let model = viewModel.setupModel,
                          await viewModel.save(model: model) else { return }
                    onReady?(model)
                    dismiss()
                }
            }
            .disabled(!viewModel.isValid || viewModel.setupModel == nil || viewModel.isSaving || viewModel.isTesting)
        }
    }

}

@MainActor
public final class ProviderEditViewModel: ObservableObject {
    @Published var name = ""
    @Published var baseURLString = ""
    @Published var apiKey = ""
    @Published var clearSavedKey = false
    @Published var supportsStreaming = true
    @Published var temperature: Double = 0.7
    @Published var topP: Double = 1.0
    @Published var maxTokens: Int = 4096
    @Published var timeoutSeconds: Double = 60
    @Published var isReasoningCapable = false
    @Published var modelsEndpointAvailable = true
    @Published var error: String?
    @Published var testResult: ConnectivityTestResult?
    @Published var isTesting = false
    @Published var isSaving = false
    @Published var setupModels: [AIModel] = []
    private var setupEndpointUnavailable = false
    @Published var selectedSetupModelID: ModelIdentifier?
    @Published var manualModelID = ""
    @Published var overrideTemperature = false
    @Published var overrideTopP = false
    @Published var overrideMaxTokens = false
    @Published var providerDefaultModelID = ""
    @Published var reasoningEffort = ""
    @Published var enableThinking: Bool?
    @Published var customHeaders = ""

    private var container: AppContainer?
    private let newProviderID = UUID()
    /// Snapshot of the persisted row. Editing must not reset fields the form
    /// does not expose (sortOrder, custom headers, createdAt, default model).
    private var original: APIProvider?
    private var hasLoaded = false

    public func configure(with container: AppContainer) {
        self.container = container
    }

    public func load(from provider: APIProvider) {
        guard !hasLoaded else { return }
        hasLoaded = true
        original = provider
        name = provider.name
        baseURLString = provider.baseURL.absoluteString
        supportsStreaming = provider.supportsStreaming
        overrideTemperature = provider.defaultParameters.temperature != nil
        overrideTopP = provider.defaultParameters.topP != nil
        overrideMaxTokens = provider.defaultParameters.maxTokens != nil
        temperature = provider.defaultParameters.temperature ?? 0.7
        topP = provider.defaultParameters.topP ?? 1.0
        maxTokens = provider.defaultParameters.maxTokens ?? 4096
        timeoutSeconds = provider.timeoutSeconds
        isReasoningCapable = provider.isReasoningCapable
        modelsEndpointAvailable = provider.modelsEndpointAvailable
        providerDefaultModelID = provider.defaultModelID ?? ""
        reasoningEffort = provider.defaultParameters.reasoningEffort ?? ""
        enableThinking = provider.defaultParameters.enableThinking
        customHeaders = SecretRedactor.safeMetadataHeaders(provider.customHeaders)
            .sorted { $0.key < $1.key }.map { "\($0.key): \($0.value)" }.joined(separator: "\n")
    }

    var originChanged: Bool {
        guard let original, case .success(let url) = BaseURLNormalizer.validate(baseURLString) else { return false }
        return !ServiceConfiguration.sameOrigin(original.baseURL, url)
    }

    public var isValid: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !baseURLString.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var setupModel: AIModel? {
        if let selected = setupModels.first(where: { $0.id == selectedSetupModelID }) {
            return selected
        }
        let id = manualModelID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !id.isEmpty else { return nil }
        return AIModel(
            id: ModelIdentifier(providerID: original?.id ?? newProviderID, modelID: id),
            isManual: true
        )
    }

    private func draftProvider() throws -> APIProvider {
        let url = try BaseURLNormalizer.validate(baseURLString).get()
        var provider = original ?? APIProvider(id: newProviderID, name: name, baseURL: url)
        provider.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        provider.baseURL = url
        if provider.apiKeyReference.isEmpty {
            provider.apiKeyReference = SecretStoreKeys.apiKeyReference(for: provider.id)
        }
        provider.timeoutSeconds = timeoutSeconds
        let modelID = providerDefaultModelID.trimmingCharacters(in: .whitespacesAndNewlines)
        provider.defaultModelID = modelID.isEmpty ? nil : modelID
        let effort = reasoningEffort.trimmingCharacters(in: .whitespacesAndNewlines)
        provider.defaultParameters.reasoningEffort = effort.isEmpty ? nil : effort
        provider.defaultParameters.enableThinking = enableThinking
        provider.customHeaders = try parsedMetadataHeaders()
        provider.defaultParameters.temperature = overrideTemperature ? temperature : nil
        provider.defaultParameters.topP = overrideTopP ? topP : nil
        provider.defaultParameters.maxTokens = overrideMaxTokens ? maxTokens : nil
        provider.supportsStreaming = supportsStreaming
        provider.isReasoningCapable = isReasoningCapable
        provider.modelsEndpointAvailable = modelsEndpointAvailable
        provider.updatedAt = Date()
        return provider
    }

    private func parsedMetadataHeaders() throws -> [String: String] {
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        var headers: [String: String] = [:]
        var names: Set<String> = []
        for line in customHeaders.split(whereSeparator: \.isNewline) {
            let pair = line.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
            guard pair.count == 2 else { throw HeaderError.invalid }
            let name = pair[0].trimmingCharacters(in: .whitespaces)
            let value = pair[1].trimmingCharacters(in: .whitespaces)
            guard !SecretRedactor.safeMetadataHeaders([name: value]).isEmpty,
                  (key.isEmpty || !value.contains(key)), names.insert(name.lowercased()).inserted else {
                throw HeaderError.invalid
            }
            headers[name] = value
        }
        return headers
    }

    private enum HeaderError: LocalizedError {
        case invalid

        var errorDescription: String? {
            "请检查自定义请求头。每行使用不同的合法名称，并移除 Key、认证和 Cookie 等敏感字段。"
        }
    }

    public func save(model: AIModel? = nil) async -> Bool {
        guard let container, !isSaving else { return false }
        isSaving = true
        error = nil
        defer { isSaving = false }
        do {
            var provider = try draftProvider()
            if original == nil {
                provider.sortOrder = try await container.configurationStore.fetchProviders().count
            }
            if let model {
                provider.defaultModelID = model.modelID
                provider.modelsEndpointAvailable = !setupEndpointUnavailable
            }
            var models = setupModels
            if let model, !models.contains(where: { $0.id == model.id }) {
                models.append(model)
            }
            let services = ServiceConfiguration(store: container.configurationStore, secrets: container.secrets)
            try await services.save(
                provider, enteredKey: apiKey, previousURL: original?.baseURL, clearSavedKey: clearSavedKey, models: models
            )
            original = try? await container.configurationStore.fetchProviders().first { $0.id == provider.id }
            clearSavedKey = false
            apiKey = ""
            if let model {
                container.preferencesStore.update { $0.defaultModelID = model.id }
            }
            container.syncCoordinator.pushConfiguration()
            return true
        } catch {
            self.error = error.localizedDescription
            return false
        }
    }

    public func testConnectivity() async {
        guard let container, !isTesting else { return }
        isTesting = true
        defer { isTesting = false }
        testResult = nil
        error = nil
        do {
            let (provider, key) = try connectionDetails()
            testResult = try await container.client.test(provider: provider, apiKey: key)
        } catch {
            self.error = error.localizedDescription
        }
    }

    func loadSetupModels() async {
        guard let container, !isTesting else { return }
        isTesting = true
        error = nil
        resetSetupModels()
        defer { isTesting = false }
        do {
            let (provider, key) = try connectionDetails()
            let models = try await container.client.fetchModels(provider: provider, apiKey: key)
            guard !models.isEmpty else { throw APIError.noModelsAvailable }
            setupModels = models
            selectedSetupModelID = models.first?.id
        } catch {
            switch error as? APIError {
            case .http(status: 404, message: _), .http(status: 405, message: _), .modelNotFound:
                setupEndpointUnavailable = true
                self.error = "服务器已响应。请从服务商处取得模型 ID 并手动填写。"
            default:
                self.error = error.localizedDescription
            }
        }
    }

    func resetSetupModels() {
        setupEndpointUnavailable = false
        setupModels = []
        selectedSetupModelID = nil
    }

    private func connectionDetails() throws -> (APIProvider, String) {
        guard let container else { throw APIError.notConfigured }
        let provider = try draftProvider()
        let services = ServiceConfiguration(store: container.configurationStore, secrets: container.secrets)
        let key = try services.credential(
            for: provider, entered: apiKey, previousURL: original?.baseURL, clearSavedKey: clearSavedKey
        )
        return (provider, key)
    }
}
