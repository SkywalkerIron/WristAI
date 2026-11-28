import SwiftUI
import Combine

/// Assistant (system prompt) management. Pushed from 设置.
public struct AssistantListView: View {
    @EnvironmentObject private var container: AppContainer
    @StateObject private var viewModel = AssistantListViewModel()
    @State private var editTarget: EditTarget?

    public init() {}

    private enum EditTarget: Identifiable {
        case new
        case existing(AssistantProfile)

        var id: String {
            switch self {
            case .new:
                return "new"
            case .existing(let assistant):
                return assistant.id.uuidString
            }
        }
    }

    public var body: some View {
        Group {
            if viewModel.isLoading && viewModel.assistants.isEmpty {
                LoadingStateView()
            } else if viewModel.assistants.isEmpty {
                EmptyStateView(
                    title: "还没有 AI 助手",
                    subtitle: "助手是一段可复用的系统提示词，新建对话时会使用默认助手。",
                    icon: "sparkles",
                    actionTitle: "新建助手",
                    action: { editTarget = .new }
                )
            } else {
                listContent
            }
        }
        .navigationTitle("AI 助手")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    editTarget = .new
                } label: {
                    Image(systemName: "plus")
                }
            }
        }
        .sheet(item: $editTarget, onDismiss: { viewModel.refresh() }) { target in
            switch target {
            case .new:
                AssistantEditView(makeDefault: viewModel.assistants.isEmpty)
            case .existing(let assistant):
                AssistantEditView(assistant: assistant)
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

    private var listContent: some View {
        List {
            ForEach(viewModel.assistants) { assistant in
                Button {
                    editTarget = .existing(assistant)
                } label: {
                    row(assistant)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .swipeActions {
                    Button("删除", role: .destructive) {
                        viewModel.delete(assistant)
                    }
                    Button("设为默认") {
                        viewModel.setDefault(assistant)
                    }
                    .tint(.green)
                }
            }
        }
        .refreshable { viewModel.refresh() }
    }

    private func row(_ assistant: AssistantProfile) -> some View {
        HStack {
            Image(systemName: assistant.icon)
                .frame(width: 32, height: 32)
                .background(Color.secondary.opacity(0.15), in: RoundedRectangle(cornerRadius: 6))
            VStack(alignment: .leading) {
                Text(assistant.name)
                    .font(.headline)
                Text(assistant.systemPrompt.prefix(60))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            if assistant.isDefault {
                Text("默认")
                    .font(.caption2)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.green.opacity(0.2), in: Capsule())
                    .foregroundStyle(.green)
            }
        }
    }
}

@MainActor
public final class AssistantListViewModel: ObservableObject {
    @Published var assistants: [AssistantProfile] = []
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
                self.assistants = try await container.configurationStore.fetchAssistants()
            } catch {
                self.presentError("加载助手失败：\(APIError.from(error).errorDescription)")
            }
            self.isLoading = false
        }
    }

    public func delete(_ assistant: AssistantProfile) {
        guard let container else { return }
        Task {
            do {
                try await container.configurationStore.deleteAssistant(id: assistant.id)
                let remaining = try await container.configurationStore.fetchAssistants()
                // Never leave the default pointing at a deleted row.
                if container.preferencesStore.preferences.defaultAssistantID == assistant.id {
                    if var next = remaining.first(where: { $0.isDefault }) ?? remaining.first {
                        if !next.isDefault {
                            next.isDefault = true
                            try? await container.configurationStore.saveAssistant(next)
                        }
                        container.preferencesStore.update { prefs in
                            prefs.defaultAssistantID = next.id
                        }
                    } else {
                        container.preferencesStore.update { prefs in
                            prefs.defaultAssistantID = nil
                        }
                    }
                }
            } catch {
                self.presentError("删除助手失败：\(APIError.from(error).errorDescription)")
            }
            self.refresh()
        }
    }

    public func setDefault(_ assistant: AssistantProfile) {
        guard let container else { return }
        var copy = assistant
        copy.isDefault = true
        let updated = copy
        Task {
            do {
                // The store clears the flag on every other assistant.
                try await container.configurationStore.saveAssistant(updated)
                container.preferencesStore.update { prefs in
                    prefs.defaultAssistantID = updated.id
                }
            } catch {
                self.presentError("设置默认助手失败：\(APIError.from(error).errorDescription)")
            }
            self.refresh()
        }
    }

    private func presentError(_ message: String) {
        errorMessage = message
        showError = true
    }
}

public struct AssistantEditView: View {
    @EnvironmentObject private var container: AppContainer
    @Environment(\.dismiss) private var dismiss

    let assistant: AssistantProfile?
    let makeDefault: Bool

    @State private var name = ""
    @State private var systemPrompt = ""
    @State private var icon = "sparkles"
    @State private var error: String?
    @State private var isSaving = false
    @State private var hasLoaded = false

    public init(assistant: AssistantProfile? = nil, makeDefault: Bool = false) {
        self.assistant = assistant
        self.makeDefault = makeDefault
    }

    private var navigationTitleText: String {
        assistant == nil ? "新建助手" : "编辑助手"
    }

    public var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("名称", text: $name)
                    HStack {
                        TextField("图标（SF Symbol 名）", text: $icon)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        Image(systemName: icon.isEmpty ? "questionmark" : icon)
                            .foregroundStyle(.secondary)
                    }
                }
                Section("系统提示词") {
                    TextEditor(text: $systemPrompt)
                        .frame(minHeight: 200)
                }
                if let error {
                    Section {
                        Label(error, systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle(navigationTitleText)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") { save() }
                        .disabled(name.isEmpty || systemPrompt.isEmpty || isSaving)
                }
            }
            .overlay {
                if isSaving {
                    ProgressView()
                }
            }
        }
        .onAppear {
            guard !hasLoaded else { return }
            hasLoaded = true
            if let assistant {
                name = assistant.name
                systemPrompt = assistant.systemPrompt
                icon = assistant.icon
            }
        }
    }

    private func save() {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedPrompt = systemPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty, !trimmedPrompt.isEmpty else { return }
        let trimmedIcon = icon.trimmingCharacters(in: .whitespacesAndNewlines)
        let becomesDefault = assistant?.isDefault ?? makeDefault

        let profile = AssistantProfile(
            id: assistant?.id ?? UUID(),
            name: trimmedName,
            systemPrompt: trimmedPrompt,
            icon: trimmedIcon.isEmpty ? "sparkles" : trimmedIcon,
            isDefault: becomesDefault,
            sortOrder: assistant?.sortOrder ?? 0,
            createdAt: assistant?.createdAt ?? Date(),
            updatedAt: Date(),
            revision: assistant?.revision ?? 0
        )

        isSaving = true
        Task {
            do {
                try await container.configurationStore.saveAssistant(profile)
                if becomesDefault {
                    container.preferencesStore.update { prefs in
                        prefs.defaultAssistantID = profile.id
                    }
                }
                self.isSaving = false
                dismiss()
            } catch {
                self.isSaving = false
                self.error = "保存失败：\(APIError.from(error).errorDescription)"
            }
        }
    }
}
