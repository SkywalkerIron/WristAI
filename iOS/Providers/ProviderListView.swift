import SwiftUI
import Combine

/// API provider list and editor.
public struct ProviderListView: View {
    @EnvironmentObject private var container: AppContainer
    @StateObject private var viewModel = ProviderListViewModel()
    @State private var editingProvider: APIProvider?

    public init() {}

    public var body: some View {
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
                            if provider.hasAPIKey {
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
                    editingProvider = nil
                } label: {
                    Label("添加服务", systemImage: "plus")
                }
            }
        }
        .navigationTitle("API 服务")
        .navigationDestination(for: APIProvider.self) { provider in
            ProviderEditView(provider: provider)
        }
        .onAppear {
            viewModel.configure(with: container)
            viewModel.refresh()
        }
    }
}

@MainActor
public final class ProviderListViewModel: ObservableObject {
    @Published var providers: [APIProvider] = []

    private var container: AppContainer?

    public func configure(with container: AppContainer) {
        self.container = container
    }

    public func refresh() {
        guard let container else { return }
        Task {
            let providers = try await container.configurationStore.fetchProviders()
            await MainActor.run {
                self.providers = providers
            }
        }
    }

    public func delete(_ provider: APIProvider) {
        guard let container else { return }
        Task {
            try await container.configurationStore.deleteProvider(id: provider.id)
            try await container.configurationStore.deleteModels(providerID: provider.id)
            refresh()
        }
    }

    public func move(from source: IndexSet, to destination: Int) {
        providers.move(fromOffsets: source, toOffset: destination)
        guard let container else { return }
        Task {
            for index in providers.indices {
                var updated = providers[index]
                updated.sortOrder = index
                try await container.configurationStore.saveProvider(updated)
            }
        }
    }
}

/// Provider editor form.
public struct ProviderEditView: View {
    @EnvironmentObject private var container: AppContainer
    @StateObject private var viewModel = ProviderEditViewModel()

    let provider: APIProvider?
    let isNew: Bool

    @State private var showingAdvanced = false

    public init(provider: APIProvider? = nil) {
        self.provider = provider
        self.isNew = provider == nil
    }

    public var body: some View {
        Form {
            Section("基本信息") {
                TextField("名称", text: $viewModel.name)
                TextField("Base URL", text: $viewModel.baseURLString)
                    .keyboardType(.URL)
                    .textContentType(.URL)
                    .autocorrectionDisabled()
                SecureField("API Key", text: $viewModel.apiKey)
                    .autocorrectionDisabled()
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
                    viewModel.testConnectivity()
                } label: {
                    Label("测试连通性", systemImage: "network")
                }
                if let result = viewModel.testResult {
                    Label(result.message ?? "测试通过", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(result.message == nil ? .green : .orange)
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
        .navigationTitle(isNew ? "添加服务" : "编辑服务")
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("保存") { viewModel.save() }
                    .disabled(!viewModel.isValid)
            }
        }
        .onAppear {
            if let provider {
                viewModel.load(from: provider)
            }
            viewModel.configure(with: container)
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

    private var container: AppContainer?
    private var providerID: UUID?

    public func configure(with container: AppContainer) {
        self.container = container
    }

    public func load(from provider: APIProvider) {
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
        !name.isEmpty && !baseURLString.isEmpty
    }

    public func save() {
        guard let container else { return }
        error = nil

        let baseURLResult = BaseURLNormalizer.validate(baseURLString)
        guard case .success(let url) = baseURLResult else {
            error = "Base URL 格式不正确"
            return
        }

        let id = providerID ?? UUID()
        var provider = APIProvider(
            id: id,
            name: name,
            baseURL: url,
            apiKeyReference: SecretStoreKeys.apiKeyReference(for: id),
            customHeaders: [:],
            timeoutSeconds: timeoutSeconds,
            defaultModelID: nil,
            defaultParameters: ModelParameters(
                temperature: temperature,
                topP: topP,
                maxTokens: maxTokens
            ),
            supportsStreaming: supportsStreaming,
            isReasoningCapable: isReasoningCapable,
            modelsEndpointAvailable: modelsEndpointAvailable
        )

        Task {
            if providerID == nil {
                provider.sortOrder = (try await container.configurationStore.fetchProviders()).count
            }
            if !apiKey.isEmpty {
                try await container.secrets.set(apiKey, for: provider.apiKeyReference)
            }
            try await container.configurationStore.saveProvider(provider)
        }
    }

    public func testConnectivity() {
        guard let container else { return }
        let baseURLResult = BaseURLNormalizer.validate(baseURLString)
        guard case .success(let url) = baseURLResult else {
            error = "Base URL 格式不正确"
            return
        }
        let id = providerID ?? UUID()
        let reference = SecretStoreKeys.apiKeyReference(for: id)
        let provider = APIProvider(id: id, name: name, baseURL: url, apiKeyReference: reference)

        Task {
            let apiKey = (try await container.secrets.get(reference)) ?? ""
            let result = try await container.client.test(provider: provider, apiKey: apiKey)
            await MainActor.run { testResult = result }
        }
    }
}
