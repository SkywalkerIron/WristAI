import SwiftUI

struct WatchModelPickerView: View {
    @EnvironmentObject private var container: WatchContainer
    @Environment(\.dismiss) private var dismiss
    @State private var models: [AIModel] = []
    @State private var providers: [APIProvider] = []
    @State private var error: String?
    let selectedID: ModelIdentifier?
    let onSelect: ((AIModel) -> Void)?

    init(selectedID: ModelIdentifier? = nil, onSelect: ((AIModel) -> Void)? = nil) {
        self.selectedID = selectedID
        self.onSelect = onSelect
    }

    var body: some View {
        List {
            if let error { Text(error).foregroundStyle(.orange) }
            if models.isEmpty {
                NavigationLink("配置 API 服务") { WatchServiceListView() }
            }
            let favorites = models.filter(\.isFavorite)
            if !favorites.isEmpty {
                Section("收藏") {
                    ForEach(favorites) { row($0) }
                }
            }
            ForEach(providers) { provider in
                let matching = models.filter { $0.providerID == provider.id }
                if !matching.isEmpty {
                    Section(provider.name) {
                        ForEach(matching) { row($0) }
                    }
                }
            }
        }
        .navigationTitle("模型")
        .task {
            do {
                let services = ServiceConfiguration(store: container.configurationStore, secrets: container.secrets)
                models = try await services.availableModels()
                providers = try await container.configurationStore.fetchProviders()
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    private func row(_ model: AIModel) -> some View {
        let current = selectedID ?? container.preferencesStore.preferences.defaultModelID
        return Button {
            if let onSelect {
                onSelect(model)
            } else {
                container.preferencesStore.update { $0.defaultModelID = model.id }
            }
            WatchPromptInput.play(.success, preferences: container.preferencesStore.preferences)
            dismiss()
        } label: {
            HStack {
                Text(model.displayName).font(.footnote).lineLimit(2)
                Spacer()
                if model.id == current {
                    Image(systemName: "checkmark").foregroundStyle(.tint)
                        .accessibilityLabel("当前模型")
                }
            }
        }
    }
}

struct WatchHistoryView: View {
    @EnvironmentObject private var container: WatchContainer
    @State private var sessions: [ChatSession] = []
    @State private var error: String?

    var body: some View {
        List {
            if let error { Text(error).foregroundStyle(.orange) }
            if sessions.isEmpty {
                Text("还没有对话").font(.footnote).foregroundStyle(.secondary)
            }
            ForEach(sessions) { session in
                NavigationLink {
                    WatchChatView(session: session)
                } label: {
                    VStack(alignment: .leading) {
                        Text(session.title).font(.footnote).lineLimit(2)
                        if !session.lastMessagePreview.isEmpty {
                            Text(session.lastMessagePreview)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                }
            }
            .onDelete { indices in
                let ids = indices.map { sessions[$0].id }
                Task {
                    do {
                        for id in ids {
                            try await container.chatStore.deleteSession(id: id)
                            container.syncCoordinator.pushDeletedSession(id: id)
                        }
                    } catch {
                        self.error = error.localizedDescription
                    }
                    await reload()
                }
            }
        }
        .navigationTitle("历史")
        .task { await reload() }
    }

    private func reload() async {
        do {
            sessions = try await container.chatStore.fetchSessions()
        } catch {
            self.error = error.localizedDescription
        }
    }
}
