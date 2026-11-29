import SwiftUI
import Combine

/// Model list screen with search, favorites and provider grouping.
public struct ModelListView: View {
    @EnvironmentObject private var container: AppContainer
    @StateObject private var viewModel = ModelListViewModel()
    @State private var showingAddModel = false
    @State private var editingModel: AIModel?

    public init() {}

    public var body: some View {
        NavigationStack {
            Group {
                if viewModel.isLoading && viewModel.models.isEmpty {
                    LoadingStateView()
                } else if viewModel.models.isEmpty {
                    EmptyStateView(
                        title: "还没有模型",
                        subtitle: "先在「设置 → API 服务」添加服务，再获取模型列表；也可以手动添加模型 ID。",
                        icon: "cpu",
                        actionTitle: emptyActionTitle,
                        action: {
                            if viewModel.providers.isEmpty {
                                showingAddModel = true
                            } else {
                                viewModel.fetchModelsFromProviders()
                            }
                        }
                    )
                } else {
                    listContent
                }
            }
            .navigationTitle("模型")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button {
                            viewModel.fetchModelsFromProviders()
                        } label: {
                            Label("从服务获取模型", systemImage: "arrow.triangle.2.circlepath")
                        }
                        .disabled(viewModel.isSyncing || viewModel.providers.isEmpty)

                        Button {
                            showingAddModel = true
                        } label: {
                            Label("手动添加模型", systemImage: "plus")
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                }
            }
            .searchable(text: $viewModel.searchText, prompt: "搜索模型")
            .sheet(isPresented: $showingAddModel, onDismiss: { viewModel.refresh() }) {
                AddModelView()
            }
            .sheet(item: $editingModel, onDismiss: { viewModel.refresh() }) { model in
                EditModelView(model: model)
            }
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

    private var emptyActionTitle: String {
        viewModel.providers.isEmpty ? "手动添加模型" : "从服务获取模型"
    }

    private var listContent: some View {
        List {
            if !viewModel.searchText.isEmpty && viewModel.visibleModels.isEmpty {
                Text("没有匹配的模型")
                    .foregroundStyle(.secondary)
            }
            if viewModel.isSyncing {
                HStack(spacing: AppSpacing.s) {
                    ProgressView()
                    Text("正在获取模型列表…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            if let message = viewModel.syncMessage {
                Label(message, systemImage: "checkmark.circle.fill")
                    .font(.caption)
                    .foregroundStyle(.green)
            }
            if !viewModel.favorites.isEmpty {
                Section("收藏") {
                    modelRows(viewModel.favorites)
                }
            }
            ForEach(viewModel.providerGroups) { provider in
                Section(provider.name) {
                    modelRows(viewModel.models(for: provider))
                }
            }
            if !viewModel.hiddenModels.isEmpty {
                Section("已隐藏") {
                    modelRows(viewModel.hiddenModels)
                }
            }
        }
        .refreshable { viewModel.refresh() }
    }

    @ViewBuilder
    private func modelRows(_ models: [AIModel]) -> some View {
        ForEach(models) { model in
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 4) {
                        Text(model.displayName)
                            .font(.body)
                            .lineLimit(1)
                        if viewModel.isDefault(model) {
                            Text("默认")
                                .font(.caption2)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(Color.green.opacity(0.2), in: Capsule())
                                .foregroundStyle(.green)
                        }
                    }
                    Text(model.modelID)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    viewModel.toggleFavorite(model)
                } label: {
                    Image(systemName: model.isFavorite ? "star.fill" : "star")
                        .font(.caption)
                        .foregroundStyle(model.isFavorite ? .yellow : .secondary)
                }
                .buttonStyle(.plain)
            }
            .contextMenu {
                Button("编辑模型", systemImage: "pencil") { editingModel = model }
            }
            .swipeActions {
                Button(model.isHidden ? "显示" : "隐藏") {
                    viewModel.toggleHidden(model)
                }
                .tint(.orange)
                Button("设为默认") {
                    viewModel.setDefault(model)
                }
                .tint(.green)
            }
        }
    }
}

@MainActor
public final class ModelListViewModel: ObservableObject {
    @Published var models: [AIModel] = []
    @Published var providers: [APIProvider] = []
    @Published var searchText = ""
    @Published var isLoading = false
    @Published var isSyncing = false
    @Published var syncMessage: String?
    @Published var defaultModelID: ModelIdentifier?
    @Published var showError = false
    @Published var errorMessage: String?

    private var container: AppContainer?

    public func configure(with container: AppContainer) {
        self.container = container
        self.defaultModelID = container.preferencesStore.preferences.defaultModelID
    }

    public var visibleModels: [AIModel] {
        let base = models.filter { !$0.isHidden }
        guard !searchText.isEmpty else { return base }
        let needle = searchText.lowercased()
        return base.filter {
            $0.displayName.lowercased().contains(needle)
                || $0.modelID.lowercased().contains(needle)
        }
    }

    public var favorites: [AIModel] {
        visibleModels.filter { $0.isFavorite }
    }

    public var hiddenModels: [AIModel] {
        guard searchText.isEmpty else { return [] }
        return models.filter { $0.isHidden }
    }

    public var providerGroups: [APIProvider] {
        let ids = Set(visibleModels.filter { !$0.isFavorite }.map { $0.providerID })
        return providers
            .filter { ids.contains($0.id) }
            .sorted { $0.sortOrder < $1.sortOrder }
    }

    public func models(for provider: APIProvider) -> [AIModel] {
        visibleModels.filter { $0.providerID == provider.id && !$0.isFavorite }
    }

    public func isDefault(_ model: AIModel) -> Bool {
        defaultModelID == model.id
    }

    public func refresh() {
        guard let container else { return }
        isLoading = true
        Task {
            do {
                let models = try await container.configurationStore.fetchModels()
                let providers = try await container.configurationStore.fetchProviders()
                self.models = models
                self.providers = providers
                self.defaultModelID = container.preferencesStore.preferences.defaultModelID
            } catch {
                self.presentError("加载模型失败：\(APIError.from(error).errorDescription)")
            }
            self.isLoading = false
        }
    }

    /// Pulls `/models` from every configured provider and merges the result with
    /// the stored rows so favorites, hidden flags and manual entries survive.
    public func fetchModelsFromProviders() {
        guard let container, !isSyncing else { return }
        isSyncing = true
        syncMessage = nil
        Task {
            var total = 0
            var failures: [String] = []
            do {
                let providers = try await container.configurationStore.fetchProviders()
                let existing = try await container.configurationStore.fetchModels()
                let services = ServiceConfiguration(store: container.configurationStore, secrets: container.secrets)
                for provider in providers where !provider.isArchived && provider.modelsEndpointAvailable {
                    do {
                        let apiKey = try services.credential(for: provider)
                        let fetched = try await container.client.fetchModels(provider: provider, apiKey: apiKey)
                        var byID: [ModelIdentifier: AIModel] = [:]
                        for model in existing {
                            byID[model.id] = model
                        }
                        let merged = fetched.map { fresh -> AIModel in
                            guard var known = byID[fresh.id] else { return fresh }
                            known.contextWindow = fresh.contextWindow ?? known.contextWindow
                            known.capabilities = fresh.capabilities
                            known.lastSeenAt = Date()
                            return known
                        }
                        try await container.configurationStore.saveModels(merged)
                        total += merged.count
                    } catch {
                        failures.append("\(provider.name)：\(APIError.from(error).errorDescription)")
                    }
                }
            } catch {
                failures.append(APIError.from(error).errorDescription)
            }
            self.isSyncing = false
            if total > 0 {
                self.syncMessage = "已获取 \(total) 个模型"
            }
            if total == 0 && failures.isEmpty {
                self.syncMessage = nil
                self.presentError("没有可获取的模型，请检查服务设置或手动添加模型。")
            }
            if !failures.isEmpty {
                self.presentError(failures.joined(separator: "\n"))
            }
            self.refresh()
        }
    }

    public func toggleFavorite(_ model: AIModel) {
        guard let container else { return }
        var copy = model
        copy.isFavorite.toggle()
        copy.modifiedAt = Date()
        let updated = copy
        if let index = models.firstIndex(where: { $0.id == model.id }) {
            models[index] = updated
        }
        Task {
            do {
                try await container.configurationStore.saveModels([updated])
            } catch {
                self.presentError("保存失败：\(APIError.from(error).errorDescription)")
                self.refresh()
            }
        }
    }

    public func toggleHidden(_ model: AIModel) {
        guard let container else { return }
        var copy = model
        copy.isHidden.toggle()
        copy.modifiedAt = Date()
        let updated = copy
        if let index = models.firstIndex(where: { $0.id == model.id }) {
            models[index] = updated
        }
        Task {
            do {
                try await container.configurationStore.saveModels([updated])
            } catch {
                self.presentError("保存失败：\(APIError.from(error).errorDescription)")
                self.refresh()
            }
        }
    }

    public func setDefault(_ model: AIModel) {
        guard let container else { return }
        container.preferencesStore.update { prefs in prefs.defaultModelID = model.id }
        defaultModelID = model.id
    }

    private func presentError(_ message: String) {
        errorMessage = message
        showError = true
    }
}

/// Manual model entry form.
public struct AddModelView: View {
    @EnvironmentObject private var container: AppContainer
    @Environment(\.dismiss) private var dismiss
    @State private var provider: APIProvider?
    @State private var providers: [APIProvider] = []
    @State private var modelID = ""
    @State private var displayName = ""
    @State private var error: String?
    @State private var isLoading = false

    public init() {}

    public var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("服务", selection: $provider) {
                        ForEach(providers) { provider in
                            Text(provider.name).tag(provider as APIProvider?)
                        }
                    }
                    TextField("模型 ID", text: $modelID)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                    TextField("显示名称（可选）", text: $displayName)
                } header: {
                    Text("手动添加模型")
                } footer: {
                    Text("如果服务没有提供 /models 接口，可以手动输入模型 ID。")
                }

                if providers.isEmpty {
                    Section {
                        Label("还没有 API 服务，请先在「设置 → API 服务」中添加。", systemImage: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                }

                if let error {
                    Section {
                        Label(error, systemImage: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle("添加模型")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") { save() }
                        .disabled(provider == nil || modelID.isEmpty || isLoading)
                }
            }
            .overlay {
                if isLoading {
                    ProgressView()
                }
            }
        }
        .onAppear(perform: loadProviders)
    }

    private func loadProviders() {
        guard providers.isEmpty else { return }
        Task {
            do {
                let stored = try await container.configurationStore.fetchProviders()
                self.providers = stored
                if self.provider == nil {
                    self.provider = stored.first
                }
                if stored.isEmpty {
                    self.error = "请先添加 API 服务"
                }
            } catch {
                self.error = "加载服务失败：\(APIError.from(error).errorDescription)"
            }
        }
    }

    private func save() {
        guard let provider else { return }
        let trimmedID = modelID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedID.isEmpty else { return }
        let identifier = ModelIdentifier(providerID: provider.id, modelID: trimmedID)
        let model = AIModel(
            id: identifier,
            displayName: displayName.isEmpty ? trimmedID : displayName,
            isManual: true
        )
        error = nil
        isLoading = true
        Task {
            do {
                let existing = try await container.configurationStore.fetchModels()
                if var known = existing.first(where: { $0.id == identifier }) {
                    // Keep favorite/hidden state when re-adding an existing model.
                    known.displayName = model.displayName
                    known.isManual = true
                    try await container.configurationStore.saveModels([known])
                } else {
                    try await container.configurationStore.saveModels([model])
                }
                self.isLoading = false
                dismiss()
            } catch {
                self.isLoading = false
                self.error = "保存失败：\(APIError.from(error).errorDescription)"
            }
        }
    }
}
