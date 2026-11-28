import SwiftUI
import Combine

/// Assistant (system prompt) management.
public struct AssistantListView: View {
    @EnvironmentObject private var container: AppContainer
    @StateObject private var viewModel = AssistantListViewModel()
    @State private var showingAdd = false

    public init() {}

    public var body: some View {
        List {
            ForEach(viewModel.assistants) { assistant in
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
                    if assistant.isDefault {
                        Spacer()
                        Text("默认")
                            .font(.caption2)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.green.opacity(0.2), in: Capsule())
                            .foregroundStyle(.green)
                    }
                }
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

            Section {
                Button {
                    showingAdd = true
                } label: {
                    Label("新建助手", systemImage: "plus")
                }
            }
        }
        .navigationTitle("AI 助手")
        .sheet(isPresented: $showingAdd) {
            AssistantEditView()
        }
        .onAppear {
            viewModel.configure(with: container)
            viewModel.refresh()
        }
    }
}

@MainActor
public final class AssistantListViewModel: ObservableObject {
    @Published var assistants: [AssistantProfile] = []

    private var container: AppContainer?

    public func configure(with container: AppContainer) {
        self.container = container
    }

    public func refresh() {
        guard let container else { return }
        Task {
            let assistants = try await container.configurationStore.fetchAssistants()
            await MainActor.run { self.assistants = assistants }
        }
    }

    public func delete(_ assistant: AssistantProfile) {
        guard let container else { return }
        Task {
            try await container.configurationStore.deleteAssistant(id: assistant.id)
            refresh()
        }
    }

    public func setDefault(_ assistant: AssistantProfile) {
        guard let container else { return }
        var updated = assistant
        updated.isDefault = true
        Task {
            try await container.configurationStore.saveAssistant(updated)
            container.preferencesStore.update { prefs in prefs.defaultAssistantID = updated.id }
            refresh()
        }
    }
}

public struct AssistantEditView: View {
    @EnvironmentObject private var container: AppContainer
    @Environment(\.dismiss) private var dismiss

    let assistant: AssistantProfile?

    @State private var name = ""
    @State private var systemPrompt = ""
    @State private var icon = "sparkles"

    public init(assistant: AssistantProfile? = nil) {
        self.assistant = assistant
    }

    public var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("名称", text: $name)
                    TextField("图标（SF Symbol 名）", text: $icon)
                }
                Section("系统提示词") {
                    TextEditor(text: $systemPrompt)
                        .frame(height: 200)
                }
            }
            .navigationTitle(assistant == nil ? "新建助手" : "编辑助手")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") { save() }
                        .disabled(name.isEmpty || systemPrompt.isEmpty)
                }
            }
        }
        .onAppear {
            if let assistant {
                name = assistant.name
                systemPrompt = assistant.systemPrompt
                icon = assistant.icon
            }
        }
    }

    private func save() {
        let profile = AssistantProfile(
            id: assistant?.id ?? UUID(),
            name: name,
            systemPrompt: systemPrompt,
            icon: icon,
            isDefault: assistant?.isDefault ?? false,
            sortOrder: assistant?.sortOrder ?? 0
        )
        Task {
            try await container.configurationStore.saveAssistant(profile)
            dismiss()
        }
    }
}
