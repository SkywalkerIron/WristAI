import SwiftUI
import Combine

/// Model list screen with search, favorites and provider grouping.
public struct ModelListView: View {
    @EnvironmentObject private var container: AppContainer
    @StateObject private var viewModel = ModelListViewModel()
    @State private var showingAddModel = false

    public init() {}

    public var body: some View {
        NavigationStack {
            Group {
                if viewModel.isLoading && viewModel.models.isEmpty {
                    LoadingStateView()
                } else if viewModel.models.isEmpty {
                    EmptyStateView(
                        title: "还没有模型",
                        subtitle: "添加一个 API 服务并获取模型列表，或手动添加模型 ID。",
                        icon: "cpu",
                        actionTitle: "添加模型",
                        action: { showingAddModel = true }
                    )
                } else {
                    listContent
                }
            }
            .navigationTitle("模型")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showingAddModel = true
                    } label: {
                        Image(systemName: "plus")
                    }
                }
            }
            .searchable(text: $viewModel.searchText, prompt: "搜索模型")
            .sheet(isPresented: $showingAddModel) {
                AddModelView()
            }
        }
        .onAppear {
            viewModel.configure(with: container)
            viewModel.refresh()
        }
    }

    private var listContent: some View {
        List {
            if !viewModel.favorites.isEmpty {
                Section("收藏") {
                    modelRows(viewModel.favorites)
                }
            }
            ForEach(viewModel.providerGroups) { provider in
                Section(provider.name) {
                    modelRows(viewModel.models.filter { $0.providerID == provider.id })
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
                    Text(model.displayName)
                        .font(.body)
                        .lineLimit(1)
                    Text(model.modelID)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if model.isFavorite {
                    Image(systemName: "star.fill")
                        .font(.caption2)
                        .foregroundStyle(.yellow)
                }
                Button {
                    viewModel.toggleFavorite(model)
                } label: {
                    Image(systemName: model.isFavorite ? "star.fill" : "star")
                        .font(.caption)
                        .foregroundStyle(model.isFavorite ? .yellow : .secondary)
                }
                .buttonStyle(.plain)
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

    private var container: AppContainer?

    public func configure(with container: AppContainer) {
        self.container = container
    }

    public var favorites: [AIModel] {
        models.filter(\.isFavorite)
    }

    public var providerGroups: [APIProvider] {
        providers.sorted { $0.sortOrder < $1.sortOrder }
    }

    public func refresh() {
        guard let container else { return }
        isLoading = true
        Task {
            let models = try await container.configurationStore.fetchModels()
            let providers = try await container.configurationStore.fetchProviders()
            await MainActor.run {
                self.models = models
                self.providers = providers
                self.isLoading = false
            }
        }
    }

    public func toggleFavorite(_ model: AIModel) {
        guard let container else { return }
        var updated = model
        updated.isFavorite.toggle()
        Task {
            try await container.configurationStore.saveModels([updated])
            refresh()
        }
    }

    public func toggleHidden(_ model: AIModel) {
        guard let container else { return }
        var updated = model
        updated.isHidden.toggle()
        Task {
            try await container.configurationStore.saveModels([updated])
            refresh()
        }
    }

    public func setDefault(_ model: AIModel) {
        guard let container else { return }
        container.preferencesStore.update { prefs in prefs.defaultModelID = model.id }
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
                    TextField("显示名称（可选）", text: $displayName)
                } header: {
                    Text("手动添加模型")
                } footer: {
                    Text("如果服务没有提供 /models 接口，可以手动输入模型 ID。")
                }
            }
            .navigationTitle("添加模型")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") { save() }
                        .disabled(provider == nil || modelID.isEmpty)
                }
            }
        }
        .onAppear {
            Task {
                providers = try await container.configurationStore.fetchProviders()
                provider = providers.first
            }
        }
    }

    private func save() {
        guard let provider else { return }
        let model = AIModel(
            id: ModelIdentifier(providerID: provider.id, modelID: modelID),
            displayName: displayName.isEmpty ? modelID : displayName,
            isManual: true
        )
        Task {
            try await container.configurationStore.saveModels([model])
            dismiss()
        }
    }
}
