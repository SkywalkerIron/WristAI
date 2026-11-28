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
                    subtitle: "添加一个 OpenAI 兼容的接口地址和 API Key，就可以开始对话了。",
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
                            } else {
                                Text("缺少 API Key")
                                    .font(.caption2)
                                    .padding(.horizontal, 4)
                                    .background(.orange.opacity(0.15), in: Capsule())
                                    .foregroundStyle(.orange)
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
                try await container.configurationStore.deleteProvider(id: provider.id)
                try await container.configurationStore.deleteModels(providerID: provider.id)
                try? container.secrets.remove(provider.apiKeyReference)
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

    @State private var showingAdvanced = false

    public init(provider: APIProvider? = nil, onSaved: (() -> Void)? = nil) {
        self.provider = provider
        self.isNew = provider == nil
        self.onSaved = onSaved
    }

    private var navigationTitleText: String {
        isNew ? "添加服务" : "编辑服务"
    }

    public var body: some View {
        Form {
            Section("基本信息") {
                TextField("名称", text: $viewModel.name)
                TextField("Base URL", text: $viewModel.baseURLString)
                    .keyboardType(.URL)
                    .textContentType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                if viewModel.isPlainHTTP {
                    // http 现在允许（自建端点 / 局域网），但 API Key 会明文上行。
                    Label("这是 http 地址，API Key 会以明文发送；能上 https 就用 https。",
                          systemImage: "exclamationmark.triangle")
                        .font(.caption2)
                        .foregroundStyle(.orange)
                }
                SecureField("API Key", text: $viewModel.apiKey)
                    .textContentType(.password)
                    .autocorrectionDisabled()
                if !isNew {
                    Text("留空则保留已保存的 API Key。")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Toggle("支持流式输出", isOn: $viewModel.supportsStreaming)
            }

            Section("模型参数") {
                Slider(value: $viewModel.temperature, in: 0...2, step: 0.1) {
                    Text("温度")
                } minimumValueLabel: {
                    Text("0").font(.caption2)
                } maximumValueLabel: {
                    Text("2").font(.caption2)
                }
                Slider(value: $viewModel.topP, in: 0...1, step: 0.01) {
                    Text("Top P")
                } minimumValueLabel: {
                    Text("0").font(.caption2)
                } maximumValueLabel: {
                    Text("1").font(.caption2)
                }
                Stepper(value: $viewModel.maxTokens, in: 100...100000, step: 100) {
                    Text("最大输出: \(viewModel.maxTokens)")
                }
            }

            Section {
                DisclosureGroup("高级设置", isExpanded: $showingAdvanced) {
                    Stepper(value: $viewModel.timeoutSeconds, in: 5...300, step: 5) {
                        Text("超时时间: \(Int(viewModel.timeoutSeconds)) 秒")
                    }
                    Toggle("推理模型", isOn: $viewModel.isReasoningCapable)
                    Toggle("有 /models 接口", isOn: $viewModel.modelsEndpointAvailable)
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
                        Text("延迟 \(latency) ms")
                            .font(.caption)
                    }
                    if result.modelCount > 0 {
                        Text("发现 \(result.modelCount) 个模型")
                            .font(.caption)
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
        .navigationTitle(navigationTitleText)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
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
        .onAppear {
            viewModel.configure(with: container)
            if let provider {
                viewModel.load(from: provider)
            }
        }
    }
}

@MainActor
public final class ProviderEditViewModel: ObservableObject {
    @Published var name = ""
    @Published var baseURLString = ""
    @Published var apiKey = ""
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

    private var container: AppContainer?
    private var providerID: UUID?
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
        providerID = provider.id
        name = provider.name
        baseURLString = provider.baseURL.absoluteString
        supportsStreaming = provider.supportsStreaming
        temperature = provider.defaultParameters.temperature ?? 0.7
        topP = provider.defaultParameters.topP ?? 1.0
        maxTokens = provider.defaultParameters.maxTokens ?? 4096
        timeoutSeconds = provider.timeoutSeconds
        isReasoningCapable = provider.isReasoningCapable
        modelsEndpointAvailable = provider.modelsEndpointAvailable
    }

    public var isValid: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !baseURLString.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Drives the "unencrypted" hint under the Base URL field.
    public var isPlainHTTP: Bool {
        baseURLString.trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .hasPrefix("http://")
    }

    /// Persists the form. Returns `true` when the caller may dismiss.
    public func save() async -> Bool {
        guard let container else { return false }
        error = nil

        let url: URL
        switch BaseURLNormalizer.validate(baseURLString) {
        case .success(let validated):
            url = validated
        case .failure(let validationError):
            error = validationError.errorDescription
            return false
        }

        isSaving = true
        defer { isSaving = false }

        let id = providerID ?? UUID()
        var provider = original ?? APIProvider(id: id, name: name, baseURL: url)
        provider.name = name
        provider.baseURL = url
        provider.apiKeyReference = SecretStoreKeys.apiKeyReference(for: id)
        provider.timeoutSeconds = timeoutSeconds
        provider.defaultParameters = ModelParameters(
            temperature: temperature,
            topP: topP,
            maxTokens: maxTokens
        )
        provider.supportsStreaming = supportsStreaming
        provider.isReasoningCapable = isReasoningCapable
        provider.modelsEndpointAvailable = modelsEndpointAvailable
        provider.updatedAt = Date()
        if providerID == nil {
            let count = (try? await container.configurationStore.fetchProviders())?.count ?? 0
            provider.sortOrder = count
        }

        if !apiKey.isEmpty {
            do {
                try container.secrets.set(apiKey, for: provider.apiKeyReference)
            } catch {
                self.error = "保存 API Key 失败：\(error.localizedDescription)"
                return false
            }
        }

        do {
            try await container.configurationStore.saveProvider(provider)
            self.providerID = provider.id
            self.original = provider
            self.apiKey = ""
            return true
        } catch {
            self.error = "保存失败：\(APIError.from(error).errorDescription)"
            return false
        }
    }

    public func testConnectivity() async {
        guard let container else { return }
        let url: URL
        switch BaseURLNormalizer.validate(baseURLString) {
        case .success(let validated):
            url = validated
        case .failure(let validationError):
            error = validationError.errorDescription
            return
        }

        isTesting = true
        defer { isTesting = false }
        testResult = nil

        let id = providerID ?? UUID()
        let reference = SecretStoreKeys.apiKeyReference(for: id)
        var provider = original ?? APIProvider(id: id, name: name, baseURL: url)
        provider.baseURL = url
        provider.apiKeyReference = reference

        // Prefer the key typed into the form; fall back to the stored secret.
        let stored = try? container.secrets.get(reference)
        let key = apiKey.isEmpty ? (stored ?? "") : apiKey
        guard !key.isEmpty else {
            error = "请先填写 API Key"
            return
        }

        do {
            testResult = try await container.client.test(provider: provider, apiKey: key)
            error = nil
        } catch {
            self.error = APIError.from(error).errorDescription
        }
    }
}
